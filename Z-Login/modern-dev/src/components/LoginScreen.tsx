import React, { useState } from 'react';
import { useAuthStore, SocRole } from '../store/useAuthStore';
import {
  Shield,
  Lock,
  UserCheck,
  KeyRound,
  AlertCircle,
  Building2,
  CheckSquare,
  ShieldCheck,
  Server,
} from 'lucide-react';

const ROLE_DETAILS: Record<
  SocRole,
  { title: string; badge: string; scopes: string[]; desc: string }
> = {
  ADMIN: {
    title: '보안관제 총괄 관리자 (ADMIN)',
    badge: 'FULL CONTROL',
    scopes: ['log:read', 'ai:query', 'audit:export', 'auth:revoke'],
    desc: '탐지 정책 활성/비활성 제어, 전체 경보 트리아지, 감사 원장 내보내기 및 세션 강제 만료 권한',
  },
  OPERATOR: {
    title: '침해대응 분석 요원 (OPERATOR)',
    badge: 'TRIAGE & AI',
    scopes: ['log:read', 'ai:query'],
    desc: '실시간 경보 조사(ACK)·정탐/오탐 판정 종결, 로그 검색 및 Zero-Log AI 심층 질의 권한',
  },
  VIEWER: {
    title: '관제 모니터링 열람자 (VIEWER)',
    badge: 'READ ONLY',
    scopes: ['log:read'],
    desc: '대시보드 현황, 탐지 경보 목록 및 정규화 이벤트 피드 읽기 전용 권한 (변경 차단)',
  },
};

export const LoginScreen: React.FC = () => {
  const { tenantId, actorId, role: activeRole, isAuthenticated, loggedInAt, setTenantId, login, logout } = useAuthStore();
  const [username, setUsername] = useState('hwang.inchan');
  const [password, setPassword] = useState('ZeroLog@2026!');
  const [role, setRole] = useState<SocRole>('ADMIN');
  const [pledgeChecked, setPledgeChecked] = useState(true);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!pledgeChecked) {
      setError('보안관제 데이터 취급 및 비저장(Zero-Log) 보안 서약에 동의해야 합니다.');
      return;
    }
    if (!username.trim() || !password.trim()) return;
    setLoading(true);
    setError(null);
    try {
      await login(username.trim(), password, role);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Control-Plane(:8080) 인증 서버에 연결할 수 없습니다.');
    } finally {
      setLoading(false);
    }
  };

  const currentRoleInfo = ROLE_DETAILS[role];

  return (
    <div className="min-h-screen bg-slate-950 text-slate-100 flex items-center justify-center p-4">
      <div className="w-full max-w-4xl grid grid-cols-1 lg:grid-cols-12 bg-slate-900 border border-slate-800 rounded-2xl overflow-hidden shadow-2xl">
        {/* 좌측: ZeroLog SOC 아키텍처 및 RBAC 권한 안내 패널 */}
        <div className="lg:col-span-5 bg-slate-950/90 border-b lg:border-b-0 lg:border-r border-slate-800 p-7 flex flex-col justify-between">
          <div className="space-y-5">
            <div className="flex items-center gap-3">
              <div className="p-2.5 rounded-xl bg-emerald-950 border border-emerald-700/60">
                <Shield className="w-7 h-7 text-emerald-400" />
              </div>
              <div>
                <div className="text-[11px] font-mono uppercase tracking-widest text-emerald-400">
                  ZEROLOG SECURITY OPS
                </div>
                <h1 className="text-lg font-bold text-white">통합 보안관제 인증 게이트</h1>
              </div>
            </div>

            <p className="text-xs text-slate-400 leading-relaxed">
              Spring Boot Control-Plane과 Valkey(Redis) Lua 원자적{' '}
              <span className="text-emerald-300 font-mono">Refresh Token Rotation</span>을 통해
              세션을 보호하며, 새로고침(F5) 시에도 1회용 토큰 회전으로 안전하게 세션을 유지합니다.
            </p>

            {/* 선택된 역할의 부여 권한(Scopes) 미리보기 */}
            <div className="bg-slate-900/90 border border-slate-800 rounded-xl p-4 space-y-2.5">
              <div className="flex items-center justify-between">
                <span className="text-xs font-bold text-slate-200">{currentRoleInfo.title}</span>
                <span className="text-[10px] font-mono px-2 py-0.5 rounded bg-emerald-950 text-emerald-300 border border-emerald-800">
                  {currentRoleInfo.badge}
                </span>
              </div>
              <p className="text-[11px] text-slate-400 leading-relaxed">{currentRoleInfo.desc}</p>
              <div className="flex flex-wrap gap-1.5 pt-1">
                {currentRoleInfo.scopes.map((sc) => (
                  <span
                    key={sc}
                    className="text-[10px] font-mono px-2 py-0.5 rounded bg-slate-950 text-cyan-300 border border-slate-800"
                  >
                    SCOPE_{sc}
                  </span>
                ))}
              </div>
            </div>
          </div>

          <div className="pt-6 mt-6 border-t border-slate-800/80 space-y-2 text-[11px] font-mono text-slate-500">
            <div className="flex items-center gap-2">
              <Server className="w-3.5 h-3.5 text-emerald-500" />
              <span>Endpoint: POST /api/v1/auth/login (JWT RTR)</span>
            </div>
            <div className="flex items-center gap-2">
              <ShieldCheck className="w-3.5 h-3.5 text-cyan-500" />
              <span>Access TTL: 15m · Refresh TTL: 7d (Atomic Lua)</span>
            </div>
          </div>
        </div>

        {/* 우측: 요원 로그인 폼 */}
        <div className="lg:col-span-7 p-7">
          {isAuthenticated ? (
            <div className="bg-slate-950 border border-emerald-700/70 rounded-xl p-5 space-y-4">
              <div className="flex items-center gap-2 text-emerald-400 text-sm font-bold">
                <Lock className="w-4 h-4" />
                <span>이미 활성화된 관제 세션이 유지 중입니다</span>
              </div>
              <p className="text-xs text-slate-300 leading-relaxed">
                현재 <strong className="text-white font-mono">{actorId}</strong> ({activeRole}) 계정이 로그인되어 있어,
                로그아웃하기 전까지 다른 계정으로 중복 로그인할 수 없습니다.
              </p>
              <div className="text-[11px] font-mono text-slate-400 bg-slate-900 border border-slate-800 rounded-lg p-3 space-y-1">
                <div>Tenant: <span className="text-emerald-300">{tenantId}</span></div>
                <div>Actor: <span className="text-slate-200">{actorId}</span> ({activeRole})</div>
                {loggedInAt && <div>세션 시작: <span className="text-slate-300">{loggedInAt}</span></div>}
              </div>
              <button
                type="button"
                onClick={() => void logout()}
                className="w-full py-2.5 rounded-lg bg-red-950 hover:bg-red-900 text-red-200 border border-red-700 text-xs font-bold cursor-pointer"
              >
                현재 계정 로그아웃 후 전환하기
              </button>
            </div>
          ) : (
          <>
          <h2 className="text-base font-bold text-white mb-1">관제 요원 세션 시작</h2>
          <p className="text-xs text-slate-400 mb-5">
            접속할 테넌트 환경과 인가 역할을 선택한 뒤 인증을 진행하세요.
          </p>

          <form onSubmit={handleSubmit} className="space-y-4">
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div>
                <label className="block text-xs font-mono text-slate-400 mb-1">관제 테넌트 (Tenant)</label>
                <div className="relative">
                  <Building2 className="w-4 h-4 text-slate-500 absolute left-3 top-2.5" />
                  <select
                    value={tenantId}
                    onChange={(e) => setTenantId(e.target.value)}
                    className="w-full bg-slate-950 border border-slate-700 rounded-lg pl-9 pr-3 py-2 text-xs font-mono text-emerald-300 focus:outline-none focus:border-emerald-500"
                  >
                    <option value="finance-core">finance-core (코어 금융망)</option>
                    <option value="juice-shop">juice-shop (DMZ 웹 서비스)</option>
                    <option value="aws-prod">aws-prod (CloudTrail 계정)</option>
                  </select>
                </div>
              </div>

              <div>
                <label className="block text-xs font-mono text-slate-400 mb-1">요원 식별자 (Actor ID)</label>
                <div className="relative">
                  <UserCheck className="w-4 h-4 text-slate-500 absolute left-3 top-2.5" />
                  <input
                    type="text"
                    value={username}
                    onChange={(e) => setUsername(e.target.value)}
                    className="w-full bg-slate-950 border border-slate-700 rounded-lg pl-9 pr-3 py-2 text-xs font-mono text-slate-100 focus:outline-none focus:border-emerald-500"
                    required
                  />
                </div>
              </div>
            </div>

            <div>
              <label className="block text-xs font-mono text-slate-400 mb-1">요원 비밀번호 / 인증 패스프레이즈</label>
              <div className="relative">
                <KeyRound className="w-4 h-4 text-slate-500 absolute left-3 top-2.5" />
                <input
                  type="password"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  className="w-full bg-slate-950 border border-slate-700 rounded-lg pl-9 pr-3 py-2 text-xs font-mono text-slate-100 focus:outline-none focus:border-emerald-500"
                  required
                />
              </div>
            </div>

            <div>
              <label className="block text-xs font-mono text-slate-400 mb-1.5">인가 등급 (RBAC Role)</label>
              <div className="grid grid-cols-3 gap-2">
                {(['ADMIN', 'OPERATOR', 'VIEWER'] as SocRole[]).map((r) => (
                  <button
                    key={r}
                    type="button"
                    onClick={() => setRole(r)}
                    className={`py-2.5 px-3 rounded-lg text-xs font-mono font-bold border transition-all cursor-pointer ${
                      role === r
                        ? 'bg-emerald-950 text-emerald-300 border-emerald-500 shadow-sm shadow-emerald-900/40'
                        : 'bg-slate-950 text-slate-400 border-slate-800 hover:border-slate-700'
                    }`}
                  >
                    {r}
                  </button>
                ))}
              </div>
            </div>

            <label className="flex items-start gap-2.5 pt-1 cursor-pointer select-none">
              <input
                type="checkbox"
                checked={pledgeChecked}
                onChange={(e) => setPledgeChecked(e.target.checked)}
                className="mt-0.5 accent-emerald-500"
              />
              <span className="text-[11px] text-slate-400 leading-snug flex items-center gap-1">
                <CheckSquare className="w-3.5 h-3.5 text-emerald-400 shrink-0 inline" />
                관제 로그 열람 및 조치 이력이 PostgreSQL 불변 감사 원장(Audit Log)에 기록됨을 확인합니다.
              </span>
            </label>

            {error && (
              <div className="flex items-center gap-2 bg-red-950/60 border border-red-800 text-red-300 px-3.5 py-2.5 rounded-lg text-xs">
                <AlertCircle className="w-4 h-4 shrink-0" />
                <span>{error}</span>
              </div>
            )}

            <button
              type="submit"
              disabled={loading}
              className="w-full bg-emerald-600 hover:bg-emerald-500 disabled:bg-slate-800 text-white font-semibold py-2.5 rounded-lg text-sm transition-colors flex items-center justify-center gap-2 cursor-pointer"
            >
              <Lock className="w-4 h-4" />
              {loading ? 'JWT 토큰 쌍 발급 중...' : `${role} 권한으로 보안관제 콘솔 진입`}
            </button>
          </form>
          </>
          )}
        </div>
      </div>
    </div>
  );
};
