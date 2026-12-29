# 탐지 작업(detect-job) 이미지 — 백엔드 G-06b의 spark/ 를 빌드한다.
#   쓰는 법(images/build_images.sh가 이렇게 부른다):
#     docker build -f <이 파일> --build-context infra=<이 폴더> <backend 체크아웃>/spark
#   백엔드 저장소에 패키징 설정이 없어서, 빌드할 때만 assembly 설정 두 파일을 넣는다.
FROM sbtscala/scala-sbt:eclipse-temurin-17.0.21.1_2_1.13.2_2.12.21 AS build
WORKDIR /src
COPY . .
COPY --from=infra assembly-plugins.sbt project/assembly-plugins.sbt
COPY --from=infra assembly.sbt assembly.sbt
RUN sbt -batch detectJob/assembly

FROM apache/spark:3.5.1-scala2.12-java17-ubuntu
COPY --from=build /src/detect-job/target/scala-2.12/detect-job.jar /opt/app/detect-job.jar
USER spark
ENTRYPOINT ["/opt/spark/bin/spark-submit", "--master", "local[*]", "--class", "detect.job.DetectJob", "/opt/app/detect-job.jar"]
