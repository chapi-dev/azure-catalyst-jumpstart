CREATE OR REPLACE PROCEDURE timeclock.pkg_timeclock$clock(
  p_employee_no varchar,
  p_terminal_id varchar,
  p_event_type varchar,
  p_event_time timestamp DEFAULT CURRENT_TIMESTAMP,
  p_source varchar DEFAULT 'TERMINAL'
)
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

-- Oracle source:
-- PROCEDURE clock (p_employee_no IN VARCHAR2, p_terminal_id IN VARCHAR2, p_event_type IN VARCHAR2,
--                    p_event_time IN DATE DEFAULT SYSDATE, p_source IN VARCHAR2 DEFAULT 'TERMINAL') IS
--     v_last VARCHAR2(3);
--   BEGIN
--     BEGIN
--       SELECT event_type INTO v_last FROM (
--         SELECT event_type FROM clock_events WHERE employee_no = p_employee_no ORDER BY event_time DESC)
--        WHERE ROWNUM = 1;
--     EXCEPTION WHEN NO_DATA_FOUND THEN v_last := NULL;
--     END;
--     IF v_last = p_event_type THEN
--       log_message('WARN', 'clock', 'Duplicate ' || p_event_type || ' for ' || p_employee_no || ' at ' || p_terminal_id);
--       RAISE_APPLICATION_ERROR(-20002, 'Invalid sequence: ' || p_employee_no || ' is already clocked ' || LOWER(p_event_type));
--     END IF;
--     INSERT INTO clock_events (employee_no, terminal_id, event_type, event_time, source)
--     VALUES (p_employee_no, p_terminal_id, p_event_type, p_event_time, p_source);
--     COMMIT;
--   END clock;
