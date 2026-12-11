-- Seed data for TIMECLOCK. Employees EMP-1001..EMP-1120 and the rotation use the SAME
-- deterministic formulas as the SQL Server ContosoRoster seed.
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET SERVEROUTPUT ON

INSERT INTO org_units (code, name, unit_type) VALUES ('CGH', 'Contoso General Hospital', 'HOSPITAL');
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'ACUTE', 'Acute Care Division', 'DIVISION' FROM org_units WHERE code = 'CGH';
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'CLIN', 'Clinical Services Division', 'DIVISION' FROM org_units WHERE code = 'CGH';
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'ED',  'Emergency Department', 'DEPARTMENT' FROM org_units WHERE code = 'ACUTE';
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'ICU', 'Intensive Care Unit',  'DEPARTMENT' FROM org_units WHERE code = 'ACUTE';
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'PED', 'Pediatrics',           'DEPARTMENT' FROM org_units WHERE code = 'CLIN';
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'SUR', 'Surgical Block',       'DEPARTMENT' FROM org_units WHERE code = 'ACUTE';
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'IMD', 'Internal Medicine',    'DEPARTMENT' FROM org_units WHERE code = 'CLIN';
INSERT INTO org_units (parent_id, code, name, unit_type) SELECT unit_id, 'MAT', 'Maternity',            'DEPARTMENT' FROM org_units WHERE code = 'CLIN';

INSERT INTO badge_terminals (terminal_id, location, unit_id) SELECT 'T-MAIN', 'Main entrance', unit_id FROM org_units WHERE code = 'CGH';
INSERT INTO badge_terminals (terminal_id, location, unit_id)
SELECT 'T-' || code, name || ' staff room', unit_id FROM org_units WHERE unit_type = 'DEPARTMENT';

DECLARE
  TYPE t_names IS VARRAY(20) OF VARCHAR2(40);
  TYPE t_units IS VARRAY(6) OF VARCHAR2(10);
  v_first t_names := t_names('Emma','Liam','Sofia','Noah','Olivia','Lucas','Mia','Ethan','Amara','Mateo',
                             'Chloe','Arjun','Hana','David','Elena','Kenji','Laura','Omar','Ana','Samuel');
  v_last  t_names := t_names('Garcia','Smith','Nguyen','Rossi','Kowalski','Martin','Silva','Johnson','Kim','Novak',
                             'Haddad','Okafor','Andersen','Patel','Dubois','Tanaka','Schmidt','Moreno','Larsen','Costa');
  v_units t_units := t_units('ED','ICU','PED','SUR','IMD','MAT');
  v_unit  NUMBER;
BEGIN
  FOR i IN 1 .. 120 LOOP
    SELECT unit_id INTO v_unit FROM org_units WHERE code = v_units(MOD(i - 1, 6) + 1);
    INSERT INTO employees (employee_no, first_name, last_name, role, unit_id, contract_hours_week, badge_id, rotation_seq)
    VALUES ('EMP-' || TO_CHAR(1000 + i), v_first(MOD(i - 1, 20) + 1), v_last(MOD(TRUNC((i - 1) / 20) + i * 7, 20) + 1),
            DECODE(MOD(i, 5), 0, 'DOCTOR', 1, 'NA', 'NURSE'), v_unit,
            DECODE(MOD(i, 7), 0, 30, 37.5), 'B' || LPAD(i * 7919, 8, '0'), i);
  END LOOP;
  COMMIT;
END;
/

-- 8 weeks of clock history following the rota, with realistic jitter and a few anomalies.
DECLARE
  v_code  VARCHAR2(1);
  v_start DATE;
  v_term  VARCHAR2(10);
BEGIN
  DBMS_RANDOM.SEED(42);
  FOR e IN (SELECT e.employee_no, e.rotation_seq, u.code FROM employees e JOIN org_units u ON u.unit_id = e.unit_id) LOOP
    v_term := 'T-' || e.code;
    FOR d IN 1 .. 56 LOOP
      v_code := pkg_timeclock.shift_for(e.rotation_seq, TRUNC(SYSDATE) - d);
      -- Urgent cover: evening shift right after the second night (rest violation), mirrors SQL Server.
      IF v_code = '-' AND MOD(e.rotation_seq, 19) = 0
         AND MOD(MOD(TRUNC(SYSDATE) - d - pkg_timeclock.c_epoch + e.rotation_seq, 8) + 8, 8) = 6 THEN
        v_code := 'E';
      END IF;
      IF v_code <> '-' THEN
        v_start := pkg_timeclock.shift_start(TRUNC(SYSDATE) - d, v_code);
        INSERT INTO clock_events (employee_no, terminal_id, event_type, event_time, source)
        VALUES (e.employee_no, v_term, 'IN', v_start + TRUNC(DBMS_RANDOM.VALUE(-4, 10)) / 1440, 'TERMINAL');
        IF NOT (MOD(e.rotation_seq, 23) = 0 AND MOD(d, 9) = 0)
           AND v_start + 8/24 < SYSDATE THEN
          INSERT INTO clock_events (employee_no, terminal_id, event_type, event_time, source)
          VALUES (e.employee_no, v_term, 'OUT',
                  v_start + 8/24 + TRUNC(DBMS_RANDOM.VALUE(-14, DECODE(MOD(e.rotation_seq, 8), 0, 95, 5))) / 1440, 'TERMINAL');
        END IF;
      END IF;
    END LOOP;
  END LOOP;
  COMMIT;
END;
/

BEGIN
  pkg_timeclock.recalc_range(TRUNC(SYSDATE) - 57, TRUNC(SYSDATE));
  pkg_timeclock.check_compliance(TRUNC(SYSDATE) - 57, TRUNC(SYSDATE));
  DBMS_MVIEW.REFRESH('MV_HOURS_BY_UNIT');
END;
/
SELECT COUNT(*) AS clock_events FROM clock_events;
SELECT rule_code, COUNT(*) AS alerts FROM compliance_alerts GROUP BY rule_code;
EXIT
