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
  --dbname "${POSTGRES_DB}" \
  -v db_name="${POSTGRES_DB}" \
  -v auth_pw="${AUTH_DB_PASSWORD}" \
  -v detect_pw="${DETECT_DB_PASSWORD}" \
  -v nifi_pw="${NIFI_DB_PASSWORD}" \
  -v alert_pw="${ALERT_DB_PASSWORD}" \
  -v report_pw="${REPORT_DB_PASSWORD}" \
  -v ml_export_pw="${ML_EXPORT_DB_PASSWORD}" <<'EOSQL'
-- public 스키마 CREATE 권한 회수 (G-02 ADR-25)
REVOKE CREATE ON SCHEMA public FROM PUBLIC;

-- psql 변수를 세션 설정으로 안전하게 전달 ($$ 내부 치환 불가 우회)
SELECT
  set_config('zerolog.auth_pw',         :'auth_pw',         false),
  set_config('zerolog.detect_pw',       :'detect_pw',       false),
  set_config('zerolog.nifi_pw',         :'nifi_pw',         false),
  set_config('zerolog.alert_pw',        :'alert_pw',        false),
  set_config('zerolog.report_pw',       :'report_pw',       false),
  set_config('zerolog.ml_export_pw',    :'ml_export_pw',    false);

-- 서비스 계정 7종 멱등 생성/비밀번호 동기화 (ml_service 미생성)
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

-- DB 접속 및 public 스키마 USAGE
GRANT CONNECT ON DATABASE :"db_name" TO
  auth_service, detect_job, nifi_enrich, alert_service, report_service, ml_export;

GRANT USAGE ON SCHEMA public TO
  auth_service, detect_job, nifi_enrich, alert_service, report_service, ml_export;

-- 1) auth_service (G-02 + G-22)
GRANT SELECT, INSERT ON TABLE users TO auth_service;
GRANT UPDATE (fail_count, locked_until) ON TABLE users TO auth_service;
GRANT SELECT, INSERT, UPDATE ON TABLE employee_key TO auth_service;
GRANT SELECT, INSERT, UPDATE ON TABLE signup_attempts TO auth_service;
GRANT INSERT ON TABLE auth_audit TO auth_service;
GRANT SELECT (id) ON TABLE auth_audit TO auth_service;
GRANT SELECT, INSERT, UPDATE ON TABLE login_unknown_attempts TO auth_service;
GRANT USAGE ON SEQUENCE users_id_seq, auth_audit_id_seq TO auth_service;

-- 2) detect_job
GRANT SELECT ON TABLE detect_rules TO detect_job;

-- 3) nifi_enrich
GRANT SELECT ON TABLE assets, geoip, blocked_ips TO nifi_enrich;

-- 5) alert_service (ml_probability UPDATE 포함)
GRANT SELECT, INSERT ON TABLE alerts TO alert_service;
GRANT UPDATE (status, assignee_id, verdict, updated_at, ml_probability) ON TABLE alerts TO alert_service;
GRANT SELECT (id, name) ON TABLE detect_rules TO alert_service;
GRANT SELECT, INSERT ON TABLE alert_history, responses, blocked_ips, blocked_accounts TO alert_service;
GRANT USAGE ON SEQUENCE
  alerts_id_seq,
  alert_history_id_seq,
  responses_id_seq,
  blocked_ips_id_seq,
  blocked_accounts_id_seq
TO alert_service;

-- 6) report_service (최소 권한: ground_truth + detect_rules(id, name)만 허용)
GRANT SELECT, INSERT ON TABLE ground_truth TO report_service;
GRANT USAGE ON SEQUENCE ground_truth_id_seq TO report_service;
GRANT SELECT (id, name) ON TABLE detect_rules TO report_service;

-- 7) ml_export
GRANT SELECT ON TABLE alerts, ground_truth TO ml_export;

-- report_service 뷰 권한 (04_alerts.sql에 alert 스키마/뷰 추가 시 자동 적용)
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'alert')
     AND to_regclass('alert.report_alerts_v') IS NOT NULL
     AND to_regclass('alert.report_alert_history_v') IS NOT NULL THEN
    GRANT USAGE ON SCHEMA alert TO report_service;
    GRANT SELECT ON TABLE alert.report_alerts_v, alert.report_alert_history_v TO report_service;
  ELSE
    RAISE NOTICE 'alert schema/views not defined yet; skip report_service view grants';
  END IF;
END $$;
EOSQL
