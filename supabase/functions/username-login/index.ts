import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405, headers: { ...cors, "Content-Type": "application/json" } });

  try {
    const { username, password } = await req.json();
    const cleanUsername = String(username || "").trim().toLowerCase();
    if (!/^[a-z0-9_]{3,30}$/.test(cleanUsername) || typeof password !== "string" || password.length < 8) {
      return new Response(JSON.stringify({ error: "Enter a valid username and password." }), { status: 400, headers: { ...cors, "Content-Type": "application/json" } });
    }

    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anonKey || !serviceKey) throw new Error("Username login is not configured on the server.");

    const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: profile, error: profileError } = await admin
      .from("user_profiles").select("id").ilike("username", cleanUsername).maybeSingle();
    if (profileError || !profile) {
      return new Response(JSON.stringify({ error: "Invalid username or password." }), { status: 401, headers: { ...cors, "Content-Type": "application/json" } });
    }

    const { data: userData, error: userError } = await admin.auth.admin.getUserById(profile.id);
    const email = userData?.user?.email;
    if (userError || !email) {
      return new Response(JSON.stringify({ error: "Invalid username or password." }), { status: 401, headers: { ...cors, "Content-Type": "application/json" } });
    }

    const auth = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await auth.auth.signInWithPassword({ email, password });
    if (error || !data.session) {
      return new Response(JSON.stringify({ error: "Invalid username or password." }), { status: 401, headers: { ...cors, "Content-Type": "application/json" } });
    }
    return new Response(JSON.stringify({ session: data.session }), { status: 200, headers: { ...cors, "Content-Type": "application/json" } });
  } catch (_error) {
    return new Response(JSON.stringify({ error: "Username sign-in is temporarily unavailable." }), { status: 500, headers: { ...cors, "Content-Type": "application/json" } });
  }
});
