import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  DetectionRule,
  SocAlert,
  SocAuditLog,
  createTestSocAlert,
  fetchSocAlerts,
  fetchSocAuditLogs,
  fetchSocRules,
  toggleAdminSocRule,
  updateSocAlertStatus,
} from '../api/socControlApi';
import { fetchPipelineStatus, PipelineStatusResponse } from '../api/client';
import { useAuthStore } from '../store/useAuthStore';
import {
  Activity,
  AlertTriangle,
  BellRing,
  FileSearch,
  History,
  PlusCircle,
  RefreshCw,
  ShieldAlert,
  ShieldCheck,
  Sliders,
  Sparkles,
  Terminal,
} from 'lucide-react';

interface Props {
  onPivotToAi?: (prompt: string) => void;
}

const SEV_ORDER: Record<string, number> = { CRITICAL: 4, HIGH: 3, MEDIUM: 2, LOW: 1 };

export const SocControlPage: React.FC<Props> = ({ onPivotToAi }) => {
  const { role } = useAuthStore();
  const [rules, setRules] = useState<DetectionRule[]>([]);
  const [alerts, setAlerts] = useState<SocAlert[]>([]);
  const [audits, setAudits] = useState<SocAuditLog[]>([]);
  const [pipeline, setPipeline] = useState<PipelineStatusResponse | null>(null);

  const [statusFilter, setStatusFilter] = useState<string>('ALL');
  const [selectedAlertId, setSelectedAlertId] = useState<number | null>(null);
  const [subPanel, setSubPanel] = useState<'RULES' | 'AUDIT'>('RULES');
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState<boolean>(false);

  const loadAll = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const [rData, aData, auData, pData] = await Promise.all([
        fetchSocRules(),
        fetchSocAlerts(statusFilter),
        fetchSocAuditLogs(),
        fetchPipelineStatus().catch(() => null),
      ]);
      setRules(rData);
      setAlerts(aData);
      setAudits(auData);
      if (pData) setPipeline(pData);
      if (aData.length > 0 && !aData.some((a) => a.alertId === selectedAlertId)) {
        setSelectedAlertId(aData[0].alertId);
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Control-Plane(:8080) 연동 오류');
    } finally {
      setLoading(false);
    }
  }, [statusFilter, selectedAlertId]);

  useEffect(() => {
    loadAll();
  }, [loadAll]);

  const sortedAlerts = useMemo(
    () =>
      [...alerts].sort(
        (a, b) => (SEV_ORDER[b.severity?.toUpperCase()] || 0) - (SEV_ORDER[a.severity?.toUpperCase()] || 0)
      ),
    [alerts]
  );

  const selectedAlert = useMemo(
    () => sortedAlerts.find((a) => a.alertId === selectedAlertId) || sortedAlerts[0] || null,
    [sortedAlerts, selectedAlertId]
  );

  const kpi = useMemo(() => {
    const openCount = alerts.filter((a) => a.status === 'OPEN').length;
    const criticalHighCount = alerts.filter((a) => ['CRITICAL', 'HIGH'].includes(a.severity?.toUpperCase())).length;
    const activeRules = rules.filter((r) => r.enabled).length;
    return { openCount, criticalHighCount, activeRules };
  }, [alerts, rules]);

  const handleToggleRule = async (ruleId: string) => {
    if (role !== 'ADMIN') {
      setError(`권한 부족: 탐지 규칙 변경은 ADMIN 역할 전용입니다. (현재: ${role})`);
      return;
    }
    try {
      await toggleAdminSocRule(ruleId);
      await loadAll();
    } catch (e) {
      setError(e instanceof Error ? e.message : '룰 상태 변경 실패');
    }
  };

  const handleAlertStatus = async (alertId: number, nextStatus: string) => {
    if (role === 'VIEWER') {
      setError('권한 부족: VIEWER 역할은 경보 상태를 변경할 수 없습니다.');
      return;
    }
    try {
      await updateSocAlertStatus(alertId, nextStatus);
      await loadAll();
    } catch (e) {
      setError(e instanceof Error ? e.message : '알람 상태 변경 실패');
    }
  };

  const handleInjectSampleAlert = async () => {
    try {
      const created = await createTestSocAlert();
      setSelectedAlertId(created.alertId);
      await loadAll();
    } catch (e) {
      setError(e instanceof Error ? e.message : '테스트 알람 생성 실패');
    }
  };

  const severityBadge = (sev: string) => {
    const s = sev?.toUpperCase();
    if (s === 'CRITICAL') return 'bg-red-950 text-red-300 border-red-700';
    if (s === 'HIGH') return 'bg-amber-950 text-amber-300 border-amber-700';
    if (s === 'MEDIUM') return 'bg-sky-950 text-sky-300 border-sky-700';
    return 'bg-slate-800 text-slate-300 border-slate-700';
  };

  const statusBadge = (st: string) => {
    const s = st?.toUpperCase();
    if (s === 'OPEN') return 'bg-rose-950/80 text-rose-300 border-rose-800';
    if (s === 'ACK') return 'bg-amber-950/80 text-amber-300 border-amber-800';
    if (s === 'RESOLVED') return 'bg-emerald-950/80 text-emerald-300 border-emerald-800';
    return 'bg-slate-800 text-slate-400 border-slate-700';
  };

  return (
    <div className="space-y-6">
      {/* 1. 상단 KPI 및 4대 저장소 파이프라인 텔레메트리 */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <div className="bg-slate-900 border border-slate-800 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs text-slate-400 mb-1">
            <span>미처리 활성 경보 (OPEN)</span>
            <BellRing className="w-4 h-4 text-rose-400" />
          </div>
          <div className="text-2xl font-bold font-mono text-white">{kpi.openCount} <span className="text-xs font-normal text-slate-500">/ {alerts.length}건</span></div>
        </div>

        <div className="bg-slate-900 border border-slate-800 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs text-slate-400 mb-1">
            <span>고위험 위협 (CRIT / HIGH)</span>
            <ShieldAlert className="w-4 h-4 text-amber-400" />
          </div>
          <div className="text-2xl font-bold font-mono text-amber-400">{kpi.criticalHighCount} <span className="text-xs font-normal text-slate-500">건</span></div>
        </div>

        <div className="bg-slate-900 border border-slate-800 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs text-slate-400 mb-1">
            <span>가동 중인 탐지 정책</span>
            <ShieldCheck className="w-4 h-4 text-emerald-400" />
          </div>
          <div className="text-2xl font-bold font-mono text-emerald-400">{kpi.activeRules} <span className="text-xs font-normal text-slate-500">/ {rules.length}개</span></div>
        </div>

        <div className="bg-slate-900 border border-slate-800 rounded-xl p-4">
          <div className="flex items-center justify-between text-xs text-slate-400 mb-1">
            <span>데이터 파이프라인 상태</span>
            <Activity className="w-4 h-4 text-cyan-400" />
          </div>
          <div className="flex flex-wrap gap-1.5 mt-2 text-[11px] font-mono">
            <span className="px-2 py-0.5 rounded bg-emerald-950 text-emerald-300 border border-emerald-800">
              PG: {pipeline?.postgresql?.status || 'UP'}
            </span>
            <span className="px-2 py-0.5 rounded bg-emerald-950 text-emerald-300 border border-emerald-800">
              Kafka: {pipeline?.kafka?.status || 'UP'}
            </span>
            <span className="px-2 py-0.5 rounded bg-emerald-950 text-emerald-300 border border-emerald-800">
              ES: {pipeline?.opensearch?.total_docs ?? 0} docs
            </span>
          </div>
        </div>
      </div>

      {/* 에러 알림 배너 */}
      {error && (
        <div className="flex items-center justify-between bg-red-950/70 border border-red-800 text-red-200 px-4 py-3 rounded-xl text-xs font-mono">
          <div className="flex items-center gap-2">
            <AlertTriangle className="w-4 h-4 text-red-400 shrink-0" />
            <span>{error}</span>
          </div>
          <button type="button" onClick={() => setError(null)} className="text-red-400 hover:text-white cursor-pointer">
            닫기
          </button>
        </div>
      )}

      {/* 2. 메인 경보 트리아지 워크벤치 (좌: 실시간 경보 큐 / 우: 사건 조사 드로어) */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-5">
        {/* 좌측 경보 큐 (7 cols) */}
        <section className="lg:col-span-7 bg-slate-900 border border-slate-800 rounded-xl overflow-hidden flex flex-col">
          <div className="p-4 border-b border-slate-800 flex flex-wrap items-center justify-between gap-3 bg-slate-950/50">
            <div className="flex items-center gap-2">
              <BellRing className="w-4 h-4 text-emerald-400" />
              <h2 className="text-sm font-bold text-white">실시간 탐지 경보 큐</h2>
            </div>

            <div className="flex flex-wrap items-center gap-1.5">
              {['ALL', 'OPEN', 'ACK', 'RESOLVED', 'FALSE_POSITIVE'].map((st) => (
                <button
                  key={st}
                  type="button"
                  onClick={() => setStatusFilter(st)}
                  className={`px-2.5 py-1 rounded text-[11px] font-mono border cursor-pointer ${
                    statusFilter === st
                      ? 'bg-emerald-950 text-emerald-300 border-emerald-600 font-bold'
                      : 'bg-slate-900 text-slate-400 border-slate-800 hover:border-slate-700'
                  }`}
                >
                  {st}
                </button>
              ))}
            </div>

            <div className="flex items-center gap-2">
              <button
                type="button"
                onClick={handleInjectSampleAlert}
                className="flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-mono bg-amber-950/80 text-amber-300 border border-amber-700/70 hover:bg-amber-900/60 cursor-pointer"
              >
                <PlusCircle className="w-3.5 h-3.5" />
                샘플 경보 생성
              </button>
              <button
                type="button"
                onClick={loadAll}
                disabled={loading}
                className="p-1.5 rounded-lg bg-slate-800 text-slate-300 border border-slate-700 hover:bg-slate-700 cursor-pointer"
                title="새로고침"
              >
                <RefreshCw className={`w-3.5 h-3.5 ${loading ? 'animate-spin' : ''}`} />
              </button>
            </div>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse text-xs">
              <thead>
                <tr className="border-b border-slate-800 text-slate-400 font-mono bg-slate-950/30">
                  <th className="py-2.5 px-3">위험도</th>
                  <th className="py-2.5 px-3">상태</th>
                  <th className="py-2.5 px-3">탐지 요약</th>
                  <th className="py-2.5 px-3">출발지 IP</th>
                  <th className="py-2.5 px-3">ML 확률</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800/80">
                {sortedAlerts.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="py-10 text-center text-slate-500 font-mono">
                      조건에 해당하는 탐지 경보가 없습니다. 우측 상단 [샘플 경보 생성]으로 파이프라인을 검증하세요.
                    </td>
                  </tr>
                ) : (
                  sortedAlerts.map((alert) => {
                    const isSelected = selectedAlert?.alertId === alert.alertId;
                    const mlPct = alert.mlScore != null ? Math.round(alert.mlScore * 100) : null;
                    return (
                      <tr
                        key={alert.alertId}
                        onClick={() => setSelectedAlertId(alert.alertId)}
                        className={`cursor-pointer transition-colors ${
                          isSelected ? 'bg-emerald-950/25' : 'hover:bg-slate-800/40'
                        }`}
                      >
                        <td className="py-3 px-3 whitespace-nowrap">
                          <span className={`px-2 py-0.5 rounded text-[10px] font-mono font-bold border ${severityBadge(alert.severity)}`}>
                            {alert.severity}
                          </span>
                        </td>
                        <td className="py-3 px-3 whitespace-nowrap">
                          <span className={`px-2 py-0.5 rounded text-[10px] font-mono border ${statusBadge(alert.status)}`}>
                            {alert.status}
                          </span>
                        </td>
                        <td className="py-3 px-3">
                          <div className="font-medium text-slate-100 line-clamp-1">{alert.summary}</div>
                          <div className="text-[11px] font-mono text-slate-500">
                            #{alert.alertId} · {alert.ruleId || 'CUSTOM'} · {alert.targetPath || '-'}
                          </div>
                        </td>
                        <td className="py-3 px-3 font-mono text-cyan-300 whitespace-nowrap">{alert.srcIp}</td>
                        <td className="py-3 px-3 whitespace-nowrap">
                          {mlPct != null ? (
                            <div className="flex items-center gap-1.5">
                              <div className="w-12 h-1.5 bg-slate-800 rounded-full overflow-hidden">
                                <div className="h-full bg-emerald-400" style={{ width: `${mlPct}%` }} />
                              </div>
                              <span className="font-mono text-[11px] text-emerald-300">{mlPct}%</span>
                            </div>
                          ) : (
                            <span className="text-slate-600">-</span>
                          )}
                        </td>
                      </tr>
                    );
                  })
                )}
              </tbody>
            </table>
          </div>
        </section>

        {/* 우측 사건 조사 및 조치 드로어 (5 cols) */}
        <aside className="lg:col-span-5 bg-slate-900 border border-slate-800 rounded-xl p-4 flex flex-col justify-between">
          {selectedAlert ? (
            <div className="space-y-4">
              <div className="flex items-start justify-between border-b border-slate-800 pb-3">
                <div>
                  <div className="flex items-center gap-2">
                    <FileSearch className="w-4 h-4 text-cyan-400" />
                    <span className="text-xs font-mono text-cyan-400">ALERT #{selectedAlert.alertId}</span>
                    <span className={`px-2 py-0.5 rounded text-[10px] font-mono border ${statusBadge(selectedAlert.status)}`}>
                      {selectedAlert.status}
                    </span>
                  </div>
                  <h3 className="text-sm font-bold text-white mt-1.5">{selectedAlert.summary}</h3>
                </div>
              </div>

              <div className="grid grid-cols-2 gap-2.5 bg-slate-950 border border-slate-800 rounded-lg p-3 text-xs font-mono">
                <div>
                  <span className="text-slate-500 block text-[10px]">SOURCE IP</span>
                  <span className="text-cyan-300">{selectedAlert.srcIp}</span>
                </div>
                <div>
                  <span className="text-slate-500 block text-[10px]">LOG TYPE / COUNT</span>
                  <span className="text-slate-200">{selectedAlert.logType.toUpperCase()} ({selectedAlert.eventCount}건)</span>
                </div>
                <div>
                  <span className="text-slate-500 block text-[10px]">TARGET PATH</span>
                  <span className="text-slate-200 truncate block">{selectedAlert.targetPath || '-'}</span>
                </div>
                <div>
                  <span className="text-slate-500 block text-[10px]">DETECTED AT</span>
                  <span className="text-slate-300 text-[11px]">{new Date(selectedAlert.detectedAt).toLocaleString('ko-KR')}</span>
                </div>
              </div>

              <div>
                <div className="flex items-center gap-1.5 text-xs font-mono text-slate-400 mb-1.5">
                  <Terminal className="w-3.5 h-3.5 text-emerald-400" />
                  <span>CEF 정규화 원본 페이로드</span>
                </div>
                <pre className="bg-slate-950 border border-slate-800 rounded-lg p-3 text-[11px] font-mono text-emerald-300 whitespace-pre-wrap break-all max-h-32 overflow-y-auto">
                  {selectedAlert.cefRaw || '원문 데이터 없음'}
                </pre>
              </div>

              {/* 원클릭 트리아지 상태 전이 */}
              <div className="space-y-2 pt-2 border-t border-slate-800">
                <div className="text-xs font-mono text-slate-400">경보 트리아지 조치 (감사 로그 자동 기록)</div>
                <div className="grid grid-cols-3 gap-2">
                  <button
                    type="button"
                    onClick={() => handleAlertStatus(selectedAlert.alertId, 'ACK')}
                    className="py-2 px-2 rounded-lg text-xs font-mono bg-amber-950/70 hover:bg-amber-900/70 text-amber-300 border border-amber-700/70 cursor-pointer"
                  >
                    ACK (조사착수)
                  </button>
                  <button
                    type="button"
                    onClick={() => handleAlertStatus(selectedAlert.alertId, 'RESOLVED')}
                    className="py-2 px-2 rounded-lg text-xs font-mono bg-emerald-950/70 hover:bg-emerald-900/70 text-emerald-300 border border-emerald-700/70 cursor-pointer"
                  >
                    RESOLVED (정탐)
                  </button>
                  <button
                    type="button"
                    onClick={() => handleAlertStatus(selectedAlert.alertId, 'FALSE_POSITIVE')}
                    className="py-2 px-2 rounded-lg text-xs font-mono bg-slate-800 hover:bg-slate-700 text-slate-300 border border-slate-700 cursor-pointer"
                  >
                    FALSE_POS (오탐)
                  </button>
                </div>

                {onPivotToAi && (
                  <button
                    type="button"
                    onClick={() =>
                      onPivotToAi(
                        `${selectedAlert.srcIp} 출발지에서 발생한 ${selectedAlert.targetPath || '/'} 경로 관련 비정상 로그와 공격 패턴 분석해줘`
                      )
                    }
                    className="w-full mt-2 py-2 px-3 rounded-lg text-xs font-mono bg-cyan-950/60 hover:bg-cyan-900/60 text-cyan-300 border border-cyan-800/70 flex items-center justify-center gap-1.5 cursor-pointer"
                  >
                    <Sparkles className="w-3.5 h-3.5" />
                    이 IP({selectedAlert.srcIp})로 Zero-Log AI 심층 조사 이동
                  </button>
                )}
              </div>
            </div>
          ) : (
            <div className="h-full flex items-center justify-center text-xs font-mono text-slate-500 py-12">
              좌측 큐에서 경보를 선택하면 상세 분석 패널이 열립니다.
            </div>
          )}
        </aside>
      </div>

      {/* 3. 하단 정책 및 감사 원장 패널 */}
      <section className="bg-slate-900 border border-slate-800 rounded-xl overflow-hidden">
        <div className="px-4 py-3 border-b border-slate-800 bg-slate-950/50 flex items-center gap-2">
          <button
            type="button"
            onClick={() => setSubPanel('RULES')}
            className={`flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-mono border cursor-pointer ${
              subPanel === 'RULES'
                ? 'bg-emerald-950 text-emerald-300 border-emerald-600 font-bold'
                : 'bg-slate-900 text-slate-400 border-slate-800'
            }`}
          >
            <Sliders className="w-3.5 h-3.5" />
            탐지 규칙 정책 ({rules.length})
          </button>
          <button
            type="button"
            onClick={() => setSubPanel('AUDIT')}
            className={`flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-mono border cursor-pointer ${
              subPanel === 'AUDIT'
                ? 'bg-emerald-950 text-emerald-300 border-emerald-600 font-bold'
                : 'bg-slate-900 text-slate-400 border-slate-800'
            }`}
          >
            <History className="w-3.5 h-3.5" />
            운영 감사 로그 ({audits.length})
          </button>
        </div>

        {subPanel === 'RULES' ? (
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse text-xs">
              <thead>
                <tr className="border-b border-slate-800 text-slate-400 font-mono">
                  <th className="py-2.5 px-4">Rule ID</th>
                  <th className="py-2.5 px-4">규칙명</th>
                  <th className="py-2.5 px-4">조건식</th>
                  <th className="py-2.5 px-4">위험도</th>
                  <th className="py-2.5 px-4">활성 제어 (ADMIN)</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800/80">
                {rules.map((r) => (
                  <tr key={r.ruleId} className="hover:bg-slate-800/30">
                    <td className="py-2.5 px-4 font-mono font-bold text-emerald-300">{r.ruleId}</td>
                    <td className="py-2.5 px-4 text-slate-200">{r.ruleName}</td>
                    <td className="py-2.5 px-4 font-mono text-slate-400">{r.conditionExpr}</td>
                    <td className="py-2.5 px-4">
                      <span className={`px-2 py-0.5 rounded text-[10px] font-mono border ${severityBadge(r.severity)}`}>
                        {r.severity}
                      </span>
                    </td>
                    <td className="py-2.5 px-4">
                      <button
                        type="button"
                        onClick={() => handleToggleRule(r.ruleId)}
                        className={`px-2.5 py-1 rounded text-[11px] font-mono border cursor-pointer ${
                          r.enabled
                            ? 'bg-emerald-950 text-emerald-300 border-emerald-600'
                            : 'bg-slate-800 text-slate-400 border-slate-700'
                        }`}
                      >
                        {r.enabled ? 'ENABLED' : 'DISABLED'}
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse text-xs font-mono">
              <thead>
                <tr className="border-b border-slate-800 text-slate-400">
                  <th className="py-2.5 px-4">시각</th>
                  <th className="py-2.5 px-4">수행 요원</th>
                  <th className="py-2.5 px-4">행위</th>
                  <th className="py-2.5 px-4">대상 ID</th>
                  <th className="py-2.5 px-4">변경 내역</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-800/80">
                {audits.map((au) => (
                  <tr key={au.auditId} className="hover:bg-slate-800/30">
                    <td className="py-2.5 px-4 text-slate-400">{new Date(au.createdAt).toLocaleString('ko-KR')}</td>
                    <td className="py-2.5 px-4 text-cyan-300">{au.actor}</td>
                    <td className="py-2.5 px-4 text-amber-300">{au.actionType}</td>
                    <td className="py-2.5 px-4 text-slate-200">{au.targetId}</td>
                    <td className="py-2.5 px-4 text-slate-400">{au.detail}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
};
