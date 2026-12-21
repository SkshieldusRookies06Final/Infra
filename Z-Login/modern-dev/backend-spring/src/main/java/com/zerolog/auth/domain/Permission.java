package com.zerolog.auth.domain;

import lombok.Getter;
import lombok.RequiredArgsConstructor;

@Getter
@RequiredArgsConstructor
public enum Permission {
    LOG_READ("log:read"),
    AI_QUERY("ai:query"),
    AUDIT_EXPORT("audit:export"),
    AUTH_REVOKE("auth:revoke");

    private final String scope;
}
