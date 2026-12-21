package com.zerolog.soc.repository;

import com.zerolog.soc.domain.SocAlert;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.List;

public interface SocAlertRepository extends JpaRepository<SocAlert, Long> {
    List<SocAlert> findTop100ByOrderByDetectedAtDesc();
    List<SocAlert> findTop100ByStatusOrderByDetectedAtDesc(String status);
}
