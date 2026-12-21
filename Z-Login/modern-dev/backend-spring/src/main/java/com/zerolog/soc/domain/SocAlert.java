package com.zerolog.soc.domain;

import jakarta.persistence.*;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;
import java.time.OffsetDateTime;

@Entity
@Table(name = "alerts")
@Getter @Setter @NoArgsConstructor
public class SocAlert {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    @Column(name = "alert_id")
    private Long alertId;

    @Column(name = "alert_uuid", nullable = false, unique = true, length = 64)
    private String alertUuid;

    @Column(name = "rule_id", length = 64)
    private String ruleId;

    @Column(name = "tenant_id", nullable = false, length = 64)
    private String tenantId = "juice-shop";

    @Column(name = "log_type", nullable = false, length = 32)
    private String logType;

    @Column(name = "src_ip", nullable = false, length = 64)
    private String srcIp;

    @Column(name = "target_path")
    private String targetPath;

    @Column(name = "severity", nullable = false, length = 16)
    private String severity;

    @Column(name = "ml_score")
    private Double mlScore;

    @Column(name = "event_count", nullable = false)
    private Integer eventCount = 1;

    @Column(name = "status", nullable = false, length = 16)
    private String status = "OPEN";

    @Column(name = "summary", nullable = false)
    private String summary;

    @Column(name = "cef_raw")
    private String cefRaw;

    @Column(name = "detected_at", nullable = false)
    private OffsetDateTime detectedAt = OffsetDateTime.now();

    @Column(name = "resolved_at")
    private OffsetDateTime resolvedAt;
}
