import React, { useEffect } from 'react';
import { StatusBar } from 'expo-status-bar';
import { StoreProvider, useStore } from './src/state/store';
import { NavProvider, useNav } from './src/navigation';
import * as S from './src/screens';
import { Button, Screen, T } from './src/components/ui';

function Router() {
  const { route, reset } = useNav();
  const { state, loading, error, refresh } = useStore();
  useEffect(() => {
    if (loading) return;
    if (!state.user && route.name !== 'Login') reset({ name: 'Login' });
    else if (state.user && !state.user.onboarded && route.name !== 'Onboarding') reset({ name: 'Onboarding' });
    else if (state.user?.onboarded && (route.name === 'Login' || route.name === 'Onboarding')) reset({ name: 'Home' });
  }, [loading, state.user?.id, state.user?.onboarded, route.name]);

  if (loading) return <Screen title="Loading" showBack={false}><T.muted>Restoring your session…</T.muted></Screen>;
  if (!state.user && error) return <Screen title="Unable to restore session" showBack={false}>
    <T.muted>{error}</T.muted>
    <Button label="Try again" onPress={() => { void refresh().catch(() => {}); }} />
  </Screen>;
  if (!state.user && route.name !== 'Login') return <S.LoginScreen />;
  if (state.user && !state.user.onboarded && route.name !== 'Onboarding') return <S.OnboardingScreen />;
  if (state.user?.onboarded && (route.name === 'Login' || route.name === 'Onboarding')) return <S.HomeScreen />;
  switch (route.name) {
    case 'Login': return <S.LoginScreen />;
    case 'Onboarding': return <S.OnboardingScreen />;
    case 'Home': return <S.HomeScreen />;
    case 'GameSetup': return <S.GameSetupScreen />;
    case 'JoinGame': return <S.JoinGameScreen />;
    case 'Lobby': return <S.LobbyScreen />;
    case 'Challenges': return <S.ChallengesScreen />;
    case 'ChallengeDetail': return <S.ChallengeDetailScreen challengeId={route.challengeId} />;
    case 'Camera': return <S.CameraScreen challengeId={route.challengeId} />;
    case 'Verification': return <S.VerificationScreen challengeId={route.challengeId} />;
    case 'Leaderboard': return <S.LeaderboardScreen />;
    case 'Profile': return <S.ProfileScreen />;
    case 'MyPhotos': return <S.MyPhotosScreen />;
  }
}

export default function App() {
  return (
    <StoreProvider>
      <NavProvider>
        <StatusBar style="light" />
        <Router />
      </NavProvider>
    </StoreProvider>
  );
}
