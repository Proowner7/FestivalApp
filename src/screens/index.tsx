import React, { useEffect, useRef, useState } from 'react';
import { Image, View } from 'react-native';
import { CameraView, useCameraPermissions } from 'expo-camera';
import { useStore } from '../state/store';
import { useNav } from '../navigation';
import { Button, Card, Input, Screen, T } from '../components/ui';
import { ONLY_LIVE_CAPTURE_RULE } from '../services/camera';
import { signInWithPassword, signUpWithPassword, signOut } from '../services/auth';
import { getPhotoUrl, removeLivePhoto, uploadLivePhoto } from '../services/photoStorage';
import { gameService } from '../services/gameService';
import { isSupabaseConfigured, supabase } from '../services/supabase';

function message(error: unknown, fallback: string) {
  if (error && typeof error === 'object' && 'message' in error && typeof error.message === 'string') return error.message;
  return fallback;
}

function useOperation() {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const lock = useRef(false);
  const run = async (operation: () => Promise<void>) => {
    if (lock.current) return;
    lock.current = true;
    setBusy(true);
    setError('');
    try { await operation(); } catch (e) { setError(message(e, 'Something went wrong. Please try again.')); }
    finally { lock.current = false; setBusy(false); }
  };
  return { busy, error, run };
}

function check(result: { error: { message: string } | null }) {
  if (result.error) throw result.error;
}

async function syncAfterWrite(refresh: () => Promise<void>) {
  try { await refresh(); } catch (e) {
    throw new Error(`Saved, but refresh failed: ${message(e, 'could not load game data')}. Use Refresh before trying again.`);
  }
}

function Photo({ uri }: { uri: string }) {
  const [url, setUrl] = useState('');
  const [error, setError] = useState('');
  useEffect(() => {
    let active = true;
    setUrl('');
    setError('');
    getPhotoUrl(uri).then((value) => { if (active) setUrl(value); }).catch((e) => {
      if (active) setError(`Photo unavailable: ${message(e, 'could not load photo')}. Refresh and try again.`);
    });
    return () => { active = false; };
  }, [uri]);
  if (error) return <T.muted>{error}</T.muted>;
  if (!url) return <T.muted>Loading photo…</T.muted>;
  return <Image source={{ uri: url }} style={{ height: 240, width: '100%', borderRadius: 12, marginVertical: 8 }} resizeMode="contain" onError={() => setError('Photo unavailable. Refresh to obtain a new link.')} />;
}

export function LoginScreen() {
  const { dispatch, refresh } = useStore();
  const nav = useNav();
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [notice, setNotice] = useState('');
  const op = useOperation();
  const authenticate = (register: boolean) => op.run(async () => {
    setNotice('');
    if (!isSupabaseConfigured) {
      dispatch({ type: 'LOGIN', displayName: name.trim(), email: email.trim() });
      nav.reset({ name: 'Onboarding' });
      return;
    }
    const result = register
      ? await signUpWithPassword(email.trim(), password, name.trim())
      : await signInWithPassword(email.trim(), password);
    check(result);
    if (register && !result.data.session) setNotice('Check your email to confirm your account, then log in.');
    else {
      try { await refresh(); } catch (e) {
        throw new Error(`Signed in, but your data could not be loaded: ${message(e, 'refresh failed')}. Use Refresh to try again.`);
      }
    }
  });
  return (
    <Screen title="Welcome to Plurr" showBack={false}>
      <T.muted>Festival photo challenges with your crew.</T.muted>
      <Input placeholder="Display name (for registration)" value={name} onChangeText={setName} />
      <Input placeholder="Email" value={email} onChangeText={setEmail} autoCapitalize="none" keyboardType="email-address" />
      {isSupabaseConfigured && <Input placeholder="Password" value={password} onChangeText={setPassword} secureTextEntry />}
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      {notice ? <T.muted>{notice}</T.muted> : null}
      {isSupabaseConfigured ? <>
        <Button label="Log in" disabled={op.busy || !email.trim() || !password} onPress={() => void authenticate(false)} />
        <Button kind="ghost" label="Register" disabled={op.busy || !name.trim() || !email.trim() || !password} onPress={() => void authenticate(true)} />
      </> : <Button label="Continue" disabled={op.busy || !name.trim()} onPress={() => void authenticate(false)} />}
    </Screen>
  );
}

export function OnboardingScreen() {
  const { state, dispatch, refresh } = useStore();
  const nav = useNav();
  const op = useOperation();
  return (
    <Screen title="How Plurr works" showBack={false}>
      <Card><T.body>1. Start or join a game with friends.</T.body></Card>
      <Card><T.body>2. Take on festival challenges.</T.body></Card>
      <Card><T.body>3. {ONLY_LIVE_CAPTURE_RULE}</T.body></Card>
      <Card><T.body>4. Your crew votes to verify. Photos are private to your game by default.</T.body></Card>
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      <Button label="Let's go" disabled={op.busy} onPress={() => void op.run(async () => {
        if (isSupabaseConfigured) {
          if (!supabase || !state.user) throw new Error('Please log in again.');
          const result = await supabase.from('profiles').update({ onboarded: true }).eq('id', state.user.id).select('id').single();
          check(result);
          await syncAfterWrite(refresh);
        } else {
          dispatch({ type: 'FINISH_ONBOARDING' });
        }
        nav.reset({ name: 'Home' });
      })} />
    </Screen>
  );
}

export function HomeScreen() {
  const { state } = useStore();
  const nav = useNav();
  const g = state.game;
  const inGame = g && (g.status === 'LOBBY' || g.status === 'ACTIVE' || g.status === 'DRAFT');
  return (
    <Screen title={`Hey ${state.user?.displayName ?? ''} 🎪`} showBack={false}>
      {g ? <Card><T.strong>{g.name}</T.strong><T.muted>Status: {g.status} · Verification: {g.verificationMode}</T.muted>{g.inviteCode ? <T.body>Invite code: {g.inviteCode}</T.body> : null}</Card> : <T.muted>No active game yet.</T.muted>}
      {!inGame && <><Button label="Create a game" onPress={() => nav.navigate({ name: 'GameSetup' })} />{isSupabaseConfigured && <Button kind="ghost" label="Join a game" onPress={() => nav.navigate({ name: 'JoinGame' })} />}</>}
      {g?.status === 'LOBBY' && <Button label="Open lobby" onPress={() => nav.navigate({ name: 'Lobby' })} />}
      {g?.status === 'ACTIVE' && <Button label="Challenges and voting" onPress={() => nav.navigate({ name: 'Challenges' })} />}
      {g && <Button kind="ghost" label="Leaderboard" onPress={() => nav.navigate({ name: 'Leaderboard' })} />}
      <Button kind="ghost" label="My photos" onPress={() => nav.navigate({ name: 'MyPhotos' })} />
      <Button kind="ghost" label="Profile" onPress={() => nav.navigate({ name: 'Profile' })} />
    </Screen>
  );
}

export function GameSetupScreen() {
  const { dispatch, refresh } = useStore();
  const nav = useNav();
  const [name, setName] = useState('Festival Friday');
  const [mode, setMode] = useState<'NONE' | 'VOTE'>('VOTE');
  const op = useOperation();
  return (
    <Screen title="Game setup">
      <Input value={name} onChangeText={setName} placeholder="Game name" />
      <T.muted>Verification mode (AI / HYBRID coming later)</T.muted>
      <Button kind={mode === 'VOTE' ? 'primary' : 'ghost'} label="VOTE – friends verify (3 players minimum)" disabled={op.busy} onPress={() => setMode('VOTE')} />
      <Button kind={mode === 'NONE' ? 'primary' : 'ghost'} label="NONE – auto-approve (2 players minimum)" disabled={op.busy} onPress={() => setMode('NONE')} />
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      <Button label="Create game" disabled={op.busy || !name.trim()} onPress={() => void op.run(async () => {
        if (isSupabaseConfigured) { check(await gameService.createGame(name.trim(), mode)); await syncAfterWrite(refresh); }
        else dispatch({ type: 'CREATE_GAME', name: name.trim(), verificationMode: mode });
        nav.reset({ name: 'Home' }); nav.navigate({ name: 'Lobby' });
      })} />
    </Screen>
  );
}

export function JoinGameScreen() {
  const { refresh } = useStore();
  const nav = useNav();
  const [code, setCode] = useState('');
  const op = useOperation();
  return <Screen title="Join a game">
    <T.muted>Enter the invite code from your host.</T.muted>
    <Input placeholder="Invite code" autoCapitalize="characters" value={code} onChangeText={setCode} />
    {op.error ? <T.muted>{op.error}</T.muted> : null}
    <Button label="Join game" disabled={op.busy || !code.trim()} onPress={() => void op.run(async () => {
      check(await gameService.joinGame(code.trim())); await syncAfterWrite(refresh);
      nav.reset({ name: 'Home' }); nav.navigate({ name: 'Lobby' });
    })} />
  </Screen>;
}

export function LobbyScreen() {
  const { state, dispatch, refresh } = useStore();
  const nav = useNav();
  const op = useOperation();
  const game = state.game;
  const host = game?.hostId === state.user?.id;
  const minimum = game?.verificationMode === 'VOTE' ? 3 : 2;
  return (
    <Screen title={game?.name ?? 'Lobby'}>
      <T.muted>Lobby · {state.participants.length} players · {minimum} required</T.muted>
      {game?.inviteCode ? <T.strong>Invite code: {game.inviteCode}</T.strong> : null}
      {state.participants.map((p) => <Card key={p.userId}><T.body>{p.displayName}{p.userId === game?.hostId ? ' · host' : ''}</T.body></Card>)}
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      {game?.status === 'ACTIVE' && <Button label="Open challenges" onPress={() => nav.navigate({ name: 'Challenges' })} />}
      {host && game?.status === 'LOBBY' && <Button label="Start game" disabled={op.busy || state.participants.length < minimum} onPress={() => void op.run(async () => {
        if (isSupabaseConfigured) { check(await gameService.startGame(game.id)); await syncAfterWrite(refresh); }
        else dispatch({ type: 'START_GAME' });
        nav.reset({ name: 'Home' }); nav.navigate({ name: 'Challenges' });
      })} />}
      {!host && game?.status === 'LOBBY' && <T.muted>Waiting for the host to start. Refresh for updates.</T.muted>}
    </Screen>
  );
}

export function ChallengesScreen() {
  const { state, dispatch, refresh } = useStore();
  const nav = useNav();
  const op = useOperation();
  const pending = state.submissions.filter((s) => s.userId !== state.user?.id && (s.status === 'SUBMITTED' || s.status === 'DEADLOCKED'));
  return (
    <Screen title="Challenges">
      {state.challenges.map((c) => <Card key={c.id}>
        <T.strong>{c.title} · {c.points} pts</T.strong><T.body>Status: {c.status}</T.body>
        <Button kind="ghost" label="Details" onPress={() => nav.navigate({ name: 'ChallengeDetail', challengeId: c.id })} />
      </Card>)}
      {isSupabaseConfigured && state.game?.verificationMode === 'VOTE' && <>
        <T.strong>Crew submissions</T.strong>
        {pending.length === 0 && <T.muted>No pending submissions.</T.muted>}
        {pending.map((sub) => <Card key={sub.id}>
          <T.strong>{sub.displayName} · {state.challenges.find((c) => c.id === sub.challengeId)?.title ?? 'Challenge'}</T.strong>
          <Photo uri={sub.photoUri} />
          <T.muted>👍 {sub.votesApprove} · 👎 {sub.votesReject}{sub.deadlocked ? ' · Deadlocked' : ''}</T.muted>
          {sub.hasVoted ? <T.muted>You have already voted.</T.muted> : sub.deadlocked ? <T.muted>Waiting for the owner to resolve the deadlock.</T.muted> : <>
            <Button label="Approve" disabled={op.busy} onPress={() => void op.run(async () => { check(await gameService.vote(sub.id, true)); await syncAfterWrite(refresh); })} />
            <Button kind="danger" label="Reject" disabled={op.busy} onPress={() => void op.run(async () => { check(await gameService.vote(sub.id, false)); await syncAfterWrite(refresh); })} />
          </>}
        </Card>)}
      </>}
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      {state.game?.status === 'ACTIVE' && state.game.hostId === state.user?.id && <Button kind="danger" label="Finish game" disabled={op.busy} onPress={() => void op.run(async () => {
        if (isSupabaseConfigured) { check(await gameService.finishGame(state.game!.id)); await syncAfterWrite(refresh); }
        else dispatch({ type: 'FINISH_GAME' });
        nav.reset({ name: 'Home' }); nav.navigate({ name: 'Leaderboard' });
      })} />}
    </Screen>
  );
}

export function ChallengeDetailScreen({ challengeId }: { challengeId: string }) {
  const { state, dispatch, refresh } = useStore();
  const nav = useNav();
  const op = useOperation();
  const c = state.challenges.find((x) => x.id === challengeId);
  if (!c) return <Screen title="Not found"><T.body>Unknown challenge. Refresh and try again.</T.body></Screen>;
  return (
    <Screen title={c.title}>
      <T.body>{c.description}</T.body><T.muted>{c.points} points · {c.status}</T.muted><T.muted>{ONLY_LIVE_CAPTURE_RULE}</T.muted>
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      {c.status === 'AVAILABLE' && <Button label="Accept challenge" disabled={op.busy} onPress={() => void op.run(async () => {
        if (isSupabaseConfigured) { check(await gameService.acceptChallenge(challengeId)); await syncAfterWrite(refresh); }
        else dispatch({ type: 'ACCEPT_CHALLENGE', challengeId });
      })} />}
      {c.status === 'ACTIVE' && <Button label="Take live photo" disabled={op.busy} onPress={() => nav.navigate({ name: 'Camera', challengeId })} />}
      {['SUBMITTED', 'REJECTED', 'APPROVED'].includes(c.status) && <Button label="Verification status" onPress={() => nav.navigate({ name: 'Verification', challengeId })} />}
      {(c.status === 'ACTIVE' || c.status === 'AVAILABLE') && <Button kind="danger" label="Cancel challenge" disabled={op.busy} onPress={() => void op.run(async () => {
        if (isSupabaseConfigured) { check(await gameService.cancelChallenge(challengeId)); await syncAfterWrite(refresh); }
        else dispatch({ type: 'CANCEL_CHALLENGE', challengeId });
      })} />}
    </Screen>
  );
}

export function CameraScreen({ challengeId }: { challengeId: string }) {
  const { state, dispatch, refresh } = useStore();
  const nav = useNav();
  const cameraRef = useRef<React.ElementRef<typeof CameraView>>(null);
  const [permission, requestPermission] = useCameraPermissions();
  const [submitted, setSubmitted] = useState(false);
  const op = useOperation();
  if (!permission) return <Screen title="Camera"><T.muted>Checking live camera permission...</T.muted></Screen>;
  if (!permission.granted) return <Screen title="Camera"><T.muted>{ONLY_LIVE_CAPTURE_RULE}</T.muted><Button label="Allow live camera" onPress={requestPermission} /></Screen>;
  return (
    <Screen title="Camera">
      <View style={{ height: 420, borderRadius: 14, overflow: 'hidden', marginVertical: 8 }}><CameraView ref={cameraRef} style={{ flex: 1 }} facing="back" /></View>
      <T.muted>{ONLY_LIVE_CAPTURE_RULE}</T.muted>
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      {submitted && <Button label="Refresh and view verification" disabled={op.busy} onPress={() => void op.run(async () => {
        await refresh(); nav.back(); nav.navigate({ name: 'Verification', challengeId });
      })} />}
      <Button label="Capture live photo" disabled={op.busy || submitted} onPress={() => void op.run(async () => {
        const photo = await cameraRef.current?.takePictureAsync({ quality: 0.8 });
        if (!photo) throw new Error('The camera did not return a photo');
        const capturedAt = new Date().toISOString();
        if (isSupabaseConfigured) {
          if (!supabase || !state.user) throw new Error('Please log in again.');
          const path = await uploadLivePhoto(state.user.id, photo.uri);
          try {
            check(await supabase.rpc('submit_live_photo', { p_game_challenge_id: challengeId, p_storage_path: path, p_captured_at: capturedAt }));
          } catch (e) {
            try { await removeLivePhoto(path); }
            catch (cleanupError) {
              setSubmitted(true);
              throw new Error(`${message(e, 'Submission could not be confirmed')}. Photo cleanup failed: ${message(cleanupError, 'unknown error')}. Refresh to check the submission before retrying; contact support with path ${path} if needed.`);
            }
            throw e;
          }
          setSubmitted(true);
          await syncAfterWrite(refresh);
        } else dispatch({ type: 'SUBMIT_PHOTO', challengeId, photoUri: photo.uri, capturedAt });
        nav.back(); nav.navigate({ name: 'Verification', challengeId });
      })} />
    </Screen>
  );
}

export function VerificationScreen({ challengeId }: { challengeId: string }) {
  const { state, dispatch, refresh } = useStore();
  const nav = useNav();
  const op = useOperation();
  const c = state.challenges.find((x) => x.id === challengeId);
  const sub = state.submissions.find((x) => x.challengeId === challengeId && x.userId === state.user?.id);
  if (!c) return <Screen title="Not found"><T.body>Unknown challenge. Refresh and try again.</T.body></Screen>;
  const resolve = c.status === 'REJECTED' || (c.status === 'SUBMITTED' && !!sub?.deadlocked);
  return (
    <Screen title="Verification">
      <Card><T.strong>{c.title}</T.strong><T.body>Status: {c.status}{sub?.deadlocked ? ' · Deadlocked' : ''}</T.body>
        {sub && <><Photo uri={sub.photoUri} /><T.muted>Votes: 👍 {sub.votesApprove} · 👎 {sub.votesReject} (mode {state.game?.verificationMode})</T.muted></>}
      </Card>
      {op.error ? <T.muted>{op.error}</T.muted> : null}
      {!isSupabaseConfigured && c.status === 'SUBMITTED' && <>
        <T.muted>Simulate crew votes (2 needed):</T.muted>
        <Button label="Friend approves" disabled={op.busy} onPress={() => dispatch({ type: 'VOTE', challengeId, approve: true })} />
        <Button kind="danger" label="Friend rejects" disabled={op.busy} onPress={() => dispatch({ type: 'VOTE', challengeId, approve: false })} />
      </>}
      {resolve && <>
        <T.muted>Choose what to do next:</T.muted>
        <Button label="Retry with a new photo" disabled={op.busy} onPress={() => void op.run(async () => {
          if (isSupabaseConfigured) { check(await gameService.retryChallenge(challengeId)); await syncAfterWrite(refresh); }
          else dispatch({ type: 'RETRY_CHALLENGE', challengeId });
          nav.back();
        })} />
        <Button kind="ghost" label="Put it to a new vote" disabled={op.busy || !sub} onPress={() => void op.run(async () => {
          if (isSupabaseConfigured) { if (!sub) throw new Error('Submission not found. Refresh and try again.'); check(await gameService.revoteSubmission(sub.id)); await syncAfterWrite(refresh); }
          else dispatch({ type: 'REVOTE_CHALLENGE', challengeId });
        })} />
        <Button kind="danger" label="Cancel challenge" disabled={op.busy} onPress={() => void op.run(async () => {
          if (isSupabaseConfigured) { check(await gameService.cancelChallenge(challengeId)); await syncAfterWrite(refresh); }
          else dispatch({ type: 'CANCEL_CHALLENGE', challengeId });
          nav.back();
        })} />
      </>}
      {c.status === 'APPROVED' && <T.strong>🎉 Approved! +{c.points} pts</T.strong>}
    </Screen>
  );
}

export function LeaderboardScreen() {
  const { state } = useStore();
  return <Screen title="Leaderboard">
    {state.leaderboard.length === 0 && <T.muted>No game yet.</T.muted>}
    {state.leaderboard.map((e, i) => <Card key={e.userId}><T.body>{i + 1}. {e.displayName} — {e.points} pts</T.body></Card>)}
  </Screen>;
}

export function ProfileScreen() {
  const { state, dispatch } = useStore();
  const nav = useNav();
  const op = useOperation();
  return <Screen title="Profile">
    <Card><T.strong>{state.user?.displayName}</T.strong><T.muted>{state.user?.email || 'no email'}</T.muted></Card>
    <T.muted>Privacy: photos are only visible to participants of your game.</T.muted>
    {op.error ? <T.muted>{op.error}</T.muted> : null}
    <Button kind="ghost" label="Log out" disabled={op.busy} onPress={() => void op.run(async () => {
      if (isSupabaseConfigured) {
        await signOut();
      } else dispatch({ type: 'LOGOUT' });
      nav.reset({ name: 'Login' });
    })} />
  </Screen>;
}

export function MyPhotosScreen() {
  const { state } = useStore();
  const mine = state.submissions.filter((s) => s.userId === state.user?.id);
  return <Screen title="My photos">
    {mine.length === 0 && <T.muted>No photos yet.</T.muted>}
    {mine.map((s) => <Card key={s.id}>
      <T.body>{state.challenges.find((c) => c.id === s.challengeId)?.title ?? 'Challenge'}</T.body>
      <Photo uri={s.photoUri} /><T.muted>{s.status} · live capture at {s.capturedAt}</T.muted>
    </Card>)}
  </Screen>;
}
