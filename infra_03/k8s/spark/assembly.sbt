// 인프라가 빌드할 때만 spark/ 에 넣는 파일 — detect-job 하나짜리 jar(fat jar)를 만든다.
// spark-sql은 Provided라 빠지고(실행 이미지 apache/spark:3.5.1에 있다), spark-sql-kafka · postgresql · re2j가 들어간다.
LocalProject("detectJob") / assembly / assemblyJarName := "detect-job.jar"
LocalProject("detectJob") / assembly / mainClass := Some("detect.job.DetectJob")
LocalProject("detectJob") / assembly / test := {}
LocalProject("detectJob") / assembly / assemblyMergeStrategy := {
  case PathList("META-INF", "services", _ @_*) => MergeStrategy.concat
  case PathList("META-INF", _ @_*)             => MergeStrategy.discard
  case "module-info.class"                      => MergeStrategy.discard
  case _                                        => MergeStrategy.first
}
