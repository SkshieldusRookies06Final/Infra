package com.zerolog.controller;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;

@Slf4j
@RestController
@RequestMapping("/api/v1/logs")
@RequiredArgsConstructor
public class LogController {

    private final StringRedisTemplate redisTemplate;
    private final ObjectMapper objectMapper;

    @Value("${zerolog.ingest.tokens:juice-shop=zl_live_juiceshop_ingest_token_2026,apms-sr=zl_live_apms_ingest_token_2026,aws-cloudtrail=zl_live_ct_ingest_token_2026}")
    private String configuredTokens;

    @Value("${OPENSEARCH_URL:http://opensearch:9200}")
    private String opensearchUrl;

    @Value("${KAFKA_BOOTSTRAP_SERVERS:}")
    private String kafkaBootstrapServers;

    private final HttpClient httpClient = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(3))
            .build();

    @PostMapping(consumes = {"application/json", "application/x-ndjson", "text/plain"})
    public ResponseEntity<?> ingestLogs(
            @RequestHeader(value = "X-Tenant-ID", required = false) String tenantId,
            @RequestHeader(value = "Authorization", required = false) String authHeader,
            @RequestHeader(value = "X-Log-Type", required = false) String logTypeHeader,
            @RequestBody String rawBody) {

        if (tenantId == null || tenantId.isBlank() || !isValidTenantToken(tenantId, authHeader)) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED)
                    .body(Map.of("status", "unauthorized", "message", "Invalid tenant credentials"));
        }

        String[] lines = rawBody.split("\\r?\\n");
        int accepted = 0;
        int deduplicated = 0;
        int dlqCount = 0;
        Map<String, Integer> typeCounts = new LinkedHashMap<>();
        typeCounts.put("fluent", 0);
        typeCounts.put("waf", 0);
        typeCounts.put("cloudtrail", 0);

        for (String line : lines) {
            if (line.isBlank()) continue;
            JsonNode node;
            try {
                node = objectMapper.readTree(line);
            } catch (JsonProcessingException e) {
                log.warn("[DLQ] Malformed JSON for tenant={}: {}", tenantId, e.getOriginalMessage());
                isolateToDlq(tenantId, "unknown", line, "Malformed JSON payload: " + e.getOriginalMessage(), null);
                dlqCount++;
                continue;
            }

            if (node == null || !node.isObject()) {
                isolateToDlq(tenantId, "unknown", line, "JSON payload must be an object", null);
                dlqCount++;
                continue;
            }

            String logType = classifyLogType(node, tenantId, logTypeHeader);
            String validationError = validateLogSchema(node, logType);
            if (validationError != null) {
                String maybeEventId = extractEventId(node);
                log.warn("[DLQ] Schema validation failed tenant={} type={} reason={}", tenantId, logType, validationError);
                isolateToDlq(tenantId, logType, line, validationError, maybeEventId);
                dlqCount++;
                continue;
            }

            String eventId = extractEventId(node);
            String dedupKey = "ingest:dedup:" + tenantId + ":" + eventId;
            Boolean isFirst = redisTemplate.opsForValue().setIfAbsent(dedupKey, "1", Duration.ofMinutes(5));
            if (Boolean.FALSE.equals(isFirst)) {
                deduplicated++;
                continue;
            }

            ObjectNode normalized = normalizeLog((ObjectNode) node, tenantId, logType, eventId);
         String targetIndex = "logs-" + logType + "-" + sanitizeIndexPart(tenantId);
         advancePipelineStage(normalized, "NORMALIZED", "VALIDATED", "target_index=" + targetIndex);
         try {
             advancePipelineStage(normalized, "INDEXED", "STORED", "index=" + targetIndex);
             String normalizedJson = objectMapper.writeValueAsString(normalized);
             OpenSearchIndexResult indexResult = indexToOpenSearch(targetIndex, eventId, normalizedJson);
                if (indexResult.success()) {
                    accepted++;
                    typeCounts.computeIfPresent(logType, (k, v) -> v + 1);
                    log.info("[INGEST] tenant={} type={} index={} event_id={}", tenantId, logType, targetIndex, eventId);
                } else {
                    log.warn("[DLQ] OpenSearch rejected document status={} tenant={} event_id={}",
                            indexResult.statusCode(), tenantId, eventId);
                    isolateToDlq(tenantId, logType, line, indexResult.errorReason(), eventId);
                    dlqCount++;
                }
            } catch (Exception e) {
                isolateToDlq(tenantId, logType, line, "Serialization/indexing error: " + e.getMessage(), eventId);
                dlqCount++;
            }
        }

        Map<String, Object> response = new LinkedHashMap<>();
        response.put("status", "accepted");
        response.put("tenant_id", tenantId);
        response.put("pipeline_mode", (kafkaBootstrapServers != null && !kafkaBootstrapServers.isBlank())
                ? "KAFKA_PIPELINE" : "DIRECT_TO_OPENSEARCH");
        response.put("ingested_count", accepted);
        response.put("deduplicated_count", deduplicated);
        response.put("dlq_count", dlqCount);
        response.put("type_counts", typeCounts);
        return ResponseEntity.status(HttpStatus.ACCEPTED).body(response);
    }

    @GetMapping("/feed")
    public ResponseEntity<?> getLogFeed(
            @RequestParam(defaultValue = "true") boolean anomalyOnly,
            @RequestParam(required = false) String tenantId,
            @RequestParam(required = false) String logSource,
            @RequestParam(required = false) Integer statusCode,
            @RequestParam(required = false) String sourceIp,
            @RequestParam(required = false) String keyword,
            @RequestParam(defaultValue = "200") int size,
            @RequestParam(required = false) String searchAfter) {

        int effectiveSize = Math.max(1, Math.min(size, 500));

        try {
            boolean isDlqQuery = "dlq".equalsIgnoreCase(logSource != null ? logSource.trim() : "");
            ObjectNode queryBody = buildFeedQuery(
                    anomalyOnly, tenantId, logSource, statusCode, sourceIp, keyword, effectiveSize, searchAfter, isDlqQuery);

            String baseUrl = normalizeBaseUrl(opensearchUrl);
            String searchPath = isDlqQuery ? "/logs-dlq/_search" : "/logs-*,-logs-dlq/_search";
            HttpRequest request = HttpRequest.newBuilder()
                    .uri(URI.create(baseUrl + searchPath))
                    .timeout(Duration.ofSeconds(5))
                    .header("Content-Type", "application/json")
                    .POST(HttpRequest.BodyPublishers.ofString(objectMapper.writeValueAsString(queryBody), StandardCharsets.UTF_8))
                    .build();

            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString());
            if (response.statusCode() == 404) {
                return ResponseEntity.ok(Map.of(
                        "status", "success",
                        "total", 0L,
                        "count", 0,
                        "items", List.of()
                ));
            }
            if (response.statusCode() >= 300) {
                log.warn("[OPENSEARCH] Feed query failed status={} body={}", response.statusCode(), response.body());
                return ResponseEntity.status(HttpStatus.BAD_GATEWAY)
                        .body(Map.of("status", "error", "message", "OpenSearch query failed: " + response.statusCode()));
            }

            return ResponseEntity.ok(parseFeedResponse(response.body(), effectiveSize));
        } catch (IllegalArgumentException e) {
            return ResponseEntity.badRequest()
                    .body(Map.of("status", "bad_request", "message", e.getMessage()));
        } catch (Exception e) {
            log.warn("[OPENSEARCH] Feed query error: {}", e.getMessage());
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE)
                    .body(Map.of("status", "unavailable", "message", "OpenSearch service is unreachable"));
        }
    }

    @GetMapping("/search")
    @PreAuthorize("hasAuthority('SCOPE_log:read')")
    public ResponseEntity<?> searchLogs(@RequestParam(defaultValue = "*") String query) {
        log.info("Log search query executed: {}", query);
        return ResponseEntity.ok(Map.of(
                "status", "success",
                "query", query,
                "results", List.of(
                        Map.of("timestamp", "2026-11-24T15:00:00Z", "level", "INFO", "message", "User login success", "client_ip", "10.4.0.***"),
                        Map.of("timestamp", "2026-11-24T15:00:05Z", "level", "WARN", "message", "Rate limit approaching", "client_ip", "10.4.0.***")
                )
        ));
    }

    private ObjectNode buildFeedQuery(
            boolean anomalyOnly,
            String tenantId,
            String logSource,
            Integer statusCode,
            String sourceIp,
            String keyword,
            int size,
            String searchAfter,
            boolean isDlqQuery) throws Exception {

        ObjectNode root = objectMapper.createObjectNode();
        root.put("size", size);
        root.put("track_total_hits", true);

        ArrayNode filters = objectMapper.createArrayNode();

        if (anomalyOnly && !isDlqQuery) {
            ObjectNode anomalyBool = objectMapper.createObjectNode();
            ObjectNode anomalyInner = objectMapper.createObjectNode();
            ArrayNode anomalyShould = objectMapper.createArrayNode();

            anomalyShould.add(objectMapper.createObjectNode().set("range",
                    objectMapper.createObjectNode().set("http.response.status_code",
                            objectMapper.createObjectNode().put("gte", 400))));
            anomalyShould.add(objectMapper.createObjectNode().set("term",
                    objectMapper.createObjectNode().put("event.outcome.keyword", "failure")));

            ObjectNode msgShouldWrap = objectMapper.createObjectNode();
            ArrayNode msgTerms = objectMapper.createArrayNode();
            for (String token : List.of("403", "500", "SQLi", "denied", "blocked")) {
                msgTerms.add(objectMapper.createObjectNode().set("match",
                        objectMapper.createObjectNode().put("message", token)));
            }
            msgShouldWrap.set("should", msgTerms);
            msgShouldWrap.put("minimum_should_match", 1);
            anomalyShould.add(objectMapper.createObjectNode().set("bool", msgShouldWrap));

            anomalyInner.set("should", anomalyShould);
            anomalyInner.put("minimum_should_match", 1);
            anomalyBool.set("bool", anomalyInner);
            filters.add(anomalyBool);
        }

        if (tenantId != null && !tenantId.isBlank()) {
            filters.add(objectMapper.createObjectNode().set("term",
                    objectMapper.createObjectNode().put("tenant_id.keyword", tenantId.trim())));
        }
        if (logSource != null && !logSource.isBlank() && !isDlqQuery) {
            String srcVal = logSource.trim().toLowerCase(Locale.ROOT);
            ObjectNode srcBool = objectMapper.createObjectNode();
            ArrayNode srcShould = objectMapper.createArrayNode();
            srcShould.add(objectMapper.createObjectNode().set("term",
                    objectMapper.createObjectNode().put("log_type.keyword", srcVal)));
            srcShould.add(objectMapper.createObjectNode().set("term",
                    objectMapper.createObjectNode().put("log_source.keyword", logSource.trim())));
            if ("waf".equals(srcVal)) {
                srcShould.add(objectMapper.createObjectNode().set("term",
                        objectMapper.createObjectNode().put("log_source.keyword", "modsecurity-waf")));
            } else if ("cloudtrail".equals(srcVal)) {
                srcShould.add(objectMapper.createObjectNode().set("term",
                        objectMapper.createObjectNode().put("log_source.keyword", "aws-cloudtrail")));
            } else if ("fluent".equals(srcVal)) {
                srcShould.add(objectMapper.createObjectNode().set("term",
                        objectMapper.createObjectNode().put("log_source.keyword", "fluent-bit")));
            }
            srcBool.set("should", srcShould);
            srcBool.put("minimum_should_match", 1);
            filters.add(objectMapper.createObjectNode().set("bool", srcBool));
        }
        if (statusCode != null) {
            filters.add(objectMapper.createObjectNode().set("term",
                    objectMapper.createObjectNode().put("http.response.status_code", statusCode)));
        }
        if (sourceIp != null && !sourceIp.isBlank()) {
            String trimmedIp = sourceIp.trim();
            ObjectNode ipShould = objectMapper.createObjectNode();
            ArrayNode ipClauses = objectMapper.createArrayNode();
            ipClauses.add(objectMapper.createObjectNode().set("term",
                    objectMapper.createObjectNode().put("source.ip.keyword", trimmedIp)));
            ipClauses.add(objectMapper.createObjectNode().set("term",
                    objectMapper.createObjectNode().put("masked_ip.keyword", trimmedIp)));
            ipShould.set("should", ipClauses);
            ipShould.put("minimum_should_match", 1);
            filters.add(objectMapper.createObjectNode().set("bool", ipShould));
        }
        if (keyword != null && !keyword.isBlank()) {
            String kw = keyword.trim();
            ObjectNode kwBool = objectMapper.createObjectNode();
            ArrayNode kwShould = objectMapper.createArrayNode();
            kwShould.add(objectMapper.createObjectNode().set("match",
                    objectMapper.createObjectNode().put("message", kw)));
            kwShould.add(objectMapper.createObjectNode().set("match",
                    objectMapper.createObjectNode().put("url.path", kw)));
            kwShould.add(objectMapper.createObjectNode().set("wildcard",
                    objectMapper.createObjectNode().set("url.path.keyword",
                            objectMapper.createObjectNode().put("value", "*" + kw + "*").put("case_insensitive", true))));
            kwBool.set("should", kwShould);
            kwBool.put("minimum_should_match", 1);
            filters.add(objectMapper.createObjectNode().set("bool", kwBool));
        }

        if (filters.isEmpty()) {
            root.set("query", objectMapper.createObjectNode().set("match_all", objectMapper.createObjectNode()));
        } else {
            ObjectNode boolNode = objectMapper.createObjectNode();
            boolNode.set("filter", filters);
            root.set("query", objectMapper.createObjectNode().set("bool", boolNode));
        }

        ArrayNode sortArray = objectMapper.createArrayNode();
        String primarySortField = isDlqQuery ? "failed_at" : "@timestamp";
        sortArray.add(objectMapper.createObjectNode().set(primarySortField,
                objectMapper.createObjectNode().put("order", "desc").put("unmapped_type", "date").put("missing", "_last")));
        sortArray.add(objectMapper.createObjectNode().set("event.id.keyword",
                objectMapper.createObjectNode().put("order", "desc").put("unmapped_type", "keyword").put("missing", "_last")));
        root.set("sort", sortArray);

        if (searchAfter != null && !searchAfter.isBlank()) {
            try {
                byte[] decoded = Base64.getUrlDecoder().decode(searchAfter.trim());
                JsonNode cursorNode = objectMapper.readTree(decoded);
                if (!cursorNode.isArray()) {
                    throw new IllegalArgumentException("Invalid searchAfter cursor");
                }
                root.set("search_after", cursorNode);
            } catch (Exception e) {
                throw new IllegalArgumentException("Malformed searchAfter cursor");
            }
        }

        return root;
    }

    private Map<String, Object> parseFeedResponse(String body, int requestedSize) throws Exception {
        JsonNode root = objectMapper.readTree(body);
        JsonNode hitsObj = root.path("hits");
        long total = hitsObj.path("total").path("value").asLong(0L);
        JsonNode hitsArray = hitsObj.path("hits");

        List<Map<String, Object>> items = new ArrayList<>();
        JsonNode lastSort = null;

        for (JsonNode hit : hitsArray) {
            JsonNode src = hit.path("_source");
            String indexName = hit.path("_index").asText("");
            boolean isDlqDoc = "logs-dlq".equals(indexName);
            String eventId = textOrDefault(src.path("event").path("id"), hit.path("_id").asText(""));
            String tenant = textOrDefault(src.path("tenant_id"), "unknown");
            String timestamp = isDlqDoc
                    ? textOrDefault(src.path("failed_at"), src.path("@timestamp").asText(""))
                    : textOrDefault(src.path("@timestamp"), src.path("log_timestamp").asText(""));
            Integer statusCodeVal = extractStatusCode(src);
            String method = src.path("http").path("request").path("method").asText("");
            String path = textOrDefault(src.path("url").path("path"), src.path("url").path("original").asText(""));
            String sourceIpVal = textOrDefault(src.path("source").path("ip"), src.path("masked_ip").asText(""));
            String logSourceVal = isDlqDoc
                    ? "dlq"
                    : textOrDefault(src.path("log_type"), textOrDefault(src.path("log_source"), src.path("service").path("name").asText("")));
            String outcome = isDlqDoc ? "failure" : src.path("event").path("outcome").asText("");
            String message = isDlqDoc
                    ? textOrDefault(src.path("error_reason"), src.path("message").asText(""))
                    : src.path("message").asText("");
            boolean anomaly = isDlqDoc || isAnomalyRecord(statusCodeVal, outcome, message);

            Map<String, Object> item = new LinkedHashMap<>();
            item.put("id", eventId);
            item.put("index", indexName);
            item.put("tenant_id", tenant);
            item.put("timestamp", timestamp);
            item.put("status_code", statusCodeVal);
            item.put("method", method);
            item.put("path", path);
            item.put("source_ip", sourceIpVal);
            item.put("log_source", logSourceVal);
            item.put("outcome", outcome);
            item.put("message", message);
            item.put("is_anomaly", anomaly);
            item.put("raw", objectMapper.convertValue(src, Map.class));
            items.add(item);

            if (hit.has("sort") && hit.get("sort").isArray()) {
                lastSort = hit.get("sort");
            }
        }

        String nextCursor = null;
        if (items.size() == requestedSize && lastSort != null) {
            nextCursor = Base64.getUrlEncoder().withoutPadding()
                    .encodeToString(objectMapper.writeValueAsBytes(lastSort));
        }

        Map<String, Object> result = new LinkedHashMap<>();
        result.put("status", "success");
        result.put("total", total);
        result.put("count", items.size());
        result.put("nextCursor", nextCursor);
        result.put("items", items);
        return result;
    }

    private Integer extractStatusCode(JsonNode src) {
        JsonNode codeNode = src.path("http").path("response").path("status_code");
        if (codeNode.isNumber()) {
            return codeNode.asInt();
        }
        String strStatus = src.path("status").asText("");
        if (!strStatus.isBlank()) {
            try {
                return Integer.parseInt(strStatus.trim());
            } catch (NumberFormatException ignored) {
                return null;
            }
        }
        return null;
    }

    private boolean isAnomalyRecord(Integer statusCode, String outcome, String message) {
        if (statusCode != null && statusCode >= 400) {
            return true;
        }
        if ("failure".equalsIgnoreCase(outcome)) {
            return true;
        }
        String lower = message.toLowerCase(Locale.ROOT);
        return lower.contains("403") || lower.contains("500") || lower.contains("sqli")
                || lower.contains("denied") || lower.contains("blocked");
    }

    private String textOrDefault(JsonNode node, String fallback) {
        String val = node.asText("");
        return val.isBlank() ? fallback : val;
    }

    private String normalizeBaseUrl(String url) {
        return url.endsWith("/") ? url.substring(0, url.length() - 1) : url;
    }

    private String classifyLogType(JsonNode node, String tenantId, String logTypeHeader) {
        if (logTypeHeader != null && !logTypeHeader.isBlank()) {
            String h = logTypeHeader.trim().toLowerCase(Locale.ROOT);
            if (h.equals("waf") || h.equals("fluent") || h.equals("cloudtrail")) {
                return h;
            }
        }
        String explicit = textOrDefault(node.path("log_type"), node.path("log_source").asText(""))
                .toLowerCase(Locale.ROOT);
        if (explicit.contains("waf") || explicit.contains("modsecurity")) {
            return "waf";
        }
        if (explicit.contains("cloudtrail") || explicit.contains("aws-ct")) {
            return "cloudtrail";
        }
        if (explicit.contains("fluent")) {
            return "fluent";
        }
        if (node.has("eventSource") || node.has("eventName") || node.has("awsRegion") || node.has("userIdentity")
                || tenantId.toLowerCase(Locale.ROOT).contains("cloudtrail")) {
            return "cloudtrail";
        }
        if (node.has("ruleId") || node.has("terminatingRuleId") || node.has("httpRequest")
                || (node.has("action") && ("BLOCK".equalsIgnoreCase(node.path("action").asText(""))
                || "ALLOW".equalsIgnoreCase(node.path("action").asText(""))))) {
            return "waf";
        }
        return "fluent";
    }

    private String validateLogSchema(JsonNode node, String logType) {
        String ts = extractTimestamp(node);
        if (ts.isBlank()) {
            return "Missing required field: @timestamp";
        }
        try {
            parseIsoTimestamp(ts);
        } catch (Exception e) {
            return "Invalid @timestamp format (expected ISO-8601): " + ts;
        }

        String bodyTenant = node.path("tenant_id").asText("");
        if (bodyTenant.isBlank()) {
            return "Missing required field: tenant_id";
        }

        String eventId = extractEventId(node);
        if (eventId.isBlank()) {
            return "Missing required field: event.id";
        }

        if ("cloudtrail".equals(logType)) {
            if (!node.has("eventSource") && !node.has("eventName") && !node.has("message")) {
                return "Invalid cloudtrail schema: missing eventSource/eventName/message";
            }
        } else if ("waf".equals(logType)) {
            if (!node.has("http") && !node.has("action") && !node.has("ruleId") && !node.has("message")) {
                return "Invalid waf schema: missing http/action/ruleId/message";
            }
        } else {
            if (!node.has("message") && !node.has("log") && !node.has("http") && !node.has("service")) {
                return "Invalid fluent schema: missing message/log/http/service";
            }
        }
        return null;
    }

    private void parseIsoTimestamp(String ts) {
        try {
            Instant.parse(ts);
        } catch (Exception ignored) {
            OffsetDateTime.parse(ts);
        }
    }

    private String extractTimestamp(JsonNode node) {
        String ts = node.path("@timestamp").asText("");
        if (!ts.isBlank()) return ts;
        ts = node.path("eventTime").asText("");
        if (!ts.isBlank()) return ts;
        return node.path("log_timestamp").asText("");
    }

    private String extractEventId(JsonNode node) {
        String eventId = node.path("event").path("id").asText("");
        if (!eventId.isBlank()) return eventId;
        return node.path("eventID").asText("");
    }

    private ObjectNode normalizeLog(ObjectNode source, String tenantId, String logType, String eventId) {
        ObjectNode normalized = source.deepCopy();
        normalized.put("@timestamp", extractTimestamp(source));
        normalized.put("tenant_id", tenantId);
        normalized.put("log_type", logType);
        if (normalized.path("log_source").asText("").isBlank()) {
            String defaultSource = switch (logType) {
                case "waf" -> "modsecurity-waf";
                case "cloudtrail" -> "aws-cloudtrail";
                default -> "fluent-bit";
            };
            normalized.put("log_source", defaultSource);
        }
        ObjectNode eventNode = normalized.has("event") && normalized.get("event").isObject()
                ? (ObjectNode) normalized.get("event")
                : objectMapper.createObjectNode();
        eventNode.put("id", eventId);
        normalized.set("event", eventNode);
        return normalized;
    }

    private String sanitizeIndexPart(String val) {
        return val.toLowerCase(Locale.ROOT).replaceAll("[^a-z0-9_-]", "-");
    }

    private record OpenSearchIndexResult(boolean success, int statusCode, String errorReason) {}

    private OpenSearchIndexResult indexToOpenSearch(String indexName, String eventId, String rawJsonLine) {
        try {
            String baseUrl = normalizeBaseUrl(opensearchUrl);
            String encodedIndex = URLEncoder.encode(indexName, StandardCharsets.UTF_8);
            String encodedEventId = URLEncoder.encode(eventId, StandardCharsets.UTF_8);
            String targetUrl = baseUrl + "/" + encodedIndex + "/_doc/" + encodedEventId;

            HttpRequest request = HttpRequest.newBuilder()
                    .uri(URI.create(targetUrl))
                    .timeout(Duration.ofSeconds(3))
                    .header("Content-Type", "application/json")
                    .PUT(HttpRequest.BodyPublishers.ofString(rawJsonLine, StandardCharsets.UTF_8))
                    .build();

            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString());
            if (response.statusCode() >= 300) {
                String bodySnippet = response.body() != null && response.body().length() > 300
                        ? response.body().substring(0, 300) : response.body();
                return new OpenSearchIndexResult(false, response.statusCode(),
                        "OpenSearch mapping/indexing error (" + response.statusCode() + "): " + bodySnippet);
            }
            return new OpenSearchIndexResult(true, response.statusCode(), null);
        } catch (Exception e) {
            return new OpenSearchIndexResult(false, 503, "OpenSearch unreachable: " + e.getMessage());
        }
    }

    private void isolateToDlq(String tenantId, String logType, String rawLine, String errorReason, String eventId) {
        try {
            String docId = (eventId != null && !eventId.isBlank()) ? eventId : "dlq-" + UUID.randomUUID();
            ObjectNode dlqDoc = objectMapper.createObjectNode();
            dlqDoc.put("tenant_id", tenantId);
            dlqDoc.put("log_type", logType);
            dlqDoc.put("log_source", "dlq");
            dlqDoc.put("kafka_topic", "zerolog.ingest.dlq");
            dlqDoc.put("error_reason", errorReason);
            dlqDoc.put("raw_payload", rawLine);
            dlqDoc.put("failed_at", Instant.now().toString());
            dlqDoc.put("message", "[DLQ] " + errorReason);
            ObjectNode eventNode = objectMapper.createObjectNode();
            eventNode.put("id", docId);
            eventNode.put("outcome", "failure");
            dlqDoc.set("event", eventNode);
            try {
                 JsonNode rawNode = objectMapper.readTree(rawLine);
                 if (rawNode != null && rawNode.has("pipeline") && rawNode.get("pipeline").isObject()) {
                     dlqDoc.set("pipeline", rawNode.get("pipeline").deepCopy());
                 }
            } catch (Exception ignored) {
             // 원본이 깨진 JSON인 경우 기존 trace 없이 DLQ 단계만 새로 기록
            }
            advancePipelineStage(dlqDoc, "DLQ", "ISOLATED", errorReason);
            String baseUrl = normalizeBaseUrl(opensearchUrl);
            String encodedDocId = URLEncoder.encode(docId, StandardCharsets.UTF_8);
            HttpRequest request = HttpRequest.newBuilder()
                    .uri(URI.create(baseUrl + "/logs-dlq/_doc/" + encodedDocId))
                    .timeout(Duration.ofSeconds(3))
                    .header("Content-Type", "application/json")
                    .PUT(HttpRequest.BodyPublishers.ofString(objectMapper.writeValueAsString(dlqDoc), StandardCharsets.UTF_8))
                    .build();

            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString());
            if (response.statusCode() >= 300) {
                log.warn("[DLQ] Failed to write to logs-dlq status={} body={}", response.statusCode(), response.body());
            }
        } catch (Exception e) {
            log.warn("[DLQ] Failed to isolate log to logs-dlq: {}", e.getMessage());
        }
    }

    private boolean isValidTenantToken(String tenantId, String authHeader) {
        if (authHeader == null || !authHeader.startsWith("Bearer ")) return false;
        String token = authHeader.substring(7).trim();
        for (String pair : configuredTokens.split(",")) {
            String[] kv = pair.split("=", 2);
            if (kv.length == 2 && kv[0].trim().equals(tenantId) && kv[1].trim().equals(token)) {
                return true;
            }
        }
        return false;
    }

    private void advancePipelineStage(ObjectNode target, String stage, String status, String detail) {
        String nowIso = Instant.now().toString();
        ObjectNode pipeline = target.has("pipeline") && target.get("pipeline").isObject()
            ? (ObjectNode) target.get("pipeline")
            : objectMapper.createObjectNode();

    ArrayNode trace = pipeline.has("trace") && pipeline.get("trace").isArray()
            ? (ArrayNode) pipeline.get("trace")
            : objectMapper.createArrayNode();

    ObjectNode entry = objectMapper.createObjectNode();
    entry.put("stage", stage);
    entry.put("status", status);
    entry.put("component", "zerolog-control-plane");
    entry.put("ts", nowIso);
    if (detail != null && !detail.isBlank()) {
        entry.put("detail", detail);
    }

    trace.add(entry);
    pipeline.put("current_stage", stage);
    pipeline.put("status", status);
    pipeline.put("updated_by", "zerolog-control-plane");
    pipeline.put("updated_at", nowIso);
    pipeline.set("trace", trace);
    target.set("pipeline", pipeline);
    }


}
