import axios from 'axios'
import { useAuthStore } from '../store/useAuthStore'

export interface NonceResponse {
  status: string
  nonce: string
  ttl_seconds: number
  tenant_id: string
}

export interface EphemeralQueryResult {
  status: string
  ephemeral_nonce_consumed: boolean
  tenant_id: string
  target_index: string
  masked_prompt: string
  tokens_anonymized_count?: number;
  generated_dsl: Record<string, unknown>
  audit_sha256: string
  hits: Array<Record<string, unknown>>
  total: number
}

// 1. 단기 일회용 Nonce 티켓 발급 요청 (Spring Boot 8080 or Nginx proxy)
export async function requestEphemeralNonce(): Promise<string> {
  const { tenantId, actorId, setActiveNonce } = useAuthStore.getState()

  const response = await axios.post<NonceResponse>(
    '/api/v1/auth/nonce',
    {},
    {
      headers: {
        'X-Tenant-ID': tenantId,
        'X-Actor-ID': actorId
      }
    }
  )

  const nonce = response.data.nonce
  setActiveNonce(nonce)
  return nonce
}

// 2. 무저장 패스스루 자연어 질의 실행 (FastAPI 8000 or Nginx proxy)
export async function executeZeroLogQuery(prompt: string, nonce: string): Promise<EphemeralQueryResult> {
  const { consumeNonce, llmProvider, llmApiKey, llmModel } = useAuthStore.getState()

  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    'X-Query-Nonce': nonce,
    'X-LLM-Provider': llmProvider
  }

  if (llmApiKey && llmApiKey.trim()) {
    headers['X-LLM-API-Key'] = llmApiKey.trim()
  }

  if (llmModel && llmModel.trim()) {
    headers['X-LLM-Model'] = llmModel.trim()
  }

  try {
    const response = await axios.post<EphemeralQueryResult>(
      '/api/v1/ai/ephemeral-query',
      { prompt },
      { headers }
    )

    consumeNonce(nonce)
    return response.data
  } catch (error) {
    consumeNonce(nonce)
    throw error
  }
}

export interface LogFeedItem {
  id: string
  index: string
  tenant_id: string
  timestamp: string
  status_code: number | null
  method: string
  path: string
  source_ip: string
  log_source: string
  outcome: string
  message: string
  is_anomaly: boolean
  raw: Record<string, unknown>
}

export interface LogFeedResponse {
  status: string
  total: number
  count: number
  nextCursor: string | null
  items: LogFeedItem[]
}

export interface LogFeedParams {
  anomalyOnly?: boolean
  tenantId?: string
  logSource?: string
  statusCode?: string
  sourceIp?: string
  keyword?: string
  size?: number
  searchAfter?: string | null
}

// 3. OpenSearch 직접 조회 (AI/Nonce 없이 이상 탐지 로그 피드 조회)
export async function fetchLogFeed(params: LogFeedParams): Promise<LogFeedResponse> {
  const query: Record<string, string | number | boolean> = {
    anomalyOnly: params.anomalyOnly ?? true,
    size: params.size ?? 200
  }

  if (params.tenantId && params.tenantId.trim()) query.tenantId = params.tenantId.trim()
  if (params.logSource && params.logSource.trim()) query.logSource = params.logSource.trim()
  if (params.statusCode && params.statusCode.trim()) query.statusCode = Number(params.statusCode.trim())
  if (params.sourceIp && params.sourceIp.trim()) query.sourceIp = params.sourceIp.trim()
  if (params.keyword && params.keyword.trim()) query.keyword = params.keyword.trim()
  if (params.searchAfter) query.searchAfter = params.searchAfter

  const response = await axios.get<LogFeedResponse>('/api/v1/logs/feed', { params: query })
  return response.data
}

export interface PipelineKafkaTopic {
  topic: string
  status: string
  partitions: number
  lag: number
}

export interface PipelineOpenSearchIndex {
  name: string
  docs_count: number
  store_bytes: number
  is_dlq: boolean
}

export interface PipelineValkeyKey {
  key: string
  prefix: string
  value_summary: string
  ttl_seconds: number
}

export interface PipelineStatusResponse {
  status: string
  timestamp: string
  kafka: {
    mode: string
    status: string
    bootstrap_servers: string | null
    topics: PipelineKafkaTopic[]
  }
  opensearch: {
    status: string
    total_docs: number
    dlq_docs: number
    latest_ingested_at: string | null
    latest_dlq_at: string | null
    indices: PipelineOpenSearchIndex[]
  }
  postgresql: {
    status: string
    total_rows: number
    tables: Record<string, number>
  }
  valkey: {
    status: string
    total_keys: number
    prefix_counts: Record<string, number>
    groups: Record<string, PipelineValkeyKey[]>
    keys: PipelineValkeyKey[]
  }
}

export async function fetchPipelineStatus(): Promise<PipelineStatusResponse> {
  const response = await axios.get<PipelineStatusResponse>('/api/v1/system/pipeline-status')
  return response.data
}

export async function deleteValkeyCache(params: { key?: string; prefix?: string }): Promise<{ status: string; deleted_count: number }> {
  const response = await axios.delete<{ status: string; deleted_count: number }>('/api/v1/system/cache', { params })
  return response.data
}

export async function upsertValkeyCache(payload: { key: string; value: string; ttlSeconds?: number }): Promise<{ status: string; key: string; ttl_seconds: number }> {
  const response = await axios.post<{ status: string; key: string; ttl_seconds: number }>('/api/v1/system/cache', payload)
  return response.data
}
export interface SampleIngestResponse {
  status: string
  tenant_id: string
  pipeline_mode: string
  ingested_count: number
  deduplicated_count: number
  dlq_count: number
  type_counts: Record<string, number>
}

// 4. 저지연 파이프라인 식별 검증용 샘플 5종(WAF·Fluent·CloudTrail·DLQ·정상) 일괄 수집
export async function ingestSampleLogBatch(): Promise<SampleIngestResponse> {
  const tag = Date.now()
  const now = new Date().toISOString()
  const lines = [
    JSON.stringify({
      '@timestamp': now,
      tenant_id: 'juice-shop',
      log_type: 'waf',
      status: 200,
      severity: 2,
      is_anomaly: false,
      event: { id: `ui-waf-ok-${tag}`, action: 'ALLOW' },
      source: { ip: '198.51.100.12' },
      url: { path: '/api/v1/products' },
      message: '[WAF 정상] 상품 카탈로그 정상 조회 GET /api/v1/products',
      cef_raw: `CEF:0|ZeroLog|NiFi-Normalizer|2.13.0|WAF-200|Normal HTTP|2|src=198.51.100.12 act=ALLOW status=200 logType=waf`
    }),
    JSON.stringify({
      '@timestamp': now,
      tenant_id: 'juice-shop',
      log_type: 'waf',
      status: 403,
      severity: 8,
      is_anomaly: true,
      event: { id: `ui-waf-blk-${tag}`, action: 'BLOCK' },
      source: { ip: '203.0.113.55' },
      url: { path: '/rest/user/login' },
      message: '[WAF 이상] SQL Injection 공격 차단 (AWSManagedRulesSQLiRuleSet)',
      cef_raw: `CEF:0|ZeroLog|NiFi-Normalizer|2.13.0|WAF-403|SQLi Blocked|8|src=203.0.113.55 act=BLOCK status=403 logType=waf`
    }),
    JSON.stringify({
      '@timestamp': now,
      tenant_id: 'juice-shop',
      log_type: 'fluent',
      status: 200,
      severity: 1,
      is_anomaly: false,
      event: { id: `ui-flt-ok-${tag}`, action: 'PASS' },
      source: { ip: '10.10.24.11' },
      url: { path: '/actuator/health' },
      message: '[Fluent 정상] 컨테이너 런타임 정상 헬스체크 로그',
      cef_raw: `CEF:0|ZeroLog|NiFi-Normalizer|2.13.0|FL-200|Runtime Health OK|1|src=10.10.24.11 act=PASS status=200 logType=fluent`
    }),
    JSON.stringify({
      '@timestamp': now,
      tenant_id: 'juice-shop',
      log_type: 'fluent',
      status: 403,
      severity: 9,
      is_anomaly: true,
      event: { id: `ui-flt-blk-${tag}`, action: 'blocked' },
      source: { ip: '10.10.24.99' },
      url: { path: '/bin/sh' },
      message: '[Fluent 이상] 비인가 셸 프로세스 실행 차단 (CVE-2024-3094)',
      cef_raw: `CEF:0|ZeroLog|NiFi-Normalizer|2.13.0|FL-403|Shell Exec Blocked|9|src=10.10.24.99 act=blocked status=403 logType=fluent`
    }),
    JSON.stringify({
      '@timestamp': now,
      tenant_id: 'juice-shop',
      log_type: 'cloudtrail',
      status: 200,
      severity: 2,
      is_anomaly: false,
      event: { id: `ui-ct-ok-${tag}`, action: 'DescribeInstances' },
      source: { ip: '172.16.10.8' },
      url: { path: 'ec2.amazonaws.com' },
      message: '[CloudTrail 정상] EC2 인벤토리 조회 API 성공 (ec2:DescribeInstances)',
      cef_raw: `CEF:0|ZeroLog|NiFi-Normalizer|2.13.0|CT-200|DescribeInstances|2|src=172.16.10.8 act=DescribeInstances status=200 logType=cloudtrail`
    }),
    JSON.stringify({
      '@timestamp': now,
      tenant_id: 'juice-shop',
      log_type: 'cloudtrail',
      status: 403,
      severity: 9,
      is_anomaly: true,
      event: { id: `ui-ct-blk-${tag}`, action: 'CreateAccessKey' },
      source: { ip: '203.0.113.77' },
      url: { path: 'iam.amazonaws.com' },
      message: '[CloudTrail 이상] 비인가 IAM 액세스 키 생성 거부 (AccessDenied)',
      cef_raw: `CEF:0|ZeroLog|NiFi-Normalizer|2.13.0|CT-403|CreateAccessKey Denied|9|src=203.0.113.77 act=CreateAccessKey status=403 logType=cloudtrail`
    }),
    `{"@timestamp":"${now}","tenant_id":"juice-shop","log_type":"dlq","broken_json":`
  ].join('\n')

  const response = await axios.post<SampleIngestResponse>('/api/v1/logs', lines, {
    headers: {
      'Content-Type': 'application/x-ndjson',
      'X-Tenant-ID': 'juice-shop',
      Authorization: 'Bearer zl_live_juiceshop_ingest_token_2026'
    }
  })
  return response.data
}
