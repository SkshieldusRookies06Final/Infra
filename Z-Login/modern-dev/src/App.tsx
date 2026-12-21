import React, { useEffect, useState } from 'react'
import { useAuthStore, LLMProvider } from './store/useAuthStore'
import { requestEphemeralNonce, executeZeroLogQuery, EphemeralQueryResult } from './api/client'
import { AnomalyLogFeed } from './components/AnomalyLogFeed'
import { SocControlPage } from './pages/SocControlPage'
import { LoginScreen } from './components/LoginScreen'
import { Shield, ShieldAlert, Cpu, Sparkles, Terminal, CheckCircle2, Lock, KeyRound, Eye, EyeOff, Trash2, ListFilter, Database, LogOut, RefreshCw } from 'lucide-react'

export function App() {
  const {
    tenantId, actorId, role, isAuthenticated, isRestoring, restoreSession, rotateSessionNow, lastRotatedAt, logout, setTenantId, activeNonce, lastConsumedNonce,
    llmProvider, llmApiKey, llmModel,
    setLlmProvider, setLlmApiKey, setLlmModel, clearLlmApiKey
  } = useAuthStore()

  const [activeTab, setActiveTab] = useState<'soc' | 'feed' | 'ai'>('soc')
  const [prompt, setPrompt] = useState('192.168.1.100 계정 admin@bank.internal 의 비정상 500 에러 및 출금 1234567890 로그 검색해줘')
  const [loading, setLoading] = useState(false)
  const [result, setResult] = useState<EphemeralQueryResult | null>(null)
  const [errorMsg, setErrorMsg] = useState<string | null>(null)
  const [nonceReplayError, setNonceReplayError] = useState<string | null>(null)
  const [showApiKey, setShowApiKey] = useState(false)

  const handleSearch = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!prompt.trim()) return

    setLoading(true)
    setErrorMsg(null)
    setNonceReplayError(null)

    try {
      // 1. Spring Boot로부터 60초 단기 티켓 획득
      const nonce = await requestEphemeralNonce()

      // 2. FastAPI 무상태 패스스루 엔진으로 전달 (BYOK 헤더 + PII 가명화 + 일회성 소멸)
      const queryResult = await executeZeroLogQuery(prompt, nonce)
      setResult(queryResult)
    } catch (err: unknown) {
      const error = err as { response?: { data?: { detail?: string } }; message?: string }
      setErrorMsg(error.response?.data?.detail || error.message || '쿼리 변환 중 오류가 발생했습니다.')
    } finally {
      setLoading(false)
    }
  }

  // 재사용(Replay) 공격 방어 검증 테스트
  const handleTestReplayAttack = async () => {
    if (!lastConsumedNonce) return
    setNonceReplayError(null)

    try {
      await executeZeroLogQuery('동일 Nonce 재전송 공격 시도', lastConsumedNonce)
      setNonceReplayError('오류: 이미 폐기된 Nonce가 승인되었습니다! (보안 실패)')
    } catch (err: unknown) {
      const error = err as { response?: { status?: number; data?: { detail?: string } } }
      if (error.response?.status === 403) {
        setNonceReplayError('403 Forbidden 정상 차단 성공: 이미 소멸된 1회용 Nonce입니다. (보안 통과)')
      } else {
        setNonceReplayError(`차단됨: ${error.response?.data?.detail || '요청 거부'}`)
      }
    }
  }

  useEffect(() => {
    if (isRestoring) {
      restoreSession()
    }
  }, [isRestoring, restoreSession])

  useEffect(() => {
    const onStorage = (e: StorageEvent) => {
      if (e.key === 'zerolog_soc_active_session') {
        if (!e.newValue) {
          useAuthStore.setState({
            accessToken: null,
            refreshToken: null,
            permissions: [],
            isAuthenticated: false,
            isRestoring: false,
          })
        } else {
          void restoreSession()
        }
      }
    }
    window.addEventListener('storage', onStorage)
    return () => window.removeEventListener('storage', onStorage)
  }, [restoreSession])

  if (isRestoring) {
    return (
      <div className="min-h-screen bg-slate-950 text-slate-300 flex items-center justify-center font-mono text-xs">
        Valkey Lua RTR 세션 토큰 회전 검증 중...
      </div>
    )
  }

  if (!isAuthenticated) {
    return <LoginScreen />
  }

  return (
    <div className="max-w-7xl mx-auto px-4 py-6">
      {/* 헤더 */}
      <header className="flex flex-col md:flex-row md:items-center justify-between border-b border-slate-800 pb-6 mb-8 gap-4">
        <div>
          <div className="flex items-center gap-2">
            <Shield className="w-8 h-8 text-emerald-400" />
            <h1 className="text-2xl font-bold tracking-tight text-white">Zero-Log Platform</h1>
            <span className="bg-emerald-950 text-emerald-400 border border-emerald-800 text-xs px-2.5 py-0.5 rounded-full font-mono">
              Stateless BYOK
            </span>
          </div>
          <p className="text-sm text-slate-400 mt-1">
            비저장 패스스루(Stateless Pass-through) + 일회성 Nonce + 사용자 소유 키(BYOK) 휘발성 엔진
          </p>
        </div>

        {/* 테넌트 세션 정보 (인메모리) */}
        <div className="flex items-center gap-3 bg-slate-900 border border-slate-800 p-3 rounded-lg text-xs font-mono">
          <div className="flex items-center gap-1.5 text-slate-300">
            <Lock className="w-4 h-4 text-amber-400" />
            <span>Tenant:</span>
            <input
              type="text"
              value={tenantId}
              onChange={(e) => setTenantId(e.target.value)}
              className="bg-slate-950 border border-slate-700 px-2 py-0.5 rounded text-emerald-300 w-28 focus:outline-none"
            />
          </div>
          <div className="text-slate-500">|</div>
          <div className="text-slate-400">
            Actor: <span className="text-slate-200">{actorId}</span>
          </div>
          <span className="px-2 py-0.5 rounded bg-emerald-950 text-emerald-300 border border-emerald-700 font-bold">
            {role}
          </span>
          <button
            type="button"
            onClick={() => rotateSessionNow()}
            className="flex items-center gap-1 px-2 py-1 rounded bg-slate-800 hover:bg-emerald-950/70 text-cyan-300 border border-slate-700 cursor-pointer"
            title={lastRotatedAt ? `마지막 RTR 회전: ${lastRotatedAt}` : 'Refresh Token Rotation 즉시 실행'}
          >
            <RefreshCw className="w-3 h-3" />
            RTR 회전
          </button>
          <button
            type="button"
            onClick={() => logout()}
            className="flex items-center gap-1 px-2 py-1 rounded bg-slate-800 hover:bg-red-950/70 text-slate-300 hover:text-red-300 border border-slate-700 cursor-pointer"
            title="로그아웃 (인메모리 토큰 폐기)"
          >
            <LogOut className="w-3.5 h-3.5" />
            로그아웃
          </button>
        </div>
      </header>

      {/* 상단 탭 전환 바: 신형(PG Control-Plane) vs 구형(Legacy ES 직결 보존) */}
      <nav className="flex flex-wrap items-center gap-2 mb-6 border-b border-slate-800 pb-3" aria-label="주요 기능 탭">
        <button
          type="button"
          onClick={() => setActiveTab('soc')}
          className={`flex items-center gap-2 px-4 py-2.5 rounded-lg text-sm font-bold border cursor-pointer ${
            activeTab === 'soc'
              ? 'bg-emerald-950 text-emerald-200 border-emerald-600'
              : 'bg-slate-900 text-slate-300 border-slate-700'
          }`}
        >
          <Database className="w-4 h-4 text-emerald-400" />
          PG 관제 센터 (신형)
        </button>
        <button
          type="button"
          onClick={() => setActiveTab('feed')}
          className={`flex items-center gap-2 px-4 py-2.5 rounded-lg text-sm font-bold border cursor-pointer ${
            activeTab === 'feed'
              ? 'bg-amber-950/70 text-amber-200 border-amber-600'
              : 'bg-slate-900 text-slate-400 border-slate-700'
          }`}
        >
          <ListFilter className="w-4 h-4" />
          이상 탐지 로그 피드 (구형 ES)
        </button>
        <button
          type="button"
          onClick={() => setActiveTab('ai')}
          className={`flex items-center gap-2 px-4 py-2.5 rounded-lg text-sm font-bold border cursor-pointer ${
            activeTab === 'ai'
              ? 'bg-amber-950/70 text-amber-200 border-amber-600'
              : 'bg-slate-900 text-slate-400 border-slate-700'
          }`}
        >
          <Sparkles className="w-4 h-4" />
          Zero-Log AI 검색 (구형)
        </button>
      </nav>

      {activeTab === 'soc' ? (
        <SocControlPage onPivotToAi={(nextPrompt) => { setPrompt(nextPrompt); setActiveTab('ai'); }} />
      ) : activeTab === 'feed' ? (
        <AnomalyLogFeed
          onSendToAiSearch={(nextPrompt) => {
            setPrompt(nextPrompt)
            setActiveTab('ai')
          }}
        />
      ) : (
        <>
          {/* BYOK (Bring Your Own Key) 비저장 패스스루 설정 패널 */}
      <div className="bg-slate-900/80 border border-slate-800 rounded-xl p-5 mb-8">
        <div className="flex items-center justify-between mb-4 border-b border-slate-800/80 pb-3">
          <div className="flex items-center gap-2">
            <KeyRound className="w-4 h-4 text-amber-400" />
            <h3 className="text-sm font-semibold text-slate-200">AI 모델 제공자 & 비저장 API 키 설정 (BYOK)</h3>
          </div>
          <div className="text-[11px] font-mono text-emerald-400 bg-emerald-950/60 border border-emerald-800/60 px-2.5 py-0.5 rounded-full flex items-center gap-1">
            <CheckCircle2 className="w-3 h-3" />
            RAM 인메모리 휘발 · 서버 DB 비저장
          </div>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          {/* 공급자 선택 */}
          <div>
            <label className="block text-xs font-mono text-slate-400 mb-1.5">LLM Provider</label>
            <div className="grid grid-cols-4 gap-2">
              {(['ollama', 'openai', 'anthropic', 'gemini'] as LLMProvider[]).map((prov) => (
                <button
                  key={prov}
                  type="button"
                  onClick={() => setLlmProvider(prov)}
                  className={`py-2 px-3 rounded-lg text-xs font-mono uppercase tracking-wider transition-all cursor-pointer ${
                    llmProvider === prov
                      ? 'bg-emerald-600 text-white font-bold shadow-md shadow-emerald-900/40 border border-emerald-500'
                      : 'bg-slate-950 text-slate-400 border border-slate-800 hover:border-slate-700'
                  }`}
                >
                  {prov}
                </button>
              ))}
            </div>
            <div className="text-[11px] text-slate-500 mt-1.5 font-mono">
              {llmProvider === 'ollama' && '• 로컬 iGPU 가속 모델 (qwen2.5-coder:1.5b) - 키 불필요'}
              {llmProvider === 'openai' && '• OpenAI GPT-4o-mini / GPT-4o (클라이언트 직접 전송)'}
              {llmProvider === 'anthropic' && '• Anthropic Claude 3.5 Sonnet (클라이언트 직접 전송)'}
              {llmProvider === 'gemini' && '• Google Gemini 1.5 Flash (클라이언트 직접 전송)'}
            </div>
          </div>

          {/* API Key 및 커스텀 모델 입력 (외부 LLM 선택 시) */}
          <div>
            {llmProvider !== 'ollama' ? (
              <div className="space-y-3">
                <div>
                  <div className="flex items-center justify-between mb-1">
                    <label className="text-xs font-mono text-slate-400">사용자 소유 API Key (일회성 전송)</label>
                    {llmApiKey && (
                      <button
                        type="button"
                        onClick={clearLlmApiKey}
                        className="text-[11px] text-red-400 hover:text-red-300 flex items-center gap-1 cursor-pointer font-mono"
                      >
                        <Trash2 className="w-3 h-3" /> 메모리 비우기
                      </button>
                    )}
                  </div>
                  <div className="relative">
                    <input
                      type={showApiKey ? 'text' : 'password'}
                      value={llmApiKey}
                      onChange={(e) => setLlmApiKey(e.target.value)}
                      placeholder={
                        llmProvider === 'openai' ? 'sk-proj-...' :
                        llmProvider === 'anthropic' ? 'sk-ant-...' : 'AIzaSy...'
                      }
                      className="w-full bg-slate-950 border border-slate-700 rounded-lg px-3 py-2 text-xs font-mono text-amber-300 focus:outline-none focus:border-amber-500 pr-10"
                    />
                    <button
                      type="button"
                      onClick={() => setShowApiKey(!showApiKey)}
                      className="absolute right-2.5 top-2.5 text-slate-500 hover:text-slate-300 cursor-pointer"
                    >
                      {showApiKey ? <EyeOff className="w-3.5 h-3.5" /> : <Eye className="w-3.5 h-3.5" />}
                    </button>
                  </div>
                </div>

                <div>
                  <label className="block text-xs font-mono text-slate-400 mb-1">Custom Model (선택)</label>
                  <input
                    type="text"
                    value={llmModel}
                    onChange={(e) => setLlmModel(e.target.value)}
                    placeholder={
                      llmProvider === 'openai' ? 'gpt-4o-mini (기본값)' :
                      llmProvider === 'anthropic' ? 'claude-3-5-sonnet-20241022 (기본값)' : 'gemini-1.5-flash (기본값)'
                    }
                    className="w-full bg-slate-950 border border-slate-800 rounded-lg px-3 py-1.5 text-xs font-mono text-slate-200 focus:outline-none focus:border-slate-600"
                  />
                </div>
              </div>
            ) : (
              <div className="h-full flex flex-col justify-center bg-slate-950/60 border border-slate-800/80 rounded-lg p-3 text-xs font-mono text-slate-400">
                <span className="text-emerald-400 font-bold mb-1">✓ 외부 네트워크 유출 완전 차단</span>
                로컬 폐쇄망 Ollama 인스턴스에서 수행되므로 별도의 API 키 입력 없이 즉시 동작합니다.
              </div>
            )}
          </div>
        </div>
      </div>

      {/* 실시간 보안 상태 카드 */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4 mb-8">
        <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-4">
          <div className="flex items-center justify-between text-slate-400 text-sm mb-2">
            <span>단기 Nonce 상태</span>
            <ShieldAlert className="w-4 h-4 text-cyan-400" />
          </div>
          <div className="font-mono text-xs text-slate-200 truncate">
            {activeNonce ? (
              <span className="text-amber-400">발급됨: {activeNonce.slice(0, 18)}...</span>
            ) : lastConsumedNonce ? (
              <span className="text-emerald-400 flex items-center gap-1">
                <CheckCircle2 className="w-3.5 h-3.5" /> 1회성 영구 폐기 완료
              </span>
            ) : (
              <span className="text-slate-500">대기 중</span>
            )}
          </div>
        </div>

        <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-4">
          <div className="flex items-center justify-between text-slate-400 text-sm mb-2">
            <span>실행 모드</span>
            <Cpu className="w-4 h-4 text-purple-400" />
          </div>
          <div className="text-xs font-mono text-purple-300">
            {llmProvider.toUpperCase()} {llmModel ? `(${llmModel})` : '(Default Model)'}
          </div>
        </div>

        <div className="bg-slate-900/60 border border-slate-800 rounded-xl p-4">
          <div className="flex items-center justify-between text-slate-400 text-sm mb-2">
            <span>프라이버시 & 휘발성</span>
            <Sparkles className="w-4 h-4 text-emerald-400" />
          </div>
          <div className="text-xs font-mono text-emerald-400">
            Zero-Persistence & Audit SHA-256 Only
          </div>
        </div>
      </div>

      {/* 검색 입력 폼 */}
      <form onSubmit={handleSearch} className="mb-8">
        <div className="flex flex-col gap-2">
          <label className="text-xs font-mono text-slate-400 flex items-center gap-1.5">
            <Terminal className="w-3.5 h-3.5 text-emerald-400" />
            자연어 검색어 입력 (IP, 이메일, 계좌번호 자동 가명화):
          </label>
          <div className="flex gap-2">
            <input
              type="text"
              value={prompt}
              onChange={(e) => setPrompt(e.target.value)}
              placeholder="예: 10.0.0.1 로그인 실패 및 에러 로그 찾아줘"
              className="flex-1 bg-slate-900 border border-slate-700 rounded-lg px-4 py-3 text-sm text-slate-100 placeholder-slate-500 focus:outline-none focus:border-emerald-500 font-mono"
            />
            <button
              type="submit"
              disabled={loading}
              className="bg-emerald-600 hover:bg-emerald-500 disabled:bg-slate-800 text-white font-medium px-6 py-3 rounded-lg text-sm transition-colors flex items-center gap-2 whitespace-nowrap cursor-pointer"
            >
              {loading ? '변환 및 소멸 중...' : '검색 (Zero-Log)'}
            </button>
          </div>
        </div>
      </form>

      {/* 에러 안내 */}
      {errorMsg && (
        <div className="bg-red-950/50 border border-red-800 text-red-300 px-4 py-3 rounded-lg mb-6 text-sm">
          {errorMsg}
        </div>
      )}

      {/* 결과 표시 영역 */}
      {result && (
        <div className="space-y-6">
          <div className="bg-slate-900 border border-slate-800 rounded-xl overflow-hidden">
            <div className="bg-slate-950/80 px-4 py-3 border-b border-slate-800 flex items-center justify-between">
              <span className="text-xs font-mono text-emerald-400 flex items-center gap-1.5">
                <CheckCircle2 className="w-4 h-4" /> OpenSearch Read-Only DSL 생성 성공
              </span>
              <span className="text-xs font-mono text-slate-400">
                Index: <span className="text-slate-200">{result.target_index}</span>
              </span>
            </div>
            <div className="p-4">
              <pre className="text-xs font-mono text-cyan-300 overflow-x-auto bg-slate-950 p-4 rounded-lg">
                {JSON.stringify(result.generated_dsl, null, 2)}
              </pre>
            </div>
            <div className="bg-slate-950/50 px-4 py-2.5 border-t border-slate-800/80 flex flex-wrap items-center justify-between text-[11px] font-mono text-slate-400 gap-2">
              <div>
                인메모리 선제 가명화 항목: <span className="text-amber-400 font-bold">{result.tokens_anonymized_count}개 식별자</span>
              </div>
              <div>
                원문 비저장 해시: <span className="text-slate-300">{result.audit_sha256.slice(0, 24)}...</span>
              </div>
            </div>
          </div>

          {/* Replay Attack 방어 시연 버튼 */}
          {lastConsumedNonce && (
            <div className="bg-slate-900/40 border border-dashed border-slate-800 rounded-xl p-4 flex flex-col sm:flex-row items-center justify-between gap-4">
              <div>
                <h4 className="text-xs font-bold text-slate-300 uppercase tracking-wider">단기 일회용 보안 검증</h4>
                <p className="text-xs text-slate-400">
                  직전 쿼리에 사용되어 이미 Valkey에서 소멸(GETDEL)된 Nonce로 재요청을 시도합니다.
                </p>
              </div>
              <button
                type="button"
                onClick={handleTestReplayAttack}
                className="bg-slate-800 hover:bg-slate-700 text-amber-300 border border-amber-800/50 px-4 py-2 rounded-lg text-xs font-mono transition-colors whitespace-nowrap cursor-pointer"
              >
                소멸된 Nonce 재사용 공격 테스트
              </button>
            </div>
          )}

          {nonceReplayError && (
            <div className="bg-slate-900 border border-amber-800/60 text-amber-300 px-4 py-3 rounded-lg text-xs font-mono">
              {nonceReplayError}
            </div>
          )}
        </div>
      )}
        </>
      )}
    </div>
  )
}
