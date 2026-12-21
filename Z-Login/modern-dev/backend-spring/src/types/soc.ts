export type Role = 'ADMIN' | 'ANALYST' | 'VIEWER';
export type Severity = 'CRITICAL' | 'HIGH' | 'MEDIUM' | 'LOW';
export type AlertStatus = 'NEW' | 'IN_PROGRESS' | 'RESOLVED';
export type Verdict = 'TRUE_POSITIVE' | 'FALSE_POSITIVE' | 'BENIGN';

export interface AuthSession {
  accessToken: string;
  refreshToken?: string;
  username: string;
  role: Role;
  permissions: string[];
}

export interface PipelineStatus {
  nifi: string;
  kafka: { status: string; mode: string };
  redis: string;
  postgresql: string;
  opensearch: string;
}

export interface AlertItem {
  id: string;
  ruleId: string;
  title: string;
  severity: Severity;
  status: AlertStatus;
  mlScore: number; // G-36 정탐 확률 (0.0 ~ 1.0)
  sourceIp: string;
  logType: 'WAF' | 'CLOUDTRAIL';
  timestamp: string;
  assignee?: string;
  evidence: string;
  verdict?: Verdict;
  memo?: string;
  rawEvent: Record<string, unknown>;
}

export interface EventLogItem {
  eventId: string;
  timestamp: string;
  logType: 'WAF' | 'CLOUDTRAIL';
  sourceIp: string;
  action: string;
  status: number;
  summary: string;
  raw?: Record<string, unknown>; // G-08b 목록 제외, G-09 단건 상세 조회 시 로드
}
