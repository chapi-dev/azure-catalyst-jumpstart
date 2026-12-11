-- TIMECLOCK schema (Oracle) - Contoso General Hospital time & attendance.
-- Pre-12c idioms on purpose: sequences + BEFORE INSERT triggers, NUMBER without precision,
-- DATE for timestamps, CHAR(1) flags, hierarchical org units.
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET SERVEROUTPUT ON

-- Idempotent reset of the schema.
BEGIN
  FOR j IN (SELECT job_name FROM user_scheduler_jobs) LOOP
    DBMS_SCHEDULER.DROP_JOB(j.job_name, force => TRUE);
  END LOOP;
  FOR o IN (SELECT object_name, object_type FROM user_objects
            WHERE object_type IN ('MATERIALIZED VIEW','VIEW','SYNONYM','PACKAGE','PROCEDURE','FUNCTION','SEQUENCE','TYPE')
            ORDER BY DECODE(object_type, 'MATERIALIZED VIEW', 0, 'VIEW', 1, 2)) LOOP
    BEGIN
      EXECUTE IMMEDIATE 'DROP ' || o.object_type || ' "' || o.object_name || '"' ||
        CASE o.object_type WHEN 'TYPE' THEN ' FORCE' ELSE '' END;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END LOOP;
  FOR t IN (SELECT table_name FROM user_tables WHERE table_name NOT LIKE 'MLOG$%' AND table_name NOT LIKE 'RUPD$%') LOOP
    EXECUTE IMMEDIATE 'DROP TABLE "' || t.table_name || '" CASCADE CONSTRAINTS PURGE';
  END LOOP;
END;
/

CREATE SEQUENCE seq_org_unit   START WITH 1 NOCACHE;
CREATE SEQUENCE seq_clock      START WITH 1 CACHE 100;
CREATE SEQUENCE seq_alert      START WITH 1 CACHE 20;
CREATE SEQUENCE seq_log        START WITH 1 CACHE 100;

CREATE TABLE org_units (
  unit_id        NUMBER        CONSTRAINT pk_org_units PRIMARY KEY,
  parent_id      NUMBER        CONSTRAINT fk_org_units_parent REFERENCES org_units(unit_id),
  code           VARCHAR2(10)  NOT NULL CONSTRAINT uq_org_units_code UNIQUE,
  name           VARCHAR2(80)  NOT NULL,
  unit_type      VARCHAR2(12)  NOT NULL CONSTRAINT ck_unit_type CHECK (unit_type IN ('HOSPITAL','DIVISION','DEPARTMENT'))
);

CREATE TABLE employees (
  employee_no          VARCHAR2(10)  CONSTRAINT pk_employees PRIMARY KEY,
  first_name           VARCHAR2(40)  NOT NULL,
  last_name            VARCHAR2(60)  NOT NULL,
  role                 VARCHAR2(10)  NOT NULL CONSTRAINT ck_emp_role CHECK (role IN ('DOCTOR','NURSE','NA')),
  unit_id              NUMBER        NOT NULL CONSTRAINT fk_emp_unit REFERENCES org_units(unit_id),
  contract_hours_week  NUMBER        DEFAULT 37.5 NOT NULL,
  badge_id             VARCHAR2(20)  NOT NULL CONSTRAINT uq_emp_badge UNIQUE,
  rotation_seq         NUMBER        NOT NULL,
  active_flag          CHAR(1)       DEFAULT 'Y' NOT NULL CONSTRAINT ck_emp_active CHECK (active_flag IN ('Y','N'))
);

CREATE TABLE badge_terminals (
  terminal_id    VARCHAR2(10)  CONSTRAINT pk_badge_terminals PRIMARY KEY,
  location       VARCHAR2(80)  NOT NULL,
  unit_id        NUMBER        CONSTRAINT fk_terminal_unit REFERENCES org_units(unit_id)
);

CREATE TABLE clock_events (
  event_id       NUMBER        CONSTRAINT pk_clock_events PRIMARY KEY,
  employee_no    VARCHAR2(10)  NOT NULL CONSTRAINT fk_clock_emp REFERENCES employees(employee_no),
  terminal_id    VARCHAR2(10)  NOT NULL CONSTRAINT fk_clock_terminal REFERENCES badge_terminals(terminal_id),
  event_type     VARCHAR2(3)   NOT NULL CONSTRAINT ck_clock_type CHECK (event_type IN ('IN','OUT')),
  event_time     DATE          NOT NULL,
  source         VARCHAR2(10)  DEFAULT 'TERMINAL' NOT NULL
);
CREATE INDEX ix_clock_emp_time ON clock_events(employee_no, event_time);

CREATE TABLE worked_days (
  employee_no       VARCHAR2(10) NOT NULL,
  work_date         DATE         NOT NULL,
  minutes_worked    NUMBER       DEFAULT 0 NOT NULL,
  night_minutes     NUMBER       DEFAULT 0 NOT NULL,
  overtime_minutes  NUMBER       DEFAULT 0 NOT NULL,
  incomplete_flag   CHAR(1)      DEFAULT 'N' NOT NULL,
  calculated_date   DATE         DEFAULT SYSDATE NOT NULL,
  CONSTRAINT pk_worked_days PRIMARY KEY (employee_no, work_date)
);

CREATE TABLE compliance_alerts (
  alert_id       NUMBER         CONSTRAINT pk_compliance_alerts PRIMARY KEY,
  employee_no    VARCHAR2(10)   NOT NULL,
  alert_date     DATE           NOT NULL,
  rule_code      VARCHAR2(12)   NOT NULL CONSTRAINT ck_alert_rule CHECK (rule_code IN ('REST_11H','MAX_48H','MISSING_OUT')),
  detail         VARCHAR2(400),
  created_date   DATE           DEFAULT SYSDATE NOT NULL
);
CREATE INDEX ix_alert_emp_date ON compliance_alerts(employee_no, alert_date);

CREATE TABLE app_log (
  log_id         NUMBER         CONSTRAINT pk_app_log PRIMARY KEY,
  log_date       TIMESTAMP      DEFAULT SYSTIMESTAMP NOT NULL,
  log_level      VARCHAR2(10),
  module         VARCHAR2(60),
  message        VARCHAR2(4000)
);

-- Classic sequence triggers (IDENTITY / GENERATED columns in PostgreSQL).
CREATE OR REPLACE TRIGGER trg_org_units_bi BEFORE INSERT ON org_units FOR EACH ROW
BEGIN
  IF :NEW.unit_id IS NULL THEN :NEW.unit_id := seq_org_unit.NEXTVAL; END IF;
END;
/
CREATE OR REPLACE TRIGGER trg_clock_events_bi BEFORE INSERT ON clock_events FOR EACH ROW
BEGIN
  IF :NEW.event_id IS NULL THEN :NEW.event_id := seq_clock.NEXTVAL; END IF;
END;
/
CREATE OR REPLACE TRIGGER trg_alerts_bi BEFORE INSERT ON compliance_alerts FOR EACH ROW
BEGIN
  IF :NEW.alert_id IS NULL THEN :NEW.alert_id := seq_alert.NEXTVAL; END IF;
END;
/
EXIT
