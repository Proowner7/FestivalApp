import React, { createContext, useCallback, useContext, useEffect, useReducer, useRef, useState } from 'react';
import type { AppState, Challenge, ChallengeStatus, VerificationMode } from '../domain/types';
import { canTransitionChallenge, canTransitionGame, isModeSupported, statusAfterSubmit } from '../domain/rules';
import { gameService, initialState } from '../services/gameService';
import { isSupabaseConfigured, supabase, supabaseConfigurationError } from '../services/supabase';

export type Action =
  | { type: 'REPLACE_STATE'; state: AppState }
  | { type: 'LOGOUT' }
  | { type: 'LOGIN'; displayName: string; email: string }
  | { type: 'FINISH_ONBOARDING' }
  | { type: 'CREATE_GAME'; name: string; verificationMode: VerificationMode; gameId?: string }
  | { type: 'START_GAME' }
  | { type: 'FINISH_GAME' }
  | { type: 'ACCEPT_CHALLENGE'; challengeId: string }
  | { type: 'CANCEL_CHALLENGE'; challengeId: string }
  | { type: 'SUBMIT_PHOTO'; challengeId: string; photoUri: string; capturedAt: string }
  | { type: 'VOTE'; challengeId: string; approve: boolean }
  | { type: 'RETRY_CHALLENGE'; challengeId: string }
  | { type: 'REVOTE_CHALLENGE'; challengeId: string };

const VOTES_NEEDED = 2;

function setStatus(state: AppState, id: string, to: ChallengeStatus): Challenge[] {
  return state.challenges.map((c) =>
    c.id === id && canTransitionChallenge(c.status, to) ? { ...c, status: to } : c,
  );
}

function award(state: AppState, challengeId: string): AppState['leaderboard'] {
  const ch = state.challenges.find((c) => c.id === challengeId);
  if (!ch || !state.user) return state.leaderboard;
  return state.leaderboard
    .map((e) => (e.userId === state.user!.id ? { ...e, points: e.points + ch.points } : e))
    .sort((a, b) => b.points - a.points);
}

export function reducer(state: AppState, action: Action): AppState {
  switch (action.type) {
    case 'REPLACE_STATE':
      return action.state;
    case 'LOGOUT':
      return initialState;
    case 'LOGIN':
      return { ...state, user: { id: 'me', displayName: action.displayName, email: action.email, onboarded: false } };
    case 'FINISH_ONBOARDING':
      return state.user ? { ...state, user: { ...state.user, onboarded: true } } : state;
    case 'CREATE_GAME': {
      // One active game per user: refuse while a non-finished game exists.
      if (!state.user || (state.game && state.game.status !== 'FINISHED')) return state;
      if (!isModeSupported(action.verificationMode)) return state;
      const me = { userId: state.user.id, displayName: state.user.displayName, ready: true };
      const bots = [
        { userId: 'u2', displayName: 'Mika', ready: true },
        { userId: 'u3', displayName: 'Jo', ready: false },
      ];
      const participants = [me, ...bots];
      return {
        ...state,
        game: { id: action.gameId ?? 'g1', name: action.name, status: 'LOBBY', verificationMode: action.verificationMode, hostId: state.user.id },
        participants,
        challenges: initialState.challenges,
        submissions: [],
        leaderboard: participants.map((p) => ({ userId: p.userId, displayName: p.displayName, points: 0 })),
      };
    }
    case 'START_GAME':
      return state.game && canTransitionGame(state.game.status, 'ACTIVE')
        ? { ...state, game: { ...state.game, status: 'ACTIVE' } }
        : state;
    case 'FINISH_GAME':
      return state.game && canTransitionGame(state.game.status, 'FINISHED')
        ? { ...state, game: { ...state.game, status: 'FINISHED' } }
        : state;
    case 'ACCEPT_CHALLENGE':
    case 'RETRY_CHALLENGE':
      if (state.game?.status !== 'ACTIVE') return state;
      return { ...state, challenges: setStatus(state, action.challengeId, 'ACTIVE') };
    case 'CANCEL_CHALLENGE':
      return { ...state, challenges: setStatus(state, action.challengeId, 'CANCELLED') };
    case 'SUBMIT_PHOTO': {
      if (!state.game || !state.user) return state;
      const target = statusAfterSubmit(state.game.verificationMode);
      const ch = state.challenges.find((c) => c.id === action.challengeId);
      if (!ch || ch.status !== 'ACTIVE') return state;
      const next = { ...state, challenges: state.challenges.map((c) => (c.id === ch.id ? { ...c, status: 'SUBMITTED' as const } : c)) };
      return {
        ...next,
        submissions: [
          ...state.submissions.filter((s) => s.challengeId !== ch.id),
          { id: 's' + Date.now(), challengeId: ch.id, userId: state.user.id, source: 'LIVE_CAPTURE', photoUri: action.photoUri, capturedAt: action.capturedAt, votesApprove: 0, votesReject: 0, status: target === 'APPROVED' ? 'APPROVED' : 'SUBMITTED', hasVoted: false, deadlocked: false, displayName: state.user.displayName },
        ],
        ...(target === 'APPROVED'
          ? { challenges: setStatus(next, ch.id, 'APPROVED'), leaderboard: award(state, ch.id) }
          : {}),
      };
    }
    case 'VOTE': {
      const ch = state.challenges.find((c) => c.id === action.challengeId);
      if (!ch || ch.status !== 'SUBMITTED') return state;
      const submissions = state.submissions.map((s) =>
        s.challengeId === ch.id
          ? { ...s, votesApprove: s.votesApprove + (action.approve ? 1 : 0), votesReject: s.votesReject + (action.approve ? 0 : 1) }
          : s,
      );
      const sub = submissions.find((s) => s.challengeId === ch.id)!;
      if (sub.votesApprove >= VOTES_NEEDED) {
        const approved = { ...state, submissions: submissions.map((s) => s.id === sub.id ? { ...s, status: 'APPROVED' as const } : s) };
        return { ...approved, challenges: setStatus(state, ch.id, 'APPROVED'), leaderboard: award(state, ch.id) };
      }
      if (sub.votesReject >= VOTES_NEEDED) return { ...state, submissions: submissions.map((s) => s.id === sub.id ? { ...s, status: 'REJECTED' as const } : s), challenges: setStatus(state, ch.id, 'REJECTED') };
      return { ...state, submissions };
    }
    case 'REVOTE_CHALLENGE':
      return {
        ...state,
        challenges: setStatus(state, action.challengeId, 'SUBMITTED'),
        submissions: state.submissions.map((s) =>
          s.challengeId === action.challengeId ? { ...s, votesApprove: 0, votesReject: 0, status: 'SUBMITTED' } : s,
        ),
      };
    default:
      return state;
  }
}

const Ctx = createContext<{ state: AppState; dispatch: React.Dispatch<Action>; refresh: () => Promise<void>; loading: boolean; error: string | null } | null>(null);

export function StoreProvider({ children }: { children: React.ReactNode }) {
  const [state, dispatch] = useReducer(reducer, initialState);
  const [loading, setLoading] = useState(isSupabaseConfigured);
  const [error, setError] = useState<string | null>(supabaseConfigurationError);
  const request = useRef(0);
  const sessionUserId = useRef<string | null>(null);
  const refresh = useCallback(async () => {
    if (!supabase) return;
    const current = ++request.current;
    try {
      const { data, error: sessionError } = await supabase.auth.getSession();
      if (sessionError) throw sessionError;
      const next = data.session
        ? await gameService.loadInitialState(data.session.user.id, data.session.user.email ?? '')
        : { ...initialState, challenges: [] };
      if (current === request.current) {
        sessionUserId.current = data.session?.user.id ?? null;
        dispatch({ type: 'REPLACE_STATE', state: next });
        setError(null);
      }
    } catch (refreshError) {
      if (current === request.current) setError(refreshError instanceof Error ? refreshError.message : 'Could not load game data');
      throw refreshError;
    } finally {
      if (current === request.current) setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (!supabase) return;
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!session) {
        request.current++;
        sessionUserId.current = null;
        dispatch({ type: 'REPLACE_STATE', state: { ...initialState, challenges: [] } });
        setError(null);
        setLoading(false);
        return;
      }
      if (sessionUserId.current !== session.user.id) {
        request.current++;
        sessionUserId.current = session.user.id;
        dispatch({ type: 'REPLACE_STATE', state: { ...initialState, challenges: [] } });
        setLoading(true);
      }
      // Supabase auth callbacks must not await other Supabase calls.
      setTimeout(() => { void refresh().catch(() => undefined); }, 0);
    });
    void refresh().catch(() => undefined);
    return () => { request.current++; subscription.unsubscribe(); };
  }, [refresh]);

  return <Ctx.Provider value={{ state, dispatch, refresh, loading, error }}>{children}</Ctx.Provider>;
}

export function useStore() {
  const v = useContext(Ctx);
  if (!v) throw new Error('useStore must be used inside StoreProvider');
  return v;
}
