CREATE OR REPLACE FUNCTION timeclock.pkg_timeclock$shift_for(p_rotation_seq numeric, p_date timestamp)
RETURNS varchar
LANGUAGE plpgsql
IMMUTABLE
AS $$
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
$$;

-- Oracle source:
-- FUNCTION shift_for (p_rotation_seq IN NUMBER, p_date IN DATE) RETURN VARCHAR2 DETERMINISTIC IS
--   BEGIN
--     RETURN SUBSTR(c_rotation, MOD(MOD(TRUNC(p_date) - c_epoch + p_rotation_seq, 8) + 8, 8) + 1, 1);
--   END shift_for;
