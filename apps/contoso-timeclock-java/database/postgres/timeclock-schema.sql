--
-- PostgreSQL database dump
--

\restrict K3ngHeiMquvKTtLT3MDaULvsvZe7zhXTz33cJhOGYllpc6qHeDclxrKT3blqWjS

-- Dumped from database version 17.11
-- Dumped by pg_dump version 17.12 (Debian 17.12-1.pgdg13+1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: timeclock; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA timeclock;


--
-- Name: app_now(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock.app_now() RETURNS timestamp without time zone
    LANGUAGE sql STABLE
    AS $$
    SELECT COALESCE(
      NULLIF(current_setting('timeclock.app_now', true), '')::timestamp,
      LOCALTIMESTAMP
    );
$$;


--
-- Name: job_hourly_compliance(); Type: PROCEDURE; Schema: timeclock; Owner: -
--

CREATE PROCEDURE timeclock.job_hourly_compliance()
    LANGUAGE plpgsql
    AS $_$
-- Replaces Oracle DBMS_SCHEDULER job JOB_HOURLY_COMPLIANCE (FREQ=HOURLY).
BEGIN
  CALL timeclock.pkg_timeclock$recalc_range(timeclock.app_now() - interval '2 days', timeclock.app_now());
  CALL timeclock.pkg_timeclock$check_compliance(timeclock.app_now() - interval '2 days', timeclock.app_now());
  REFRESH MATERIALIZED VIEW timeclock.mv_hours_by_unit;
END;
$_$;


--
-- Name: log_message(character varying, character varying, character varying); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock.log_message(p_level character varying, p_module character varying, p_message character varying) RETURNS void
    LANGUAGE plpgsql
    AS $$
BEGIN
    INSERT INTO timeclock.app_log (log_id, log_level, module, message)
    VALUES (nextval('timeclock.seq_log'), p_level, p_module, substr(p_message, 1, 4000));
END;
$$;


--
-- Name: pkg_timeclock$c_epoch(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$c_epoch"() RETURNS timestamp without time zone
    LANGUAGE sql IMMUTABLE
    AS $$
    SELECT TIMESTAMP '2026-01-05 00:00:00'::timestamp;
$$;


--
-- Name: pkg_timeclock$c_max_week_h(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$c_max_week_h"() RETURNS numeric
    LANGUAGE sql IMMUTABLE
    AS $$
    SELECT 48::numeric;
$$;


--
-- Name: pkg_timeclock$c_min_rest_h(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$c_min_rest_h"() RETURNS numeric
    LANGUAGE sql IMMUTABLE
    AS $$
    SELECT 11::numeric;
$$;


--
-- Name: pkg_timeclock$c_rotation(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$c_rotation"() RETURNS character varying
    LANGUAGE sql IMMUTABLE
    AS $$
    SELECT 'MMEENN--'::varchar(8);
$$;


--
-- Name: pkg_timeclock$c_shift_minutes(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$c_shift_minutes"() RETURNS numeric
    LANGUAGE sql IMMUTABLE
    AS $$
    SELECT 480::numeric;
$$;


--
-- Name: pkg_timeclock$calc_worked_day(character varying, timestamp without time zone); Type: PROCEDURE; Schema: timeclock; Owner: -
--

CREATE PROCEDURE timeclock."pkg_timeclock$calc_worked_day"(IN p_employee_no character varying, IN p_work_date timestamp without time zone)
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


--
-- Name: pkg_timeclock$can_work_shift(character varying, timestamp without time zone, character varying); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock.ora_number_to_text(n numeric)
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

CREATE FUNCTION timeclock."pkg_timeclock$can_work_shift"(p_employee_no character varying, p_date timestamp without time zone, p_shift_code character varying)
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


--
-- Name: pkg_timeclock$check_compliance(timestamp without time zone, timestamp without time zone); Type: PROCEDURE; Schema: timeclock; Owner: -
--

CREATE PROCEDURE timeclock."pkg_timeclock$check_compliance"(IN p_from timestamp without time zone, IN p_to timestamp without time zone)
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


--
-- Name: pkg_timeclock$clock(character varying, character varying, character varying, timestamp without time zone, character varying); Type: PROCEDURE; Schema: timeclock; Owner: -
--

CREATE PROCEDURE timeclock."pkg_timeclock$clock"(IN p_employee_no character varying, IN p_terminal_id character varying, IN p_event_type character varying, IN p_event_time timestamp without time zone DEFAULT timeclock.app_now(), IN p_source character varying DEFAULT 'TERMINAL'::character varying)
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


--
-- Name: pkg_timeclock$e_invalid_sequence(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$e_invalid_sequence"() RETURNS text
    LANGUAGE sql IMMUTABLE
    AS $$ SELECT 'U0002'::text $$;


--
-- Name: pkg_timeclock$recalc_range(timestamp without time zone, timestamp without time zone); Type: PROCEDURE; Schema: timeclock; Owner: -
--

CREATE PROCEDURE timeclock."pkg_timeclock$recalc_range"(IN p_from timestamp without time zone, IN p_to timestamp without time zone)
    LANGUAGE plpgsql
    AS $_$
DECLARE
  d RECORD;
BEGIN
  FOR d IN (
    SELECT DISTINCT employee_no,
           date_trunc('day', event_time) AS work_date
      FROM timeclock.clock_events
     WHERE event_type = 'IN'
       AND event_time >= date_trunc('day', p_from)
       AND event_time < (date_trunc('day', p_to) + interval '1 day')
  ) LOOP
    CALL timeclock.pkg_timeclock$calc_worked_day(d.employee_no, d.work_date);
  END LOOP;

  COMMIT;
END;
$_$;


--
-- Name: pkg_timeclock$shift_for(numeric, timestamp without time zone); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$shift_for"(p_rotation_seq numeric, p_date timestamp without time zone) RETURNS character varying
    LANGUAGE plpgsql IMMUTABLE
    AS $_$
DECLARE
  v_idx int;
BEGIN
  v_idx := trunc(
             mod(
               mod(
                 (date_trunc('day', p_date)::date - timeclock.pkg_timeclock$c_epoch()::date)
                 + p_rotation_seq,
                 8
               ) + 8,
               8
             ) + 1
           )::int;

  RETURN substr(timeclock.pkg_timeclock$c_rotation(), v_idx, 1);
END;
$_$;


--
-- Name: pkg_timeclock$shift_start(timestamp without time zone, character varying); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$shift_start"(p_date timestamp without time zone, p_shift_code character varying) RETURNS timestamp without time zone
    LANGUAGE plpgsql IMMUTABLE
    AS $$
BEGIN
  RETURN date_trunc('day', p_date)
         + (
             CASE p_shift_code
               WHEN 'M' THEN 7
               WHEN 'E' THEN 15
               WHEN 'N' THEN 23
               ELSE NULL
             END
           ) * interval '1 hour';
END;
$$;


--
-- Name: pkg_timeclock$simulate_terminals(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$simulate_terminals"() RETURNS numeric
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


--
-- Name: pkg_timeclock$week_minutes(character varying, timestamp without time zone); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock."pkg_timeclock$week_minutes"(p_employee_no character varying, p_date timestamp without time zone) RETURNS numeric
    LANGUAGE plpgsql STABLE
    AS $$
DECLARE
  v_minutes numeric;
  v_week_start timestamp;
BEGIN
  v_week_start := date_trunc('week', p_date);

  SELECT COALESCE(SUM(wd.minutes_worked), 0)
    INTO v_minutes
    FROM timeclock.worked_days wd
   WHERE wd.employee_no = p_employee_no
     AND wd.work_date >= v_week_start
     AND wd.work_date <  v_week_start + interval '7 days';

  RETURN v_minutes;
END;
$$;


--
-- Name: trg_alerts_bi_fn(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock.trg_alerts_bi_fn() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NEW.alert_id IS NULL THEN
    NEW.alert_id := nextval('timeclock.seq_alert');
  END IF;
  RETURN NEW;
END;
$$;


--
-- Name: trg_clock_events_bi_fn(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock.trg_clock_events_bi_fn() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NEW.event_id IS NULL THEN
    NEW.event_id := nextval('timeclock.seq_clock');
  END IF;
  RETURN NEW;
END;
$$;


--
-- Name: trg_org_units_bi_fn(); Type: FUNCTION; Schema: timeclock; Owner: -
--

CREATE FUNCTION timeclock.trg_org_units_bi_fn() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF NEW.unit_id IS NULL THEN
    NEW.unit_id := nextval('timeclock.seq_org_unit');
  END IF;
  RETURN NEW;
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: app_log; Type: TABLE; Schema: timeclock; Owner: -
--

CREATE TABLE timeclock.app_log (
    log_id numeric NOT NULL,
    log_date timestamp(6) without time zone DEFAULT clock_timestamp() NOT NULL,
    log_level character varying(10),
    module character varying(60),
    message character varying(4000)
);


--
-- Name: badge_terminals; Type: TABLE; Schema: timeclock; Owner: -
--

CREATE TABLE timeclock.badge_terminals (
    terminal_id character varying(10) NOT NULL,
    location character varying(80) NOT NULL,
    unit_id numeric
);


--
-- Name: clock_events; Type: TABLE; Schema: timeclock; Owner: -
--

CREATE TABLE timeclock.clock_events (
    event_id numeric NOT NULL,
    employee_no character varying(10) NOT NULL,
    terminal_id character varying(10) NOT NULL,
    event_type character varying(3) NOT NULL,
    event_time timestamp without time zone NOT NULL,
    source character varying(10) DEFAULT 'TERMINAL'::character varying NOT NULL,
    CONSTRAINT ck_clock_type CHECK (((event_type)::text = ANY ((ARRAY['IN'::character varying, 'OUT'::character varying])::text[])))
);


--
-- Name: ce; Type: VIEW; Schema: timeclock; Owner: -
--

CREATE VIEW timeclock.ce AS
 SELECT event_id,
    employee_no,
    terminal_id,
    event_type,
    event_time,
    source
   FROM timeclock.clock_events;


--
-- Name: compliance_alerts; Type: TABLE; Schema: timeclock; Owner: -
--

CREATE TABLE timeclock.compliance_alerts (
    alert_id numeric NOT NULL,
    employee_no character varying(10) NOT NULL,
    alert_date timestamp without time zone NOT NULL,
    rule_code character varying(12) NOT NULL,
    detail character varying(400),
    created_date timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT ck_alert_rule CHECK (((rule_code)::text = ANY ((ARRAY['REST_11H'::character varying, 'MAX_48H'::character varying, 'MISSING_OUT'::character varying])::text[])))
);


--
-- Name: employees; Type: TABLE; Schema: timeclock; Owner: -
--

CREATE TABLE timeclock.employees (
    employee_no character varying(10) NOT NULL,
    first_name character varying(40) NOT NULL,
    last_name character varying(60) NOT NULL,
    role character varying(10) NOT NULL,
    unit_id numeric NOT NULL,
    contract_hours_week numeric DEFAULT 37.5 NOT NULL,
    badge_id character varying(20) NOT NULL,
    rotation_seq numeric NOT NULL,
    active_flag character(1) DEFAULT 'Y'::bpchar NOT NULL,
    CONSTRAINT ck_emp_active CHECK ((active_flag = ANY (ARRAY['Y'::bpchar, 'N'::bpchar]))),
    CONSTRAINT ck_emp_role CHECK (((role)::text = ANY ((ARRAY['DOCTOR'::character varying, 'NURSE'::character varying, 'NA'::character varying])::text[])))
);


--
-- Name: org_units; Type: TABLE; Schema: timeclock; Owner: -
--

CREATE TABLE timeclock.org_units (
    unit_id numeric NOT NULL,
    parent_id numeric,
    code character varying(10) NOT NULL,
    name character varying(80) NOT NULL,
    unit_type character varying(12) NOT NULL,
    CONSTRAINT ck_unit_type CHECK (((unit_type)::text = ANY ((ARRAY['HOSPITAL'::character varying, 'DIVISION'::character varying, 'DEPARTMENT'::character varying])::text[])))
);


--
-- Name: worked_days; Type: TABLE; Schema: timeclock; Owner: -
--

CREATE TABLE timeclock.worked_days (
    employee_no character varying(10) NOT NULL,
    work_date timestamp without time zone NOT NULL,
    minutes_worked numeric DEFAULT 0 NOT NULL,
    night_minutes numeric DEFAULT 0 NOT NULL,
    overtime_minutes numeric DEFAULT 0 NOT NULL,
    incomplete_flag character(1) DEFAULT 'N'::bpchar NOT NULL,
    calculated_date timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


--
-- Name: mv_hours_by_unit; Type: MATERIALIZED VIEW; Schema: timeclock; Owner: -
--

CREATE MATERIALIZED VIEW timeclock.mv_hours_by_unit AS
 SELECT u.code AS unit_code,
    u.name AS unit_name,
    date_trunc('week'::text, w.work_date) AS week_start,
    count(DISTINCT w.employee_no) AS staff,
    round((sum(w.minutes_worked) / (60)::numeric)) AS hours,
    round((sum(w.overtime_minutes) / (60)::numeric)) AS overtime_hours,
    round((sum(w.night_minutes) / (60)::numeric)) AS night_hours
   FROM ((timeclock.worked_days w
     JOIN timeclock.employees e ON (((e.employee_no)::text = (w.employee_no)::text)))
     JOIN timeclock.org_units u ON ((u.unit_id = e.unit_id)))
  GROUP BY u.code, u.name, (date_trunc('week'::text, w.work_date))
  WITH NO DATA;


--
-- Name: MATERIALIZED VIEW mv_hours_by_unit; Type: COMMENT; Schema: timeclock; Owner: -
--

COMMENT ON MATERIALIZED VIEW timeclock.mv_hours_by_unit IS 'snapshot table for snapshot TIMECLOCK.MV_HOURS_BY_UNIT';


--
-- Name: seq_alert; Type: SEQUENCE; Schema: timeclock; Owner: -
--

CREATE SEQUENCE timeclock.seq_alert
    START WITH 4861
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: seq_clock; Type: SEQUENCE; Schema: timeclock; Owner: -
--

CREATE SEQUENCE timeclock.seq_clock
    START WITH 12501
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: seq_log; Type: SEQUENCE; Schema: timeclock; Owner: -
--

CREATE SEQUENCE timeclock.seq_log
    START WITH 6101
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: seq_org_unit; Type: SEQUENCE; Schema: timeclock; Owner: -
--

CREATE SEQUENCE timeclock.seq_org_unit
    START WITH 10
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: v_employee_week; Type: VIEW; Schema: timeclock; Owner: -
--

CREATE VIEW timeclock.v_employee_week AS
 SELECT e.employee_no,
    (((e.first_name)::text || ' '::text) || (e.last_name)::text) AS full_name,
    e.role,
    u.code AS unit_code,
    date_trunc('week'::text, w.work_date) AS week_start,
    round((sum(w.minutes_worked) / (60)::numeric), 1) AS hours_worked,
    round((sum(w.overtime_minutes) / (60)::numeric), 1) AS overtime_hours,
    round((sum(w.night_minutes) / (60)::numeric), 1) AS night_hours,
        CASE
            WHEN ((sum(w.minutes_worked) - ((48 * 60))::numeric) > (0)::numeric) THEN 'OVER_48H'::text
            WHEN ((sum(w.minutes_worked) - (e.contract_hours_week * (60)::numeric)) > (0)::numeric) THEN 'ABOVE_CONTRACT'::text
            ELSE 'OK'::text
        END AS week_status
   FROM ((timeclock.worked_days w
     JOIN timeclock.employees e ON (((e.employee_no)::text = (w.employee_no)::text)))
     JOIN timeclock.org_units u ON ((u.unit_id = e.unit_id)))
  GROUP BY e.employee_no, e.first_name, e.last_name, e.role, u.code, e.contract_hours_week, (date_trunc('week'::text, w.work_date));


--
-- Name: v_org_tree; Type: VIEW; Schema: timeclock; Owner: -
--

CREATE VIEW timeclock.v_org_tree AS
 WITH RECURSIVE org_tree AS (
         SELECT ou.unit_id,
            ou.parent_id,
            ou.code,
            ou.name,
            ou.unit_type,
            1 AS depth,
            ARRAY[ou.unit_id] AS path_ids,
            ('/'::text || (ou.code)::text) AS path
           FROM timeclock.org_units ou
          WHERE (ou.parent_id IS NULL)
        UNION ALL
         SELECT c.unit_id,
            c.parent_id,
            c.code,
            c.name,
            c.unit_type,
            (p.depth + 1) AS depth,
            (p.path_ids || c.unit_id) AS path_ids,
            ((p.path || '/'::text) || (c.code)::text) AS path
           FROM (timeclock.org_units c
             JOIN org_tree p ON ((p.unit_id = c.parent_id)))
          WHERE (NOT (c.unit_id = ANY (p.path_ids)))
        )
 SELECT unit_id,
    parent_id,
    code,
    name,
    unit_type,
    depth,
    path,
        CASE
            WHEN (EXISTS ( SELECT 1
               FROM timeclock.org_units ch
              WHERE ((ch.parent_id = t.unit_id) AND (NOT (ch.unit_id = ANY (t.path_ids)))))) THEN 0
            ELSE 1
        END AS is_leaf
   FROM org_tree t;


--
-- Name: app_log pk_app_log; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.app_log
    ADD CONSTRAINT pk_app_log PRIMARY KEY (log_id);


--
-- Name: badge_terminals pk_badge_terminals; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.badge_terminals
    ADD CONSTRAINT pk_badge_terminals PRIMARY KEY (terminal_id);


--
-- Name: clock_events pk_clock_events; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.clock_events
    ADD CONSTRAINT pk_clock_events PRIMARY KEY (event_id);


--
-- Name: compliance_alerts pk_compliance_alerts; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.compliance_alerts
    ADD CONSTRAINT pk_compliance_alerts PRIMARY KEY (alert_id);


--
-- Name: employees pk_employees; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.employees
    ADD CONSTRAINT pk_employees PRIMARY KEY (employee_no);


--
-- Name: org_units pk_org_units; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.org_units
    ADD CONSTRAINT pk_org_units PRIMARY KEY (unit_id);


--
-- Name: worked_days pk_worked_days; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.worked_days
    ADD CONSTRAINT pk_worked_days PRIMARY KEY (employee_no, work_date);


--
-- Name: employees uq_emp_badge; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.employees
    ADD CONSTRAINT uq_emp_badge UNIQUE (badge_id);


--
-- Name: org_units uq_org_units_code; Type: CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.org_units
    ADD CONSTRAINT uq_org_units_code UNIQUE (code);


--
-- Name: ix_alert_emp_date; Type: INDEX; Schema: timeclock; Owner: -
--

CREATE INDEX ix_alert_emp_date ON timeclock.compliance_alerts USING btree (employee_no, alert_date);


--
-- Name: ix_clock_emp_time; Type: INDEX; Schema: timeclock; Owner: -
--

CREATE INDEX ix_clock_emp_time ON timeclock.clock_events USING btree (employee_no, event_time);


--
-- Name: compliance_alerts trg_alerts_bi; Type: TRIGGER; Schema: timeclock; Owner: -
--

CREATE TRIGGER trg_alerts_bi BEFORE INSERT ON timeclock.compliance_alerts FOR EACH ROW EXECUTE FUNCTION timeclock.trg_alerts_bi_fn();


--
-- Name: clock_events trg_clock_events_bi; Type: TRIGGER; Schema: timeclock; Owner: -
--

CREATE TRIGGER trg_clock_events_bi BEFORE INSERT ON timeclock.clock_events FOR EACH ROW EXECUTE FUNCTION timeclock.trg_clock_events_bi_fn();


--
-- Name: org_units trg_org_units_bi; Type: TRIGGER; Schema: timeclock; Owner: -
--

CREATE TRIGGER trg_org_units_bi BEFORE INSERT ON timeclock.org_units FOR EACH ROW EXECUTE FUNCTION timeclock.trg_org_units_bi_fn();


--
-- Name: clock_events fk_clock_emp; Type: FK CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.clock_events
    ADD CONSTRAINT fk_clock_emp FOREIGN KEY (employee_no) REFERENCES timeclock.employees(employee_no);


--
-- Name: clock_events fk_clock_terminal; Type: FK CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.clock_events
    ADD CONSTRAINT fk_clock_terminal FOREIGN KEY (terminal_id) REFERENCES timeclock.badge_terminals(terminal_id);


--
-- Name: employees fk_emp_unit; Type: FK CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.employees
    ADD CONSTRAINT fk_emp_unit FOREIGN KEY (unit_id) REFERENCES timeclock.org_units(unit_id);


--
-- Name: org_units fk_org_units_parent; Type: FK CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.org_units
    ADD CONSTRAINT fk_org_units_parent FOREIGN KEY (parent_id) REFERENCES timeclock.org_units(unit_id);


--
-- Name: badge_terminals fk_terminal_unit; Type: FK CONSTRAINT; Schema: timeclock; Owner: -
--

ALTER TABLE ONLY timeclock.badge_terminals
    ADD CONSTRAINT fk_terminal_unit FOREIGN KEY (unit_id) REFERENCES timeclock.org_units(unit_id);


--
-- PostgreSQL database dump complete
--

\unrestrict K3ngHeiMquvKTtLT3MDaULvsvZe7zhXTz33cJhOGYllpc6qHeDclxrKT3blqWjS
