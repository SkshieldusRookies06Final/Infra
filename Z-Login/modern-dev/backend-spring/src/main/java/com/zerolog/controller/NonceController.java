package com.zerolog.controller;

import com.zerolog.auth.service.RedisLuaTokenService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.time.Duration;
import java.util.Map;
import java.util.UUID;

@Slf4j
@RestController
@RequestMapping("/api/v1/auth")
@RequiredArgsConstructor
public class NonceController {

    private final StringRedisTemplate redisTemplate;
    private final RedisLuaTokenService redisLuaService;

    @PostMapping("/nonce")
    public ResponseEntity<Map<String, Object>> issueEphemeralNonce(
            @RequestHeader(value = "X-Tenant-ID", defaultValue = "juice-shop") String tenantId,
            @RequestHeader(value = "X-Actor-ID", defaultValue = "system-user") String actorId) {

        // 암호학적 32바이트 난수 기반 단기 일회성 티켓
        String nonce = UUID.randomUUID().toString();
        String redisKey = "nonce:" + nonce;
        
        // 메타데이터 바인딩 (tenantId:actorId)
        String payload = tenantId + ":" + actorId;
        
        // TTL 60초 저장 (Redis expire 메커니즘)
        redisTemplate.opsForValue().set(redisKey, payload, Duration.ofSeconds(60));
        log.info("Issued ephemeral nonce for tenant={} actor={}", tenantId, actorId);

        return ResponseEntity.ok(Map.of(
                "status", "success",
                "nonce", nonce,
                "ttl_seconds", 60,
                "tenant_id", tenantId
        ));
    }

    /**
     * Lua Script 기반 원자적 Nonce 검증 및 즉시 소비 (GET and DEL)
     */
    @PostMapping("/nonce/consume")
    public ResponseEntity<?> consumeNonce(@RequestParam String nonce) {
        String payload = redisLuaService.consumeEphemeralNonce(nonce);
        if (payload != null) {
            return ResponseEntity.ok(Map.of(
                    "status", "success",
                    "consumed", true,
                    "payload", payload
            ));
        } else {
            return ResponseEntity.badRequest().body(Map.of(
                    "status", "error",
                    "error", "Nonce expired or already consumed"
            ));
        }
    }
}
