# Zoose Spark ML · 탐지룰 · 알람 전용 경계 (Zoose/spark-ml)

- **입력:** modern-nifi Kafka(logs.cef)로부터 내부 표준 로그(CEF) 수신
- **처리:** rules/detection_rules.yml 탐지룰 평가 및 SparkXGBClassifier 학습·채점
- **출력:** alerts/alert_config.yml 기준에 따라 alerts.new 토픽으로 경보 발행

## 실행 명령
    cd /mnt/c/Users/user/Desktop/최-프/인프라/Zoose/spark-ml
    CORE_KAFKA_BOOTSTRAP=<메인_7945_IP>:9092 nerdctl compose up -d
