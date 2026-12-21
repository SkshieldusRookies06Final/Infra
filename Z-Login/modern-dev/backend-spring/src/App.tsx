import React, { useState } from 'react';
import { AuthModal } from './components/AuthModal';
import { SocDashboard } from './pages/SocDashboard';
import { getSession } from './store/authStore';
import { AuthSession } from './types/soc';

export function App() {
  const [session, setSession] = useState<AuthSession | null>(() => getSession());
  const [showAuthModal, setShowAuthModal] = useState<boolean>(() => !getSession());

  return (
    <>
      {session ? (
        <SocDashboard
          session={session}
          onLogout={() => {
            setSession(null);
            setShowAuthModal(true);
          }}
          onOpenAuthModal={() => setShowAuthModal(true)}
        />
      ) : (
        <div style={{ minHeight: '100vh', background: '#020617' }} />
      )}

      {showAuthModal && (
        <AuthModal
          onAuthenticated={(nextSession) => {
            setSession(nextSession);
            setShowAuthModal(false);
          }}
          onClose={session ? () => setShowAuthModal(false) : undefined}
        />
      )}
    </>
  );
}

export default App;
