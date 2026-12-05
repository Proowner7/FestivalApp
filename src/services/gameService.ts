import type { AppState, ChallengeStatus, GameStatus, VerificationMode } from '../domain/types';
import type { SupabaseClient } from '@supabase/supabase-js';
import { supabase } from './supabase';

type ProfileRow = { id: string; display_name: string; onboarded: boolean };
type GameRow = { id: string; name: string; status: GameStatus; verification_mode: VerificationMode; host_id: string; invite_code: string | null };
type PlayerRow = { user_id: string; ready: boolean; score: number };
type PlayerNameRow = { user_id: string; display_name: string };
type ChallengeRow = { id: string; title: string; description: string; points: number };
type ChallengeStateRow = { game_challenge_id: string; user_id: string; status: ChallengeStatus; latest_submission_id: string | null };
type SubmissionRow = {
  id: string; game_challenge_id: string; user_id: string; photo_id: string;
  status: 'SUBMITTED' | 'APPROVED' | 'REJECTED' | 'DEADLOCKED' | 'CANCELLED'; current_round: number;
};
type VoteRow = { submission_id: string; voter_id: string; approve: boolean; round: number };
type PhotoRow = { id: string; storage_path: string; captured_at: string };

function requireSupabase() {
  if (!supabase) throw new Error('Supabase is not configured');
  return supabase;
}

function check<T>(result: { data: T | null; error: { message: string } | null }): T {
  if (result.error) throw new Error(result.error.message);
  if (result.data === null) throw new Error('Server returned no data');
  return result.data;
}

function readPlayerNames(value: unknown): PlayerNameRow[] {
  if (!Array.isArray(value)) throw new Error('Server returned invalid participant names');
  return value.map((row: unknown) => {
    if (!row || typeof row !== 'object' || !('user_id' in row) || !('display_name' in row)
      || typeof row.user_id !== 'string' || typeof row.display_name !== 'string') {
      throw new Error('Server returned invalid participant names');
    }
    return { user_id: row.user_id, display_name: row.display_name };
  });
}

export async function loadGameState(client: SupabaseClient, userId: string, email: string): Promise<AppState> {
    const [profileResult, gamesResult] = await Promise.all([
      client.from('profiles').select('id,display_name,onboarded').eq('id', userId).single().returns<ProfileRow>(),
      client.from('games').select('id,name,status,verification_mode,host_id,invite_code').order('created_at', { ascending: false }).returns<GameRow[]>(),
    ]);
    const profile = check(profileResult);
    const games = check(gamesResult);
    const game = games.find((g) => g.status === 'LOBBY' || g.status === 'ACTIVE')
      ?? games.find((g) => g.status === 'FINISHED');
    const state: AppState = {
      user: { id: profile.id, displayName: profile.display_name, email, onboarded: profile.onboarded },
      game: game ? {
        id: game.id, name: game.name, status: game.status, verificationMode: game.verification_mode,
        hostId: game.host_id, inviteCode: game.invite_code ?? undefined,
      } : null,
      participants: [], challenges: [], submissions: [], leaderboard: [],
    };
    if (!game) return state;

    const [playersResult, namesResult, challengesResult, statesResult, submissionsResult, votesResult, photosResult] = await Promise.all([
      client.from('game_players').select('user_id,ready,score').eq('game_id', game.id).is('left_at', null).returns<PlayerRow[]>(),
      client.rpc('game_member_display_names', { p_game_id: game.id }),
      client.from('game_challenges').select('id,title,description,points').eq('game_id', game.id).order('position').returns<ChallengeRow[]>(),
      client.from('player_challenge_states').select('game_challenge_id,user_id,status,latest_submission_id').eq('game_id', game.id).returns<ChallengeStateRow[]>(),
      client.from('submissions').select('id,game_challenge_id,user_id,photo_id,status,current_round').eq('game_id', game.id).returns<SubmissionRow[]>(),
      client.from('votes').select('submission_id,voter_id,approve,round').eq('game_id', game.id).returns<VoteRow[]>(),
      client.from('photos').select('id,storage_path,captured_at').eq('game_id', game.id).is('deleted_at', null).returns<PhotoRow[]>(),
    ]);
    const players = check(playersResult);
    const challenges = check(challengesResult);
    const challengeStates = check(statesResult);
    const submissions = check(submissionsResult);
    const votes = check(votesResult);
    const photos = check(photosResult);
    const names = new Map(readPlayerNames(check(namesResult)).map((p) => [p.user_id, p.display_name]));
    for (const player of players) {
      if (!names.has(player.user_id)) throw new Error('Could not load a game participant');
    }
    state.participants = players.map((p) => ({ userId: p.user_id, displayName: names.get(p.user_id)!, ready: p.ready }));
    state.leaderboard = players.map((p) => ({ userId: p.user_id, displayName: names.get(p.user_id)!, points: p.score }))
      .sort((a, b) => b.points - a.points);
    state.challenges = challenges.map((c) => {
      const current = challengeStates.find((s) => s.game_challenge_id === c.id && s.user_id === userId);
      if (!current && game.status !== 'LOBBY') throw new Error('Could not load challenge state');
      return { id: c.id, title: c.title, description: c.description, points: c.points, status: current?.status ?? 'AVAILABLE' };
    });

    const latestIds = new Set(challengeStates.flatMap((s) => s.latest_submission_id ? [s.latest_submission_id] : []));
    const latest = submissions.filter((s) => latestIds.has(s.id));
    if (latest.length !== latestIds.size) throw new Error('Could not load a current submission');
    state.submissions = await Promise.all(latest.map(async (s) => {
      const photo = photos.find((p) => p.id === s.photo_id);
      if (!photo) throw new Error('Could not load submission photo');
      const signed = check(await client.storage.from('plurr-photos').createSignedUrl(photo.storage_path, 3600));
      const roundVotes = votes.filter((v) => v.submission_id === s.id && v.round === s.current_round);
      const votesApprove = roundVotes.filter((v) => v.approve).length;
      const displayName = names.get(s.user_id);
      if (!displayName) throw new Error('Could not load submission owner');
      return {
        id: s.id, challengeId: s.game_challenge_id, userId: s.user_id, source: 'LIVE_CAPTURE' as const,
        photoUri: signed.signedUrl, capturedAt: photo.captured_at,
        votesApprove, votesReject: roundVotes.length - votesApprove,
        hasVoted: roundVotes.some((v) => v.voter_id === userId),
        status: s.status, deadlocked: s.status === 'DEADLOCKED',
        displayName,
      };
    }));
    return state;
}

export const gameService = {
  async loadInitialState(userId: string, email: string): Promise<AppState> {
    return loadGameState(requireSupabase(), userId, email);
  },
  async createGame(name: string, verificationMode: 'NONE' | 'VOTE') {
    return requireSupabase().rpc('create_game', {
      p_name: name, p_type: 'FREE', p_verification_mode: verificationMode,
      p_duration_seconds: 7200, p_custom_challenges_enabled: false,
    });
  },
  async joinGame(inviteCode: string) {
    return requireSupabase().rpc('join_game', { p_invite_code: inviteCode });
  },
  async startGame(gameId: string) {
    return requireSupabase().rpc('start_game', { p_game_id: gameId });
  },
  async acceptChallenge(gameChallengeId: string) {
    return requireSupabase().rpc('accept_challenge', { p_game_challenge_id: gameChallengeId });
  },
  async retryChallenge(gameChallengeId: string) {
    return requireSupabase().rpc('retry_challenge', { p_game_challenge_id: gameChallengeId });
  },
  async cancelChallenge(gameChallengeId: string) {
    return requireSupabase().rpc('cancel_challenge', { p_game_challenge_id: gameChallengeId });
  },
  async revoteSubmission(submissionId: string) {
    return requireSupabase().rpc('revote_submission', { p_submission_id: submissionId });
  },
  async vote(submissionId: string, approve: boolean) {
    return requireSupabase().rpc('cast_vote', { p_submission_id: submissionId, p_approve: approve });
  },
  async finishGame(gameId: string) {
    return requireSupabase().rpc('finish_game', { p_game_id: gameId });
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
