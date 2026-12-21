package com.zerolog.controller;

import com.sun.net.httpserver.HttpServer;
import com.zerolog.auth.security.JwtTokenProvider;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.servlet.MockMvc;

import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@WebMvcTest(LogController.class)
@AutoConfigureMockMvc(addFilters = false)
class LogControllerTest {

    private static HttpServer mockOpenSearch;
    private static final AtomicReference<String> lastQueryBody = new AtomicReference<>("");
    private static final AtomicReference<String> lastSearchPath = new AtomicReference<>("");
    private static final AtomicInteger dlqPutCount = new AtomicInteger(0);

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private StringRedisTemplate redisTemplate;

    @MockBean
    private JwtTokenProvider tokenProvider;

    @BeforeAll
    static void startMockOpenSearch() throws Exception {
        mockOpenSearch = HttpServer.create(new InetSocketAddress(0), 0);
        mockOpenSearch.createContext("/", exchange -> {
            String path = exchange.getRequestURI().getPath();
            byte[] reqBytes = exchange.getRequestBody().readAllBytes();
            String body = new String(reqBytes, StandardCharsets.UTF_8);

            if (path.endsWith("/_search")) {
                lastSearchPath.set(path);
                lastQueryBody.set(body);
                String resp = path.startsWith("/logs-dlq/")
                        ? """
                          {
                            "hits": {
                              "total": {"value": 1, "relation": "eq"},
                              "hits": [
                                {
                                  "_index": "logs-dlq",
                                  "_id": "dlq-001",
                                  "sort": [1733125900000, "dlq-001"],
                                  "_source": {
                                    "failed_at": "2026-12-03T01:00:00Z",
                                    "tenant_id": "juice-shop",
                                    "log_type": "waf",
                                    "log_source": "dlq",
                                    "error_reason": "Malformed JSON payload",
                                    "raw_payload": "{broken",
                                    "event": {"id": "dlq-001", "outcome": "failure"}
                                  }
                                }
                              ]
                            }
                          }
                          """
                        : """
                          {
                            "hits": {
                              "total": {"value": 1, "relation": "eq"},
                              "hits": [
                                {
                                  "_index": "logs-juice-shop",
                                  "_id": "evt-001",
                                  "sort": [1733125863000, "evt-001"],
                                  "_source": {
                                    "@timestamp": "2026-12-02T07:51:03Z",
                                    "tenant_id": "juice-shop",
                                    "log_source": "modsecurity-waf",
                                    "source": {"ip": "198.51.100.10"},
                                    "http": {
                                      "request": {"method": "POST"},
                                      "response": {"status_code": 403}
                                    },
                                    "url": {"path": "/rest/user/login"},
                                    "event": {"id": "evt-001", "outcome": "failure"},
                                    "message": "SQLi blocked on /rest/user/login"
                                  }
                                }
                              ]
                            }
                          }
                          """;
                byte[] bytes = resp.getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().add("Content-Type", "application/json");
                exchange.sendResponseHeaders(200, bytes.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(bytes);
                }
                return;
            }

            if (path.startsWith("/logs-dlq/_doc/")) {
                dlqPutCount.incrementAndGet();
                byte[] bytes = "{\"result\":\"created\"}".getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().add("Content-Type", "application/json");
                exchange.sendResponseHeaders(201, bytes.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(bytes);
                }
                return;
            }

            if (path.contains("conflict")) {
                byte[] bytes = "{\"error\":{\"type\":\"mapper_parsing_exception\"}}".getBytes(StandardCharsets.UTF_8);
                exchange.getResponseHeaders().add("Content-Type", "application/json");
                exchange.sendResponseHeaders(400, bytes.length);
                try (OutputStream os = exchange.getResponseBody()) {
                    os.write(bytes);
                }
                return;
            }

            byte[] bytes = "{\"result\":\"created\"}".getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.sendResponseHeaders(201, bytes.length);
            try (OutputStream os = exchange.getResponseBody()) {
                os.write(bytes);
            }
        });
        mockOpenSearch.start();
    }

    @AfterAll
    static void stopMockOpenSearch() {
        if (mockOpenSearch != null) {
            mockOpenSearch.stop(0);
        }
    }

    @DynamicPropertySource
    static void registerProps(DynamicPropertyRegistry registry) {
        registry.add("OPENSEARCH_URL", () -> "http://localhost:" + mockOpenSearch.getAddress().getPort());
    }

    @Test
    @DisplayName("GET /api/v1/logs/feed 기본 이상 탐지 필터 및 ECS 파싱 검증")
    void testGetLogFeedSuccess() throws Exception {
        mockMvc.perform(get("/api/v1/logs/feed")
                        .param("anomalyOnly", "true")
                        .param("tenantId", "juice-shop")
                        .param("statusCode", "403")
                        .param("keyword", "/rest/user/login")
                        .param("size", "1"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("success"))
                .andExpect(jsonPath("$.total").value(1))
                .andExpect(jsonPath("$.count").value(1))
                .andExpect(jsonPath("$.nextCursor").isString())
                .andExpect(jsonPath("$.items[0].id").value("evt-001"))
                .andExpect(jsonPath("$.items[0].status_code").value(403))
                .andExpect(jsonPath("$.items[0].source_ip").value("198.51.100.10"))
                .andExpect(jsonPath("$.items[0].path").value("/rest/user/login"))
                .andExpect(jsonPath("$.items[0].is_anomaly").value(true));

        assertThat(lastSearchPath.get()).isEqualTo("/logs-*,-logs-dlq/_search");
        assertThat(lastQueryBody.get()).contains("\"tenant_id.keyword\":\"juice-shop\"");
        assertThat(lastQueryBody.get()).contains("\"http.response.status_code\":403");
    }

    @Test
    @DisplayName("GET /api/v1/logs/feed DLQ 필터 시 logs-dlq failed_at 내림차순 조회")
    void testGetDlqFeedSuccess() throws Exception {
        mockMvc.perform(get("/api/v1/logs/feed")
                        .param("logSource", "dlq")
                        .param("anomalyOnly", "true")
                        .param("size", "10"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.items[0].index").value("logs-dlq"))
                .andExpect(jsonPath("$.items[0].log_source").value("dlq"))
                .andExpect(jsonPath("$.items[0].is_anomaly").value(true));

        assertThat(lastSearchPath.get()).isEqualTo("/logs-dlq/_search");
        assertThat(lastQueryBody.get()).contains("\"failed_at\":{\"order\":\"desc\",\"unmapped_type\":\"date\"");
    }

    @Test
    @DisplayName("POST /api/v1/logs 3대 로그 정상 적재 및 비정상/매핑충돌 로그 DLQ 격리")
    void testIngestThreeTypesAndDlqIsolation() throws Exception {
        dlqPutCount.set(0);
        @SuppressWarnings("unchecked")
        ValueOperations<String, String> valueOps = mock(ValueOperations.class);
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.setIfAbsent(anyString(), anyString(), any(Duration.class))).thenReturn(true);

        String ndjson = String.join("\n",
                "{\"@timestamp\":\"2026-12-03T01:00:00Z\",\"tenant_id\":\"juice-shop\",\"event\":{\"id\":\"waf-1\"},\"action\":\"BLOCK\",\"ruleId\":\"942100\",\"message\":\"WAF SQLi blocked\"}",
                "{\"@timestamp\":\"2026-12-03T01:00:01Z\",\"tenant_id\":\"juice-shop\",\"event\":{\"id\":\"fluent-1\"},\"message\":\"App container stdout error\"}",
                "{\"@timestamp\":\"2026-12-03T01:00:02Z\",\"tenant_id\":\"juice-shop\",\"event\":{\"id\":\"ct-1\"},\"eventSource\":\"iam.amazonaws.com\",\"eventName\":\"CreateAccessKey\"}",
                "{broken-json-payload",
                "{\"@timestamp\":\"2026-12-03T01:00:03Z\",\"tenant_id\":\"juice-shop\",\"event\":{\"id\":\"conflict-1\"},\"message\":\"OpenSearch mapping conflict\"}"
        );

        mockMvc.perform(post("/api/v1/logs")
                        .header("X-Tenant-ID", "juice-shop")
                        .header("Authorization", "Bearer zl_live_juiceshop_ingest_token_2026")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(ndjson))
                .andExpect(status().isAccepted())
                .andExpect(jsonPath("$.ingested_count").value(3))
                .andExpect(jsonPath("$.dlq_count").value(2))
                .andExpect(jsonPath("$.type_counts.waf").value(1))
                .andExpect(jsonPath("$.type_counts.fluent").value(1))
                .andExpect(jsonPath("$.type_counts.cloudtrail").value(1));

        assertThat(dlqPutCount.get()).isEqualTo(2);
    }

    @Test
    @DisplayName("잘못된 searchAfter 커서 전달 시 400 Bad Request 반환")
    void testInvalidSearchAfterCursor() throws Exception {
        mockMvc.perform(get("/api/v1/logs/feed")
                        .param("searchAfter", "!!!invalid-base64!!!"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.status").value("bad_request"));
    }
}
