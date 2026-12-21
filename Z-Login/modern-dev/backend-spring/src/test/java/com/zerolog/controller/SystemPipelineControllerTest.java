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
import org.springframework.data.redis.connection.DataType;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.servlet.MockMvc;

import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Set;
import java.util.concurrent.TimeUnit;

import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@WebMvcTest(SystemPipelineController.class)
@AutoConfigureMockMvc(addFilters = false)
class SystemPipelineControllerTest {

    private static HttpServer mockOpenSearch;

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private StringRedisTemplate redisTemplate;

    @MockBean
    private JdbcTemplate jdbcTemplate;

    @MockBean
    private JwtTokenProvider tokenProvider;

    @BeforeAll
    static void startMockOpenSearch() throws Exception {
        mockOpenSearch = HttpServer.create(new InetSocketAddress(0), 0);
        mockOpenSearch.createContext("/_cat/indices/", exchange -> {
            String resp = """
                [
                  {"index": "logs-juice-shop", "docs.count": "137", "store.size": "102400"},
                  {"index": "logs-dlq", "docs.count": "2", "store.size": "4096"}
                ]
                """;
            byte[] bytes = resp.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, bytes.length);
            try (OutputStream os = exchange.getResponseBody()) {
                os.write(bytes);
            }
        });
        mockOpenSearch.createContext("/", exchange -> {
            String resp = """
                {"hits":{"hits":[{"_source":{"@timestamp":"2026-12-03T01:00:00Z","failed_at":"2026-12-03T01:01:00Z"}}]}}
                """;
            byte[] bytes = resp.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, bytes.length);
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
    @DisplayName("GET /api/v1/system/pipeline-status 4대 저장소 상태 통합 반환")
    void testPipelineStatus() throws Exception {
        when(jdbcTemplate.queryForObject(anyString(), eq(Long.class))).thenReturn(15L);

        @SuppressWarnings("unchecked")
        ValueOperations<String, String> valueOps = mock(ValueOperations.class);
        when(redisTemplate.keys("*")).thenReturn(Set.of("ingest:dedup:juice-shop:evt-1", "cache:waf:rule1"));
        when(redisTemplate.type(anyString())).thenReturn(DataType.STRING);
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get(anyString())).thenReturn("1");
        when(redisTemplate.getExpire(anyString(), eq(TimeUnit.SECONDS))).thenReturn(120L);

        mockMvc.perform(get("/api/v1/system/pipeline-status"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("success"))
                .andExpect(jsonPath("$.kafka.mode").value("KAFKA_PIPELINE"))
                .andExpect(jsonPath("$.opensearch.total_docs").value(137))
                .andExpect(jsonPath("$.opensearch.dlq_docs").value(2))
                .andExpect(jsonPath("$.postgresql.tables.audit_logs").value(15))
                .andExpect(jsonPath("$.valkey.total_keys").value(2));
    }

    @Test
    @DisplayName("POST & DELETE /api/v1/system/cache 캐시 등록 및 프리픽스 삭제")
    void testCacheUpsertAndDelete() throws Exception {
        @SuppressWarnings("unchecked")
        ValueOperations<String, String> valueOps = mock(ValueOperations.class);
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(redisTemplate.getExpire("cache:test", TimeUnit.SECONDS)).thenReturn(300L);
        when(redisTemplate.keys("cache:*")).thenReturn(Set.of("cache:test"));
        when(redisTemplate.delete(Set.of("cache:test"))).thenReturn(1L);

        mockMvc.perform(post("/api/v1/system/cache")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"key\":\"cache:test\",\"value\":\"enabled\",\"ttlSeconds\":300}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("saved"))
                .andExpect(jsonPath("$.key").value("cache:test"));

        mockMvc.perform(delete("/api/v1/system/cache").param("prefix", "cache:"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("deleted"))
                .andExpect(jsonPath("$.deleted_count").value(1));
    }
}
