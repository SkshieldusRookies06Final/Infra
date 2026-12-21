package com.zerolog.soc.domain;

import jakarta.persistence.*;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;
import java.time.OffsetDateTime;

@Entity
@Table(name = "detection_rules")
@Getter @Setter @NoArgsConstructor
public class DetectionRule {
    @Id
    @Column(name = "rule_id", length = 64)
    private String ruleId;

    @Column(name = "rule_name", nullable = false, length = 128)
    private String ruleName;

    @Column(name = "log_type", nullable = false, length = 32)
    private String logType;

    @Column(name = "condition_expr", nullable = false)
    private String conditionExpr;

    @Column(name = "threshold_count", nullable = false)
    private Integer thresholdCount = 1;

    @Column(name = "window_seconds", nullable = false)
    private Integer windowSeconds = 60;

    @Column(name = "ml_score_min")
    private Double mlScoreMin = 0.75;

    @Column(name = "severity", nullable = false, length = 16)
    private String severity;

    @Column(name = "enabled", nullable = false)
    private Boolean enabled = true;

    @Column(name = "updated_at", nullable = false)
    private OffsetDateTime updatedAt = OffsetDateTime.now();
}
