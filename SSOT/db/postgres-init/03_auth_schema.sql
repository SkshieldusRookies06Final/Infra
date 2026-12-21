-- G-02 & G-22 명세 (03_auth_schema): 인증 · 감사 · 잠금 테이블
CREATE TABLE IF NOT EXISTS auth.users (
  id            bigserial    PRIMARY KEY,
  username      varchar(20)  NOT NULL UNIQUE,
  password_hash varchar(60)  NOT NULL,
  created_at    timestamptz  NOT NULL DEFAULT now(),
  fail_count    integer      NOT NULL DEFAULT 0,
  locked_until  timestamptz
);
ALTER TABLE auth.users ADD COLUMN IF NOT EXISTS fail_count   integer     NOT NULL DEFAULT 0;
ALTER TABLE auth.users ADD COLUMN IF NOT EXISTS locked_until timestamptz;

CREATE TABLE IF NOT EXISTS auth.employee_key (
  id         smallint     PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  key_hash   char(64)     NOT NULL,
  updated_at timestamptz  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS auth.signup_attempts (
  client_ip      text         PRIMARY KEY,
  fail_count     integer      NOT NULL DEFAULT 0,
  last_failed_at timestamptz,
  blocked_until  timestamptz
);

CREATE TABLE IF NOT EXISTS auth.auth_audit (
  id        bigserial    PRIMARY KEY,
  logged_at timestamptz  NOT NULL DEFAULT now(),
  event     varchar(20)  NOT NULL
            CHECK (event IN ('SIGNUP_OK','SIGNUP_BAD_KEY','SIGNUP_BLOCKED','LOGIN_OK','LOGIN_FAIL')),
  username  varchar(64),
  client_ip text         NOT NULL
);

CREATE TABLE IF NOT EXISTS auth.login_unknown_attempts (
  username     varchar(20)  PRIMARY KEY,
  fail_count   integer      NOT NULL DEFAULT 0,
  locked_until timestamptz
);
