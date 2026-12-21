import { create } from 'zustand'

export type LLMProvider = 'ollama' | 'openai' | 'anthropic' | 'gemini'
export type SocRole = 'ADMIN' | 'OPERATOR' | 'VIEWER'

const ACTIVE_SESSION_KEY = 'zerolog_soc_active_session'

interface PersistedSession {
  tenantId: string
  actorId: string
  role: SocRole
  permissions: string[]
  refreshToken: string
  loggedInAt: string
}

interface AuthState {
  tenantId: string
  actorId: string
  role: SocRole
  permissions: string[]
  accessToken: string | null
  refreshToken: string | null
  isAuthenticated: boolean
  isRestoring: boolean
  loggedInAt: string | null
  lastRotatedAt: string | null

  activeNonce: string | null
  lastConsumedNonce: string | null

  // BYOK 인메모리 휘발성 상태
  llmProvider: LLMProvider
  llmApiKey: string
  llmModel: string

  setTenantId: (tenantId: string) => void
  setActorId: (actorId: string) => void
  setActiveNonce: (nonce: string | null) => void
  consumeNonce: (nonce: string) => void
  setLlmProvider: (provider: LLMProvider) => void
  setLlmApiKey: (key: string) => void
  setLlmModel: (model: string) => void
  clearLlmApiKey: () => void

  login: (username: string, password: string, requestedRole?: SocRole) => Promise<string>
  restoreSession: () => Promise<boolean>
  rotateSessionNow: () => Promise<boolean>
  logout: () => Promise<void>
}

function saveSessionMeta(meta: PersistedSession | null) {
  try {
    if (!meta) {
      localStorage.removeItem(ACTIVE_SESSION_KEY)
    } else {
      localStorage.setItem(ACTIVE_SESSION_KEY, JSON.stringify(meta))
    }
  } catch {
    // ignore storage restriction
  }
}

function loadSessionMeta(): PersistedSession | null {
  try {
    const raw = localStorage.getItem(ACTIVE_SESSION_KEY)
    return raw ? (JSON.parse(raw) as PersistedSession) : null
  } catch {
    return null
  }
}

// StrictMode 및 다중 컴포넌트 동시 마운트 시 RTR 중복 호출 방지용 싱글플라이트 락
let refreshInFlight: Promise<boolean> | null = null

export const useAuthStore = create<AuthState>((set, get) => {
  const saved = loadSessionMeta()

  return {
    tenantId: saved?.tenantId || 'finance-core',
    actorId: saved?.actorId || 'hwang.inchan',
    role: saved?.role || 'ADMIN',
    permissions: saved?.permissions || [],
    accessToken: null,
    refreshToken: saved?.refreshToken || null,
    isAuthenticated: Boolean(saved?.refreshToken),
    isRestoring: Boolean(saved?.refreshToken),
    loggedInAt: saved?.loggedInAt || null,
    lastRotatedAt: null,

    activeNonce: null,
    lastConsumedNonce: null,

    llmProvider: 'ollama',
    llmApiKey: '',
    llmModel: '',

    setTenantId: (tenantId) => set({ tenantId }),
    setActorId: (actorId) => set({ actorId }),
    setActiveNonce: (activeNonce) => set({ activeNonce }),
    consumeNonce: (nonce) => set({ activeNonce: null, lastConsumedNonce: nonce }),
    setLlmProvider: (llmProvider) => set({ llmProvider }),
    setLlmApiKey: (llmApiKey) => set({ llmApiKey }),
    setLlmModel: (llmModel) => set({ llmModel }),
    clearLlmApiKey: () => set({ llmApiKey: '' }),

    login: async (username, password, requestedRole = 'ADMIN') => {
      // 이미 로그인된 활성 세션이 존재하면 로그아웃 전까지 신규 로그인 차단
      const existing = loadSessionMeta()
      if (existing?.refreshToken) {
        throw new Error(
          `이미 '${existing.actorId}' (${existing.role}) 계정으로 로그인되어 있습니다. 먼저 로그아웃한 뒤 다시 시도하세요.`
        )
      }

      const { tenantId } = get()
      let res: Response
      try {
        res = await fetch('/api/v1/auth/login', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            username,
            password,
            tenantId,
            requestedRole,
            role: requestedRole,
          }),
        })
      } catch {
        throw new Error('Control-Plane(:8080) 연결이 일시 중단되었습니다. 잠시 후 다시 시도하세요.')
      }

      if (!res.ok) {
        throw new Error(`인증 실패: HTTP ${res.status}`)
      }
      const data = await res.json()
      const token: string = data.access_token || data.accessToken
      const refresh: string = data.refresh_token || data.refreshToken
      const rawRole = String(data.role || requestedRole).replace('ROLE_', '') as SocRole
      const permissions: string[] = Array.isArray(data.permissions) ? data.permissions : []
      const nowStr = new Date().toLocaleTimeString('ko-KR')

      saveSessionMeta({
        tenantId,
        actorId: username,
        role: rawRole,
        permissions,
        refreshToken: refresh,
        loggedInAt: nowStr,
      })

      set({
        actorId: username,
        role: rawRole,
        permissions,
        accessToken: token,
        refreshToken: refresh,
        isAuthenticated: Boolean(token),
        isRestoring: false,
        loggedInAt: nowStr,
        lastRotatedAt: nowStr,
      })
      return token
    },

    restoreSession: async () => {
      if (refreshInFlight) {
        return refreshInFlight
      }

      const savedMeta = loadSessionMeta()
      if (!savedMeta?.refreshToken) {
        set({ isAuthenticated: false, isRestoring: false })
        return false
      }

      // 이미 메모리에 유효한 accessToken이 확보되어 있다면 불필요한 회전 생략
      if (get().accessToken) {
        set({ isAuthenticated: true, isRestoring: false })
        return true
      }

      set({ isRestoring: true })
      refreshInFlight = (async () => {
        try {
          const res = await fetch('/api/v1/auth/refresh', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ refreshToken: savedMeta.refreshToken }),
          })
          if (res.status === 401 || res.status === 403) {
            // 실제 만료/폐기된 경우에만 세션 정리
            saveSessionMeta(null)
            set({
              accessToken: null,
              refreshToken: null,
              permissions: [],
              isAuthenticated: false,
              isRestoring: false,
              loggedInAt: null,
            })
            return false
          }
          if (!res.ok) {
            // 일시적 서버/프록시 오류 시 기존 로그인 세션 상태 유지
            set({ isAuthenticated: true, isRestoring: false })
            return false
          }

          const data = await res.json()
          const nextAccess: string = data.access_token || data.accessToken
          const nextRefresh: string = data.refresh_token || data.refreshToken

          saveSessionMeta({
            ...savedMeta,
            refreshToken: nextRefresh,
          })

          set({
            tenantId: savedMeta.tenantId,
            actorId: savedMeta.actorId,
            role: savedMeta.role,
            permissions: savedMeta.permissions,
            accessToken: nextAccess,
            refreshToken: nextRefresh,
            isAuthenticated: true,
            isRestoring: false,
            loggedInAt: savedMeta.loggedInAt,
            lastRotatedAt: new Date().toLocaleTimeString('ko-KR'),
          })
          return true
        } catch {
          // 네트워크 일시 단절(ERR_CONNECTION_RESET 등) 시 기존 세션 유지
          set({ isAuthenticated: true, isRestoring: false })
          return false
        } finally {
          refreshInFlight = null
        }
      })()

      return refreshInFlight
    },

    rotateSessionNow: async () => {
      if (refreshInFlight) return refreshInFlight
      const savedMeta = loadSessionMeta()
      if (!savedMeta?.refreshToken) return false

      refreshInFlight = (async () => {
        try {
          const res = await fetch('/api/v1/auth/refresh', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ refreshToken: savedMeta.refreshToken }),
          })
          if (!res.ok) return false
          const data = await res.json()
          const nextAccess: string = data.access_token || data.accessToken
          const nextRefresh: string = data.refresh_token || data.refreshToken

          saveSessionMeta({ ...savedMeta, refreshToken: nextRefresh })
          set({
            accessToken: nextAccess,
            refreshToken: nextRefresh,
            lastRotatedAt: new Date().toLocaleTimeString('ko-KR'),
          })
          return true
        } catch {
          return false
        } finally {
          refreshInFlight = null
        }
      })()

      return refreshInFlight
    },

    logout: async () => {
      const { accessToken, refreshToken } = get()
      if (refreshToken) {
        await fetch('/api/v1/auth/logout', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            ...(accessToken ? { Authorization: `Bearer ${accessToken}` } : {}),
          },
          body: JSON.stringify({ refreshToken }),
        }).catch(() => {})
      }
      saveSessionMeta(null)
      set({
        accessToken: null,
        refreshToken: null,
        permissions: [],
        isAuthenticated: false,
        isRestoring: false,
        loggedInAt: null,
        lastRotatedAt: null,
      })
    },
  }
})
