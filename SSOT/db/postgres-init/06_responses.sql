-- G-01 & G-31 명세 (06_responses.sql): 대응 기록 및 차단 계정 목록
CREATE TABLE IF NOT EXISTS responses (
  id          bigserial    PRIMARY KEY,
  alert_id    bigint       NOT NULL REFERENCES alerts (id),
  action      text         NOT NULL,
  target      text         NOT NULL,
  status      text         NOT NULL CHECK (status IN ('EXECUTED','FAILED')),
  error       text,
  executed_by text         NOT NULL,
  executed_at timestamptz  NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_responses_alert ON responses (alert_id);

CREATE TABLE IF NOT EXISTS blocked_accounts (
  id          bigserial    PRIMARY KEY,
  actor       text         NOT NULL,
  alert_id    bigint       NOT NULL REFERENCES alerts (id),
  response_id bigint       NOT NULL REFERENCES responses (id),
  recorded_at timestamptz  NOT NULL DEFAULT now()
);
