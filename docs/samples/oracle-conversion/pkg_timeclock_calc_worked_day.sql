CREATE OR REPLACE PROCEDURE timeclock.pkg_timeclock$calc_worked_day(p_employee_no varchar, p_work_date timestamp)
LANGUAGE plpgsql
AS $$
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
    CURRENT_TIMESTAMP
  )
  ON CONFLICT (employee_no, work_date)
  DO UPDATE SET
    minutes_worked    = EXCLUDED.minutes_worked,
    night_minutes     = EXCLUDED.night_minutes,
    overtime_minutes  = EXCLUDED.overtime_minutes,
    incomplete_flag   = EXCLUDED.incomplete_flag,
    calculated_date   = EXCLUDED.calculated_date;
END;
$$;

-- Oracle source:
-- PROCEDURE calc_worked_day (p_employee_no IN VARCHAR2, p_work_date IN DATE) IS
--     v_minutes NUMBER := 0; v_night NUMBER := 0; v_incomplete CHAR(1) := 'N';
--   BEGIN
--     FOR r IN (
--       SELECT event_time AS t_in, next_type, next_time AS t_out FROM (
--         SELECT event_type, event_time,
--                LEAD(event_type) OVER (ORDER BY event_time) AS next_type,
--                LEAD(event_time) OVER (ORDER BY event_time) AS next_time
--           FROM clock_events
--          WHERE employee_no = p_employee_no
--            AND event_time >= TRUNC(p_work_date) AND event_time < TRUNC(p_work_date) + 2)
--       WHERE event_type = 'IN' AND event_time < TRUNC(p_work_date) + 1)
--     LOOP
--       IF r.next_type = 'OUT' THEN
--         v_minutes := v_minutes + ROUND((r.t_out - r.t_in) * 1440);
--         v_night := v_night + GREATEST(0, ROUND((LEAST(r.t_out, TRUNC(r.t_in) + 1 + 7/24)
--                                               - GREATEST(r.t_in, TRUNC(r.t_in) + 23/24)) * 1440));
--       ELSE
--         v_incomplete := 'Y';
--       END IF;
--     END LOOP;
--
--     MERGE INTO worked_days w
--     USING (SELECT p_employee_no AS employee_no, TRUNC(p_work_date) AS work_date FROM dual) s
--        ON (w.employee_no = s.employee_no AND w.work_date = s.work_date)
--      WHEN MATCHED THEN UPDATE SET minutes_worked = v_minutes, night_minutes = v_night,
--           overtime_minutes = GREATEST(0, v_minutes - c_shift_minutes), incomplete_flag = v_incomplete, calculated_date = SYSDATE
--      WHEN NOT MATCHED THEN INSERT (employee_no, work_date, minutes_worked, night_minutes, overtime_minutes, incomplete_flag)
--           VALUES (s.employee_no, s.work_date, v_minutes, v_night, GREATEST(0, v_minutes - c_shift_minutes), v_incomplete);
--   END calc_worked_day;
