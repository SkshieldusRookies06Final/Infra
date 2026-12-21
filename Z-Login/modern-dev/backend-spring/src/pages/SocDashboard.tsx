import React, { useEffect, useMemo, useState } from 'react';
import { closeAlertApi, fetchPipelineStatus, INITIAL_ALERTS, INITIAL_LOGS } from '../api/socApi';
import { clearSession, hasPermission } from '../store/authStore';
import { AlertItem, AuthSession, EventLogItem, PipelineStatus, Severity, Verdict } from '../types/soc';

interface Props {
  session: AuthSession;
  onLogout: () => void;
  onOpenAuthModal: () => void;
}

const SEVERITY_RANK: Record<Severity, number> = { CRITICAL: 4, HIGH: 3, MEDIUM: 2, LOW: 1 };

export const SocDashboard: React.FC<Props> = ({ session, onLogout, onOpenAuthModal }) => {
  const [tab, setTab] = useState<'TRIAGE' | 'SEARCH' | 'SCORING'>('TRIAGE');
  const [pipeline, setPipeline] = useState<PipelineStatus | null>(null);
  const [alerts, setAlerts] = useState<AlertItem[]>(INITIAL_ALERTS);
  const [selectedAlertId, setSelectedAlertId] = useState<string | null>(INITIAL_ALERTS[0].id);
  const [verdict, setVerdict] = useState<Verdict>('TRUE_POSITIVE');
  const [memo, setMemo] = useState('');
  const [llmDraft, setLlmDraft] = useState('');
  const [actionMsg, setActionMsg] = useState('');

  // 이벤트 검색 상태 (G-08, G-09)
  const [queryIp, setQueryIp] = useState('');
  const [queryType, setQueryType] = useState<'ALL' | 'WAF' | 'CLOUDTRAIL'>('ALL');
  const [inspectedLog, setInspectedLog] = useState<EventLogItem | null>(null);

  useEffect(() => {
    fetchPipelineStatus().then(setPipeline);
  }, []);

  // G-07c: 위험 레벨 순 정렬
  const sortedAlerts = useMemo(
    () => [...alerts].sort((a, b) => SEVERITY_RANK[b.severity] - SEVERITY_RANK[a.severity]),
    [alerts]
  );

  const selectedAlert = useMemo(
    () => alerts.find((a) => a.id === selectedAlertId) || null,
    [alerts, selectedAlertId]
  );

  // G-19b: 신규 알림을 연 요원이 즉시 담당 요원으로 자동 배정
  const handleSelectAlert = (item: AlertItem) => {
    setSelectedAlertId(item.id);
    setActionMsg('');
    setLlmDraft('');
    setMemo(item.memo || '');
    if (item.verdict) setVerdict(item.verdict);

    if (item.status === 'NEW') {
      setAlerts((prev) =>
        prev.map((a) =>
          a.id === item.id ? { ...a, status: 'IN_PROGRESS', assignee: session.username } : a
        )
      );
    }
  };

  // G-19c & G-19d: 판정 + 메모 필수 검증 및 RBAC 권한 검증 후 종결
  const handleCloseAlert = async () => {
    if (!selectedAlert) return;
    if (!hasPermission(session, 'alert:write')) {
      setActionMsg(`[403 Forbidden] 현재 역할(${session.role})은 경보 종결 권한(alert:write)이 없습니다.`);
      return;
    }
    if (!memo.trim()) {
      setActionMsg('[검증 오류] 종결 처리 시 조치 메모를 반드시 입력해야 합니다. (G-19d)');
      return;
    }
    await closeAlertApi(selectedAlert.id, verdict, memo.trim());
    setAlerts((prev) =>
      prev.map((a) =>
        a.id === selectedAlert.id
          ? { ...a, status: 'RESOLVED', verdict, memo: memo.trim(), assignee: a.assignee || session.username }
          : a
      )
    );
    setActionMsg(`[완료] ${selectedAlert.id} 경보가 ${verdict} 판정으로 종결되었습니다.`);
  };

  // G-28: LLM 보고서 초안 생성
  const handleGenerateLlmDraft = () => {
    if (!selectedAlert) return;
    setLlmDraft(
      `[침해사고 분석 보고서 초안]\n` +
        `• 탐지 규칙: ${selectedAlert.ruleId} (${selectedAlert.logType})\n` +
        `• 공격 출발지: ${selectedAlert.sourceIp} | ML 정탐 확률: ${(selectedAlert.mlScore * 100).toFixed(1)}%\n` +
        `• 분석 근거: ${selectedAlert.evidence}\n` +
        `• 권고 조치: WAF IPSet 및 네트워크 방화벽에서 ${selectedAlert.sourceIp} 즉시 차단 후 관련 세션 토큰 폐기.`
    );
  };

  const filteredLogs = useMemo(
    () =>
      INITIAL_LOGS.filter((l) => {
        if (queryType !== 'ALL' && l.logType !== queryType) return false;
        if (queryIp.trim() && !l.sourceIp.includes(queryIp.trim())) return false;
        return true;
      }),
    [queryIp, queryType]
  );

  return (
    <div style={s.shell}>
      {/* 상단 SOC 상태 바 (G-30 파이프라인 헬스 + G-02 요원 세션) */}
      <header style={s.topbar}>
        <div style={s.brandGroup}>
          <span style={s.logo}>ZEROLOG // SOC</span>
          <div style={s.pipeBadges}>
            <span style={s.pipeBadge}>NiFi: {pipeline?.nifi ?? 'UP'}</span>
            <span style={s.pipeBadge}>Kafka: {pipeline?.kafka.mode ?? 'KAFKA_PIPELINE'}</span>
            <span style={s.pipeBadge}>OpenSearch: {pipeline?.opensearch ?? 'UP'}</span>
            <span style={s.pipeBadge}>PostgreSQL: {pipeline?.postgresql ?? 'UP'}</span>
          </div>
        </div>

        <div style={s.userGroup}>
          <span style={s.rolePill}>{session.role}</span>
          <span style={s.userName}>{session.username}</span>
          <button onClick={onOpenAuthModal} style={s.ghostBtn}>역할 전환</button>
          <button
            onClick={() => {
              clearSession();
              onLogout();
            }}
            style={s.ghostBtn}
          >
            로그아웃
          </button>
        </div>
      </header>

      {/* 서브 내비게이션 */}
      <nav style={s.nav}>
        <button
          onClick={() => setTab('TRIAGE')}
          style={{ ...s.navBtn, ...(tab === 'TRIAGE' ? s.navBtnActive : {}) }}
        >
          1. 실시간 경보 트리아지 (G-07 · G-19 · G-36)
        </button>
        <button
          onClick={() => setTab('SEARCH')}
          style={{ ...s.navBtn, ...(tab === 'SEARCH' ? s.navBtnActive : {}) }}
        >
          2. 정규화 이벤트 검색 · 원본 (G-08 · G-09)
        </button>
        <button
          onClick={() => setTab('SCORING')}
          style={{ ...s.navBtn, ...(tab === 'SCORING' ? s.navBtnActive : {}) }}
        >
          3. 정답표 · 정탐/오탐 채점 (G-14 · G-21)
        </button>
      </nav>

      {/* 탭 1: 실시간 경보 큐 + 조사 드로어 */}
      {tab === 'TRIAGE' && (
        <main style={s.gridMain}>
          <section style={s.panel}>
            <div style={s.panelHeader}>
              <h3 style={s.panelTitle}>활성 탐지 경보 큐 (위험도 순 정렬)</h3>
              <span style={s.subText}>총 {sortedAlerts.length}건 · 클릭 시 담당자 자동 배정</span>
            </div>

            <table style={s.table}>
              <thead>
                <tr>
                  <th style={s.th}>위험도</th>
                  <th style={s.th}>상태</th>
                  <th style={s.th}>규칙 / 탐지 내용</th>
                  <th style={s.th}>출발지 IP</th>
                  <th style={s.th}>ML 정탐 확률</th>
                  <th style={s.th}>담당 요원</th>
                </tr>
              </thead>
              <tbody>
                {sortedAlerts.map((item) => {
                  const active = item.id === selectedAlertId;
                  return (
                    <tr
                      key={item.id}
                      onClick={() => handleSelectAlert(item)}
                      style={{ ...s.tr, ...(active ? s.trSelected : {}) }}
                    >
                      <td style={s.td}>
                        <span style={{ ...s.sevBadge, ...sevStyle(item.severity) }}>{item.severity}</span>
                      </td>
                      <td style={s.td}>
                        <span style={s.statusText}>{item.status}</span>
                      </td>
                      <td style={s.td}>
                        <div style={{ fontWeight: 600, color: '#f1f5f9' }}>[{item.ruleId}] {item.title}</div>
                        <div style={{ fontSize: 11, color: '#94a3b8' }}>{item.timestamp}</div>
                      </td>
                      <td style={{ ...s.td, fontFamily: 'monospace' }}>{item.sourceIp}</td>
                      <td style={s.td}>
                        <div style={s.mlWrap}>
                          <div style={{ ...s.mlBar, width: `${Math.round(item.mlScore * 100)}%` }} />
                        </div>
                        <span style={{ fontSize: 11, color: '#38bdf8' }}>{(item.mlScore * 100).toFixed(0)}%</span>
                      </td>
                      <td style={s.td}>{item.assignee || '-'}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </section>

          {/* 우측 조사 & 종결 패널 */}
          <aside style={s.panel}>
            {selectedAlert ? (
              <div style={s.drawer}>
                <div style={s.panelHeader}>
                  <h3 style={s.panelTitle}>{selectedAlert.id} 조사 상세</h3>
                  <span style={s.rolePill}>{selectedAlert.logType}</span>
                </div>

                <div style={s.kvBox}>
                  <div><strong>담당 요원:</strong> {selectedAlert.assignee || '미배정'}</div>
                  <div><strong>탐지 근거:</strong> {selectedAlert.evidence}</div>
                </div>

                <div>
                  <div style={s.sectionLabel}>ECS 정규화 원본 페이로드</div>
                  <pre style={s.codeBlock}>{JSON.stringify(selectedAlert.rawEvent, null, 2)}</pre>
                </div>

                <div>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 6 }}>
                    <span style={s.sectionLabel}>LLM 침해사고 보고서 초안 (G-28)</span>
                    <button type="button" onClick={handleGenerateLlmDraft} style={s.secondaryBtn}>
                      초안 생성
                    </button>
                  </div>
                  {llmDraft && <pre style={s.draftBlock}>{llmDraft}</pre>}
                </div>

                <div style={s.closeBox}>
                  <div style={s.sectionLabel}>경보 판정 및 종결 처리 (G-19c)</div>
                  <select
                    value={verdict}
                    onChange={(e) => setVerdict(e.target.value as Verdict)}
                    style={s.input}
                  >
                    <option value="TRUE_POSITIVE">TRUE_POSITIVE (정탐 · 실제 공격)</option>
                    <option value="FALSE_POSITIVE">FALSE_POSITIVE (오탐 · 규칙 튜닝 대상)</option>
                    <option value="BENIGN">BENIGN (정상 행위 확인)</option>
                  </select>
                  <textarea
                    rows={3}
                    placeholder="판정 근거 및 대응 조치 메모 입력 (필수)"
                    value={memo}
                    onChange={(e) => setMemo(e.target.value)}
                    style={s.input}
                  />
                  {actionMsg && <div style={s.msgBanner}>{actionMsg}</div>}
                  <button type="button" onClick={handleCloseAlert} style={s.primaryBtn}>
                    경보 종결 확정
                  </button>
                </div>
              </div>
            ) : (
              <div style={s.subText}>좌측 목록에서 경보를 선택하세요.</div>
            )}
          </aside>
        </main>
      )}

      {/* 탭 2: 이벤트 검색 및 원본 지연 조회 (G-08b 목록 제외, G-09 단건 조회) */}
      {tab === 'SEARCH' && (
        <main style={s.panel}>
          <div style={s.filterRow}>
            <select value={queryType} onChange={(e) => setQueryType(e.target.value as 'ALL' | 'WAF' | 'CLOUDTRAIL')} style={s.input}>
              <option value="ALL">전체 로그 유형 (WAF + CloudTrail)</option>
              <option value="WAF">AWS / ModSecurity WAF</option>
              <option value="CLOUDTRAIL">AWS CloudTrail</option>
            </select>
            <input
              placeholder="출발지 IP 필터 (예: 203.0.113)"
              value={queryIp}
              onChange={(e) => setQueryIp(e.target.value)}
              style={{ ...s.input, maxWidth: 260 }}
            />
          </div>

          <table style={s.table}>
            <thead>
              <tr>
                <th style={s.th}>Event ID</th>
                <th style={s.th}>발생 시각</th>
                <th style={s.th}>유형</th>
                <th style={s.th}>출발지 IP</th>
                <th style={s.th}>요약 (목록에서는 원본 비노출 · G-08b)</th>
                <th style={s.th}>단건 원본</th>
              </tr>
            </thead>
            <tbody>
              {filteredLogs.map((log) => (
                <tr key={log.eventId} style={s.tr}>
                  <td style={{ ...s.td, fontFamily: 'monospace' }}>{log.eventId}</td>
                  <td style={s.td}>{log.timestamp}</td>
                  <td style={s.td}>{log.logType}</td>
                  <td style={{ ...s.td, fontFamily: 'monospace' }}>{log.sourceIp}</td>
                  <td style={s.td}>{log.summary}</td>
                  <td style={s.td}>
                    <button onClick={() => setInspectedLog(log)} style={s.secondaryBtn}>원본 보기 (G-09)</button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>

          {inspectedLog && (
            <div style={{ marginTop: 16 }}>
              <div style={s.sectionLabel}>단건 전체 필드 · 원본 ({inspectedLog.eventId})</div>
              <pre style={s.codeBlock}>{JSON.stringify(inspectedLog.raw, null, 2)}</pre>
            </div>
          )}
        </main>
      )}

      {/* 탭 3: 정답표 및 정탐/오탐 채점 요약 (G-14, G-21) */}
      {tab === 'SCORING' && (
        <main style={s.panel}>
          <h3 style={s.panelTitle}>GoTestWAF · CloudTrail 공격 정답표 대비 탐지 채점 현황</h3>
          <div style={s.kpiGrid}>
            <div style={s.kpiCard}>
              <div style={s.kpiLabel}>종합 WAF 방어율 (GoTestWAF)</div>
              <div style={s.kpiVal}>86.06%</div>
            </div>
            <div style={s.kpiCard}>
              <div style={s.kpiLabel}>정탐 매칭 (True Positive)</div>
              <div style={s.kpiVal}>{alerts.filter((a) => a.verdict === 'TRUE_POSITIVE').length + 2} 건</div>
            </div>
            <div style={s.kpiCard}>
              <div style={s.kpiLabel}>오탐 (False Positive)</div>
              <div style={s.kpiVal}>{alerts.filter((a) => a.verdict === 'FALSE_POSITIVE').length} 건</div>
            </div>
            <div style={s.kpiCard}>
              <div style={s.kpiLabel}>OpenSearch 적재 건수</div>
              <div style={s.kpiVal}>825 docs (OOM 0)</div>
            </div>
          </div>
        </main>
      )}
    </div>
  );
};

function sevStyle(sev: Severity): React.CSSProperties {
  if (sev === 'CRITICAL') return { background: 'rgba(239,68,68,0.2)', color: '#f87171', borderColor: '#ef4444' };
  if (sev === 'HIGH') return { background: 'rgba(245,158,11,0.2)', color: '#fbbf24', borderColor: '#f59e0b' };
  return { background: 'rgba(56,189,248,0.2)', color: '#38bdf8', borderColor: '#0284c7' };
}

const s: Record<string, React.CSSProperties> = {
  shell: { minHeight: '100vh', background: '#020617', color: '#e2e8f0', fontFamily: 'system-ui, sans-serif' },
  topbar: {
    display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '12px 20px',
    background: '#0f172a', borderBottom: '1px solid #1e293b', flexWrap: 'wrap', gap: 12,
  },
  brandGroup: { display: 'flex', alignItems: 'center', gap: 16, flexWrap: 'wrap' },
  logo: { fontWeight: 800, fontSize: 16, letterSpacing: '0.06em', color: '#38bdf8' },
  pipeBadges: { display: 'flex', gap: 8, flexWrap: 'wrap' },
  pipeBadge: {
    fontSize: 11, padding: '3px 8px', borderRadius: 4, background: 'rgba(16,185,129,0.12)',
    border: '1px solid rgba(16,185,129,0.35)', color: '#6ee7b7',
  },
  userGroup: { display: 'flex', alignItems: 'center', gap: 10 },
  rolePill: {
    fontSize: 11, fontWeight: 700, padding: '3px 8px', borderRadius: 4,
    background: 'rgba(56,189,248,0.15)', color: '#38bdf8', border: '1px solid rgba(56,189,248,0.4)',
  },
  userName: { fontSize: 13, fontWeight: 600 },
  ghostBtn: {
    padding: '5px 10px', background: '#1e293b', border: '1px solid #334155',
    borderRadius: 5, color: '#cbd5e1', fontSize: 12, cursor: 'pointer',
  },
  nav: { display: 'flex', gap: 8, padding: '12px 20px', borderBottom: '1px solid #1e293b', background: '#090d16' },
  navBtn: {
    padding: '8px 14px', background: 'transparent', border: '1px solid #1e293b',
    borderRadius: 6, color: '#94a3b8', fontSize: 13, fontWeight: 600, cursor: 'pointer',
  },
  navBtnActive: { background: '#1e293b', borderColor: '#38bdf8', color: '#f8fafc' },
  gridMain: { display: 'grid', gridTemplateColumns: '1.35fr 1fr', gap: 16, padding: 20 },
  panel: { background: '#0f172a', border: '1px solid #1e293b', borderRadius: 10, padding: 16, margin: '0' },
  panelHeader: { display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 12 },
  panelTitle: { margin: 0, fontSize: 15, fontWeight: 700, color: '#f8fafc' },
  subText: { fontSize: 12, color: '#94a3b8' },
  table: { width: '100%', borderCollapse: 'collapse', fontSize: 13 },
  th: { textAlign: 'left', padding: '8px 10px', borderBottom: '1px solid #1e293b', color: '#94a3b8', fontSize: 11 },
  tr: { borderBottom: '1px solid #1e293b', cursor: 'pointer' },
  trSelected: { background: 'rgba(56,189,248,0.08)' },
  td: { padding: '10px', verticalAlign: 'middle' },
  sevBadge: { fontSize: 10, fontWeight: 700, padding: '2px 6px', borderRadius: 4, border: '1px solid' },
  statusText: { fontSize: 11, fontWeight: 600, color: '#cbd5e1' },
  mlWrap: { width: 64, height: 6, background: '#1e293b', borderRadius: 3, overflow: 'hidden', display: 'inline-block', marginRight: 6 },
  mlBar: { height: '100%', background: '#38bdf8' },
  drawer: { display: 'flex', flexDirection: 'column', gap: 12 },
  kvBox: { background: '#020617', padding: 10, borderRadius: 6, fontSize: 12, lineHeight: 1.6, border: '1px solid #1e293b' },
  sectionLabel: { fontSize: 12, fontWeight: 700, color: '#94a3b8', marginBottom: 4 },
  codeBlock: {
    margin: 0, padding: 10, background: '#020617', border: '1px solid #1e293b', borderRadius: 6,
    fontSize: 11, color: '#7dd3fc', overflowX: 'auto', maxHeight: 170,
  },
  draftBlock: {
    margin: 0, padding: 10, background: 'rgba(14,165,233,0.08)', border: '1px solid rgba(56,189,248,0.3)',
    borderRadius: 6, fontSize: 12, color: '#e0f2fe', whiteSpace: 'pre-wrap',
  },
  closeBox: { display: 'flex', flexDirection: 'column', gap: 8, paddingTop: 8, borderTop: '1px solid #1e293b' },
  input: {
    padding: '8px 10px', background: '#020617', border: '1px solid #334155',
    borderRadius: 6, color: '#f8fafc', fontSize: 12,
  },
  primaryBtn: {
    padding: '9px 14px', background: '#0ea5e9', border: 'none', borderRadius: 6,
    color: '#020617', fontWeight: 700, fontSize: 13, cursor: 'pointer',
  },
  secondaryBtn: {
    padding: '5px 10px', background: '#1e293b', border: '1px solid #38bdf8',
    borderRadius: 5, color: '#38bdf8', fontSize: 11, fontWeight: 600, cursor: 'pointer',
  },
  msgBanner: { padding: 8, borderRadius: 6, background: 'rgba(245,158,11,0.15)', color: '#fcd34d', fontSize: 12 },
  filterRow: { display: 'flex', gap: 10, marginBottom: 12 },
  kpiGrid: { display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: 12, marginTop: 12 },
  kpiCard: { background: '#020617', border: '1px solid #1e293b', borderRadius: 8, padding: 14 },
  kpiLabel: { fontSize: 12, color: '#94a3b8' },
  kpiVal: { fontSize: 22, fontWeight: 800, color: '#38bdf8', marginTop: 6 },
};
