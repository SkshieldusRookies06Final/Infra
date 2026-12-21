package com.zerolog.soc.controller;

import com.zerolog.soc.domain.DetectionRule;
import com.zerolog.soc.domain.SocAlert;
import com.zerolog.soc.domain.SocAuditLog;
import com.zerolog.soc.repository.DetectionRuleRepository;
import com.zerolog.soc.repository.SocAlertRepository;
import com.zerolog.soc.repository.SocAuditLogRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

import com.zerolog.auth.domain.TokenPayload;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import java.time.OffsetDateTime;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

@RestController
@RequiredArgsConstructor
public class SocOperationsController {

    private static final Set<String> ALLOWED_STATUS = Set.of("OPEN", "ACK", "RESOLVED", "FALSE_POSITIVE");

    private final DetectionRuleRepository ruleRepository;
    private final SocAlertRepository alertRepository;
    private final SocAuditLogRepository auditRepository;

    // 1. 관제 조회 및 알람 조치 API (/api/v1/soc/*)
    @GetMapping("/api/v1/soc/rules")
    public List<DetectionRule> listRules(@RequestParam(defaultValue = "false") boolean activeOnly) {
        return activeOnly ? ruleRepository.findByEnabledTrueOrderByRuleIdAsc() : ruleRepository.findAllByOrderByRuleIdAsc();
    }

    @GetMapping("/api/v1/soc/alerts")
    public List<SocAlert> listAlerts(@RequestParam(required = false) String status) {
        if (status != null && !status.isBlank() && !"ALL".equalsIgnoreCase(status)) {
            return alertRepository.findTop100ByStatusOrderByDetectedAtDesc(status.toUpperCase());
        }
        return alertRepository.findTop100ByOrderByDetectedAtDesc();
    }

    @PostMapping("/api/v1/soc/alerts")
    @Transactional
    public ResponseEntity<SocAlert> ingestAlert(@RequestBody SocAlert alert) {
        if (alert.getAlertUuid() == null || alert.getAlertUuid().isBlank()) {
            alert.setAlertUuid("alt-" + UUID.randomUUID());
        }
        if (alert.getStatus() == null || alert.getStatus().isBlank()) {
            alert.setStatus("OPEN");
        }
        if (alert.getDetectedAt() == null) {
            alert.setDetectedAt(OffsetDateTime.now());
        }
        return ResponseEntity.status(201).body(alertRepository.save(alert));
    }

    @PatchMapping("/api/v1/soc/alerts/{alertId}/status")
    @Transactional
    public ResponseEntity<?> updateAlertStatus(
            @PathVariable Long alertId,
            @RequestBody Map<String, String> body,
            @AuthenticationPrincipal TokenPayload payload) {
        String nextStatus = body.getOrDefault("status", "").toUpperCase();
        if (!ALLOWED_STATUS.contains(nextStatus)) {
            return ResponseEntity.badRequest().body(Map.of("error", "INVALID_STATUS", "allowed", ALLOWED_STATUS));
        }
        return alertRepository.findById(alertId).map(alert -> {
            String prev = alert.getStatus();
            alert.setStatus(nextStatus);
            if ("RESOLVED".equals(nextStatus) || "FALSE_POSITIVE".equals(nextStatus)) {
                alert.setResolvedAt(OffsetDateTime.now());
            }
            SocAlert saved = alertRepository.save(alert);
            String actor = (payload != null && payload.getUserId() != null) ? payload.getUserId() : "soc-analyst";
            auditRepository.save(SocAuditLog.of(
                    actor,
                    "ALERT_" + nextStatus,
                    String.valueOf(alertId),
                    String.format("{\"prev\":\"%s\",\"next\":\"%s\"}", prev, nextStatus)
            ));
            return ResponseEntity.ok(saved);
        }).orElseGet(() -> ResponseEntity.notFound().build());
    }

    @GetMapping("/api/v1/soc/audit")
    public List<SocAuditLog> listAuditLogs() {
        return auditRepository.findTop50ByOrderByCreatedAtDesc();
    }

    // 2. 관리자 전용 탐지룰 변경 API (/api/v1/admin/soc/* 경계 분리)
    @PatchMapping("/api/admin/soc/rules/{ruleId}/toggle")
    @Transactional
    public ResponseEntity<DetectionRule> toggleRule(@PathVariable String ruleId, @AuthenticationPrincipal TokenPayload payload) {
        return ruleRepository.findById(ruleId).map(rule -> {
            boolean nextEnabled = !Boolean.TRUE.equals(rule.getEnabled());
            rule.setEnabled(nextEnabled);
            rule.setUpdatedAt(OffsetDateTime.now());
            DetectionRule saved = ruleRepository.save(rule);
            String actor = (payload != null && payload.getUserId() != null) ? payload.getUserId() : "admin";
            auditRepository.save(SocAuditLog.of(
                    actor,
                    "RULE_TOGGLE",
                    ruleId,
                    String.format("{\"enabled\":%s}", nextEnabled)
            ));
            return ResponseEntity.ok(saved);
        }).orElseGet(() -> ResponseEntity.notFound().build());
    }
}
