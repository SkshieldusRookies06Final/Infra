-- G-07 명세 (04_alerts.sql): 알림 및 상태 변경 이력 테이블
CREATE TABLE IF NOT EXISTS alerts (
  id             bigserial         PRIMARY KEY,
  detection_id   char(64)          NOT NULL,
  rule_id        text              NOT NULL,
  engine         text              NOT NULL CHECK (engine IN ('simple','threshold')),
  source_type    text              NOT NULL CHECK (source_type IN ('cloudtrail','aws_waf','web')),
  priority       text              NOT NULL CHECK (priority IN ('P1','P2','P3')),
  group_key      jsonb             NOT NULL,
  matched_rules  jsonb             NOT NULL,
  occurred_at    timestamptz       NOT NULL,
  detected_at    timestamptz       NOT NULL,
  response       text,
  created_at     timestamptz       NOT NULL DEFAULT now(),
  status         text              NOT NULL DEFAULT 'NEW' CHECK (status IN ('NEW','ACK','CLOSED')),
  verdict        text              CHECK (verdict IN ('TRUE_POSITIVE','FALSE_POSITIVE','BENIGN')),
  assignee_id    text,
  updated_at     timestamptz       NOT NULL DEFAULT now(),
  ml_probability double precision  CHECK (ml_probability BETWEEN 0 AND 1),
  CONSTRAINT uq_alerts_detection_id UNIQUE (detection_id),
  CONSTRAINT ck_alerts_status_columns CHECK (
       (status = 'NEW'    AND assignee_id IS NULL     AND verdict IS NULL)
    OR (status = 'ACK'    AND assignee_id IS NOT NULL AND verdict IS NULL)
    OR (status = 'CLOSED' AND assignee_id IS NOT NULL AND verdict IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS ix_alerts_list    ON alerts (status, priority, occurred_at DESC);
CREATE INDEX IF NOT EXISTS ix_alerts_created ON alerts (created_at);

CREATE TABLE IF NOT EXISTS alert_history (
  id          bigserial    PRIMARY KEY,
  alert_id    bigint       NOT NULL REFERENCES alerts (id),
  from_status text         CHECK (from_status IN ('NEW','ACK','CLOSED')),
  to_status   text         NOT NULL CHECK (to_status IN ('NEW','ACK','CLOSED')),
  memo        text,
  changed_by  text         NOT NULL,
  changed_at  timestamptz  NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_alert_history_alert ON alert_history (alert_id);

-- G-27 명세: report_service 최소 권한 읽기 전용 뷰 (alert 스키마)
-- 기본 definer 권한(security_invoker 미설정)으로 동작하여 원본 테이블 직접 SELECT 없이 조회
CREATE SCHEMA IF NOT EXISTS alert;

CREATE OR REPLACE VIEW alert.report_alerts_v AS
SELECT
  id,
  detection_id,
  rule_id,
  engine,
  source_type,
  priority,
  group_key,
  matched_rules,
  occurred_at,
  detected_at,
  response,
  created_at,
  status,
  verdict,
  assignee_id,
  updated_at,
  ml_probability
FROM alerts;

CREATE OR REPLACE VIEW alert.report_alert_history_v AS
SELECT
  id,
  alert_id,
  from_status,
  to_status,
  memo,
  changed_by,
  changed_at
FROM alert_history;
