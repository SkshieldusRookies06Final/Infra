-- G-01 명세 (02_enrichment.sql): 자산 · GeoIP · 차단 IP 목록
CREATE TABLE IF NOT EXISTS assets (
  host_value        text  PRIMARY KEY,
  asset_name        text  NOT NULL,
  asset_criticality text  NOT NULL
);

CREATE TABLE IF NOT EXISTS geoip (
  network      cidr     PRIMARY KEY,
  country_code char(2)  NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_geoip_network ON geoip USING gist (network inet_ops);

CREATE TABLE IF NOT EXISTS blocked_ips (
  id          bigserial    PRIMARY KEY,
  ip          inet         NOT NULL,
  blocked_at  timestamptz  NOT NULL DEFAULT now(),
  ends_at     timestamptz  NOT NULL,
  response_id bigint,
  CHECK (ends_at > blocked_at)
);
CREATE INDEX IF NOT EXISTS ix_blocked_ips_ip_ends ON blocked_ips (ip, ends_at);
