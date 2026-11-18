# Plurr (FestivalApp)

Expo + React Native + TypeScript prototype of Plurr: festival photo challenges with friends.
All data is mocked in local state (no backend, auth or photo storage yet).

## Run
```
npm install
npm start        # then press i / a / w
```

## Check and test
```bash
npm run typecheck
npm test
```

For a local Supabase stack:
```bash
npx supabase start
npx supabase db reset
npx supabase db lint --local
npm start
```

The app runs in mock mode when `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY` are absent.

## Supabase setup
1. Copy `.env.example` to `.env` and set the Expo public URL and anon key.
2. Run `npx supabase start` (Docker required), then `npx supabase db reset`.
3. For an existing Supabase project, apply `supabase/migrations/202611180001_create_mvp.sql`.

Without Supabase environment variables, the app stays in its local mock mode. Configuring Supabase enables auth, private photo storage, RLS, server-side RPC game transitions, and live-camera submissions.

## Structure
- `src/domain/types.ts` – entities and lifecycle enums (Game: DRAFT/LOBBY/ACTIVE/FINISHED; Challenge: AVAILABLE/ACTIVE/SUBMITTED/APPROVED/REJECTED/CANCELLED; verification NONE/VOTE, AI/HYBRID reserved)
- `src/domain/rules.ts` – transitions and blueprint rules (live capture only, one active game per user, retry/vote/cancel after rejection)
- `src/state/store.tsx` – reducer + context; `src/services/` – placeholders to swap for Supabase and expo-camera
- `src/screens/` – Login, Onboarding, Home, Game setup, Lobby, Challenges, Detail, Camera, Verification, Leaderboard, Profile, My photos
