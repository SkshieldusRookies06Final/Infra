#!/usr/bin/env bash
set -euo pipefail

REQUIRED_VARS=(
  AUTH_DB_PASSWORD
  DETECT_DB_PASSWORD
  NIFI_DB_PASSWORD
  ALERT_DB_PASSWORD
  REPORT_DB_PASSWORD
  ML_EXPORT_DB_PASSWORD
)

for var_name in "${REQUIRED_VARS[@]}"; do
  if [ -z "${!var_name:-}" ]; then
    echo "[ERROR] Missing required DB password environment variable: ${var_name}" >&2
    exit 1
  fi
done

psql -v ON_ERROR_STOP=1 \
  --username "${POSTGRES_USER}" \
  --dbname "${POSTGRES_DB:-$POSTGRES_USER}" \
  -v db_name="${POSTGRES_DB:-$POSTGRES_USER}" \
  -v auth_pw="${AUTH_DB_PASSWORD}" \
  -v detect_pw="${DETECT_DB_PASSWORD}" \
  -v nifi_pw="${NIFI_DB_PASSWORD}" \
  -v alert_pw="${ALERT_DB_PASSWORD}" \
  -v report_pw="${REPORT_DB_PASSWORD}" \
  -v ml_export_pw="${ML_EXPORT_DB_PASSWORD}" <<'EOSQL'
-- public 스키마 CREATE 권한 회수 (G-02 ADR-25, ADR-173)
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

SELECT
  set_config('zerolog.auth_pw',         :'auth_pw',         false),
  set_config('zerolog.detect_pw',       :'detect_pw',       false),
  set_config('zerolog.nifi_pw',         :'nifi_pw',         false),
  set_config('zerolog.alert_pw',        :'alert_pw',        false),
  set_config('zerolog.report_pw',       :'report_pw',       false),
  set_config('zerolog.ml_export_pw',    :'ml_export_pw',    false);

-- 서비스 계정 6종 멱등 생성/비밀번호 동기화 (ADR-176: alert_writer·ml_service 미생성)
DO $$
DECLARE
  rec record;
  v_pw text;
BEGIN
  FOR rec IN
    SELECT * FROM (VALUES
      ('auth_service',   'zerolog.auth_pw'),
      ('detect_job',     'zerolog.detect_pw'),
      ('nifi_enrich',    'zerolog.nifi_pw'),
      ('alert_service',  'zerolog.alert_pw'),
      ('report_service', 'zerolog.report_pw'),
      ('ml_export',      'zerolog.ml_export_pw')
    ) AS t(role_name, setting_key)
  LOOP
    v_pw := current_setting(rec.setting_key);
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = rec.role_name) THEN
      EXECUTE format('CREATE ROLE %I LOGIN PASSWORD %L', rec.role_name, v_pw);
    ELSE
      EXECUTE format('ALTER ROLE %I WITH LOGIN PASSWORD %L', rec.role_name, v_pw);
    END IF;
  END LOOP;
END
$$;

GRANT CONNECT ON DATABASE :"db_name" TO
  auth_service, detect_job, nifi_enrich, alert_service, report_service, ml_export;

-- 계정별 기본 search_path 설정 (ml_export는 자기 스키마 없음)
ALTER ROLE auth_service   SET search_path TO auth;
ALTER ROLE detect_job     SET search_path TO detect;
ALTER ROLE nifi_enrich    SET search_path TO enrich;
ALTER ROLE alert_service  SET search_path TO alert;
ALTER ROLE report_service SET search_path TO report;

-- 1) auth_service (G-02) — 테이블과 권한은 03_auth_schema.sh(G-02, backend develop)와 G-02 명세 권한표(136~139행)대로
--   [2026-12-28 고침] 원본은 두 문장이 한 줄에 붙은 문법 오류("TO auth_service;, auth.login...")로 초기화가 멈췄다.
--   G-22 몫(users.fail_count · locked_until, login_unknown_attempts)은 아직 테이블이 없어 뺐다.
--   G-22가 03_auth_schema.sh에 칸과 테이블을 더할 때 아래 두 줄을 되살린다:
--     GRANT UPDATE (fail_count, locked_until) ON TABLE auth.users TO auth_service;
--     GRANT SELECT, INSERT, UPDATE ON TABLE auth.login_unknown_attempts TO auth_service;
--   auth_audit의 id 읽기는 G-02 명세(187행)에서 뺐으므로 주지 않는다(넣기만 한다).
GRANT USAGE ON SCHEMA auth TO auth_service;
GRANT SELECT, INSERT ON TABLE auth.users TO auth_service;
GRANT SELECT, INSERT, UPDATE ON TABLE auth.employee_key, auth.signup_attempts TO auth_service;
GRANT INSERT ON TABLE auth.auth_audit TO auth_service;
GRANT USAGE ON SEQUENCE auth.users_id_seq, auth.auth_audit_id_seq TO auth_service;

-- 2) detect_job
GRANT USAGE ON SCHEMA detect TO detect_job;
GRANT SELECT ON TABLE detect.detect_rules TO detect_job;

-- 3) nifi_enrich (예외: alert.blocked_ips 읽기 전용)
GRANT USAGE ON SCHEMA enrich, alert TO nifi_enrich;
GRANT SELECT ON TABLE enrich.assets, enrich.geoip, alert.blocked_ips TO nifi_enrich;

-- 4) alert_service (예외: detect.detect_rules(id, name) 읽기 전용)
GRANT USAGE ON SCHEMA alert, detect TO alert_service;
GRANT SELECT, INSERT ON TABLE alert.alerts TO alert_service;
GRANT UPDATE (status, assignee_id, verdict, updated_at, ml_probability) ON TABLE alert.alerts TO alert_service;
GRANT SELECT (id, name) ON TABLE detect.detect_rules TO alert_service;
GRANT SELECT, INSERT ON TABLE alert.alert_history, alert.responses, alert.blocked_ips, alert.blocked_accounts TO alert_service;
GRANT USAGE ON SEQUENCE
  alert.alerts_id_seq,
  alert.alert_history_id_seq,
  alert.responses_id_seq,
  alert.blocked_ips_id_seq,
  alert.blocked_accounts_id_seq
TO alert_service;

-- 5) report_service (예외: detect.detect_rules(id, name) + alert 뷰 2종 읽기 전용)
GRANT USAGE ON SCHEMA report, detect, alert TO report_service;
GRANT SELECT, INSERT ON TABLE report.ground_truth TO report_service;
GRANT USAGE ON SEQUENCE report.ground_truth_id_seq TO report_service;
GRANT SELECT (id, name) ON TABLE detect.detect_rules TO report_service;
GRANT SELECT ON TABLE alert.report_alerts_v, alert.report_alert_history_v TO report_service;

-- 6) ml_export (읽기 전용 예외: alert.alerts, report.ground_truth)
GRANT USAGE ON SCHEMA alert, report TO ml_export;
GRANT SELECT ON TABLE alert.alerts, report.ground_truth TO ml_export;
EOSQL
