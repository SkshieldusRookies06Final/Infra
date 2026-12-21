package com.zerolog.auth.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.zerolog.auth.domain.TokenPayload;
import com.zerolog.auth.security.JwtTokenProvider;
import jakarta.annotation.PostConstruct;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.core.io.ClassPathResource;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.script.DefaultRedisScript;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Collections;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class RedisLuaTokenService {

    private final StringRedisTemplate redisTemplate;
    private final JwtTokenProvider tokenProvider;
    private final ObjectMapper objectMapper = new ObjectMapper();

    private DefaultRedisScript<Long> rotateScript;
    private DefaultRedisScript<String> consumeNonceScript;
    private DefaultRedisScript<Long> revokeScript;

    @PostConstruct
    public void init() throws IOException {
        // 1. Refresh Token Rotation (RTR) Lua Script 로드
        rotateScript = new DefaultRedisScript<>();
        rotateScript.setLocation(new ClassPathResource("lua/refresh_token_rotate.lua"));
        rotateScript.setResultType(Long.class);

        // 2. Consume Nonce (GET and DEL) Lua Script 로드
        consumeNonceScript = new DefaultRedisScript<>();
        consumeNonceScript.setLocation(new ClassPathResource("lua/consume_nonce.lua"));
        consumeNonceScript.setResultType(String.class);

        // 3. Revoke User Tokens Lua Script 로드
        revokeScript = new DefaultRedisScript<>();
        revokeScript.setLocation(new ClassPathResource("lua/revoke_user_tokens.lua"));
        revokeScript.setResultType(Long.class);

        log.info("Loaded Redis Lua scripts for atomic token rotation & nonce consumption");
    }

    /**
     * 초기 Refresh Token 저장
     */
    public void saveRefreshToken(String refreshToken, TokenPayload payload, long ttlSeconds) {
        try {
            String tokenHash = tokenProvider.hashToken(refreshToken);
            String rtKey = "rt:" + tokenHash;
            String userSessionKey = "user_sessions:" + payload.getUserId();
            String payloadJson = objectMapper.writeValueAsString(payload);

            redisTemplate.opsForValue().set(rtKey, payloadJson, Duration.ofSeconds(ttlSeconds));
            redisTemplate.opsForSet().add(userSessionKey, tokenHash);
            redisTemplate.expire(userSessionKey, Duration.ofSeconds(ttlSeconds + 86400));
        } catch (Exception e) {
            log.error("Failed to save refresh token: {}", e.getMessage());
            throw new RuntimeException("토큰 저장 실패", e);
        }
    }

    /**
     * Lua Script를 통한 원자적 Refresh Token Rotation (RTR)
     * - 현재 토큰 검증, 원자적 삭제, 신규 토큰 등록을 1번의 Lua 트랜잭션으로 처리
     * @return 1: 성공, 0: 토큰 없음(탈취/재사용 의심), -1: 사용자 불일치
     */
    public long rotateRefreshToken(String currentRefreshToken, String newRefreshToken, TokenPayload newPayload, long newTtlSeconds) {
        try {
            String currentHash = tokenProvider.hashToken(currentRefreshToken);
            String newHash = tokenProvider.hashToken(newRefreshToken);

            String rtCurrentKey = "rt:" + currentHash;
            String rtNewKey = "rt:" + newHash;
            String userSessionKey = "user_sessions:" + newPayload.getUserId();

            String newPayloadJson = objectMapper.writeValueAsString(newPayload);

            List<String> keys = List.of(rtCurrentKey, rtNewKey, userSessionKey);

            Long result = redisTemplate.execute(
                    rotateScript,
                    keys,
                    newPayload.getUserId(),
                    newPayloadJson,
                    String.valueOf(newTtlSeconds),
                    currentHash,
                    newHash
            );

            log.info("Executed atomic RTR via Lua script: result={}, user={}", result, newPayload.getUserId());
            return result != null ? result : -1;
        } catch (Exception e) {
            log.error("Error executing RTR Lua script: {}", e.getMessage());
            return -1;
        }
    }

    /**
     * Lua Script를 통한 원자적 Nonce 소비 (GET and DEL)
     */
    public String consumeEphemeralNonce(String nonce) {
        try {
            String nonceKey = "nonce:" + nonce;
            return redisTemplate.execute(consumeNonceScript, Collections.singletonList(nonceKey));
        } catch (Exception e) {
            log.error("Error consuming ephemeral nonce via Lua: {}", e.getMessage());
            return null;
        }
    }

    /**
     * 특정 사용자의 전체 세션 원자적 일괄 만료
     */
    public long revokeAllUserSessions(String userId) {
        try {
            String userSessionKey = "user_sessions:" + userId;
            Long count = redisTemplate.execute(revokeScript, Collections.singletonList(userSessionKey), "rt:");
            log.warn("Revoked all active sessions for user={}: count={}", userId, count);
            return count != null ? count : 0;
        } catch (Exception e) {
            log.error("Error revoking user sessions via Lua: {}", e.getMessage());
            return 0;
        }
    }

    /**
     * 단일 토큰 무효화
     */
    public void revokeSingleToken(String refreshToken, String userId) {
        String tokenHash = tokenProvider.hashToken(refreshToken);
        redisTemplate.delete("rt:" + tokenHash);
        redisTemplate.opsForSet().remove("user_sessions:" + userId, tokenHash);
    }
}
