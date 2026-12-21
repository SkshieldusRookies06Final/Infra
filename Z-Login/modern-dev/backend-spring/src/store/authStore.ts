import { AuthSession, Role } from '../types/soc';

const STORAGE_KEY = 'zerolog_soc_session';

const ROLE_PERMISSIONS: Record<Role, string[]> = {
  ADMIN: ['log:read', 'alert:write', 'audit:export', 'truth:write'],
  ANALYST: ['log:read', 'alert:write', 'truth:write'],
  VIEWER: ['log:read'],
};

export function getSession(): AuthSession | null {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    return raw ? (JSON.parse(raw) as AuthSession) : null;
  } catch {
    return null;
  }
}

export function saveSession(session: AuthSession): void {
  localStorage.setItem(STORAGE_KEY, JSON.stringify(session));
}

export function clearSession(): void {
  localStorage.removeItem(STORAGE_KEY);
}

export function createDemoSession(username: string, role: Role, token?: string): AuthSession {
  const session: AuthSession = {
    accessToken: token || `eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.${btoa(username)}.${role}`,
    username,
    role,
    permissions: ROLE_PERMISSIONS[role],
  };
  saveSession(session);
  return session;
}

export function hasPermission(session: AuthSession | null, perm: string): boolean {
  return Boolean(session?.permissions.includes(perm));
}
