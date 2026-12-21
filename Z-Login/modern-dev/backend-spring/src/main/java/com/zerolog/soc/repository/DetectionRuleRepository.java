package com.zerolog.soc.repository;

import com.zerolog.soc.domain.DetectionRule;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.List;

public interface DetectionRuleRepository extends JpaRepository<DetectionRule, String> {
    List<DetectionRule> findAllByOrderByRuleIdAsc();
    List<DetectionRule> findByEnabledTrueOrderByRuleIdAsc();
}
