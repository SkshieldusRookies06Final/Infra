# NiFi 2.13.0 + PostgreSQL JDBC 드라이버 42.7.15
#   정규화 흐름(normalize.json)의 DBCPConnectionPool이 이 경로의 jar를 찾는다:
#   /opt/nifi/nifi-current/drivers/postgresql-42.7.15.jar
#   흐름에 쓰인 처리기(Kafka3 · Redis · Jolt · Scripting/Groovy · Elasticsearch · Record)는 기본 이미지에 다 있다(2026-12-28 확인).
FROM apache/nifi:2.13.0

USER root
RUN mkdir -p /opt/nifi/nifi-current/drivers \
 && curl -fsSL -o /opt/nifi/nifi-current/drivers/postgresql-42.7.15.jar \
      https://repo1.maven.org/maven2/org/postgresql/postgresql/42.7.15/postgresql-42.7.15.jar \
 && echo "b914f940d45e3a661e9faab38b0091f432b65c27  /opt/nifi/nifi-current/drivers/postgresql-42.7.15.jar" | sha1sum -c - \
 && chown -R nifi:nifi /opt/nifi/nifi-current/drivers
USER nifi
