package com.zerolog.auth.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.zerolog.auth.domain.TokenPayload;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Instant;
import java.util.Base64;

@Slf4j
@Component
public class JwtTokenProvider {

    private final String secretKey;
    private final ObjectMapper objectMapper = new ObjectMapper();

    public JwtTokenProvider(@Value("${jwt.secret:ZeroLogSuperSecureHmacSecretKey2026!ForZeroTrustAuditLedger}") String secretKey) {
        this.secretKey = secretKey;
    }

    /**
     * 표준 JWT (Header.Payload.Signature) 생성
     */
    public String createToken(TokenPayload payload, long validitySeconds) {
        try {
            long now = Instant.now().getEpochSecond();
            if (payload.getJti() == null || payload.getJti().isBlank()) {
                payload.setJti(java.util.UUID.randomUUID().toString());
            }
            payload.setIssuedAt(now);
            payload.setExpiresAt(now + validitySeconds);

            String headerJson = "{\"alg\":\"HS256\",\"typ\":\"JWT\"}";
            String payloadJson = objectMapper.writeValueAsString(payload);

            String encodedHeader = Base64.getUrlEncoder().withoutPadding().encodeToString(headerJson.getBytes(StandardCharsets.UTF_8));
            String encodedPayload = Base64.getUrlEncoder().withoutPadding().encodeToString(payloadJson.getBytes(StandardCharsets.UTF_8));

            String dataToSign = encodedHeader + "." + encodedPayload;
            String signature = sign(dataToSign);

            return dataToSign + "." + signature;
        } catch (Exception e) {
            throw new RuntimeException("JWT 토큰 생성 실패: " + e.getMessage(), e);
        }
    }

    /**
     * 토큰 검증 및 페이로드 추출
     */
    public TokenPayload validateAndExtractPayload(String token) {
        try {
            String[] parts = token.split("\\.");
            if (parts.length != 3) {
                return null;
            }

            String dataToSign = parts[0] + "." + parts[1];
            String expectedSig = sign(dataToSign);

            if (!MessageDigest.isEqual(expectedSig.getBytes(StandardCharsets.UTF_8), parts[2].getBytes(StandardCharsets.UTF_8))) {
                log.warn("JWT 서명 불일치 토큰 거부");
                return null;
            }

            String payloadJson = new String(Base64.getUrlDecoder().decode(parts[1]), StandardCharsets.UTF_8);
            TokenPayload payload = objectMapper.readValue(payloadJson, TokenPayload.class);

            long now = Instant.now().getEpochSecond();
            if (payload.getExpiresAt() < now) {
                log.warn("만료된 JWT 토큰: exp={}, now={}", payload.getExpiresAt(), now);
                return null;
            }

            return payload;
        } catch (Exception e) {
            log.error("JWT 파싱 오류: {}", e.getMessage());
            return null;
        }
    }

    /**
     * SHA-256 해시 생성 (Redis 키 보관용: 토큰 원문 대신 해시값 인덱싱)
     */
    public String hashToken(String token) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            byte[] hash = digest.digest(token.getBytes(StandardCharsets.UTF_8));
            return Base64.getUrlEncoder().withoutPadding().encodeToString(hash);
        } catch (Exception e) {
            return String.valueOf(token.hashCode());
        }
    }

    private String sign(String data) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        SecretKeySpec keySpec = new SecretKeySpec(secretKey.getBytes(StandardCharsets.UTF_8), "HmacSHA256");
        mac.init(keySpec);
        byte[] rawHmac = mac.doFinal(data.getBytes(StandardCharsets.UTF_8));
        return Base64.getUrlEncoder().withoutPadding().encodeToString(rawHmac);
    }
}
