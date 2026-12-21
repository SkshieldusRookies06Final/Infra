package com.zerolog.auth.domain;

import lombok.Getter;
import lombok.RequiredArgsConstructor;

import java.util.Set;

@Getter
@RequiredArgsConstructor
public enum Role {
    ROLE_VIEWER(Set.of(
            Permission.LOG_READ
    )),
    ROLE_OPERATOR(Set.of(
            Permission.LOG_READ,
            Permission.AI_QUERY
    )),
    ROLE_ADMIN(Set.of(
            Permission.LOG_READ,
            Permission.AI_QUERY,
            Permission.AUDIT_EXPORT,
            Permission.AUTH_REVOKE
    ));

    private final Set<Permission> permissions;
}
