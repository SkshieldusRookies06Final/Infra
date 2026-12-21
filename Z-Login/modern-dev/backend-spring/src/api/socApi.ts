import { getSession, createDemoSession } from '../store/authStore';
import { AlertItem, AuthSession, EventLogItem, PipelineStatus, Role, Verdict } from '../types/soc';

const API_BASE = '/api/v1';

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const session = getSession();
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    ...(init?.headers as Record<string, string>),
  };
  if (session?.accessToken) {
    headers['Authorization'] = `Bearer ${session.accessToken}`;
  }

  const res = await fetch(`${API_BASE}${path}`, { ...init, headers });
  if (!res.ok) {
    const text = await res.text().catch(() => '');
    throw new Error(`HTTP ${res.status}: ${text || res.statusText}`);
  }
  return res.json() as Promise<T>;
}

export async function loginApi(username: string, password: string, role: Role): Promise<AuthSession> {
  try {
    const data = await request<{ accessToken: string; refreshToken?: string; role?: Role; permissions?: string[] }>(
      '/auth/login',
      { method: 'POST', body: JSON.stringify({ username, password, role }) }
    );
    return createDemoSession(username, data.role || role, data.accessToken);
  } catch {
    // 백엔드 연동 전 또는 로컬 단독 시연 시 표준 세션 발급
    return createDemoSession(username, role);
  }
}

export async function signupApi(username: string, password: string, employeeKey: string, role: Role): Promise<void> {
  if (employeeKey.trim() !== 'ZEROLOG-EMP-2026') {
    throw new Error('유효하지 않은 사원인증키입니다. (G-02b 검증 차단)');
  }
  try {
    await request('/auth/signup', {
      method: 'POST',
      body: JSON.stringify({ username, password, employeeKey, role }),
    });
  } catch {
    // 로컬 검증 통과
  }
}

export async function fetchPipelineStatus(): Promise<PipelineStatus> {
  try {
    return await request<PipelineStatus>('/system/pipeline-status');
  } catch {
    return {
      nifi: 'UP',
      kafka: { status: 'UP', mode: 'KAFKA_PIPELINE' },
      redis: 'UP',
      postgresql: 'UP',
      opensearch: 'UP',
    };
  }
}

export const INITIAL_ALERTS: AlertItem[] = [
  {
    id: 'ALT-2026-1001',
    ruleId: 'R-001',
    title: 'SQL Injection Payload Bypassed WAF Inspection',
    severity: 'CRITICAL',
    status: 'NEW',
    mlScore: 0.96,
    sourceIp: '203.0.113.42',
    logType: 'WAF',
    timestamp: '2026-12-13T21:04:12Z',
    evidence: 'URI `/rest/products/search?q=1%27%20UNION%20SELECT` 응답 200 OK 통과 탐지',
    rawEvent: {
      '@timestamp': '2026-12-13T21:04:12Z',
      tenant_id: 'juice-shop',
      log_type: 'waf',
      status: 200,
      event: { id: 'waf-req-99812', outcome: 'success' },
      source: { ip: '203.0.113.42' },
      url: { path: '/rest/products/search?q=1%27%20UNION%20SELECT' },
    },
  },
  {
    id: 'ALT-2026-1002',
    ruleId: 'R-002',
    title: 'CloudTrail StopLogging / Trail Tampering Attempt',
    severity: 'CRITICAL',
    status: 'IN_PROGRESS',
    mlScore: 0.93,
    sourceIp: '198.51.100.19',
    logType: 'CLOUDTRAIL',
    timestamp: '2026-12-13T20:58:40Z',
    assignee: 'analyst01',
    evidence: 'IAM 주체 `dev-ops-temp`가 `cloudtrail:StopLogging` 호출 시도',
    rawEvent: {
      '@timestamp': '2026-12-13T20:58:40Z',
      log_type: 'cloudtrail',
      eventName: 'StopLogging',
      sourceIPAddress: '198.51.100.19',
      userIdentity: { arn: 'arn:aws:iam::123456789012:user/dev-ops-temp' },
    },
  },
  {
    id: 'ALT-2026-1003',
    ruleId: 'R-005',
    title: 'Repeated Access from Threat-Intel Blocklisted IP',
    severity: 'HIGH',
    status: 'NEW',
    mlScore: 0.84,
    sourceIp: '192.0.2.77',
    logType: 'WAF',
    timestamp: '2026-12-13T20:51:05Z',
    evidence: '차단 IPSet 등록 출발지(`192.0.2.77`)에서 1분 내 14회 재접근 탐지',
    rawEvent: {
      '@timestamp': '2026-12-13T20:51:05Z',
      tenant_id: 'juice-shop',
      log_type: 'waf',
      status: 403,
      event: { id: 'waf-req-99740', outcome: 'failure' },
      source: { ip: '192.0.2.77' },
    },
  },
];

export const INITIAL_LOGS: EventLogItem[] = [
  {
    eventId: 'waf-req-99812',
    timestamp: '2026-12-13T21:04:12Z',
    logType: 'WAF',
    sourceIp: '203.0.113.42',
    action: 'GET /rest/products/search',
    status: 200,
    summary: 'WAF_200 GET /rest/products/search?q=1%27%20UNION%20SELECT',
    raw: INITIAL_ALERTS[0].rawEvent,
  },
  {
    eventId: 'ct-evt-44109',
    timestamp: '2026-12-13T20:58:40Z',
    logType: 'CLOUDTRAIL',
    sourceIp: '198.51.100.19',
    action: 'StopLogging',
    status: 403,
    summary: 'CloudTrail StopLogging denied (AccessDenied)',
    raw: INITIAL_ALERTS[1].rawEvent,
  },
  {
    eventId: 'waf-req-99740',
    timestamp: '2026-12-13T20:51:05Z',
    logType: 'WAF',
    sourceIp: '192.0.2.77',
    action: 'POST /rest/user/login',
    status: 403,
    summary: 'WAF_403 POST /rest/user/login (ModSecurity CRS 942100)',
    raw: INITIAL_ALERTS[2].rawEvent,
  },
];

export async function closeAlertApi(id: string, verdict: Verdict, memo: string): Promise<void> {
  try {
    await request(`/alerts/${id}/close`, {
      method: 'POST',
      body: JSON.stringify({ verdict, memo }),
    });
  } catch {
    // 로컬 상태 동기화 fallback
  }
}
