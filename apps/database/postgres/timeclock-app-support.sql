-- TimeClock application support for PostgreSQL (chapter 13).
-- Applied by scripts/Complete-TimeclockSchema.ps1 after the converted schema is deployed. Idempotent.
-- Comes from the Modernize CLI application conversion (branch modernize/timeclock-postgres), after review:
--   * timeclock.app_now(): the application clock. LOCALTIMESTAMP unless the session sets timeclock.app_now
--     (deterministic integration tests); routines and application SQL use it instead of CURRENT_TIMESTAMP.
--   * pkg_timeclock$simulate_terminals: fixes "record e is not assigned yet" - the loop variable e shadowed the
--     table alias e in the converted code (it compiled, it failed at run time).
--   * pkg_timeclock$can_work_shift: numbers in its messages print like Oracle NUMBER-to-text ("8h", not "8.0h";
--     ".5h"), through timeclock.ora_number_to_text - found by scripts/Compare-OracleToPostgres.ps1.
--   * pkg_timeclock$clock keeps its PostgreSQL message (the agent's literal ORA-20002 text was rejected in review).

CREATE OR REPLACE FUNCTION timeclock.app_now() RETURNS timestamp without time zone
    LANGUAGE sql STABLE
    AS $$
    SELECT COALESCE(
      NULLIF(current_setting('timeclock.app_now', true), '')::timestamp,
      LOCALTIMESTAMP
    );
$$;

CREATE OR REPLACE PROCEDURE timeclock."pkg_timeclock$clock"(IN p_employee_no character varying, IN p_terminal_id character varying, IN p_event_type character varying, IN p_event_time timestamp without time zone DEFAULT timeclock.app_now(), IN p_source character varying DEFAULT 'TERMINAL'::character varying)
    LANGUAGE plpgsql
    AS $$
DECLARE
  v_last varchar(3);
BEGIN
  SELECT ce.event_type
    INTO v_last
    FROM timeclock.clock_events ce
   WHERE ce.employee_no = p_employee_no
   ORDER BY ce.event_time DESC
   LIMIT 1;

  IF NOT FOUND THEN
    v_last := NULL;
  END IF;

  IF v_last = p_event_type THEN
    PERFORM timeclock.log_message('WARN', 'clock', 'Duplicate ' || p_event_type || ' for ' || p_employee_no || ' at ' || p_terminal_id);
    -- PKG_TIMECLOCK.e_invalid_sequence (ORA-20002) maps to SQLSTATE U0002. Unlike Oracle's autonomous
    -- transaction, the WARN row written above is rolled back with this exception.
    RAISE EXCEPTION 'Invalid sequence: % is already clocked %', p_employee_no, lower(p_event_type)
      USING ERRCODE = 'U0002';
  END IF;

  INSERT INTO timeclock.clock_events (employee_no, terminal_id, event_type, event_time, source)
  VALUES (p_employee_no, p_terminal_id, p_event_type, p_event_time, p_source);

  COMMIT;
END;
$$;

CREATE OR REPLACE PROCEDURE timeclock.job_hourly_compliance()
    LANGUAGE plpgsql
    AS $_$
-- Replaces Oracle DBMS_SCHEDULER job JOB_HOURLY_COMPLIANCE (FREQ=HOURLY).
BEGIN
  CALL timeclock.pkg_timeclock$recalc_range(timeclock.app_now() - interval '2 days', timeclock.app_now());
  CALL timeclock.pkg_timeclock$check_compliance(timeclock.app_now() - interval '2 days', timeclock.app_now());
  REFRESH MATERIALIZED VIEW timeclock.mv_hours_by_unit;
END;
$_$;

CREATE OR REPLACE PROCEDURE timeclock."pkg_timeclock$calc_worked_day"(IN p_employee_no character varying, IN p_work_date timestamp without time zone)
    LANGUAGE plpgsql
    AS $_$
DECLARE
  c_shift_minutes CONSTANT numeric := timeclock.pkg_timeclock$c_shift_minutes();
  v_minutes numeric := 0;
  v_night numeric := 0;
  v_incomplete char(1) := 'N';
  r record;
  v_day_start timestamp;
BEGIN
  v_day_start := date_trunc('day', p_work_date);

  FOR r IN (
    SELECT t_in, next_type, t_out
      FROM (
        SELECT ce.event_type,
               ce.event_time AS t_in,
               lead(ce.event_type) OVER (ORDER BY ce.event_time) AS next_type,
               lead(ce.event_time) OVER (ORDER BY ce.event_time) AS t_out
          FROM timeclock.clock_events ce
         WHERE ce.employee_no = p_employee_no
           AND ce.event_time >= v_day_start
           AND ce.event_time <  v_day_start + interval '2 days'
      ) x
     WHERE x.event_type = 'IN'
       AND x.t_in < v_day_start + interval '1 day'
  )
  LOOP
    IF r.next_type = 'OUT' AND r.t_out IS NOT NULL THEN
      v_minutes := v_minutes + round(extract(epoch FROM (r.t_out - r.t_in)) / 60.0)::numeric;

      v_night := v_night
                 + greatest(
                     0::numeric,
                     round(
                       extract(
                         epoch FROM (
                           least(r.t_out, date_trunc('day', r.t_in) + interval '1 day 7 hours')
                           - greatest(r.t_in, date_trunc('day', r.t_in) + interval '23 hours')
                         )
                       ) / 60.0
                     )::numeric
                   );
    ELSE
      v_incomplete := 'Y';
    END IF;
  END LOOP;

  INSERT INTO timeclock.worked_days AS w (
    employee_no,
    work_date,
    minutes_worked,
    night_minutes,
    overtime_minutes,
    incomplete_flag,
    calculated_date
  )
  VALUES (
    p_employee_no,
    v_day_start,
    v_minutes,
    v_night,
    greatest(0::numeric, v_minutes - c_shift_minutes),
    v_incomplete,
    timeclock.app_now()
  )
  ON CONFLICT (employee_no, work_date)
  DO UPDATE SET
    minutes_worked    = EXCLUDED.minutes_worked,
    night_minutes     = EXCLUDED.night_minutes,
    overtime_minutes  = EXCLUDED.overtime_minutes,
    incomplete_flag   = EXCLUDED.incomplete_flag,
    calculated_date   = EXCLUDED.calculated_date;
END;
$_$;

CREATE OR REPLACE PROCEDURE timeclock."pkg_timeclock$check_compliance"(IN p_from timestamp without time zone, IN p_to timestamp without time zone)
    LANGUAGE plpgsql
    AS $$
DECLARE
  -- Oracle package constants c_min_rest_h / c_max_week_h (Rule 1: 11h rest, Rule 2: 48h per ISO week).
  c_min_rest_h CONSTANT numeric := 11;
  c_max_week_h CONSTANT numeric := 48;
  v_from_day timestamp;
  v_to_excl timestamp;
BEGIN
  v_from_day := date_trunc('day', p_from);
  v_to_excl  := date_trunc('day', p_to) + interval '1 day';

  DELETE FROM timeclock.compliance_alerts ca
   WHERE ca.alert_date >= v_from_day
     AND ca.alert_date <  v_to_excl;

  -- Rule 1: at least 11h rest between clock-out and the next clock-in.
  INSERT INTO timeclock.compliance_alerts (employee_no, alert_date, rule_code, detail)
  SELECT q.employee_no,
         date_trunc('day', q.event_time) AS alert_date,
         'REST_11H' AS rule_code,
         'Only ' || round(extract(epoch FROM (q.event_time - q.prev_out)) / 3600.0, 1)
           || 'h rest before clock-in at '
           || to_char(q.event_time, 'YYYY-MM-DD HH24:MI') AS detail
    FROM (
      SELECT ce.employee_no,
             ce.event_type,
             ce.event_time,
             lag(CASE WHEN ce.event_type = 'OUT' THEN ce.event_time END)
               OVER (PARTITION BY ce.employee_no ORDER BY ce.event_time) AS prev_out
        FROM timeclock.clock_events ce
    ) q
   WHERE q.event_type = 'IN'
     AND q.prev_out IS NOT NULL
     AND (extract(epoch FROM (q.event_time - q.prev_out)) / 3600.0) < c_min_rest_h
     AND q.event_time >= v_from_day
     AND q.event_time <  v_to_excl;

  -- Rule 2: no more than 48h worked in an ISO week.
  INSERT INTO timeclock.compliance_alerts (employee_no, alert_date, rule_code, detail)
  SELECT wd.employee_no,
         date_trunc('week', wd.work_date) AS alert_date,
         'MAX_48H' AS rule_code,
         round(SUM(wd.minutes_worked) / 60.0, 1) || 'h worked in week' AS detail
    FROM timeclock.worked_days wd
   WHERE wd.work_date >= date_trunc('week', p_from)
     AND wd.work_date <  v_to_excl
   GROUP BY wd.employee_no, date_trunc('week', wd.work_date)
  HAVING SUM(wd.minutes_worked) > c_max_week_h * 60;

  -- Rule 3: shifts without a clock-out.
  INSERT INTO timeclock.compliance_alerts (employee_no, alert_date, rule_code, detail)
  SELECT wd.employee_no,
         wd.work_date AS alert_date,
         'MISSING_OUT' AS rule_code,
         'Clock-in without clock-out' AS detail
    FROM timeclock.worked_days wd
   WHERE wd.incomplete_flag = 'Y'
     AND wd.work_date >= v_from_day
     AND wd.work_date <  LEAST(v_to_excl, date_trunc('day', timeclock.app_now()));

  -- timeclock.log_message (Oracle autonomous transaction) is not converted yet, so its INSERT is
  -- inlined here. The COMMIT below persists the row, as Oracle's autonomous COMMIT did at this point.
  INSERT INTO timeclock.app_log (log_id, log_level, module, message)
  VALUES (
    nextval('timeclock.seq_log'),
    'INFO',
    'check_compliance',
    substr('Compliance checked ' || to_char(p_from, 'YYYY-MM-DD') || '..' || to_char(p_to, 'YYYY-MM-DD'), 1, 4000)
  );

  COMMIT;
END;
$$;

CREATE OR REPLACE FUNCTION timeclock."pkg_timeclock$simulate_terminals"() RETURNS numeric
    LANGUAGE plpgsql
    AS $_$
DECLARE
  v_count numeric := 0;
  v_start timestamp;
  v_end   timestamp;
  v_last  varchar(3);
  employee_row RECORD;
  d integer;
  v_code varchar(1);
BEGIN
  FOR employee_row IN (
    SELECT emp.employee_no, emp.rotation_seq, u.code
      FROM timeclock.employees emp
      JOIN timeclock.org_units u
        ON u.unit_id = emp.unit_id
     WHERE emp.active_flag = 'Y'
  ) LOOP
    FOR d IN 0..1 LOOP
      v_code := timeclock.pkg_timeclock$shift_for(
        employee_row.rotation_seq,
        date_trunc('day', timeclock.app_now()) - (d::text || ' days')::interval
      );

      IF v_code <> '-' THEN
        v_start := timeclock.pkg_timeclock$shift_start(
          date_trunc('day', timeclock.app_now()) - (d::text || ' days')::interval,
          v_code
        );
        v_end := v_start + interval '8 hours';

        BEGIN
          SELECT ce.event_type
            INTO STRICT v_last
            FROM timeclock.clock_events ce
           WHERE ce.employee_no = employee_row.employee_no
           ORDER BY ce.event_time DESC
           LIMIT 1;
        EXCEPTION
          WHEN NO_DATA_FOUND THEN
            v_last := 'OUT';
        END;

        IF timeclock.app_now() BETWEEN (v_start - interval '15 minutes') AND (v_end - interval '60 minutes')
           AND v_last = 'OUT' THEN
          INSERT INTO timeclock.clock_events (employee_no, terminal_id, event_type, event_time, source)
          VALUES (employee_row.employee_no, 'T-' || employee_row.code, 'IN', timeclock.app_now(), 'SIMULATOR');
          v_count := v_count + 1;
        ELSIF timeclock.app_now() BETWEEN v_end AND (v_end + interval '90 minutes')
           AND v_last = 'IN' THEN
          INSERT INTO timeclock.clock_events (employee_no, terminal_id, event_type, event_time, source)
          VALUES (employee_row.employee_no, 'T-' || employee_row.code, 'OUT', timeclock.app_now(), 'SIMULATOR');
          v_count := v_count + 1;
        END IF;
      END IF;
    END LOOP;
  END LOOP;

  RETURN v_count;
END;
$_$;

CREATE OR REPLACE FUNCTION timeclock.ora_number_to_text(n numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE STRICT
AS $function$
    SELECT regexp_replace(
        CASE WHEN position('.' IN n::text) > 0
            THEN rtrim(rtrim(n::text, '0'), '.')
            ELSE n::text END,
        '^(-?)0\.', '\1.');
$function$;

CREATE OR REPLACE FUNCTION timeclock."pkg_timeclock$can_work_shift"(p_employee_no character varying, p_date timestamp without time zone, p_shift_code character varying)
 RETURNS character varying
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_start    timestamp := timeclock.pkg_timeclock$shift_start(p_date, p_shift_code);
  v_last_out timestamp;
  v_seq      numeric;
  v_code     varchar(1);
  v_end      timestamp;
  v_rest_h   numeric;
  v_week_h   numeric;
BEGIN
  SELECT rotation_seq
    INTO STRICT v_seq
    FROM timeclock.employees
   WHERE employee_no = p_employee_no;

  SELECT MAX(event_time)
    INTO v_last_out
    FROM timeclock.clock_events
   WHERE employee_no = p_employee_no
     AND event_type = 'OUT'
     AND event_time < v_start;

  FOR d IN 0..1 LOOP
    -- PKG_TIMECLOCK.shift_for inlined (not present in PostgreSQL):
    -- SUBSTR(c_rotation, MOD(MOD(TRUNC(p_date) - d - c_epoch + p_rotation_seq, 8) + 8, 8) + 1, 1)
    v_code := substr(
                timeclock.pkg_timeclock$c_rotation(),
                trunc(mod(mod((date_trunc('day', p_date) - (d::text || ' days')::interval)::date
                              - timeclock.pkg_timeclock$c_epoch()::date
                              + v_seq, 8) + 8, 8))::int + 1,
                1
              );

    IF v_code <> '-' THEN
      v_end := timeclock.pkg_timeclock$shift_start(
                 (date_trunc('day', p_date) - (d::text || ' days')::interval),
                 v_code
               )
               + (timeclock.pkg_timeclock$c_shift_minutes() * interval '1 minute');

      IF v_end <= v_start AND (v_last_out IS NULL OR v_end > v_last_out) THEN
        v_last_out := v_end;
      END IF;
    END IF;
  END LOOP;

  IF v_last_out IS NOT NULL THEN
    v_rest_h := round((extract(epoch FROM (v_start - v_last_out)) / 3600.0)::numeric, 1);

    IF v_rest_h < timeclock.pkg_timeclock$c_min_rest_h() THEN
      RETURN 'REST_11H: only ' || timeclock.ora_number_to_text(v_rest_h) || 'h rest since previous shift ended at ' || to_char(v_last_out, 'YYYY-MM-DD HH24:MI');
    END IF;
  END IF;

  v_week_h := round((timeclock.pkg_timeclock$week_minutes(p_employee_no, p_date) / 60)::numeric, 1);

  IF v_week_h + (timeclock.pkg_timeclock$c_shift_minutes() / 60) > timeclock.pkg_timeclock$c_max_week_h() THEN
    RETURN 'MAX_48H: ' || timeclock.ora_number_to_text(v_week_h) || 'h already worked in that week';
  END IF;

  RETURN 'OK';
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN 'UNKNOWN_EMPLOYEE: ' || p_employee_no;
END;
$function$;
