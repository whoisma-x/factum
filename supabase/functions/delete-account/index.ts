import { createClient } from "npm:@supabase/supabase-js@2.119.2";
import { createRemoteJWKSet, jwtVerify } from "npm:jose@6.2.18";

const appleKeys = createRemoteJWKSet(new URL("https://appleid.apple.com/auth/keys"));
async function revokeApple(code: string, subject: string) {
  const client_id = "com.macos.factum";
  const client_secret = Deno.env.get("APPLE_CLIENT_SECRET");
  if (!client_secret) throw new Error("Apple revocation is unconfigured");
  const credentials = { client_id, client_secret };
  const exchange = await fetch("https://appleid.apple.com/auth/token", {
    method: "POST", body: new URLSearchParams({ ...credentials, code, grant_type: "authorization_code" })
  });
  if (!exchange.ok) throw new Error("Apple authorization failed");
  const tokens = await exchange.json();
  const { payload } = await jwtVerify(tokens.id_token, appleKeys, {
    issuer: "https://appleid.apple.com", audience: client_id, algorithms: ["RS256"]
  });
  if (payload.sub !== subject || !tokens.refresh_token) throw new Error("Apple identity mismatch");
  const revoked = await fetch("https://appleid.apple.com/auth/revoke", {
    method: "POST", body: new URLSearchParams({ ...credentials, token: tokens.refresh_token, token_type_hint: "refresh_token" })
  });
  if (!revoked.ok) throw new Error("Apple revocation failed");
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response(null, { status: 405 });
  const token = request.headers.get("Authorization")?.match(/^Bearer (.+)$/i)?.[1];
  if (!token) return new Response(null, { status: 401 });
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false }
  });
  const { data: { user }, error } = await db.auth.getUser(token);
  if (error || !user) return new Response(null, { status: 401 });
  try {
    const apple = user.identities?.find(i => i.provider === "apple");
    if (apple) {
      const { appleCode } = await request.json();
      if (!appleCode || !apple.identity_data?.sub) return new Response(null, { status: 400 });
      await revokeApple(appleCode, apple.identity_data.sub);
    }
    while (true) {
      const { data: files, error } = await db.rpc("account_storage_files", { account: user.id });
      if (error) throw error;
      if (!files.length) break;
      const batches = new Map<string, string[]>();
      for (const { bucket_id, name } of files) {
        if (!batches.has(bucket_id)) batches.set(bucket_id, []);
        batches.get(bucket_id)!.push(name);
      }
      for (const [bucket, paths] of batches) {
        const { error } = await db.storage.from(bucket).remove(paths);
        if (error) throw error;
      }
    }
    const { error } = await db.rpc("erase_pigeon_account", { account: user.id });
    if (error) throw error;
    return Response.json({ deleted: true });
  } catch {
    return Response.json({ error: "Deletion did not finish. Please retry." }, { status: 500 });
  }
});
