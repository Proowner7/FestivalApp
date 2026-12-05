import test from 'node:test';
import assert from 'node:assert/strict';
import { reducer } from './store';
import { initialState } from '../services/gameService';

function activeGame(mode: 'NONE' | 'VOTE') {
  let state = reducer(initialState, { type: 'LOGIN', displayName: 'Alex', email: 'alex@example.test' });
  state = reducer(state, { type: 'CREATE_GAME', name: 'Festival', verificationMode: mode });
  state = reducer(state, { type: 'START_GAME' });
  return reducer(state, { type: 'ACCEPT_CHALLENGE', challengeId: 'c1' });
}

test('mock auto-approval scores once and logout clears the previous game', () => {
  let state = activeGame('NONE');
  const action = { type: 'SUBMIT_PHOTO', challengeId: 'c1', photoUri: 'photo', capturedAt: 'now' } as const;
  state = reducer(state, action);
  state = reducer(state, action);
  assert.equal(state.submissions[0].status, 'APPROVED');
  assert.equal(state.leaderboard.find((entry) => entry.userId === 'me')?.points, 10);
  state = reducer(state, { type: 'LOGOUT' });
  assert.equal(state.user, null);
  assert.equal(state.game, null);
  assert.deepEqual(state.submissions, []);
});

test('mock rejection and revote update both challenge and submission status', () => {
  let state = activeGame('VOTE');
  state = reducer(state, { type: 'SUBMIT_PHOTO', challengeId: 'c1', photoUri: 'photo', capturedAt: 'now' });
  state = reducer(state, { type: 'VOTE', challengeId: 'c1', approve: false });
  state = reducer(state, { type: 'VOTE', challengeId: 'c1', approve: false });
  assert.equal(state.challenges[0].status, 'REJECTED');
  assert.equal(state.submissions[0].status, 'REJECTED');
  state = reducer(state, { type: 'REVOTE_CHALLENGE', challengeId: 'c1' });
  assert.equal(state.challenges[0].status, 'SUBMITTED');
  assert.equal(state.submissions[0].status, 'SUBMITTED');
  assert.equal(state.submissions[0].votesReject, 0);
});
