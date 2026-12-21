package com.zerolog.config;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@SpringBootTest
@AutoConfigureMockMvc
class SecurityConfigTest {

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private StringRedisTemplate redisTemplate;

    @MockBean
    private org.springframework.data.redis.core.ValueOperations<String, String> valueOperations;

    @MockBean
    private com.zerolog.auth.service.RedisLuaTokenService redisLuaService;

    @Test
    @DisplayName("인증 엔드포인트(/api/v1/auth/**)는 무인증 상태로 접근 허용되어야 한다")
    void testAuthEndpointsArePermitted() throws Exception {
        org.mockito.Mockito.when(redisTemplate.opsForValue()).thenReturn(valueOperations);
        mockMvc.perform(post("/api/v1/auth/nonce"))
                .andExpect(status().isOk());
    }
}
