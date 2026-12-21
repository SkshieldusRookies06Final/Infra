import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  deleteValkeyCache,
  fetchLogFeed,
  fetchPipelineStatus,
  ingestSampleLogBatch,
  LogFeedItem,
  PipelineStatusResponse,
  upsertValkeyCache
} from '../api/client'
import {
  Activity,
  AlertTriangle,
  ArrowDown,
  ArrowUp,
  ChevronDown,
  ChevronUp,
  Copy,
  Database,
  Download,
  FileText,
  Filter,
  HardDrive,
  Key,
  Layers,
  Plus,
  PlusCircle,
  Printer,
  RefreshCw,
  Search,
  Sparkles,
  Trash2,
  X
} from 'lucide-react'

interface AnomalyLogFeedProps {
  onSendToAiSearch: (prompt: string) => void
}

type QuickCategory = 'ALL' | 'WAF' | 'FLUENT' | 'CLOUDTRAIL' | 'DLQ' | 'NORMAL'

function getSourceBadge(item: LogFeedItem): { label: string; className: string } {
  const src = (item.log_source || item.index || '').toLowerCase()
  if (src.includes('dlq')) {
    return {
      label: 'DLQ 격리',
      className: 'bg-rose-950 text-rose-200 border border-rose-700'
    }
  }
  if (src.includes('waf')) {
    return {
      label: 'WAF',
      className: 'bg-sky-950 text-sky-200 border border-sky-700'
    }
  }
  if (src.includes('fluent')) {
    return {
      label: 'FLUENT',
      className: 'bg-purple-950 text-purple-200 border border-purple-700'
    }
  }
  if (src.includes('cloudtrail')) {
    return {
      label: 'CLOUDTRAIL',
      className: 'bg-amber-950 text-amber-200 border border-amber-700'
    }
  }
  return {
    label: (item.log_source || 'RAW').toUpperCase(),
    className: 'bg-slate-800 text-slate-200 border border-slate-600'
  }
}

function getStatusBadge(item: LogFeedItem): { label: string; className: string } {
  const src = (item.log_source || item.index || '').toLowerCase()
  if (src.includes('dlq')) {
    return {
      label: '파싱오류(DLQ)',
      className: 'bg-red-950 text-red-200 border border-red-700'
    }
  }
  const code = item.status_code
  if (code === 403) {
    return {
      label: '이상 · 403 차단',
      className: 'bg-red-950 text-red-200 border border-red-700'
    }
  }
  if (code === 401) {
    return {
      label: '이상 · 401 인증실패',
      className: 'bg-amber-950 text-amber-200 border border-amber-700'
    }
  }
  if (code !== null && code >= 500) {
    return {
      label: `이상 · ${code} 오류`,
      className: 'bg-orange-950 text-orange-200 border border-orange-700'
    }
  }
  if (code !== null && code >= 400) {
    return {
      label: `이상 · ${code} 경고`,
      className: 'bg-yellow-950 text-yellow-200 border border-yellow-700'
    }
  }
  if (code !== null && code >= 200 && code < 300 && !item.is_anomaly) {
    return {
      label: `정상 · ${code}`,
      className: 'bg-emerald-950 text-emerald-200 border border-emerald-700'
    }
  }
  if (item.is_anomaly) {
    return {
      label: '이상 탐지',
      className: 'bg-red-950 text-red-200 border border-red-700'
    }
  }
  return {
    label: code !== null ? `정상 · ${code}` : '정상 기록',
    className: 'bg-emerald-950/70 text-emerald-200 border border-emerald-800'
  }
}

function formatTimestamp(ts: string): string {
  if (!ts) return '-'
  const d = new Date(ts)
  if (Number.isNaN(d.getTime())) return ts
  return d.toLocaleString('ko-KR', {
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false
  })
}

function buildSecurityReportMarkdown(items: LogFeedItem[], targetItem?: LogFeedItem): string {
  const now = new Date().toISOString()
  const scopeItems = targetItem ? [targetItem] : items.slice(0, 20)
  const anomalyItems = (scopeItems ?? []).filter((i) => i.is_anomaly)
  const uniqueIps = Array.from(new Set((scopeItems ?? []).map((i) => i.source_ip).filter(Boolean)))
  const uniquePaths = Array.from(new Set((scopeItems ?? []).map((i) => i.path).filter(Boolean)))

  const lines: string[] = [
    '# Zero-Log 로그 식별·분류 리포트',
    '',
    `- **생성 시각**: ${now}`,
    `- **분석 대상**: ${targetItem ? `단일 이벤트 (${targetItem.id})` : `피드 상위 ${scopeItems.length}건 (이상 탐지 ${anomalyItems.length}건)`}`,
    `- **관련 테넌트**: ${Array.from(new Set((scopeItems ?? []).map((i) => i.tenant_id))).join(', ') || '전체'}`,
    `- **식별된 출발지 IP**: ${uniqueIps.length > 0 ? uniqueIps.join(', ') : '미식별'}`,
    `- **주요 요청 경로**: ${uniquePaths.length > 0 ? uniquePaths.slice(0, 10).join(', ') : '-'}`,
    '',
    '## 1. 식별 이벤트 상세 내역',
    ''
  ]

  scopeItems.forEach((item, idx) => {
    lines.push(
      `### ${idx + 1}. [${item.status_code ?? 'DLQ'}] ${item.method || 'EVENT'} ${item.path || item.message}`,
      `- **대상 인덱스**: \`${item.index}\` | **이벤트 ID**: \`${item.id}\``,
      `- **발생 시각**: ${item.timestamp || '-'}`,
      `- **출발지 IP**: \`${item.source_ip || '-'}\` | **로그 소스**: \`${item.log_source || '-'}\``,
      `- **메시지**: ${item.message || '-'}`,
      ''
    )
  })

  if (targetItem) {
    lines.push('## 2. 정규화 원본 증적 (ECS JSON)', '```json', JSON.stringify(targetItem.raw, null, 2), '```')
  }

  return lines.join('\n')
}

export const AnomalyLogFeed: React.FC<AnomalyLogFeedProps> = ({ onSendToAiSearch }) => {
  // 기본값을 false로 설정해 정상 / 이상 / DLQ 로그를 모두 즉시 식별
  const [quickCategory, setQuickCategory] = useState<QuickCategory>('ALL')
  const [anomalyOnly, setAnomalyOnly] = useState(false)
  const [tenantId, setTenantId] = useState('')
  const [statusCode, setStatusCode] = useState('')
  const [sourceIp, setSourceIp] = useState('')
  const [logSource, setLogSource] = useState('')
  const [keyword, setKeyword] = useState('')

  // 피드 데이터 상태
  const [items, setItems] = useState<LogFeedItem[]>([])
  const [total, setTotal] = useState(0)
  const [nextCursor, setNextCursor] = useState<string | null>(null)
  const [loading, setLoading] = useState(false)
  const [loadingMore, setLoadingMore] = useState(false)
  const [ingestingSample, setIngestingSample] = useState(false)
  const [ingestFeedback, setIngestFeedback] = useState<string | null>(null)
  const [errorMsg, setErrorMsg] = useState<string | null>(null)

  // 상세 아코디언 & 복사 & 보안 보고서 모달 상태
  const [expandedId, setExpandedId] = useState<string | null>(null)
  const [copiedId, setCopiedId] = useState<string | null>(null)
  const [reportMarkdown, setReportMarkdown] = useState<string | null>(null)
  const [reportTitle, setReportTitle] = useState<string>('로그 식별·분류 리포트')

  // 4대 인프라 파이프라인 & Valkey 캐시 관제 상태
  const [pipelineStatus, setPipelineStatus] = useState<PipelineStatusResponse | null>(null)
  const [pipelineLoading, setPipelineLoading] = useState(false)
  const [cacheModalOpen, setCacheModalOpen] = useState(false)
  const [newCacheKey, setNewCacheKey] = useState('cache:waf:rule-demo')
  const [newCacheValue, setNewCacheValue] = useState('enabled')
  const [newCacheTtl, setNewCacheTtl] = useState('300')
  const [cacheActionMsg, setCacheActionMsg] = useState<string | null>(null)

  const topRef = useRef<HTMLDivElement | null>(null)
  const bottomRef = useRef<HTMLDivElement | null>(null)
  const sentinelRef = useRef<HTMLDivElement | null>(null)
  const rowRefs = useRef<Array<HTMLDivElement | null>>([])

  const loadFeed = useCallback(
    async (cursor?: string | null, append = false) => {
      if (append) {
        setLoadingMore(true)
      } else {
        setLoading(true)
        setExpandedId(null)
      }
      setErrorMsg(null)

      try {
        const res = await fetchLogFeed({
          anomalyOnly,
          tenantId,
          statusCode,
          sourceIp,
          logSource,
          keyword,
          size: 200,
          searchAfter: cursor ?? null
        })

        setTotal(res.total)
        setNextCursor(res.nextCursor ?? null)
        setItems((prev) => (append ? [...(prev ?? []), ...(res?.items ?? [])] : (res?.items ?? [])))
      } catch (err: unknown) {
        const error = err as { response?: { data?: { message?: string } }; message?: string }
        setErrorMsg(error.response?.data?.message || error.message || '로그 피드를 불러오지 못했습니다.')
      } finally {
        setLoading(false)
        setLoadingMore(false)
      }
    },
    [anomalyOnly, tenantId, statusCode, sourceIp, logSource, keyword]
  )

  const loadPipelineStatus = useCallback(async () => {
    setPipelineLoading(true)
    try {
      const data = await fetchPipelineStatus()
      setPipelineStatus(data)
    } catch {
      // 관제 API 일시 미응답 시 기존 피드 조회는 계속 동작
    } finally {
      setPipelineLoading(false)
    }
  }, [])

  useEffect(() => {
    void loadFeed(null, false)
  }, [anomalyOnly, tenantId, statusCode, logSource, loadFeed])

  useEffect(() => {
    void loadPipelineStatus()
  }, [loadPipelineStatus])

  useEffect(() => {
    const sentinel = sentinelRef.current
    if (!sentinel || !nextCursor || loading || loadingMore) return

    const observer = new IntersectionObserver(
      (entries) => {
        if (entries[0]?.isIntersecting && nextCursor && !loadingMore) {
          void loadFeed(nextCursor, true)
        }
      },
      { rootMargin: '200px' }
    )
    observer.observe(sentinel)
    return () => observer.disconnect()
  }, [nextCursor, loading, loadingMore, loadFeed])

  const handleSelectQuickCategory = (cat: QuickCategory) => {
    setQuickCategory(cat)
    if (cat === 'ALL') {
      setLogSource('')
      setStatusCode('')
      setAnomalyOnly(false)
    } else if (cat === 'WAF') {
      setLogSource('waf')
      setStatusCode('')
      setAnomalyOnly(false)
    } else if (cat === 'FLUENT') {
      setLogSource('fluent')
      setStatusCode('')
      setAnomalyOnly(false)
    } else if (cat === 'CLOUDTRAIL') {
      setLogSource('cloudtrail')
      setStatusCode('')
      setAnomalyOnly(false)
    } else if (cat === 'DLQ') {
      setLogSource('dlq')
      setStatusCode('')
      setAnomalyOnly(false)
    } else if (cat === 'NORMAL') {
      setLogSource('')
      setStatusCode('200')
      setAnomalyOnly(false)
    }
  }

  const handleInjectSamples = async () => {
    setIngestingSample(true)
    setErrorMsg(null)
    setIngestFeedback(null)
    try {
      const res = await ingestSampleLogBatch()
      setIngestFeedback(
        `수집 완료 (${res.pipeline_mode}): 정상·이상 색인 ${res.ingested_count}건 (WAF ${res.type_counts?.waf ?? 0}, Fluent ${res.type_counts?.fluent ?? 0}, CloudTrail ${res.type_counts?.cloudtrail ?? 0}) · DLQ 격리 ${res.dlq_count}건`
      )
      await Promise.all([loadFeed(null, false), loadPipelineStatus()])
    } catch (err: unknown) {
      const error = err as { response?: { data?: { message?: string } }; message?: string }
      setErrorMsg(error.response?.data?.message || error.message || '샘플 로그 수집 실패')
    } finally {
      setIngestingSample(false)
    }
  }

  const handleFilterSubmit = (e: React.FormEvent) => {
    e.preventDefault()
    void loadFeed(null, false)
  }

  const handleResetFilters = () => {
    setQuickCategory('ALL')
    setAnomalyOnly(false)
    setTenantId('')
    setStatusCode('')
    setSourceIp('')
    setLogSource('')
    setKeyword('')
  }

  const jumpToPercent = (percent: number) => {
    if (items.length === 0) return
    if (percent <= 0) {
      topRef.current?.scrollIntoView({ behavior: 'auto', block: 'start' })
      return
    }
    if (percent >= 100) {
      bottomRef.current?.scrollIntoView({ behavior: 'auto', block: 'end' })
      return
    }
    const targetIdx = Math.min(items.length - 1, Math.floor((items.length - 1) * (percent / 100)))
    rowRefs.current[targetIdx]?.scrollIntoView({ behavior: 'auto', block: 'center' })
  }

  const handleCopyJson = async (item: LogFeedItem) => {
    try {
      await navigator.clipboard.writeText(JSON.stringify(item.raw, null, 2))
      setCopiedId(item.id)
      setTimeout(() => setCopiedId(null), 1500)
    } catch {
      // ignore
    }
  }

  const openReportModal = (targetItem?: LogFeedItem) => {
    const md = buildSecurityReportMarkdown(items, targetItem)
    setReportTitle(targetItem ? `로그 식별 리포트 (${targetItem.id})` : '수집 피드 식별·분류 종합 리포트')
    setReportMarkdown(md)
  }

  const handleDownloadMarkdown = () => {
    if (!reportMarkdown) return
    const blob = new Blob([reportMarkdown], { type: 'text/markdown;charset=utf-8' })
    const url = URL.createObjectURL(blob)
    const a = document.createElement('a')
    a.href = url
    a.download = `zerolog-ingest-report-${Date.now()}.md`
    a.click()
    URL.revokeObjectURL(url)
  }

  const handlePrintPdf = () => {
    if (!reportMarkdown) return
    const win = window.open('', '_blank', 'width=900,height=700')
    if (!win) return
    const escaped = reportMarkdown.replace(/</g, '&lt;').replace(/>/g, '&gt;')
    win.document.write(
      `<!doctype html><html><head><title>${reportTitle}</title>` +
        `<style>body{font-family:sans-serif;padding:32px;line-height:1.6;color:#111;}pre{white-space:pre-wrap;background:#f5f5f5;padding:16px;border-radius:6px;font-size:13px;}</style>` +
        `</head><body><h1>${reportTitle}</h1><pre>${escaped}</pre></body></html>`
    )
    win.document.close()
    win.print()
  }

  const handleAnalyzeWithAi = (item: LogFeedItem) => {
    const promptText = `테넌트 ${item.tenant_id} 에서 ${item.source_ip || '알 수 없는 IP'} 가 ${item.method || ''} ${item.path || ''} 경로로 요청하여 상태코드 ${item.status_code ?? '미상'} (${item.message}) 가 발생한 로그 패턴을 검색하고 분류 근거를 분석해줘`
    onSendToAiSearch(promptText)
  }

  const handleDeleteCachePrefix = async (prefix: string) => {
    try {
      const res = await deleteValkeyCache({ prefix })
      setCacheActionMsg(`프리픽스 '${prefix}' 키 ${res.deleted_count}건 삭제 완료`)
      await loadPipelineStatus()
    } catch {
      setCacheActionMsg(`프리픽스 '${prefix}' 삭제 실패`)
    }
  }

  const handleDeleteCacheKey = async (key: string) => {
    try {
      const res = await deleteValkeyCache({ key })
      setCacheActionMsg(`키 '${key}' (${res.deleted_count}건) 삭제 완료`)
      await loadPipelineStatus()
    } catch {
      setCacheActionMsg(`키 '${key}' 삭제 실패`)
    }
  }

  const handleAddCacheKey = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!newCacheKey.trim() || !newCacheValue.trim()) return
    try {
      const ttl = Number(newCacheTtl) > 0 ? Number(newCacheTtl) : 300
      await upsertValkeyCache({ key: newCacheKey.trim(), value: newCacheValue.trim(), ttlSeconds: ttl })
      setCacheActionMsg(`키 '${newCacheKey.trim()}' 등록 완료 (TTL ${ttl}s)`)
      await loadPipelineStatus()
    } catch {
      setCacheActionMsg('캐시 키 등록 실패')
    }
  }

  const breakdown = useMemo(() => {
    let waf = 0
    let fluent = 0
    let cloudtrail = 0
    let dlq = 0
    let normal = 0
    let anomaly = 0
    for (const i of items) {
      const src = (i.log_source || i.index || '').toLowerCase()
      if (src.includes('dlq')) dlq++
      else if (src.includes('waf')) waf++
      else if (src.includes('fluent')) fluent++
      else if (src.includes('cloudtrail')) cloudtrail++

      if (!src.includes('dlq')) {
        if (i.is_anomaly) anomaly++
        else normal++
      }
    }
    return { waf, fluent, cloudtrail, dlq, normal, anomaly }
  }, [items])

  return (
    <div ref={topRef} className="space-y-5">
      {/* 0. 4대 인프라 실시간 상태 바 */}
      <section className="bg-slate-900 border border-slate-700 rounded-xl p-4 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <Activity className="w-4 h-4 text-emerald-400" />
            <h3 className="text-sm font-bold text-white">4대 인프라 저지연 수집 · 파이프라인 관제</h3>
          </div>
          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={() => {
                setCacheActionMsg(null)
                setCacheModalOpen(true)
              }}
              className="flex items-center gap-1.5 px-3 py-1 rounded-lg bg-indigo-950 border border-indigo-700 text-xs font-bold text-indigo-200 cursor-pointer"
            >
              <Key className="w-3.5 h-3.5" />
              Valkey 캐시 관리 ({pipelineStatus?.valkey?.total_keys ?? 0})
            </button>
            <button
              type="button"
              onClick={() => void loadPipelineStatus()}
              disabled={pipelineLoading}
              className="flex items-center gap-1 px-2.5 py-1 rounded-lg bg-slate-800 border border-slate-700 text-xs font-semibold text-slate-200 cursor-pointer disabled:opacity-50"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${pipelineLoading ? 'animate-spin' : ''}`} />
              상태 갱신
            </button>
          </div>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-4 gap-3">
          <div className="bg-slate-950 border border-slate-800 rounded-lg p-3 space-y-1">
            <div className="flex items-center justify-between text-xs">
              <span className="font-bold text-slate-200 flex items-center gap-1.5">
                <Layers className="w-3.5 h-3.5 text-sky-400" />
                Kafka 브로커
              </span>
              <span className="px-2 py-0.5 rounded bg-slate-800 text-sky-300 font-mono text-[11px]">
                {pipelineStatus?.kafka?.mode ?? 'LOADING'}
              </span>
            </div>
            <div className="text-xs text-slate-300">
              상태: <strong className="text-white">{pipelineStatus?.kafka?.status ?? '-'}</strong> · 토픽{' '}
              <strong className="text-white">{pipelineStatus?.kafka?.topics?.length ?? 0}</strong>개
            </div>
          </div>

          <div className="bg-slate-950 border border-slate-800 rounded-lg p-3 space-y-1">
            <div className="flex items-center justify-between text-xs">
              <span className="font-bold text-slate-200 flex items-center gap-1.5">
                <HardDrive className="w-3.5 h-3.5 text-emerald-400" />
                OpenSearch
              </span>
              <span className="px-2 py-0.5 rounded bg-emerald-950 text-emerald-300 border border-emerald-800 font-mono text-[11px]">
                {pipelineStatus?.opensearch?.status ?? '-'}
              </span>
            </div>
            <div className="text-xs text-slate-300">
              정상/색인 <strong className="text-emerald-300">{(pipelineStatus?.opensearch?.total_docs ?? 0).toLocaleString()}</strong>건 · DLQ{' '}
              <strong className="text-red-300">{(pipelineStatus?.opensearch?.dlq_docs ?? 0).toLocaleString()}</strong>건
            </div>
          </div>

          <div className="bg-slate-950 border border-slate-800 rounded-lg p-3 space-y-1">
            <div className="flex items-center justify-between text-xs">
              <span className="font-bold text-slate-200 flex items-center gap-1.5">
                <Database className="w-3.5 h-3.5 text-amber-400" />
                PostgreSQL
              </span>
              <span className="px-2 py-0.5 rounded bg-amber-950 text-amber-300 border border-amber-800 font-mono text-[11px]">
                {pipelineStatus?.postgresql?.status ?? '-'}
              </span>
            </div>
            <div className="text-xs text-slate-300 truncate">
              총 <strong className="text-white">{(pipelineStatus?.postgresql?.total_rows ?? 0).toLocaleString()}</strong>행 (audit{' '}
              {pipelineStatus?.postgresql?.tables?.audit_logs ?? 0} · waf {pipelineStatus?.postgresql?.tables?.waf_block_history ?? 0})
            </div>
          </div>

          <div className="bg-slate-950 border border-slate-800 rounded-lg p-3 space-y-1">
            <div className="flex items-center justify-between text-xs">
              <span className="font-bold text-slate-200 flex items-center gap-1.5">
                <Key className="w-3.5 h-3.5 text-indigo-400" />
                Valkey 캐시
              </span>
              <span className="px-2 py-0.5 rounded bg-indigo-950 text-indigo-300 border border-indigo-800 font-mono text-[11px]">
                {pipelineStatus?.valkey?.status ?? '-'}
              </span>
            </div>
            <div className="text-xs text-slate-300">
              활성 키 <strong className="text-indigo-300">{pipelineStatus?.valkey?.total_keys ?? 0}</strong>개 (중복제거·Nonce·룰)
            </div>
          </div>
        </div>
      </section>

      {/* 1. 상단 검색 및 저지연 로그 분류 바 */}
      <form
        onSubmit={handleFilterSubmit}
        className="bg-slate-900 border border-slate-700 rounded-xl p-5 space-y-4"
      >
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-3 border-b border-slate-800 pb-3">
          <div className="flex items-center gap-2">
            <Filter className="w-5 h-5 text-emerald-400" />
            <div>
              <h2 className="text-base font-bold text-white">저지연 수집 로그 식별 · 정규화 피드 (OpenSearch)</h2>
              <p className="text-xs text-slate-400">
                유입된 WAF · Fluent · CloudTrail · DLQ · 정상 이벤트를 실시간으로 식별하고 인덱스별로 정리합니다.
              </p>
            </div>
          </div>

          <div className="flex flex-wrap items-center gap-2.5">
            <button
              type="button"
              onClick={() => void handleInjectSamples()}
              disabled={ingestingSample}
              className="flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-amber-950/80 border border-amber-700 text-xs font-bold text-amber-200 hover:bg-amber-900/70 cursor-pointer disabled:opacity-50"
            >
              <PlusCircle className="w-4 h-4 text-amber-400" />
              {ingestingSample ? '5종 수집 중...' : '샘플 로그 5종 주입 (WAF·Fluent·CT·DLQ·정상)'}
            </button>

            <label className="flex items-center gap-2 cursor-pointer bg-slate-950 border border-slate-700 px-3 py-1.5 rounded-lg">
              <input
                type="checkbox"
                checked={anomalyOnly}
                onChange={(e) => {
                  setAnomalyOnly(e.target.checked)
                  if (e.target.checked && quickCategory === 'NORMAL') {
                    setQuickCategory('ALL')
                    setStatusCode('')
                  }
                }}
                className="w-4 h-4 accent-emerald-500 cursor-pointer"
              />
              <span className="text-xs font-semibold text-slate-100">이상 탐지만</span>
            </label>

            <button
              type="button"
              onClick={() => openReportModal()}
              disabled={items.length === 0}
              className="flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-slate-800 border border-slate-600 text-xs font-semibold text-slate-100 disabled:opacity-40 cursor-pointer"
            >
              <FileText className="w-4 h-4 text-amber-400" />
              분류 리포트
            </button>

            <button
              type="button"
              onClick={() => {
                void loadFeed(null, false)
                void loadPipelineStatus()
              }}
              className="flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-slate-800 border border-slate-600 text-xs font-semibold text-slate-100 cursor-pointer"
            >
              <RefreshCw className="w-4 h-4 text-emerald-400" />
              새로고침
            </button>
          </div>
        </div>

        {/* 6종 빠른 분류 버튼 (전체 · WAF · Fluent · CloudTrail · DLQ · 정상) */}
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-xs font-semibold text-slate-400 mr-1">식별 분류:</span>
            {(
              [
                { id: 'ALL', label: `전체 (${items.length})` },
                { id: 'WAF', label: `WAF (${breakdown.waf})` },
                { id: 'FLUENT', label: `Fluent (${breakdown.fluent})` },
                { id: 'CLOUDTRAIL', label: `CloudTrail (${breakdown.cloudtrail})` },
                { id: 'DLQ', label: `DLQ 격리 (${breakdown.dlq})` },
                { id: 'NORMAL', label: `정상 (${breakdown.normal})` }
              ] as Array<{ id: QuickCategory; label: string }>
            ).map((btn) => {
              const active = quickCategory === btn.id
              const isDlq = btn.id === 'DLQ'
              const isNormal = btn.id === 'NORMAL'
              return (
                <button
                  key={btn.id}
                  type="button"
                  onClick={() => handleSelectQuickCategory(btn.id)}
                  className={`px-3 py-1.5 rounded-lg text-xs font-bold border cursor-pointer transition-colors ${
                    active
                      ? isDlq
                        ? 'bg-red-700 text-white border-red-500'
                        : isNormal
                          ? 'bg-emerald-700 text-white border-emerald-500'
                          : 'bg-emerald-600 text-white border-emerald-500'
                      : isDlq
                        ? 'bg-red-950/50 text-red-200 border-red-800 hover:bg-red-950'
                        : isNormal
                          ? 'bg-emerald-950/40 text-emerald-200 border-emerald-800 hover:bg-emerald-950'
                          : 'bg-slate-950 text-slate-300 border-slate-700 hover:border-slate-600'
                  }`}
                >
                  {btn.label}
                </button>
              )
            })}
          </div>
        </div>

        {/* 필터 5종 + 즉시 검색창 */}
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-6 gap-3">
          <div>
            <label className="block text-xs font-semibold text-slate-200 mb-1">테넌트</label>
            <select
              aria-label="테넌트 필터"
              value={tenantId}
              onChange={(e) => setTenantId(e.target.value)}
              className="w-full bg-slate-950 border border-slate-700 rounded-lg px-3 py-2 text-sm text-slate-100 focus:outline-none focus:border-emerald-500"
            >
              <option value="">전체 테넌트</option>
              <option value="juice-shop">juice-shop</option>
              <option value="apms-sr">apms-sr</option>
              <option value="finance-core">finance-core</option>
            </select>
          </div>

          <div>
            <label className="block text-xs font-semibold text-slate-200 mb-1">상태코드</label>
            <select
              aria-label="상태코드 필터"
              value={statusCode}
              onChange={(e) => setStatusCode(e.target.value)}
              className="w-full bg-slate-950 border border-slate-700 rounded-lg px-3 py-2 text-sm text-slate-100 focus:outline-none focus:border-emerald-500"
            >
              <option value="">전체 상태</option>
              <option value="200">200 정상</option>
              <option value="403">403 차단</option>
              <option value="401">401 인증실패</option>
              <option value="500">500 서버오류</option>
              <option value="404">404 미존재</option>
            </select>
          </div>

          <div>
            <label className="block text-xs font-semibold text-slate-200 mb-1">출발지 IP</label>
            <input
              type="text"
              value={sourceIp}
              onChange={(e) => setSourceIp(e.target.value)}
              placeholder="예: 203.0.113.55"
              className="w-full bg-slate-950 border border-slate-700 rounded-lg px-3 py-2 text-sm text-slate-100 placeholder-slate-500 focus:outline-none focus:border-emerald-500"
            />
          </div>

          <div>
            <label className="block text-xs font-semibold text-slate-200 mb-1">로그 소스</label>
            <input
              type="text"
              value={logSource}
              onChange={(e) => setLogSource(e.target.value)}
              placeholder="waf / fluent / cloudtrail / dlq"
              className="w-full bg-slate-950 border border-slate-700 rounded-lg px-3 py-2 text-sm text-slate-100 placeholder-slate-500 focus:outline-none focus:border-emerald-500"
            />
          </div>

          <div className="lg:col-span-2">
            <label className="block text-xs font-semibold text-slate-200 mb-1">키워드 / URL 경로 검색</label>
            <div className="flex gap-2">
              <input
                type="text"
                value={keyword}
                onChange={(e) => setKeyword(e.target.value)}
                placeholder="경로(/rest/user/login) 또는 메시지 입력 후 Enter"
                className="flex-1 bg-slate-950 border border-slate-700 rounded-lg px-3 py-2 text-sm text-slate-100 placeholder-slate-500 focus:outline-none focus:border-emerald-500"
              />
              <button
                type="submit"
                disabled={loading}
                className="px-4 py-2 rounded-lg bg-emerald-600 text-white text-sm font-bold flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
              >
                <Search className="w-4 h-4" />
                조회
              </button>
              <button
                type="button"
                onClick={handleResetFilters}
                className="px-3 py-2 rounded-lg bg-slate-800 border border-slate-700 text-slate-200 text-sm font-semibold cursor-pointer"
              >
                초기화
              </button>
            </div>
          </div>
        </div>
      </form>

      {ingestFeedback && (
        <div className="bg-emerald-950/70 border border-emerald-700 rounded-xl px-4 py-3 text-xs font-mono text-emerald-200">
          {ingestFeedback}
        </div>
      )}

      {errorMsg && (
        <div className="bg-red-950 border border-red-700 rounded-xl p-4 text-sm text-red-100 flex items-center gap-2">
          <AlertTriangle className="w-5 h-5 text-red-300 shrink-0" />
          <span>{errorMsg}</span>
        </div>
      )}

      {/* 2. 본문: 좌측 저지연 식별 피드 + 우측 빠른 구간 이동 사이드바 */}
      <div className="flex flex-col lg:flex-row gap-5 items-start">
        <div className="flex-1 w-full bg-slate-900 border border-slate-700 rounded-xl overflow-hidden">
          <div className="bg-slate-950 border-b border-slate-700 px-4 py-3 flex items-center justify-between text-xs font-bold text-slate-200">
            <div className="flex items-center gap-3">
              <span className="w-56">소스 · 판정 · 테넌트</span>
              <span>정규화 이벤트 요약 및 대상 인덱스</span>
            </div>
            <div className="hidden md:flex items-center gap-6">
              <span className="w-32 text-right">출발지 IP</span>
              <span className="w-36 text-right">대상 인덱스</span>
              <span className="w-32 text-right">수집 시각</span>
            </div>
          </div>

          {loading ? (
            <div className="p-10 text-center text-sm font-semibold text-slate-200">
              OpenSearch에서 정규화 로그를 불러오는 중입니다...
            </div>
          ) : items.length === 0 ? (
            <div className="p-10 text-center text-sm text-slate-300 space-y-2">
              <p>조건에 일치하는 로그가 없습니다.</p>
              <p className="text-xs text-slate-400">
                상단 <strong className="text-amber-300">[샘플 로그 5종 주입]</strong> 버튼을 누르면 WAF · Fluent · CloudTrail · DLQ · 정상 로그가 즉시 적재됩니다.
              </p>
            </div>
          ) : (
            <div className="divide-y divide-slate-800">
              {(items ?? []).map((item, idx) => {
                const srcBadge = getSourceBadge(item)
                const statusBadge = getStatusBadge(item)
                const isExpanded = expandedId === item.id
                const titleText =
                  item.method || item.path
                    ? `${item.method ? `${item.method} ` : ''}${item.path || ''}`.trim()
                    : item.message || '(원본 페이로드 격리)'

                return (
                  <div
                    key={`${item.index}-${item.id}-${idx}`}
                    ref={(el) => {
                      rowRefs.current[idx] = el
                    }}
                    className="bg-slate-900"
                  >
                    <button
                      type="button"
                      onClick={() => setExpandedId(isExpanded ? null : item.id)}
                      className="w-full text-left px-4 py-3.5 flex flex-col md:flex-row md:items-center justify-between gap-2 cursor-pointer hover:bg-slate-800/40"
                    >
                      <div className="flex items-center gap-2.5 min-w-0 flex-1">
                        <div className="flex items-center gap-1.5 shrink-0">
                          <span className={`text-[11px] font-mono font-bold px-2 py-0.5 rounded ${srcBadge.className}`}>
                            {srcBadge.label}
                          </span>
                          <span className={`text-[11px] font-bold px-2 py-0.5 rounded ${statusBadge.className}`}>
                            {statusBadge.label}
                          </span>
                          <span className="text-[11px] font-mono px-2 py-0.5 rounded bg-slate-800 text-slate-200 border border-slate-700">
                            {item.tenant_id}
                          </span>
                        </div>

                        <div className="min-w-0 flex-1">
                          <p className="text-sm font-semibold text-white truncate">{titleText}</p>
                          {item.message && item.message !== titleText && (
                            <p className="text-xs text-slate-300 truncate mt-0.5">{item.message}</p>
                          )}
                        </div>
                      </div>

                      <div className="flex items-center gap-4 md:gap-6 text-xs font-mono text-slate-200 shrink-0">
                        <span className="md:w-32 md:text-right">{item.source_ip || '-'}</span>
                        <span className="md:w-36 md:text-right text-cyan-300 truncate">{item.index || '-'}</span>
                        <span className="md:w-32 md:text-right text-slate-300">{formatTimestamp(item.timestamp)}</span>
                        {isExpanded ? (
                          <ChevronUp className="w-4 h-4 text-emerald-400" />
                        ) : (
                          <ChevronDown className="w-4 h-4 text-slate-400" />
                        )}
                      </div>
                    </button>

                    {isExpanded && (
                      <div className="bg-slate-950 border-t border-slate-800 px-5 py-4 space-y-4">
                        <div className="flex flex-wrap items-center justify-between gap-2">
                          <span className="text-xs font-mono text-emerald-300">
                            Index: {item.index} | Event ID: {item.id}
                          </span>
                          <div className="flex flex-wrap items-center gap-2">
                            <button
                              type="button"
                              onClick={() => void handleCopyJson(item)}
                              className="flex items-center gap-1.5 px-3 py-1.5 rounded bg-slate-800 border border-slate-700 text-xs font-semibold text-slate-100 cursor-pointer"
                            >
                              <Copy className="w-3.5 h-3.5" />
                              {copiedId === item.id ? '복사됨' : '원본 JSON 복사'}
                            </button>
                            <button
                              type="button"
                              onClick={() => openReportModal(item)}
                              className="flex items-center gap-1.5 px-3 py-1.5 rounded bg-amber-950 border border-amber-700 text-xs font-semibold text-amber-100 cursor-pointer"
                            >
                              <FileText className="w-3.5 h-3.5" />
                              식별 증적 리포트
                            </button>
                            <button
                              type="button"
                              onClick={() => handleAnalyzeWithAi(item)}
                              className="flex items-center gap-1.5 px-3 py-1.5 rounded bg-emerald-950 border border-emerald-700 text-xs font-semibold text-emerald-100 cursor-pointer"
                            >
                              <Sparkles className="w-3.5 h-3.5" />
                              AI 검색으로 패턴 조회
                            </button>
                          </div>
                        </div>

                        <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 text-xs">
                          <div className="bg-slate-900 border border-slate-800 p-2.5 rounded">
                            <div className="text-slate-400">결과(Outcome)</div>
                            <div className="text-slate-100 font-mono font-semibold mt-0.5">{item.outcome || '-'}</div>
                          </div>
                          <div className="bg-slate-900 border border-slate-800 p-2.5 rounded">
                            <div className="text-slate-400">HTTP 메서드</div>
                            <div className="text-slate-100 font-mono font-semibold mt-0.5">{item.method || '-'}</div>
                          </div>
                          <div className="bg-slate-900 border border-slate-800 p-2.5 rounded">
                            <div className="text-slate-400">출발지 IP</div>
                            <div className="text-slate-100 font-mono font-semibold mt-0.5">{item.source_ip || '-'}</div>
                          </div>
                          <div className="bg-slate-900 border border-slate-800 p-2.5 rounded">
                            <div className="text-slate-400">발생 시각</div>
                            <div className="text-slate-100 font-mono font-semibold mt-0.5">{item.timestamp || '-'}</div>
                          </div>
                        </div>

                        <div>
                          <div className="text-xs font-semibold text-slate-300 mb-1.5">전체 ECS 정규화 JSON (_source)</div>
                          <pre className="bg-slate-900 border border-slate-800 rounded-lg p-3 text-xs font-mono text-slate-100 overflow-x-auto max-h-72">
                            {JSON.stringify(item.raw, null, 2)}
                          </pre>
                        </div>
                      </div>
                    )}
                  </div>
                )
              })}
            </div>
          )}

          <div ref={sentinelRef} className="p-4 bg-slate-950 border-t border-slate-800 text-center">
            {loadingMore ? (
              <span className="text-xs font-semibold text-slate-200">다음 200건 로그를 불러오는 중...</span>
            ) : nextCursor ? (
              <button
                type="button"
                onClick={() => void loadFeed(nextCursor, true)}
                className="px-4 py-2 rounded-lg bg-slate-800 border border-slate-600 text-xs font-bold text-slate-100 cursor-pointer"
              >
                다음 200건 이어서 불러오기 (현재 {items.length} / {total}건)
              </button>
            ) : (
              <span className="text-xs text-slate-400">
                {items.length > 0 ? `전체 ${items.length}건 로드를 완료했습니다.` : '조회된 데이터가 없습니다.'}
              </span>
            )}
          </div>
          <div ref={bottomRef} />
        </div>

        {/* 우측 고정 구간 점프 및 식별 분포 사이드바 */}
        <aside className="w-full lg:w-64 shrink-0 lg:sticky lg:top-6 bg-slate-900 border border-slate-700 rounded-xl p-4 space-y-4">
          <div className="border-b border-slate-800 pb-3">
            <h3 className="text-sm font-bold text-white">수집 · 분류 요약</h3>
            <p className="text-xs text-slate-400 mt-1">현재 로드된 로그의 식별 분포입니다.</p>
          </div>

          <div className="bg-slate-950 border border-slate-800 rounded-lg p-3 space-y-1.5 text-xs">
            <div className="flex justify-between text-slate-300">
              <span>로드 / 전체</span>
              <span className="font-mono font-bold text-white">
                {items.length.toLocaleString()} / {total.toLocaleString()}건
              </span>
            </div>
            <div className="flex justify-between text-slate-300">
              <span>정상 (Normal)</span>
              <span className="font-mono font-bold text-emerald-300">{breakdown.normal.toLocaleString()}건</span>
            </div>
            <div className="flex justify-between text-slate-300">
              <span>이상 탐지</span>
              <span className="font-mono font-bold text-amber-300">{breakdown.anomaly.toLocaleString()}건</span>
            </div>
            <div className="flex justify-between text-slate-300">
              <span>DLQ 격리</span>
              <span className="font-mono font-bold text-rose-300">{breakdown.dlq.toLocaleString()}건</span>
            </div>
          </div>

          <div className="space-y-2">
            <div className="text-xs font-semibold text-slate-200">구간 점프</div>
            <div className="grid grid-cols-1 gap-1.5">
              {[
                { label: '최상단 (최신 로그)', pct: 0 },
                { label: '25% 구간으로 이동', pct: 25 },
                { label: '50% 중간 구간으로 이동', pct: 50 },
                { label: '75% 구간으로 이동', pct: 75 },
                { label: '최하단 (로드된 끝)', pct: 100 }
              ].map((btn) => (
                <button
                  key={btn.pct}
                  type="button"
                  disabled={items.length === 0}
                  onClick={() => jumpToPercent(btn.pct)}
                  className="w-full text-left px-3 py-2 rounded-lg bg-slate-950 border border-slate-700 text-xs font-semibold text-slate-100 disabled:opacity-40 cursor-pointer"
                >
                  {btn.label}
                </button>
              ))}
            </div>
          </div>

          <div className="grid grid-cols-2 gap-2 pt-2 border-t border-slate-800">
            <button
              type="button"
              onClick={() => jumpToPercent(0)}
              className="flex items-center justify-center gap-1 py-2 rounded-lg bg-slate-800 border border-slate-600 text-xs font-bold text-white cursor-pointer"
            >
              <ArrowUp className="w-3.5 h-3.5" />
              맨 위
            </button>
            <button
              type="button"
              onClick={() => jumpToPercent(100)}
              className="flex items-center justify-center gap-1 py-2 rounded-lg bg-slate-800 border border-slate-600 text-xs font-bold text-white cursor-pointer"
            >
              <ArrowDown className="w-3.5 h-3.5" />
              맨 아래
            </button>
          </div>
        </aside>
      </div>

      {/* 3. 식별·분류 리포트 모달 */}
      {reportMarkdown && (
        <div className="fixed inset-0 z-50 bg-black/80 flex items-center justify-center p-4">
          <div className="bg-slate-900 border border-slate-700 rounded-xl max-w-3xl w-full max-h-[85vh] flex flex-col">
            <div className="px-5 py-4 border-b border-slate-800 flex items-center justify-between">
              <div className="flex items-center gap-2">
                <FileText className="w-5 h-5 text-amber-400" />
                <h3 className="text-base font-bold text-white">{reportTitle}</h3>
              </div>
              <button
                type="button"
                onClick={() => setReportMarkdown(null)}
                className="px-3 py-1 rounded bg-slate-800 border border-slate-700 text-xs font-bold text-slate-100 cursor-pointer"
              >
                닫기
              </button>
            </div>

            <div className="p-5 overflow-y-auto flex-1">
              <pre className="bg-slate-950 border border-slate-800 rounded-lg p-4 text-xs font-mono text-slate-100 whitespace-pre-wrap">
                {reportMarkdown}
              </pre>
            </div>

            <div className="px-5 py-4 border-t border-slate-800 flex flex-wrap justify-end gap-2">
              <button
                type="button"
                onClick={handleDownloadMarkdown}
                className="flex items-center gap-1.5 px-4 py-2 rounded-lg bg-slate-800 border border-slate-600 text-xs font-bold text-white cursor-pointer"
              >
                <Download className="w-4 h-4" />
                Markdown(.md) 다운로드
              </button>
              <button
                type="button"
                onClick={handlePrintPdf}
                className="flex items-center gap-1.5 px-4 py-2 rounded-lg bg-emerald-600 text-xs font-bold text-white cursor-pointer"
              >
                <Printer className="w-4 h-4" />
                PDF 인쇄 / 저장
              </button>
            </div>
          </div>
        </div>
      )}

      {/* 4. Valkey 캐시 관리 모달 */}
      {cacheModalOpen && (
        <div className="fixed inset-0 z-50 bg-black/80 flex items-center justify-center p-4">
          <div className="bg-slate-900 border border-slate-700 rounded-xl max-w-4xl w-full max-h-[85vh] flex flex-col">
            <div className="px-5 py-4 border-b border-slate-800 flex items-center justify-between">
              <div className="flex items-center gap-2">
                <Key className="w-5 h-5 text-indigo-400" />
                <h3 className="text-base font-bold text-white">
                  Valkey 캐시 관제 ({pipelineStatus?.valkey?.total_keys ?? 0}개 활성 키)
                </h3>
              </div>
              <button
                type="button"
                onClick={() => setCacheModalOpen(false)}
                className="p-1.5 rounded-lg bg-slate-800 border border-slate-700 text-slate-200 cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <div className="p-5 overflow-y-auto flex-1 space-y-4">
              {cacheActionMsg && (
                <div className="bg-indigo-950/70 border border-indigo-700 text-indigo-200 text-xs font-semibold px-3 py-2 rounded-lg">
                  {cacheActionMsg}
                </div>
              )}

              <div className="flex flex-wrap items-center gap-2">
                <span className="text-xs font-semibold text-slate-300">프리픽스 일괄 비우기:</span>
                {['ingest:dedup:', 'dedup:', 'nonce:', 'cache:'].map((pfx) => (
                  <button
                    key={pfx}
                    type="button"
                    onClick={() => void handleDeleteCachePrefix(pfx)}
                    className="flex items-center gap-1 px-2.5 py-1 rounded bg-red-950 border border-red-800 text-xs font-bold text-red-200 cursor-pointer"
                  >
                    <Trash2 className="w-3 h-3" />
                    {pfx}*
                  </button>
                ))}
              </div>

              <form
                onSubmit={(e) => void handleAddCacheKey(e)}
                className="grid grid-cols-1 sm:grid-cols-4 gap-2 bg-slate-950 border border-slate-800 p-3 rounded-lg"
              >
                <input
                  type="text"
                  value={newCacheKey}
                  onChange={(e) => setNewCacheKey(e.target.value)}
                  placeholder="키 이름 (예: cache:waf:rule1)"
                  className="bg-slate-900 border border-slate-700 rounded px-2.5 py-1.5 text-xs text-white"
                />
                <input
                  type="text"
                  value={newCacheValue}
                  onChange={(e) => setNewCacheValue(e.target.value)}
                  placeholder="값 (예: enabled)"
                  className="bg-slate-900 border border-slate-700 rounded px-2.5 py-1.5 text-xs text-white"
                />
                <input
                  type="number"
                  value={newCacheTtl}
                  onChange={(e) => setNewCacheTtl(e.target.value)}
                  placeholder="TTL(초)"
                  className="bg-slate-900 border border-slate-700 rounded px-2.5 py-1.5 text-xs text-white"
                />
                <button
                  type="submit"
                  className="flex items-center justify-center gap-1 px-3 py-1.5 rounded bg-indigo-600 text-xs font-bold text-white cursor-pointer"
                >
                  <Plus className="w-3.5 h-3.5" />
                  캐시 키 추가
                </button>
              </form>

              <div className="border border-slate-800 rounded-lg overflow-hidden">
                <table className="w-full text-left text-xs">
                  <thead className="bg-slate-950 text-slate-300 border-b border-slate-800">
                    <tr>
                      <th className="px-3 py-2">프리픽스</th>
                      <th className="px-3 py-2">키 이름</th>
                      <th className="px-3 py-2">값 요약</th>
                      <th className="px-3 py-2">남은 TTL</th>
                      <th className="px-3 py-2 text-right">작업</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-800">
                    {(pipelineStatus?.valkey?.keys ?? []).length === 0 ? (
                      <tr>
                        <td colSpan={5} className="px-3 py-6 text-center text-slate-400">
                          등록된 Valkey 캐시 키가 없습니다.
                        </td>
                      </tr>
                    ) : (
                      (pipelineStatus?.valkey?.keys ?? []).map((item) => (
                        <tr key={item.key} className="hover:bg-slate-950/60">
                          <td className="px-3 py-2 font-mono text-indigo-300">{item.prefix}</td>
                          <td className="px-3 py-2 font-mono text-white break-all">{item.key}</td>
                          <td className="px-3 py-2 font-mono text-slate-300 truncate max-w-[200px]">
                            {item.value_summary}
                          </td>
                          <td className="px-3 py-2 font-mono text-emerald-300">
                            {item.ttl_seconds >= 0 ? `${item.ttl_seconds}s` : '영구'}
                          </td>
                          <td className="px-3 py-2 text-right">
                            <button
                              type="button"
                              onClick={() => void handleDeleteCacheKey(item.key)}
                              className="px-2 py-1 rounded bg-slate-800 border border-slate-700 text-red-300 font-semibold cursor-pointer"
                            >
                              삭제
                            </button>
                          </td>
                        </tr>
                      ))
                    )}
                  </tbody>
                </table>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  )
}
