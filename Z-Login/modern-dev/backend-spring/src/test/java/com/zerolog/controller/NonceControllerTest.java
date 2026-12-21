package com.zerolog.controller;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import java.time.Duration;

import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@WebMvcTest(NonceController.class)
@org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc(addFilters = false)
class NonceControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private StringRedisTemplate redisTemplate;

    @MockBean
    private com.zerolog.auth.service.RedisLuaTokenService redisLuaService;

    @MockBean
    private com.zerolog.auth.security.JwtTokenProvider tokenProvider;

    @MockBean
    private ValueOperations<String, String> valueOperations;

    @Test
    @DisplayName("Ephemeral Nonce 발급 엔드포인트 정상 동작 검증")
    void testIssueEphemeralNonceSuccess() throws Exception {
        when(redisTemplate.opsForValue()).thenReturn(valueOperations);

        mockMvc.perform(post("/api/v1/auth/nonce")
                        .header("X-Tenant-ID", "tenant-alpha")
                        .header("X-Actor-ID", "user-omega")
                        .contentType(MediaType.APPLICATION_JSON))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("success"))
                .andExpect(jsonPath("$.tenant_id").value("tenant-alpha"))
                .andExpect(jsonPath("$.ttl_seconds").value(60))
                .andExpect(jsonPath("$.nonce").isString());

        verify(valueOperations).set(startsWith("nonce:"), eq("tenant-alpha:user-omega"), eq(Duration.ofSeconds(60)));
    }
}
