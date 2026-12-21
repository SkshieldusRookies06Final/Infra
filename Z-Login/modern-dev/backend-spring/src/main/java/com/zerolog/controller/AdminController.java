package com.zerolog.controller;

import com.zerolog.auth.service.RedisLuaTokenService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

@Slf4j
@RestController
@RequestMapping("/api/admin")
@RequiredArgsConstructor
public class AdminController {

    private final RedisLuaTokenService redisLuaService;

    @PostMapping("/sessions/revoke-all")
    @PreAuthorize("hasAuthority('SCOPE_auth:revoke')")
    public ResponseEntity<?> revokeAllSessions(@RequestParam String targetUserId) {
        long revokedCount = redisLuaService.revokeAllUserSessions(targetUserId);
        log.warn("[ADMIN] Revoked all sessions for targetUserId={}, count={}", targetUserId, revokedCount);
        return ResponseEntity.ok(Map.of(
                "status", "success",
                "target_user", targetUserId,
                "revoked_sessions_count", revokedCount
        ));
    }
}
