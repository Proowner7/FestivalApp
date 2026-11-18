# Plurr (FestivalApp)

Expo + React Native + TypeScript prototype of Plurr: festival photo challenges with friends.
All data is mocked in local state (no backend, auth or photo storage yet).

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

## Local Supabase on Windows

Install and start Docker Desktop before running the local Supabase stack.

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
3. For a local Supabase instance, make sure Docker Desktop is running, then run `npx supabase start` and `npx supabase db reset` from the repository folder.
4. For an existing Supabase project, apply `supabase/migrations/202611180001_create_mvp.sql`.

Without Supabase environment variables, the app stays in its local mock mode. Configuring Supabase enables auth, private photo storage, RLS, server-side RPC game transitions, and live-camera submissions.

## Structure

- `src/domain/types.ts` – entities and lifecycle enums (Game: DRAFT/LOBBY/ACTIVE/FINISHED; Challenge: AVAILABLE/ACTIVE/SUBMITTED/APPROVED/REJECTED/CANCELLED; verification NONE/VOTE, AI/HYBRID reserved)
- `src/domain/rules.ts` – transitions and blueprint rules (live capture only, one active game per user, retry/vote/cancel after rejection)
- `src/state/store.tsx` – reducer + context; `src/services/` – placeholders to swap for Supabase and expo-camera
- `src/screens/` – Login, Onboarding, Home, Game setup, Lobby, Challenges, Detail, Camera, Verification, Leaderboard, Profile, My photos
