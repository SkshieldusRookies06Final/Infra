package com.zerolog.auth;

import com.zerolog.auth.domain.Role;
import com.zerolog.auth.domain.TokenPayload;
import com.zerolog.auth.security.JwtTokenProvider;
import com.zerolog.auth.service.RedisLuaTokenService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import java.util.List;

import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest
@AutoConfigureMockMvc
class AuthAndRtrIntegrationTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private JwtTokenProvider tokenProvider;

    @MockBean
    private StringRedisTemplate redisTemplate;

    @MockBean
    private RedisLuaTokenService redisLuaService;

    @Test
    @DisplayName("로그인 시 요청된 역할에 따른 최소 권한(Permissions)과 토큰 쌍이 발급되어야 한다")
    void testLoginIssuesTokensWithLeastPrivilege() throws Exception {
        String loginJson = """
            {
                "username": "operator-01",
                "requestedRole": "OPERATOR",
                "tenantId": "finance-tenant"
            }
        """;

        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(loginJson))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("success"))
                .andExpect(jsonPath("$.role").value("ROLE_OPERATOR"))
                .andExpect(jsonPath("$.permissions").isArray())
                .andExpect(jsonPath("$.access_token").isString())
                .andExpect(jsonPath("$.refresh_token").isString());
    }

    @Test
    @DisplayName("Lua 기반 Refresh Token Rotation(RTR) 성공 시 신규 토큰 쌍이 발급되어야 한다")
    void testRefreshTokenRotationSuccess() throws Exception {
        TokenPayload payload = TokenPayload.builder()
                .userId("operator-01")
                .tenantId("finance-tenant")
                .role("ROLE_OPERATOR")
                .permissions(List.of("log:read", "ai:query"))
                .build();

        String refreshToken = tokenProvider.createToken(payload, 3600);

        // Lua Script 결과 1 (성공) 반환 Mock
        when(redisLuaService.rotateRefreshToken(eq(refreshToken), anyString(), any(TokenPayload.class), anyLong()))
                .thenReturn(1L);

        String refreshJson = String.format("{\"refreshToken\": \"%s\"}", refreshToken);

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(refreshJson))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("success"))
                .andExpect(jsonPath("$.access_token").isString())
                .andExpect(jsonPath("$.refresh_token").isString());
    }

    @Test
    @DisplayName("이미 재사용되었거나 만료된 Refresh Token 사용 시 401 Unauthorized로 차단되어야 한다 (Replay Attack 차단)")
    void testRefreshTokenReplayAttackBlocked() throws Exception {
        TokenPayload payload = TokenPayload.builder()
                .userId("operator-01")
                .tenantId("finance-tenant")
                .role("ROLE_OPERATOR")
                .permissions(List.of("log:read"))
                .build();

        String refreshToken = tokenProvider.createToken(payload, 3600);

        // Lua Script 결과 0 (토큰 없음/재사용 감지) 반환 Mock
        when(redisLuaService.rotateRefreshToken(eq(refreshToken), anyString(), any(TokenPayload.class), anyLong()))
                .thenReturn(0L);

        String refreshJson = String.format("{\"refreshToken\": \"%s\"}", refreshToken);

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(refreshJson))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error").value("Refresh token has been revoked or expired"));
    }

    @Test
    @DisplayName("최소 권한 인가 검증: log:read 권한이 있는 토큰은 로그 조회가 가능해야 한다")
    void testLogReadPermissionAllowed() throws Exception {
        TokenPayload viewerPayload = TokenPayload.builder()
                .userId("viewer-user")
                .role("ROLE_VIEWER")
                .permissions(List.of("log:read"))
                .build();

        String accessToken = tokenProvider.createToken(viewerPayload, 300);

        mockMvc.perform(get("/api/v1/logs/search?query=error")
                        .header("Authorization", "Bearer " + accessToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("success"));
    }

    @Test
    @DisplayName("최소 권한 인가 검증: audit:export 권한이 없는 일반 사용자(VIEWER)는 감사 원장 접근 시 403 Forbidden 차단되어야 한다")
    void testAuditExportForbiddenForViewer() throws Exception {
        TokenPayload viewerPayload = TokenPayload.builder()
                .userId("viewer-user")
                .role("ROLE_VIEWER")
                .permissions(List.of("log:read")) // audit:export 권한 없음
                .build();

        String accessToken = tokenProvider.createToken(viewerPayload, 300);

        mockMvc.perform(get("/api/v1/audit/export")
                        .header("Authorization", "Bearer " + accessToken))
                .andExpect(status().isForbidden());
    }

    @Test
    @DisplayName("최소 권한 인가 검증: ADMIN 권한 보유자는 감사 원장 접근이 허용되어야 한다")
    void testAuditExportAllowedForAdmin() throws Exception {
        TokenPayload adminPayload = TokenPayload.builder()
                .userId("admin-master")
                .role("ROLE_ADMIN")
                .permissions(List.of("log:read", "ai:query", "audit:export", "auth:revoke"))
                .build();

        String accessToken = tokenProvider.createToken(adminPayload, 300);

        mockMvc.perform(get("/api/v1/audit/export")
                        .header("Authorization", "Bearer " + accessToken))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("success"))
                .andExpect(jsonPath("$.export_format").value("SHA256_VERIFIED_LEDGER"));
    }
}
