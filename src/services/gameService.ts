import type { AppState } from '../domain/types';
import { supabase } from './supabase';

// Replace with Supabase-backed implementation later. State shape stays the same.
export const gameService = {
  async loadInitialState(): Promise<AppState> {
    return initialState;
  },
  async createGame(name: string, verificationMode: 'NONE' | 'VOTE') {
    if (!supabase) throw new Error('Supabase is not configured');
    return supabase.rpc('create_game', {
      p_name: name,
      p_type: 'FREE',
      p_verification_mode: verificationMode,
      p_duration_seconds: 7200,
      p_custom_challenges_enabled: false,
    });
  },
  async joinGame(inviteCode: string) {
    if (!supabase) throw new Error('Supabase is not configured');
    return supabase.rpc('join_game', { p_invite_code: inviteCode });
  },
  async startGame(gameId: string) {
    if (!supabase) throw new Error('Supabase is not configured');
    return supabase.rpc('start_game', { p_game_id: gameId });
  },
  async acceptChallenge(gameChallengeId: string) {
    if (!supabase) throw new Error('Supabase is not configured');
    return supabase.rpc('accept_challenge', { p_game_challenge_id: gameChallengeId });
  },
  async vote(submissionId: string, approve: boolean) {
    if (!supabase) throw new Error('Supabase is not configured');
    return supabase.rpc('cast_vote', { p_submission_id: submissionId, p_approve: approve });
  },
  async finishGame(gameId: string) {
    if (!supabase) throw new Error('Supabase is not configured');
    return supabase.rpc('finish_game', { p_game_id: gameId });
  },
};

export const initialState: AppState = {
  user: null,
  game: null,
  participants: [],
  challenges: [
    { id: 'c1', title: 'Group selfie at the main stage', description: 'Get at least 3 people in frame.', points: 10, status: 'AVAILABLE' },
    { id: 'c2', title: 'Funniest hat', description: 'Find someone with an outrageous hat.', points: 15, status: 'AVAILABLE' },
    { id: 'c3', title: 'Food truck feast', description: 'Snap your meal in front of a food truck.', points: 5, status: 'AVAILABLE' },
  ],
  submissions: [],
  leaderboard: [],
};
