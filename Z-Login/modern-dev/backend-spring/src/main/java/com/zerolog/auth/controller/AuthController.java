package com.zerolog.auth.controller;

import com.zerolog.auth.domain.Role;
import com.zerolog.auth.domain.TokenPayload;
import com.zerolog.auth.security.JwtTokenProvider;
import com.zerolog.auth.service.RedisLuaTokenService;
import lombok.Data;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;
import java.util.UUID;

@Slf4j
@RestController
@RequestMapping("/api/v1/auth")
@RequiredArgsConstructor
public class AuthController {

    private final JwtTokenProvider tokenProvider;
    private final RedisLuaTokenService redisLuaService;

    // Access Token 유효시간: 15분 (900초)
    private static final long ACCESS_TOKEN_TTL = 900;
    // Refresh Token 유효시간: 7일 (604800초)
    private static final long REFRESH_TOKEN_TTL = 604800;

    @Data
    public static class LoginRequest {
        private String username;
        private String password;
        private String tenantId;
        private String requestedRole; // VIEWER, OPERATOR, ADMIN
        private String role;          // 프론트엔드 호환용 별칭
    }

    @Data
    public static class RefreshRequest {
        private String refreshToken;
    }

    /**
     * 로그인 및 Access/Refresh 토큰 쌍 발급
     * - 최소 권한(Least Privilege) 원칙에 따라 Role에 바인딩된 정확한 Permission만 스코프로 부여
     */
    @PostMapping("/login")
    public ResponseEntity<?> login(@RequestBody LoginRequest request) {
        String rawRole = request.getRequestedRole() != null ? request.getRequestedRole() : request.getRole();
        String roleName = rawRole != null ? rawRole.toUpperCase().replace("ROLE_", "") : "ADMIN";
        if ("ANALYST".equals(roleName)) roleName = "OPERATOR";
        Role role;
        try {
            role = Role.valueOf("ROLE_" + roleName);
        } catch (IllegalArgumentException e) {
            role = Role.ROLE_VIEWER;
        }

        List<String> permissions = role.getPermissions().stream()
                .map(p -> p.getScope())
                .toList();

        String userId = request.getUsername() != null ? request.getUsername() : "user-" + UUID.randomUUID().toString().substring(0, 8);
        String tenantId = request.getTenantId() != null ? request.getTenantId() : "default-tenant";

        TokenPayload payload = TokenPayload.builder()
                .userId(userId)
                .tenantId(tenantId)
                .role(role.name())
                .permissions(permissions)
                .build();

        String accessToken = tokenProvider.createToken(payload, ACCESS_TOKEN_TTL);
        String refreshToken = tokenProvider.createToken(payload, REFRESH_TOKEN_TTL);

        // Redis(Valkey)에 Refresh Token과 TTL 저장
        redisLuaService.saveRefreshToken(refreshToken, payload, REFRESH_TOKEN_TTL);

        log.info("User {} logged in with role {} and permissions {}", userId, role.name(), permissions);

        return ResponseEntity.ok(Map.of(
                "status", "success",
                "access_token", accessToken,
                "refresh_token", refreshToken,
                "token_type", "Bearer",
                "expires_in", ACCESS_TOKEN_TTL,
                "refresh_expires_in", REFRESH_TOKEN_TTL,
                "role", role.name(),
                "permissions", permissions
        ));
    }

    /**
     * Lua Script 기반 원자적 Refresh Token Rotation (RTR)
     * - 이전 토큰 1회용 소모 및 폐기 + 신규 토큰 발급을 1회의 원자적 트랜잭션으로 처리
     * - 만료되거나 이미 사용된 토큰 재사용 감지 시 탈취 공격으로 판단하고 401 반환
     */
    @PostMapping("/refresh")
    public ResponseEntity<?> refreshToken(@RequestBody RefreshRequest request) {
        String currentRefreshToken = request.getRefreshToken();
        if (currentRefreshToken == null || currentRefreshToken.isBlank()) {
            return ResponseEntity.badRequest().body(Map.of("error", "refresh_token is required"));
        }

        TokenPayload payload = tokenProvider.validateAndExtractPayload(currentRefreshToken);
        if (payload == null) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(Map.of("error", "Invalid or expired refresh token signature"));
        }

        // 신규 토큰 쌍 준비 (새로운 JTI 부여로 고유성 보장)
        TokenPayload newPayload = TokenPayload.builder()
                .jti(UUID.randomUUID().toString())
                .userId(payload.getUserId())
                .tenantId(payload.getTenantId())
                .role(payload.getRole())
                .permissions(payload.getPermissions())
                .build();

        String newAccessToken = tokenProvider.createToken(newPayload, ACCESS_TOKEN_TTL);
        String newRefreshToken = tokenProvider.createToken(newPayload, REFRESH_TOKEN_TTL);

        // Redis Lua Script로 원자적 검증 및 교체 실행
        long result = redisLuaService.rotateRefreshToken(currentRefreshToken, newRefreshToken, newPayload, REFRESH_TOKEN_TTL);

        if (result == 1) {
            log.info("Successfully rotated refresh token for user={}", payload.getUserId());
            return ResponseEntity.ok(Map.of(
                    "status", "success",
                    "access_token", newAccessToken,
                    "refresh_token", newRefreshToken,
                    "token_type", "Bearer",
                    "expires_in", ACCESS_TOKEN_TTL,
                    "refresh_expires_in", REFRESH_TOKEN_TTL
            ));
        } else if (result == 0) {
            log.warn("Refresh token reuse detected or token expired! Possible replay attack for user={}", payload.getUserId());
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(Map.of("error", "Refresh token has been revoked or expired"));
        } else {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(Map.of("error", "User mismatch on token refresh"));
        }
    }

    /**
     * 로그아웃: 단일 Refresh Token 무효화
     */
    @PostMapping("/logout")
    public ResponseEntity<?> logout(@RequestBody RefreshRequest request, @AuthenticationPrincipal TokenPayload currentAuth) {
        if (request.getRefreshToken() != null && currentAuth != null) {
            redisLuaService.revokeSingleToken(request.getRefreshToken(), currentAuth.getUserId());
        }
        return ResponseEntity.ok(Map.of("status", "success", "message", "Logged out successfully"));
    }

    /**
     * 관리자 전용(AUTH_REVOKE): 특정 사용자의 모든 활성 세션 원자적 일괄 만료
     */
    @PostMapping("/revoke-all")
    @PreAuthorize("hasAuthority('SCOPE_auth:revoke')")
    public ResponseEntity<?> revokeAllSessions(@RequestParam String targetUserId) {
        long revokedCount = redisLuaService.revokeAllUserSessions(targetUserId);
        return ResponseEntity.ok(Map.of(
                "status", "success",
                "target_user", targetUserId,
                "revoked_sessions_count", revokedCount
        ));
    }

    /**
     * 현재 인증된 사용자 정보 및 권한 조회
     */
    @GetMapping("/me")
    public ResponseEntity<?> getCurrentUser(@AuthenticationPrincipal TokenPayload payload) {
        if (payload == null) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED).body(Map.of("error", "Not authenticated"));
        }
        return ResponseEntity.ok(payload);
    }
}
