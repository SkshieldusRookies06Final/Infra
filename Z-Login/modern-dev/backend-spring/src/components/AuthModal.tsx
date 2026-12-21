import React, { useState } from 'react';
import { loginApi, signupApi } from '../api/socApi';
import { AuthSession, Role } from '../types/soc';

interface Props {
  onAuthenticated: (session: AuthSession) => void;
  onClose?: () => void;
}

export const AuthModal: React.FC<Props> = ({ onAuthenticated, onClose }) => {
  const [mode, setMode] = useState<'LOGIN' | 'SIGNUP'>('LOGIN');
  const [username, setUsername] = useState('hwang.inchan');
  const [password, setPassword] = useState('ZeroLog@2026!');
  const [employeeKey, setEmployeeKey] = useState('ZEROLOG-EMP-2026');
  const [role, setRole] = useState<Role>('ANALYST');
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [loading, setLoading] = useState(false);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError('');
    setInfo('');
    setLoading(true);
    try {
      if (mode === 'SIGNUP') {
        await signupApi(username, password, employeeKey, role);
        setInfo('계정이 생성되었습니다. 발급된 계정으로 로그인합니다.');
        setMode('LOGIN');
      } else {
        const session = await loginApi(username, password, role);
        onAuthenticated(session);
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : '인증 처리 실패');
    } finally {
      setLoading(false);
    }
  };

  return (
    <div style={styles.backdrop}>
      <div style={styles.card}>
        <div style={styles.header}>
          <div>
            <span style={styles.badge}>ZEROLOG SOC · G-02 AUTH</span>
            <h2 style={styles.title}>{mode === 'LOGIN' ? '보안관제센터 요원 로그인' : '사원인증키 계정 등록'}</h2>
          </div>
          {onClose && (
            <button onClick={onClose} style={styles.closeBtn}>✕</button>
          )}
        </div>

        <div style={styles.tabs}>
          <button
            type="button"
            onClick={() => setMode('LOGIN')}
            style={{ ...styles.tab, ...(mode === 'LOGIN' ? styles.tabActive : {}) }}
          >
            로그인 (JWT RTR)
          </button>
          <button
            type="button"
            onClick={() => setMode('SIGNUP')}
            style={{ ...styles.tab, ...(mode === 'SIGNUP' ? styles.tabActive : {}) }}
          >
            사원인증키 가입
          </button>
        </div>

        <form onSubmit={handleSubmit} style={styles.form}>
          <label style={styles.label}>
            요원 ID
            <input
              style={styles.input}
              value={username}
              onChange={(e) => setUsername(e.target.value)}
              required
            />
          </label>

          <label style={styles.label}>
            비밀번호
            <input
              type="password"
              style={styles.input}
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              required
            />
          </label>

          {mode === 'SIGNUP' && (
            <label style={styles.label}>
              사원인증키 (G-02a)
              <input
                style={styles.input}
                value={employeeKey}
                onChange={(e) => setEmployeeKey(e.target.value)}
                placeholder="ZEROLOG-EMP-2026"
                required
              />
            </label>
          )}

          <label style={styles.label}>
            인가 역할 (RBAC 테스트)
            <select
              style={styles.input}
              value={role}
              onChange={(e) => setRole(e.target.value as Role)}
            >
              <option value="ADMIN">ADMIN (전체 권한 · 감사 원장/종결)</option>
              <option value="ANALYST">ANALYST (관제 요원 · 경보 배정/종결)</option>
              <option value="VIEWER">VIEWER (조회 전용 · 경보 종결 차단)</option>
            </select>
          </label>

          {error && <div style={styles.error}>{error}</div>}
          {info && <div style={styles.info}>{info}</div>}

          <button type="submit" disabled={loading} style={styles.submit}>
            {loading ? '처리 중...' : mode === 'LOGIN' ? '관제 세션 시작' : '사원 계정 생성'}
          </button>
        </form>
      </div>
    </div>
  );
};

const styles: Record<string, React.CSSProperties> = {
  backdrop: {
    position: 'fixed', inset: 0, background: 'rgba(2, 6, 23, 0.85)',
    display: 'flex', alignItems: 'center', justifyContent: 'center', zIndex: 1000,
  },
  card: {
    width: '100%', maxWidth: 420, background: '#0f172a', border: '1px solid #1e293b',
    borderRadius: 12, padding: 24, color: '#f8fafc', boxShadow: '0 20px 40px rgba(0,0,0,0.6)',
  },
  header: { display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: 16 },
  badge: { fontSize: 11, fontWeight: 700, color: '#38bdf8', letterSpacing: '0.08em' },
  title: { margin: '4px 0 0', fontSize: 18, fontWeight: 700 },
  closeBtn: { background: 'none', border: 'none', color: '#94a3b8', cursor: 'pointer', fontSize: 16 },
  tabs: { display: 'flex', gap: 8, marginBottom: 16 },
  tab: {
    flex: 1, padding: '8px 12px', background: '#1e293b', border: '1px solid #334155',
    borderRadius: 6, color: '#94a3b8', cursor: 'pointer', fontSize: 13, fontWeight: 600,
  },
  tabActive: { background: '#0284c7', borderColor: '#38bdf8', color: '#ffffff' },
  form: { display: 'flex', flexDirection: 'column', gap: 12 },
  label: { display: 'flex', flexDirection: 'column', gap: 6, fontSize: 12, color: '#cbd5e1', fontWeight: 600 },
  input: {
    padding: '10px 12px', background: '#020617', border: '1px solid #334155',
    borderRadius: 6, color: '#f8fafc', fontSize: 13,
  },
  error: { padding: 10, borderRadius: 6, background: 'rgba(239,68,68,0.15)', color: '#fca5a5', fontSize: 12 },
  info: { padding: 10, borderRadius: 6, background: 'rgba(16,185,129,0.15)', color: '#6ee7b7', fontSize: 12 },
  submit: {
    marginTop: 6, padding: '11px 16px', background: '#0ea5e9', border: 'none',
    borderRadius: 6, color: '#020617', fontWeight: 700, fontSize: 14, cursor: 'pointer',
  },
};
