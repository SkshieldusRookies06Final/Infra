-- 구형 Control Plane 테이블 격리 보존 (public.alerts 충돌 방지)
CREATE SCHEMA IF NOT EXISTS legacy;

CREATE TABLE IF NOT EXISTS legacy.detection_rules (
    rule_id          VARCHAR(64) PRIMARY KEY,
    rule_name        VARCHAR(128) NOT NULL,
    log_type         VARCHAR(32) NOT NULL,
    condition_expr   TEXT NOT NULL,
    threshold_count  INTEGER NOT NULL DEFAULT 1,
    window_seconds   INTEGER NOT NULL DEFAULT 60,
    ml_score_min     DOUBLE PRECISION DEFAULT 0.75,
    severity         VARCHAR(16) NOT NULL,
    enabled          BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS legacy.alerts (
    alert_id         BIGSERIAL PRIMARY KEY,
    alert_uuid       VARCHAR(64) UNIQUE NOT NULL,
    rule_id          VARCHAR(64) REFERENCES legacy.detection_rules(rule_id) ON DELETE SET NULL,
    tenant_id        VARCHAR(64) NOT NULL DEFAULT 'juice-shop',
    log_type         VARCHAR(32) NOT NULL,
    src_ip           VARCHAR(64) NOT NULL,
    target_path      TEXT,
    severity         VARCHAR(16) NOT NULL,
    ml_score         DOUBLE PRECISION,
    event_count      INTEGER NOT NULL DEFAULT 1,
    status           VARCHAR(16) NOT NULL DEFAULT 'OPEN',
    summary          TEXT NOT NULL,
    cef_raw          TEXT,
    detected_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    resolved_at      TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS legacy.audit_logs (
    audit_id         BIGSERIAL PRIMARY KEY,
    actor            VARCHAR(64) NOT NULL DEFAULT 'admin',
    action_type      VARCHAR(64) NOT NULL,
    target_id        VARCHAR(64) NOT NULL,
    detail           JSONB,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO legacy.detection_rules (rule_id, rule_name, log_type, condition_expr, threshold_count, window_seconds, ml_score_min, severity)
VALUES
    ('RULE-WAF-001', 'WAF 403 반복 차단 탐지', 'waf', 'status == 403', 5, 60, 0.70, 'HIGH'),
    ('RULE-CT-001', 'IAM AccessKey 무단 생성 시도', 'cloudtrail', 'act == CreateAccessKey AND status == 403', 1, 300, 0.80, 'CRITICAL'),
    ('RULE-ML-001', 'XGBoost 이상 행위 임계치 초과', 'all', 'ml_score >= 0.85', 1, 60, 0.85, 'HIGH')
ON CONFLICT (rule_id) DO NOTHING;
