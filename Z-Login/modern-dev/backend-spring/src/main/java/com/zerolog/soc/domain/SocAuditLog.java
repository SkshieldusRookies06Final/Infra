package com.zerolog.soc.domain;

import jakarta.persistence.*;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;
import org.hibernate.annotations.ColumnTransformer;
import java.time.OffsetDateTime;

@Entity
@Table(name = "audit_logs")
@Getter @Setter @NoArgsConstructor
public class SocAuditLog {
    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    @Column(name = "audit_id")
    private Long auditId;

    @Column(name = "actor", nullable = false, length = 64)
    private String actor = "admin";

    @Column(name = "action_type", nullable = false, length = 64)
    private String actionType;

    @Column(name = "target_id", nullable = false, length = 64)
    private String targetId;

    @Column(name = "detail", columnDefinition = "jsonb")
    @ColumnTransformer(write = "?::jsonb")
    private String detail;

    @Column(name = "created_at", nullable = false)
    private OffsetDateTime createdAt = OffsetDateTime.now();

    public static SocAuditLog of(String actor, String actionType, String targetId, String detailJson) {
        SocAuditLog log = new SocAuditLog();
        log.setActor(actor == null || actor.isBlank() ? "admin" : actor);
        log.setActionType(actionType);
        log.setTargetId(targetId);
        log.setDetail(detailJson);
        return log;
    }
}
