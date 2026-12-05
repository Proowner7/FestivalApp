import test from 'node:test';
import assert from 'node:assert/strict';
import { createClient } from '@supabase/supabase-js';
import { loadGameState } from './gameService';

function clientWithResponses(failVotes = false) {
  const fetchMock: typeof fetch = async (input) => {
    const url = new URL(typeof input === 'string' || input instanceof URL ? input.toString() : input.url);
    const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
      status, headers: { 'content-type': 'application/json' },
    });
    switch (url.pathname) {
      case '/rest/v1/profiles':
        return json({ id: 'me', display_name: 'Me', onboarded: true });
      case '/rest/v1/games':
        return json([{ id: 'game', name: 'Festival', status: 'ACTIVE', verification_mode: 'VOTE', host_id: 'me', invite_code: 'ABC' }]);
      case '/rest/v1/game_players':
        return json(['me', 'p1', 'p2'].map((user_id) => ({ user_id, ready: true, score: user_id === 'p1' ? 10 : 0 })));
      case '/rest/v1/rpc/game_member_display_names':
        return json(['me', 'p1', 'p2'].map((user_id) => ({ user_id, display_name: user_id })));
      case '/rest/v1/game_challenges':
        return json([{ id: 'challenge', title: 'Photo', description: 'Take a photo', points: 10 }]);
      case '/rest/v1/player_challenge_states':
        assert.match(url.searchParams.get('select') ?? '', /latest_submission_id/);
        return json([
          { game_challenge_id: 'challenge', user_id: 'me', status: 'AVAILABLE', latest_submission_id: null },
          { game_challenge_id: 'challenge', user_id: 'p1', status: 'SUBMITTED', latest_submission_id: 'new' },
          { game_challenge_id: 'challenge', user_id: 'p2', status: 'AVAILABLE', latest_submission_id: null },
        ]);
      case '/rest/v1/submissions':
        assert.match(url.searchParams.get('select') ?? '', /current_round/);
        return json([
          { id: 'old', game_challenge_id: 'challenge', user_id: 'p1', photo_id: 'oldphoto', status: 'REJECTED', current_round: 1 },
          { id: 'new', game_challenge_id: 'challenge', user_id: 'p1', photo_id: 'photo', status: 'DEADLOCKED', current_round: 2 },
        ]);
      case '/rest/v1/votes':
        if (failVotes) return json({ message: 'Votes unavailable' }, 500);
        assert.match(url.searchParams.get('select') ?? '', /round/);
        return json([
          { submission_id: 'new', voter_id: 'p2', approve: false, round: 1 },
          { submission_id: 'new', voter_id: 'me', approve: true, round: 2 },
          { submission_id: 'new', voter_id: 'p2', approve: false, round: 2 },
        ]);
      case '/rest/v1/photos':
        return json([{ id: 'photo', storage_path: 'p1/photo.jpg', captured_at: '2026-01-01T00:00:00Z' }]);
      case '/storage/v1/object/sign/plurr-photos/p1/photo.jpg':
        return json({ signedURL: '/object/sign/plurr-photos/p1/photo.jpg?token=test' });
      default:
        throw new Error(`Unexpected request: ${url.pathname}`);
    }
  };
  return createClient('http://localhost:54321', 'test-key', {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: fetchMock },
  });
}

test('loads the current attempt and vote round from the server', async () => {
  const state = await loadGameState(clientWithResponses(), 'me', 'me@example.test');
  assert.equal(state.game?.inviteCode, 'ABC');
  assert.equal(state.challenges[0].status, 'AVAILABLE');
  assert.equal(state.submissions.length, 1);
  assert.deepEqual(
    { id: state.submissions[0].id, approve: state.submissions[0].votesApprove, reject: state.submissions[0].votesReject, voted: state.submissions[0].hasVoted, deadlocked: state.submissions[0].deadlocked },
    { id: 'new', approve: 1, reject: 1, voted: true, deadlocked: true },
  );
  assert.equal(state.leaderboard[0].userId, 'p1');
});

test('reports server read failures instead of returning mock game data', async () => {
  await assert.rejects(loadGameState(clientWithResponses(true), 'me', 'me@example.test'), /Votes unavailable/);
});
