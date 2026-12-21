package com.zerolog.controller;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.redis.connection.DataType;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;

import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.*;
import java.util.concurrent.TimeUnit;

@Slf4j
@RestController
@RequestMapping("/api/v1/system")
@RequiredArgsConstructor
public class SystemPipelineController {

    private final StringRedisTemplate redisTemplate;
    private final JdbcTemplate jdbcTemplate;
    private final ObjectMapper objectMapper;

    @Value("${OPENSEARCH_URL:http://opensearch:9200}")
    private String opensearchUrl;

    @Value("${KAFKA_BOOTSTRAP_SERVERS:}")
    private String kafkaBootstrapServers;

    @Value("${zerolog.kafka.topics:zerolog.ingest.fluent,zerolog.ingest.waf,zerolog.ingest.cloudtrail,zerolog.ingest.dlq}")
    private String configuredKafkaTopics;

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(3))
            .build();

    @GetMapping("/pipeline-status")
    public ResponseEntity<?> getPipelineStatus() {
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("status", "success");
        result.put("timestamp", java.time.Instant.now().toString());
        result.put("kafka", fetchKafkaStatus());
        result.put("opensearch", fetchOpenSearchStatus());
        result.put("postgresql", fetchPostgresStatus());
        result.put("valkey", fetchValkeyStatus());
        return ResponseEntity.ok(result);
    }

    @DeleteMapping("/cache")
    public ResponseEntity<?> deleteCache(
            @RequestParam(required = false) String key,
            @RequestParam(required = false) String prefix) {

        if ((key == null || key.isBlank()) && (prefix == null || prefix.isBlank())) {
            return ResponseEntity.badRequest().body(Map.of(
                    "status", "bad_request",
                    "message", "Either 'key' or 'prefix' query parameter is required"
            ));
        }

        try {
            if (key != null && !key.isBlank()) {
                String trimmedKey = key.trim();
                Boolean deleted = redisTemplate.delete(trimmedKey);
                long count = Boolean.TRUE.equals(deleted) ? 1L : 0L;
                return ResponseEntity.ok(Map.of(
                        "status", "deleted",
                        "mode", "key",
                        "target", trimmedKey,
                        "deleted_count", count
                ));
            }

            String trimmedPrefix = prefix.trim();
            String pattern = trimmedPrefix.endsWith("*") ? trimmedPrefix : trimmedPrefix + "*";
            Set<String> matchedKeys = redisTemplate.keys(pattern);
            long deletedCount = 0L;
            if (matchedKeys != null && !matchedKeys.isEmpty()) {
                Long removed = redisTemplate.delete(matchedKeys);
                deletedCount = removed != null ? removed : 0L;
            }
            return ResponseEntity.ok(Map.of(
                    "status", "deleted",
                    "mode", "prefix",
                    "pattern", pattern,
                    "deleted_count", deletedCount
            ));
        } catch (Exception e) {
            log.warn("[VALKEY] Cache delete failed: {}", e.getMessage());
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(Map.of(
                    "status", "error",
                    "message", "Valkey cache delete failed: " + e.getMessage()
            ));
        }
    }

    @PostMapping("/cache")
    public ResponseEntity<?> upsertCache(@RequestBody Map<String, Object> body) {
        String key = body.get("key") != null ? String.valueOf(body.get("key")).trim() : "";
        String value = body.get("value") != null ? String.valueOf(body.get("value")) : "";
        Long ttlSeconds = null;
        if (body.get("ttlSeconds") instanceof Number num) {
            ttlSeconds = num.longValue();
        } else if (body.get("ttlSeconds") != null) {
            try {
                ttlSeconds = Long.parseLong(String.valueOf(body.get("ttlSeconds")).trim());
            } catch (NumberFormatException ignored) {
            }
        }

        if (key.isBlank() || value.isBlank()) {
            return ResponseEntity.badRequest().body(Map.of(
                    "status", "bad_request",
                    "message", "Both 'key' and 'value' are required"
            ));
        }

        try {
            if (ttlSeconds != null && ttlSeconds > 0) {
                redisTemplate.opsForValue().set(key, value, Duration.ofSeconds(ttlSeconds));
            } else {
                redisTemplate.opsForValue().set(key, value);
            }
            Long effectiveTtl = redisTemplate.getExpire(key, TimeUnit.SECONDS);
            return ResponseEntity.ok(Map.of(
                    "status", "saved",
                    "key", key,
                    "ttl_seconds", effectiveTtl != null ? effectiveTtl : -1L
            ));
        } catch (Exception e) {
            log.warn("[VALKEY] Cache upsert failed: {}", e.getMessage());
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE).body(Map.of(
                    "status", "error",
                    "message", "Valkey cache save failed: " + e.getMessage()
            ));
        }
    }

    private Map<String, Object> fetchKafkaStatus() {
        Map<String, Object> kafka = new LinkedHashMap<>();
        List<String> topicNames = Arrays.stream(configuredKafkaTopics.split(","))
                .map(String::trim)
                .filter(s -> !s.isEmpty())
                .toList();

        if (kafkaBootstrapServers == null || kafkaBootstrapServers.isBlank()) {
            kafka.put("mode", "DIRECT_TO_OPENSEARCH");
            kafka.put("status", "STANDBY");
            kafka.put("bootstrap_servers", null);
            List<Map<String, Object>> topics = new ArrayList<>();
            for (String name : topicNames) {
                topics.add(Map.of(
                        "topic", name,
                        "status", "DIRECT_BYPASS",
                        "partitions", 0,
                        "lag", 0
                ));
            }
            kafka.put("topics", topics);
            return kafka;
        }

        kafka.put("mode", "KAFKA_PIPELINE");
        kafka.put("bootstrap_servers", kafkaBootstrapServers);
        boolean reachable = isBrokerReachable(kafkaBootstrapServers);
        kafka.put("status", reachable ? "CONNECTED" : "UNREACHABLE");
        List<Map<String, Object>> topics = new ArrayList<>();
        for (String name : topicNames) {
            topics.add(Map.of(
                    "topic", name,
                    "status", reachable ? "ACTIVE" : "UNREACHABLE",
                    "partitions", 3,
                    "lag", 0
            ));
        }
        kafka.put("topics", topics);
        return kafka;
    }

    private boolean isBrokerReachable(String bootstrapServers) {
        String first = bootstrapServers.split(",")[0].trim();
        String[] hostPort = first.split(":");
        if (hostPort.length != 2) return false;
        try (Socket socket = new Socket()) {
            socket.connect(new InetSocketAddress(hostPort[0].trim(), Integer.parseInt(hostPort[1].trim())), 1200);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private Map<String, Object> fetchOpenSearchStatus() {
        Map<String, Object> os = new LinkedHashMap<>();
        String baseUrl = opensearchUrl.endsWith("/") ? opensearchUrl.substring(0, opensearchUrl.length() - 1) : opensearchUrl;
        try {
            HttpRequest catReq = HttpRequest.newBuilder()
                    .uri(URI.create(baseUrl + "/_cat/indices/logs-*?format=json&bytes=b"))
                    .timeout(Duration.ofSeconds(3))
                    .GET()
                    .build();
            HttpResponse<String> catResp = httpClient.send(catReq, HttpResponse.BodyHandlers.ofString());
            if (catResp.statusCode() >= 400) {
                os.put("status", "ERROR");
                os.put("total_docs", 0L);
                os.put("dlq_docs", 0L);
                os.put("indices", List.of());
                return os;
            }

            JsonNode array = objectMapper.readTree(catResp.body());
            List<Map<String, Object>> indices = new ArrayList<>();
            long normalDocs = 0L;
            long dlqDocs = 0L;

            if (array.isArray()) {
                for (JsonNode entry : array) {
                    String indexName = entry.path("index").asText("");
                    long count = parseLongSafe(entry.path("docs.count").asText("0"));
                    long storeBytes = parseLongSafe(entry.path("store.size").asText("0"));
                    boolean isDlq = "logs-dlq".equals(indexName);
                    if (isDlq) {
                        dlqDocs += count;
                    } else {
                        normalDocs += count;
                    }
                    Map<String, Object> idxInfo = new LinkedHashMap<>();
                    idxInfo.put("name", indexName);
                    idxInfo.put("docs_count", count);
                    idxInfo.put("store_bytes", storeBytes);
                    idxInfo.put("is_dlq", isDlq);
                    indices.add(idxInfo);
                }
            }

            indices.sort(Comparator.comparing(m -> String.valueOf(m.get("name"))));

            os.put("status", "CONNECTED");
            os.put("total_docs", normalDocs);
            os.put("dlq_docs", dlqDocs);
            os.put("latest_ingested_at", fetchLatestTimestamp(baseUrl, "/logs-*,-logs-dlq/_search", "@timestamp"));
            os.put("latest_dlq_at", fetchLatestTimestamp(baseUrl, "/logs-dlq/_search", "failed_at"));
            os.put("indices", indices);
        } catch (Exception e) {
            log.warn("[OPENSEARCH] Pipeline status check failed: {}", e.getMessage());
            os.put("status", "UNREACHABLE");
            os.put("total_docs", 0L);
            os.put("dlq_docs", 0L);
            os.put("indices", List.of());
        }
        return os;
    }

    private String fetchLatestTimestamp(String baseUrl, String path, String field) {
        try {
            String query = "{\"size\":1,\"_source\":[\"" + field + "\"],\"sort\":[{\"" + field + "\":{\"order\":\"desc\",\"unmapped_type\":\"date\"}}]}";
            HttpRequest req = HttpRequest.newBuilder()
                    .uri(URI.create(baseUrl + path))
                    .timeout(Duration.ofSeconds(2))
                    .header("Content-Type", "application/json")
                    .POST(HttpRequest.BodyPublishers.ofString(query, StandardCharsets.UTF_8))
                    .build();
            HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString());
            if (resp.statusCode() != 200) return null;
            JsonNode hits = objectMapper.readTree(resp.body()).path("hits").path("hits");
            if (hits.isArray() && !hits.isEmpty()) {
                String val = hits.get(0).path("_source").path(field).asText("");
                return val.isBlank() ? null : val;
            }
        } catch (Exception ignored) {
        }
        return null;
    }

    private Map<String, Object> fetchPostgresStatus() {
        Map<String, Object> pg = new LinkedHashMap<>();
        Map<String, Long> tables = new LinkedHashMap<>();
        long totalRows = 0L;
        boolean connected = true;

        List<String> targetTables = List.of("audit_logs", "ground_truth_events", "waf_block_history");
        for (String table : targetTables) {
            try {
                Long count = jdbcTemplate.queryForObject("SELECT COUNT(*) FROM " + table, Long.class);
                long val = count != null ? count : 0L;
                tables.put(table, val);
                totalRows += val;
            } catch (Exception e) {
                log.debug("[POSTGRES] Table {} query failed: {}", table, e.getMessage());
                tables.put(table, 0L);
                if (e.getMessage() != null && e.getMessage().toLowerCase(Locale.ROOT).contains("connection")) {
                    connected = false;
                }
            }
        }

        pg.put("status", connected ? "CONNECTED" : "UNREACHABLE");
        pg.put("total_rows", totalRows);
        pg.put("tables", tables);
        return pg;
    }

    private Map<String, Object> fetchValkeyStatus() {
        Map<String, Object> valkey = new LinkedHashMap<>();
        try {
            Set<String> allKeys = redisTemplate.keys("*");
            List<String> sortedKeys = allKeys != null
                    ? allKeys.stream().sorted().toList()
                    : List.of();

            Map<String, Integer> prefixCounts = new LinkedHashMap<>();
            Map<String, List<Map<String, Object>>> groups = new LinkedHashMap<>();
            List<Map<String, Object>> keySamples = new ArrayList<>();

            int sampleLimit = 30;
            for (String key : sortedKeys) {
                String prefix = resolvePrefix(key);
                prefixCounts.merge(prefix, 1, Integer::sum);

                if (keySamples.size() < sampleLimit) {
                    String summary = readValueSummary(key);
                    Long ttl = redisTemplate.getExpire(key, TimeUnit.SECONDS);
                    Map<String, Object> info = new LinkedHashMap<>();
                    info.put("key", key);
                    info.put("prefix", prefix);
                    info.put("value_summary", summary);
                    info.put("ttl_seconds", ttl != null ? ttl : -1L);
                    keySamples.add(info);
                    groups.computeIfAbsent(prefix, k -> new ArrayList<>()).add(info);
                }
            }

            valkey.put("status", "CONNECTED");
            valkey.put("total_keys", sortedKeys.size());
            valkey.put("prefix_counts", prefixCounts);
            valkey.put("groups", groups);
            valkey.put("keys", keySamples);
        } catch (Exception e) {
            log.warn("[VALKEY] Status check failed: {}", e.getMessage());
            valkey.put("status", "UNREACHABLE");
            valkey.put("total_keys", 0);
            valkey.put("prefix_counts", Map.of());
            valkey.put("groups", Map.of());
            valkey.put("keys", List.of());
        }
        return valkey;
    }

    private String resolvePrefix(String key) {
        if (key.startsWith("ingest:dedup:")) return "ingest:dedup";
        if (key.startsWith("dedup:")) return "dedup";
        if (key.startsWith("nonce:")) return "nonce";
        if (key.startsWith("cache:")) return "cache";
        int idx = key.indexOf(':');
        return idx > 0 ? key.substring(0, idx) : "other";
    }

    private String readValueSummary(String key) {
        try {
            DataType type = redisTemplate.type(key);
            if (type == null || type == DataType.STRING) {
                String val = redisTemplate.opsForValue().get(key);
                if (val == null) return "";
                return val.length() > 80 ? val.substring(0, 80) + "..." : val;
            }
            return "[" + type.code().toUpperCase(Locale.ROOT) + "]";
        } catch (Exception e) {
            return "[unavailable]";
        }
    }

    private long parseLongSafe(String val) {
        try {
            return Long.parseLong(val.trim());
        } catch (Exception e) {
            return 0L;
        }
    }
}
