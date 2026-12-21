import { useAuthStore } from '../store/useAuthStore';

export interface DetectionRule {
  ruleId: string;
  ruleName: string;
  logType: string;
  conditionExpr: string;
  thresholdCount: number;
  windowSeconds: number;
  mlScoreMin: number;
  severity: 'LOW' | 'MEDIUM' | 'HIGH' | 'CRITICAL' | string;
  enabled: boolean;
  updatedAt: string;
}

export interface SocAlert {
  alertId: number;
  alertUuid: string;
  ruleId: string | null;
  tenantId: string;
  logType: string;
  srcIp: string;
  targetPath: string | null;
  severity: string;
  mlScore: number | null;
  eventCount: number;
  status: 'OPEN' | 'ACK' | 'RESOLVED' | 'FALSE_POSITIVE' | string;
  summary: string;
  cefRaw: string | null;
  detectedAt: string;
  resolvedAt: string | null;
}

export interface SocAuditLog {
  auditId: number;
  actor: string;
  actionType: string;
  targetId: string;
  detail: string;
  createdAt: string;
}

async function authorizedFetch(url: string, init?: RequestInit): Promise<Response> {
  let state = useAuthStore.getState();
  if (!state.accessToken && state.refreshToken) {
    await state.restoreSession();
    state = useAuthStore.getState();
  }

  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
    ...(init?.headers as Record<string, string>),
    ...(state.accessToken ? { Authorization: `Bearer ${state.accessToken}` } : {}),
  };

  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      return await fetch(url, { ...init, headers });
    } catch {
      if (attempt === 0) {
        await new Promise((r) => setTimeout(r, 150));
        continue;
      }
    }
  }
  throw new Error('Control-Plane(:8080) 통신이 일시 지연되었습니다. 새로고침을 눌러주세요.');
}

export async function fetchSocRules(): Promise<DetectionRule[]> {
  const res = await authorizedFetch('/api/v1/soc/rules');
  if (!res.ok) throw new Error(`룰 조회 실패: HTTP ${res.status}`);
  return res.json();
}

export async function toggleAdminSocRule(ruleId: string): Promise<DetectionRule> {
  const res = await authorizedFetch(`/api/admin/soc/rules/${encodeURIComponent(ruleId)}/toggle`, {
    method: 'PATCH',
  });
  if (!res.ok) throw new Error(`룰 상태 변경 실패: HTTP ${res.status}`);
  return res.json();
}

export async function fetchSocAlerts(status = 'ALL'): Promise<SocAlert[]> {
  const q = status && status !== 'ALL' ? `?status=${encodeURIComponent(status)}` : '';
  const res = await authorizedFetch(`/api/v1/soc/alerts${q}`);
  if (!res.ok) throw new Error(`알람 조회 실패: HTTP ${res.status}`);
  return res.json();
}

export async function updateSocAlertStatus(alertId: number, status: string): Promise<SocAlert> {
  const res = await authorizedFetch(`/api/v1/soc/alerts/${alertId}/status`, {
    method: 'PATCH',
    body: JSON.stringify({ status }),
  });
  if (!res.ok) throw new Error(`알람 상태 업데이트 실패: HTTP ${res.status}`);
  return res.json();
}

export async function fetchSocAuditLogs(): Promise<SocAuditLog[]> {
  const res = await authorizedFetch('/api/v1/soc/audit');
  if (!res.ok) throw new Error(`감사 로그 조회 실패: HTTP ${res.status}`);
  return res.json();
}

export async function createTestSocAlert(): Promise<SocAlert> {
  const { tenantId } = useAuthStore.getState();
  const res = await authorizedFetch('/api/v1/soc/alerts', {
    method: 'POST',
    body: JSON.stringify({
      ruleId: 'RULE-WAF-001',
      tenantId: tenantId || 'juice-shop',
      logType: 'waf',
      srcIp: '203.0.113.55',
      targetPath: '/rest/user/login',
      severity: 'HIGH',
      mlScore: 0.92,
      eventCount: 5,
      summary: 'WAF 403 SQLi 반복 차단 탐지 (PostgreSQL 관제 파이프라인 검증)',
      cefRaw: 'CEF:0|ZeroLog|NiFi-Normalizer|2.13.0|WAF-403|AWS WAF Blocked Request|8|src=203.0.113.55 act=BLOCK status=403',
    }),
  });
  if (!res.ok) throw new Error(`테스트 알람 생성 실패: HTTP ${res.status}`);
  return res.json();
}
