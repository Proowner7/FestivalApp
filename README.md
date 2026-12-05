# Plurr (FestivalApp)

Expo + React Native + TypeScript prototype of Plurr: festival photo challenges with friends.
It supports a local mock mode and a Supabase-backed multiplayer mode.

## Windows setup

Use Windows PowerShell for the commands below. Install Node.js LTS first; npm is included with Node.js.

To run the app on Android, install Android Studio and configure an Android emulator, or connect an Android device with USB debugging enabled. To run it in a browser, use Expo's web option. The iOS simulator is not available on Windows.

Run all commands from the repository folder:

```powershell
npm install
npm start
```

When Expo starts, press `a` to open the app on an Android emulator/device or `w` to open it in a web browser.

## Check and test

```powershell
npm run typecheck
npm test
```

The SQL checks in `supabase/tests/` are intended for an isolated test database after applying the migrations. The concurrency check uses `dblink` and commits temporary fixtures; do not run it against production.

## Local Supabase on Windows

Install and start Docker Desktop before running the local Supabase stack.
Run `npx supabase init` once if `supabase/config.toml` is not present.

```powershell
npx supabase start
npx supabase db reset
npx supabase db lint --local
npm start
```

The app runs in mock mode when `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY` are absent.

## Supabase setup

1. In PowerShell, copy the example environment file:

   ```powershell
   Copy-Item .env.example .env
   ```

2. Set the Expo public URL and anon key in `.env`.
3. For a local Supabase instance, make sure Docker Desktop is running, run `npx supabase init` if `supabase/config.toml` is absent, then run `npx supabase start` and `npx supabase db reset` from the repository folder.
4. For an existing Supabase project, apply all migrations in `supabase/migrations` in order.

Without Supabase environment variables, the app stays in local mock mode; its simulated players and votes are not shared or persisted. Configuring Supabase uses real accounts, game participants, live-camera submissions and server-side game transitions. If email confirmation is enabled, confirm the registration email before signing in.
Set both environment variables, or leave both unset for mock mode.

Create a game and share its invite code with friends so they can join the lobby. A VOTE game needs at least three players and two matching votes from other participants to resolve a submission; NONE games need at least two players. When a vote is deadlocked, its submitter can request a new vote. Rejected challenges can be retried, revoted or cancelled. Use refresh in the app to see other players' changes.

## Structure

- `src/domain/types.ts` – entities and lifecycle enums (Game: DRAFT/LOBBY/ACTIVE/FINISHED; Challenge: AVAILABLE/ACTIVE/SUBMITTED/APPROVED/REJECTED/CANCELLED; verification NONE/VOTE, AI/HYBRID reserved)
- `src/domain/rules.ts` – transitions and blueprint rules (live capture only, one active game per user, retry/vote/cancel after rejection)
- `src/state/store.tsx` – mock reducer and session-backed context; `src/services/` – Supabase and photo-storage services
- `src/screens/` – Login, Onboarding, Home, Game setup, Lobby, Challenges, Detail, Camera, Verification, Leaderboard, Profile, My photos
