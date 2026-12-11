-- TIMECLOCK business logic in PL/SQL - the hard part of an Oracle -> PostgreSQL move.
-- Package constants, autonomous transactions, custom exceptions, analytic functions,
-- BULK COLLECT/FORALL, MERGE, CONNECT BY, DECODE/NVL, materialized view and a Scheduler job.
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET SERVEROUTPUT ON

CREATE OR REPLACE PROCEDURE log_message (p_level VARCHAR2, p_module VARCHAR2, p_message VARCHAR2) IS
  PRAGMA AUTONOMOUS_TRANSACTION;
BEGIN
  INSERT INTO app_log (log_id, log_level, module, message)
  VALUES (seq_log.NEXTVAL, p_level, p_module, SUBSTR(p_message, 1, 4000));
  COMMIT;
END;
/

CREATE OR REPLACE PACKAGE pkg_timeclock AS
  e_invalid_sequence EXCEPTION;
  PRAGMA EXCEPTION_INIT(e_invalid_sequence, -20002);

  c_rotation      CONSTANT VARCHAR2(8) := 'MMEENN--';
  c_epoch         CONSTANT DATE := DATE '2026-01-05';
  c_shift_minutes CONSTANT NUMBER := 480;
  c_min_rest_h    CONSTANT NUMBER := 11;
  c_max_week_h    CONSTANT NUMBER := 48;

  FUNCTION shift_for (p_rotation_seq IN NUMBER, p_date IN DATE) RETURN VARCHAR2 DETERMINISTIC;
  FUNCTION shift_start (p_date IN DATE, p_shift_code IN VARCHAR2) RETURN DATE DETERMINISTIC;
  FUNCTION week_minutes (p_employee_no IN VARCHAR2, p_date IN DATE) RETURN NUMBER;
  FUNCTION can_work_shift (p_employee_no IN VARCHAR2, p_date IN DATE, p_shift_code IN VARCHAR2) RETURN VARCHAR2;

  PROCEDURE clock (p_employee_no IN VARCHAR2, p_terminal_id IN VARCHAR2, p_event_type IN VARCHAR2,
                   p_event_time IN DATE DEFAULT SYSDATE, p_source IN VARCHAR2 DEFAULT 'TERMINAL');
  PROCEDURE calc_worked_day (p_employee_no IN VARCHAR2, p_work_date IN DATE);
  PROCEDURE recalc_range (p_from IN DATE, p_to IN DATE);
  PROCEDURE check_compliance (p_from IN DATE, p_to IN DATE);
  FUNCTION simulate_terminals RETURN NUMBER;
END pkg_timeclock;
/

CREATE OR REPLACE PACKAGE BODY pkg_timeclock AS

  FUNCTION shift_for (p_rotation_seq IN NUMBER, p_date IN DATE) RETURN VARCHAR2 DETERMINISTIC IS
  BEGIN
    RETURN SUBSTR(c_rotation, MOD(MOD(TRUNC(p_date) - c_epoch + p_rotation_seq, 8) + 8, 8) + 1, 1);
  END shift_for;

  FUNCTION shift_start (p_date IN DATE, p_shift_code IN VARCHAR2) RETURN DATE DETERMINISTIC IS
  BEGIN
    RETURN TRUNC(p_date) + CASE p_shift_code WHEN 'M' THEN 7 WHEN 'E' THEN 15 WHEN 'N' THEN 23 END / 24;
  END shift_start;

  FUNCTION week_minutes (p_employee_no IN VARCHAR2, p_date IN DATE) RETURN NUMBER IS
    v_minutes NUMBER;
  BEGIN
    SELECT NVL(SUM(minutes_worked), 0) INTO v_minutes
      FROM worked_days
     WHERE employee_no = p_employee_no
       AND work_date >= TRUNC(p_date, 'IW') AND work_date < TRUNC(p_date, 'IW') + 7;
    RETURN v_minutes;
  END week_minutes;

  -- Called by the rostering app (via the Java API) before assigning a shift.
  -- Rest is measured from the later of the last real clock-out and the end of the previous rota shift.
  FUNCTION can_work_shift (p_employee_no IN VARCHAR2, p_date IN DATE, p_shift_code IN VARCHAR2) RETURN VARCHAR2 IS
    v_start    DATE := shift_start(p_date, p_shift_code);
    v_last_out DATE;
    v_seq      NUMBER;
    v_code     VARCHAR2(1);
    v_end      DATE;
    v_rest_h   NUMBER;
    v_week_h   NUMBER;
  BEGIN
    SELECT rotation_seq INTO v_seq FROM employees WHERE employee_no = p_employee_no;
    SELECT MAX(event_time) INTO v_last_out
      FROM clock_events
     WHERE employee_no = p_employee_no AND event_type = 'OUT' AND event_time < v_start;
    FOR d IN 0 .. 1 LOOP
      v_code := shift_for(v_seq, TRUNC(p_date) - d);
      IF v_code <> '-' THEN
        v_end := shift_start(TRUNC(p_date) - d, v_code) + c_shift_minutes / 1440;
        IF v_end <= v_start AND (v_last_out IS NULL OR v_end > v_last_out) THEN
          v_last_out := v_end;
        END IF;
      END IF;
    END LOOP;
    IF v_last_out IS NOT NULL THEN
      v_rest_h := ROUND((v_start - v_last_out) * 24, 1);
      IF v_rest_h < c_min_rest_h THEN
        RETURN 'REST_11H: only ' || v_rest_h || 'h rest since previous shift ended at ' || TO_CHAR(v_last_out, 'YYYY-MM-DD HH24:MI');
      END IF;
    END IF;
    v_week_h := ROUND(week_minutes(p_employee_no, p_date) / 60, 1);
    IF v_week_h + c_shift_minutes / 60 > c_max_week_h THEN
      RETURN 'MAX_48H: ' || v_week_h || 'h already worked in that week';
    END IF;
    RETURN 'OK';
  EXCEPTION WHEN NO_DATA_FOUND THEN
    RETURN 'UNKNOWN_EMPLOYEE: ' || p_employee_no;
  END can_work_shift;

  PROCEDURE clock (p_employee_no IN VARCHAR2, p_terminal_id IN VARCHAR2, p_event_type IN VARCHAR2,
                   p_event_time IN DATE DEFAULT SYSDATE, p_source IN VARCHAR2 DEFAULT 'TERMINAL') IS
    v_last VARCHAR2(3);
  BEGIN
    BEGIN
      SELECT event_type INTO v_last FROM (
        SELECT event_type FROM clock_events WHERE employee_no = p_employee_no ORDER BY event_time DESC)
       WHERE ROWNUM = 1;
    EXCEPTION WHEN NO_DATA_FOUND THEN v_last := NULL;
    END;
    IF v_last = p_event_type THEN
      log_message('WARN', 'clock', 'Duplicate ' || p_event_type || ' for ' || p_employee_no || ' at ' || p_terminal_id);
      RAISE_APPLICATION_ERROR(-20002, 'Invalid sequence: ' || p_employee_no || ' is already clocked ' || LOWER(p_event_type));
    END IF;
    INSERT INTO clock_events (employee_no, terminal_id, event_type, event_time, source)
    VALUES (p_employee_no, p_terminal_id, p_event_type, p_event_time, p_source);
    COMMIT;
  END clock;

  -- Pairs IN/OUT events with LEAD() and stores the result for the day the shift started.
  PROCEDURE calc_worked_day (p_employee_no IN VARCHAR2, p_work_date IN DATE) IS
    v_minutes NUMBER := 0; v_night NUMBER := 0; v_incomplete CHAR(1) := 'N';
  BEGIN
    FOR r IN (
      SELECT event_time AS t_in, next_type, next_time AS t_out FROM (
        SELECT event_type, event_time,
               LEAD(event_type) OVER (ORDER BY event_time) AS next_type,
               LEAD(event_time) OVER (ORDER BY event_time) AS next_time
          FROM clock_events
         WHERE employee_no = p_employee_no
           AND event_time >= TRUNC(p_work_date) AND event_time < TRUNC(p_work_date) + 2)
      WHERE event_type = 'IN' AND event_time < TRUNC(p_work_date) + 1)
    LOOP
      IF r.next_type = 'OUT' THEN
        v_minutes := v_minutes + ROUND((r.t_out - r.t_in) * 1440);
        v_night := v_night + GREATEST(0, ROUND((LEAST(r.t_out, TRUNC(r.t_in) + 1 + 7/24)
                                              - GREATEST(r.t_in, TRUNC(r.t_in) + 23/24)) * 1440));
      ELSE
        v_incomplete := 'Y';
      END IF;
    END LOOP;

    MERGE INTO worked_days w
    USING (SELECT p_employee_no AS employee_no, TRUNC(p_work_date) AS work_date FROM dual) s
       ON (w.employee_no = s.employee_no AND w.work_date = s.work_date)
     WHEN MATCHED THEN UPDATE SET minutes_worked = v_minutes, night_minutes = v_night,
          overtime_minutes = GREATEST(0, v_minutes - c_shift_minutes), incomplete_flag = v_incomplete, calculated_date = SYSDATE
     WHEN NOT MATCHED THEN INSERT (employee_no, work_date, minutes_worked, night_minutes, overtime_minutes, incomplete_flag)
          VALUES (s.employee_no, s.work_date, v_minutes, v_night, GREATEST(0, v_minutes - c_shift_minutes), v_incomplete);
  END calc_worked_day;

  PROCEDURE recalc_range (p_from IN DATE, p_to IN DATE) IS
  BEGIN
    FOR d IN (SELECT DISTINCT employee_no, TRUNC(event_time) AS work_date
                FROM clock_events
               WHERE event_type = 'IN' AND event_time >= TRUNC(p_from) AND event_time < TRUNC(p_to) + 1) LOOP
      calc_worked_day(d.employee_no, d.work_date);
    END LOOP;
    COMMIT;
  END recalc_range;

  PROCEDURE check_compliance (p_from IN DATE, p_to IN DATE) IS
    TYPE t_alert IS TABLE OF compliance_alerts%ROWTYPE;
    v_alerts t_alert;
  BEGIN
    DELETE FROM compliance_alerts WHERE alert_date >= TRUNC(p_from) AND alert_date < TRUNC(p_to) + 1;

    -- Rule 1: at least 11h rest between clock-out and the next clock-in.
    SELECT NULL, employee_no, TRUNC(event_time), 'REST_11H',
           'Only ' || ROUND((event_time - prev_out) * 24, 1) || 'h rest before clock-in at ' || TO_CHAR(event_time, 'YYYY-MM-DD HH24:MI'),
           SYSDATE
      BULK COLLECT INTO v_alerts
      FROM (SELECT employee_no, event_type, event_time,
                   LAG(DECODE(event_type, 'OUT', event_time)) OVER (PARTITION BY employee_no ORDER BY event_time) AS prev_out
              FROM clock_events)
     WHERE event_type = 'IN' AND prev_out IS NOT NULL
       AND (event_time - prev_out) * 24 < c_min_rest_h
       AND event_time >= TRUNC(p_from) AND event_time < TRUNC(p_to) + 1;
    FORALL i IN 1 .. v_alerts.COUNT
      INSERT INTO compliance_alerts (employee_no, alert_date, rule_code, detail)
      VALUES (v_alerts(i).employee_no, v_alerts(i).alert_date, v_alerts(i).rule_code, v_alerts(i).detail);

    -- Rule 2: no more than 48h worked in an ISO week.
    INSERT INTO compliance_alerts (employee_no, alert_date, rule_code, detail)
    SELECT employee_no, TRUNC(work_date, 'IW'), 'MAX_48H', ROUND(SUM(minutes_worked) / 60, 1) || 'h worked in week'
      FROM worked_days
     WHERE work_date >= TRUNC(p_from, 'IW') AND work_date < TRUNC(p_to) + 1
     GROUP BY employee_no, TRUNC(work_date, 'IW')
    HAVING SUM(minutes_worked) > c_max_week_h * 60;

    -- Rule 3: shifts without a clock-out.
    INSERT INTO compliance_alerts (employee_no, alert_date, rule_code, detail)
    SELECT employee_no, work_date, 'MISSING_OUT', 'Clock-in without clock-out'
      FROM worked_days
     WHERE incomplete_flag = 'Y' AND work_date >= TRUNC(p_from) AND work_date < LEAST(TRUNC(p_to) + 1, TRUNC(SYSDATE));

    log_message('INFO', 'check_compliance', 'Compliance checked ' || TO_CHAR(p_from, 'YYYY-MM-DD') || '..' || TO_CHAR(p_to, 'YYYY-MM-DD'));
    COMMIT;
  END check_compliance;

  -- Badge terminal simulator: clocks staff in/out around their rota times (cron on JAVA01 every 5 min).
  FUNCTION simulate_terminals RETURN NUMBER IS
    v_count NUMBER := 0;
    v_start DATE; v_end DATE; v_last VARCHAR2(3);
  BEGIN
    FOR e IN (SELECT e.employee_no, e.rotation_seq, u.code
                FROM employees e JOIN org_units u ON u.unit_id = e.unit_id WHERE e.active_flag = 'Y') LOOP
      FOR d IN 0 .. 1 LOOP
        DECLARE v_code VARCHAR2(1) := shift_for(e.rotation_seq, TRUNC(SYSDATE) - d);
        BEGIN
          IF v_code <> '-' THEN
            v_start := shift_start(TRUNC(SYSDATE) - d, v_code);
            v_end := v_start + c_shift_minutes / 1440;
            BEGIN
              SELECT event_type INTO v_last FROM (
                SELECT event_type FROM clock_events WHERE employee_no = e.employee_no ORDER BY event_time DESC)
               WHERE ROWNUM = 1;
            EXCEPTION WHEN NO_DATA_FOUND THEN v_last := 'OUT';
            END;
            IF SYSDATE BETWEEN v_start - 15/1440 AND v_end - 60/1440 AND v_last = 'OUT' THEN
              clock(e.employee_no, 'T-' || e.code, 'IN', SYSDATE, 'SIMULATOR'); v_count := v_count + 1;
            ELSIF SYSDATE BETWEEN v_end AND v_end + 90/1440 AND v_last = 'IN' THEN
              clock(e.employee_no, 'T-' || e.code, 'OUT', SYSDATE, 'SIMULATOR'); v_count := v_count + 1;
            END IF;
          END IF;
        END;
      END LOOP;
    END LOOP;
    RETURN v_count;
  END simulate_terminals;

END pkg_timeclock;
/

-- Organisation tree (CONNECT BY -> WITH RECURSIVE in PostgreSQL).
CREATE OR REPLACE VIEW v_org_tree AS
SELECT unit_id, parent_id, code, name, unit_type, LEVEL AS depth,
       SYS_CONNECT_BY_PATH(code, '/') AS path, CONNECT_BY_ISLEAF AS is_leaf
  FROM org_units
 START WITH parent_id IS NULL
CONNECT BY PRIOR unit_id = parent_id;

CREATE OR REPLACE VIEW v_employee_week AS
SELECT e.employee_no, e.first_name || ' ' || e.last_name AS full_name, e.role, u.code AS unit_code,
       TRUNC(w.work_date, 'IW') AS week_start,
       ROUND(SUM(w.minutes_worked) / 60, 1) AS hours_worked,
       ROUND(SUM(w.overtime_minutes) / 60, 1) AS overtime_hours,
       ROUND(SUM(w.night_minutes) / 60, 1) AS night_hours,
       DECODE(SIGN(SUM(w.minutes_worked) - 48 * 60), 1, 'OVER_48H',
              DECODE(SIGN(SUM(w.minutes_worked) - e.contract_hours_week * 60), 1, 'ABOVE_CONTRACT', 'OK')) AS week_status
  FROM worked_days w
  JOIN employees e ON e.employee_no = w.employee_no
  JOIN org_units u ON u.unit_id = e.unit_id
 GROUP BY e.employee_no, e.first_name, e.last_name, e.role, u.code, e.contract_hours_week, TRUNC(w.work_date, 'IW');

CREATE MATERIALIZED VIEW mv_hours_by_unit
  BUILD IMMEDIATE REFRESH COMPLETE ON DEMAND AS
SELECT u.code AS unit_code, u.name AS unit_name, TRUNC(w.work_date, 'IW') AS week_start,
       COUNT(DISTINCT w.employee_no) AS staff, ROUND(SUM(w.minutes_worked) / 60) AS hours,
       ROUND(SUM(w.overtime_minutes) / 60) AS overtime_hours, ROUND(SUM(w.night_minutes) / 60) AS night_hours
  FROM worked_days w
  JOIN employees e ON e.employee_no = w.employee_no
  JOIN org_units u ON u.unit_id = e.unit_id
 GROUP BY u.code, u.name, TRUNC(w.work_date, 'IW');

CREATE OR REPLACE SYNONYM ce FOR clock_events;

BEGIN
  DBMS_SCHEDULER.CREATE_JOB(
    job_name        => 'JOB_HOURLY_COMPLIANCE',
    job_type        => 'PLSQL_BLOCK',
    job_action      => 'BEGIN pkg_timeclock.recalc_range(SYSDATE - 2, SYSDATE); pkg_timeclock.check_compliance(SYSDATE - 2, SYSDATE); DBMS_MVIEW.REFRESH(''MV_HOURS_BY_UNIT''); END;',
    start_date      => SYSTIMESTAMP,
    repeat_interval => 'FREQ=HOURLY',
    enabled         => TRUE,
    comments        => 'Recalculates worked hours, EU working-time compliance and the unit hours MV');
END;
/

-- sqlplus does not stop on compilation errors: fail the build explicitly.
DECLARE
  v_errors NUMBER;
BEGIN
  SELECT COUNT(*) INTO v_errors FROM user_errors;
  IF v_errors > 0 THEN
    RAISE_APPLICATION_ERROR(-20999, v_errors || ' PL/SQL compilation errors in TIMECLOCK (SELECT * FROM user_errors)');
  END IF;
END;
/
EXIT
