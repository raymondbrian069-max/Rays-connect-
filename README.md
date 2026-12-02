# Rays Connect

Rays Connect is a React + Vite social platform with Supabase authentication, profiles, posts, likes, comments, notifications, direct messages, media attachments and community music.

## Supabase setup

1. Open your Supabase project and go to **SQL Editor**.
2. Run the complete `supabase/schema.sql` file.
3. In **Project Settings → API**, copy the Project URL and the publishable key.
4. In your Vercel project, add these variables for Production, Preview and Development:
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_PUBLISHABLE_KEY`
5. Redeploy the latest commit in Vercel.

Never place the Supabase service-role key in Vite environment variables or browser code.

## Username sign-in

Deploy the Edge Function in `supabase/functions/username-login/index.ts` using the Supabase CLI:

```bash
supabase functions deploy username-login
supabase secrets set SUPABASE_SERVICE_ROLE_KEY=YOUR_SERVICE_ROLE_KEY
```

Supabase supplies `SUPABASE_URL` and `SUPABASE_ANON_KEY` to Edge Functions. Set only the service-role key as an Edge Function secret. Never share it or commit it to GitHub.

## Run locally

```bash
npm install
npm run dev
```

## Android APK

The Capacitor project uses app ID `com.raysconnect.app` and web directory `dist`.

```bash
npm install
npm run build
npx cap add android
npx cap sync android
npx cap open android
```

In Android Studio, choose **Build → Build Bundle(s) / APK(s) → Build APK(s)**.

## Feature status

The current web interface includes account sign-up/sign-in, profiles, feed posts, likes, comments/replies, notifications, direct messages, photo/voice attachments and Rays Music.

The database migration also provisions stories and reels tables plus a media bucket. Their screens and upload/playback flows are not yet implemented in the web interface, so stories and reels are not complete yet.
