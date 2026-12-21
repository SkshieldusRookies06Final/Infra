package com.zerolog.soc.repository;

import com.zerolog.soc.domain.SocAuditLog;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.List;

public interface SocAuditLogRepository extends JpaRepository<SocAuditLog, Long> {
    List<SocAuditLog> findTop50ByOrderByCreatedAtDesc();
}
