// ============================================================================
// send-fcm-notification — Supabase Edge Function
// ============================================================================
// Invoked by the PostgreSQL webhook triggers `on_task_created_notify` and
// `on_task_changed_notify` (see supabase/patch_final.sql).
//
// This function runs AFTER the task transaction has already committed, and it
// is dispatched asynchronously by pg_net. It therefore CANNOT affect whether a
// task mutation succeeded — which is exactly the property we want.
//
// Required secrets (supabase secrets set ...):
//   WEBHOOK_SECRET            shared secret; must match vault `fcm_webhook_secret`
//   FIREBASE_SERVICE_ACCOUNT  full service-account JSON, one line
//                             (FIREBASE_SERVICE_ACCOUNT_JSON is accepted too,
//                              or the three FIREBASE_* vars below)
//   FIREBASE_PROJECT_ID / FIREBASE_CLIENT_EMAIL / FIREBASE_PRIVATE_KEY
//
// This function MUST be deployed with JWT verification OFF — see
// supabase/config.toml. The caller is the database, not a logged-in user, and
// its bearer is the shared secret above rather than a Supabase JWT.
//
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are injected by Supabase.
// The service role key is used ONLY here, server-side. It is never shipped to
// the Flutter client.
// ============================================================================

import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { SignJWT, importPKCS8 } from "https://esm.sh/jose@5.9.6";

const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const TOKEN_URL = "https://oauth2.googleapis.com/token";
const ANDROID_CHANNEL_ID = "dispatch_tracking";

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

/** Cached across invocations of the same isolate. */
let cachedAccessToken: { token: string; expiresAt: number } | null = null;
let cachedKey: CryptoKey | null = null;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

/**
 * Constant-time-ish comparison so a wrong secret cannot be brute-forced by
 * measuring response time.
 */
function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/**
 * Why the last loadServiceAccount() call failed. A classification only — it
 * never contains any part of the secret, so it is safe to return to the
 * database webhook and read out of net._http_response while diagnosing.
 */
let lastServiceAccountError: string | null = null;

function loadServiceAccount(): ServiceAccount | null {
  // The deployed (pre-fix) version of this function looked for
  // FIREBASE_SERVICE_ACCOUNT_JSON — live evidence: it answered
  // {"error":"FIREBASE_SERVICE_ACCOUNT_JSON secret is missing"}. Accept both
  // names so a deploy cannot fail on which one the operator happened to set.
  const candidateNames = ["FIREBASE_SERVICE_ACCOUNT", "FIREBASE_SERVICE_ACCOUNT_JSON"];
  const presentNames = candidateNames.filter((n) => (Deno.env.get(n) ?? "") !== "");
  const raw = presentNames.length > 0 ? Deno.env.get(presentNames[0])! : undefined;

  if (!raw) {
    lastServiceAccountError = "secret_absent";
  } else {
    try {
      const parsed = JSON.parse(raw);
      if (parsed.project_id && parsed.client_email && parsed.private_key) {
        lastServiceAccountError = null;
        return parsed as ServiceAccount;
      }
      const missing = ["project_id", "client_email", "private_key"]
        .filter((k) => !parsed[k])
        .join(",");
      lastServiceAccountError = `missing_fields:${missing}`;
      console.error("Firebase service account JSON is missing:", missing);
    } catch (e) {
      // Report the shape, never the value.
      lastServiceAccountError =
        `invalid_json:len=${raw.length}:starts=${JSON.stringify(raw.slice(0, 1))}:` +
        `ends=${JSON.stringify(raw.slice(-1))}:err=${(e as Error).message.slice(0, 80)}`;
      console.error("Firebase service account secret is not valid JSON:", (e as Error).message);
    }
  }

  const projectId = Deno.env.get("FIREBASE_PROJECT_ID");
  const clientEmail = Deno.env.get("FIREBASE_CLIENT_EMAIL");
  // Secrets stored through the CLI often arrive with escaped newlines.
  const privateKey = Deno.env.get("FIREBASE_PRIVATE_KEY")?.replace(/\\n/g, "\n");

  if (projectId && clientEmail && privateKey) {
    lastServiceAccountError = null;
    return { project_id: projectId, client_email: clientEmail, private_key: privateKey };
  }
  if (lastServiceAccountError === null) lastServiceAccountError = "secret_absent";
  return null;
}

/** Mints (and caches) an OAuth2 access token from the service account. */
async function getAccessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedAccessToken && cachedAccessToken.expiresAt > now + 60) {
    return cachedAccessToken.token;
  }

  if (!cachedKey) {
    cachedKey = await importPKCS8(sa.private_key, "RS256");
  }

  const assertion = await new SignJWT({ scope: FCM_SCOPE })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(sa.client_email)
    .setAudience(TOKEN_URL)
    .setIssuedAt(now)
    .setExpirationTime(now + 3600)
    .sign(cachedKey);

  const res = await fetch(TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });

  if (!res.ok) {
    throw new Error(`OAuth token exchange failed (${res.status}): ${await res.text()}`);
  }

  const payload = await res.json();
  cachedAccessToken = {
    token: payload.access_token,
    expiresAt: now + (payload.expires_in ?? 3600),
  };
  return cachedAccessToken.token;
}

interface PushMessage {
  title: string;
  body: string;
  data: Record<string, string>;
}

/**
 * Sends one notification. Returns true when FCM accepted it, false when the
 * token is dead (so the caller can prune it from the database).
 */
async function sendToToken(
  sa: ServiceAccount,
  token: string,
  msg: PushMessage,
): Promise<boolean> {
  const accessToken = await getAccessToken(sa);

  const res = await fetch(
    `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token,
          notification: { title: msg.title, body: msg.body },
          data: msg.data,
          android: {
            priority: "high",
            notification: { channel_id: ANDROID_CHANNEL_ID, sound: "default" },
          },
          apns: {
            payload: { aps: { sound: "default", badge: 1 } },
          },
        },
      }),
    },
  );

  if (res.ok) return true;

  const text = await res.text();
  // 404 UNREGISTERED / 400 INVALID_ARGUMENT on a bad token → prune it.
  const isDeadToken =
    res.status === 404 ||
    text.includes("UNREGISTERED") ||
    text.includes("INVALID_ARGUMENT");
  console.error(`FCM send failed (${res.status}) deadToken=${isDeadToken}: ${text}`);
  return !isDeadToken;
}

interface TaskRecord {
  id: string;
  admin_id: string;
  assigned_driver_id: string | null;
  suggested_driver_id: string | null;
  status: string;
  task_type: string;
  pickup_location: string;
  destination_location: string;
  rejection_reason: string | null;
}

/**
 * Decides WHO gets notified and WHY.
 *
 * One event maps to exactly one notification — the webhook fires once per
 * relevant row change, so there is no duplicate trigger and no double send.
 */
function resolveNotification(
  record: TaskRecord,
  oldRecord: TaskRecord | null,
): { targetUserId: string; msg: PushMessage } | null {
  const taskLabel = `${record.task_type} (${record.pickup_location} → ${record.destination_location})`;
  const data = { taskId: record.id };

  // ── INSERT: a driver was assigned on creation ──────────────────────────
  if (!oldRecord) {
    if (record.assigned_driver_id) {
      return {
        targetUserId: record.assigned_driver_id,
        msg: {
          title: "Tugas Baru",
          body: `Anda mendapat tugas ${taskLabel}.`,
          data: { ...data, type: "TASK_ASSIGNED" },
        },
      };
    }
    return null;
  }

  // ── Rejection: notify admin ────────────────────────────────────────────
  if (record.rejection_reason && record.rejection_reason !== oldRecord.rejection_reason) {
    return {
      targetUserId: record.admin_id,
      msg: {
        title: "Tugas Ditolak",
        body: `Driver menolak tugas ${taskLabel}: ${record.rejection_reason}`,
        data: { ...data, type: "TASK_REJECTED" },
      },
    };
  }

  // ── New driver on the task: assignment or approved replacement ─────────
  if (
    record.assigned_driver_id &&
    record.assigned_driver_id !== oldRecord.assigned_driver_id
  ) {
    return {
      targetUserId: record.assigned_driver_id,
      msg: {
        title: "Tugas Baru Ditugaskan",
        body: `Anda ditugaskan pada ${taskLabel}.`,
        data: { ...data, type: "TASK_ASSIGNED" },
      },
    };
  }

  // ── Status changed: notify admin ───────────────────────────────────────
  if (record.status !== oldRecord.status) {
    const byStatus: Record<string, { title: string; body: string; type: string }> = {
      ACCEPTED: {
        title: "Tugas Diterima",
        body: `Driver menerima tugas ${taskLabel}.`,
        type: "TASK_ACCEPTED",
      },
      ON_THE_WAY: {
        title: "Driver Dalam Perjalanan",
        body: `Driver menuju lokasi pengambilan untuk ${taskLabel}.`,
        type: "STATUS_CHANGED",
      },
      PICKED_UP: {
        title: "Barang Diambil",
        body: `Barang untuk ${taskLabel} telah diambil.`,
        type: "STATUS_CHANGED",
      },
      COMPLETED: {
        title: "Tugas Selesai",
        body: `Tugas ${taskLabel} telah diselesaikan.`,
        type: "TASK_COMPLETED",
      },
    };

    const entry = byStatus[record.status];
    if (!entry) return null; // e.g. reset to PENDING — handled by driver branch
    return {
      targetUserId: record.admin_id,
      msg: {
        title: entry.title,
        body: entry.body,
        data: { ...data, type: entry.type },
      },
    };
  }

  return null;
}

/**
 * Same as resolveNotification, plus: when a task is moved from driver A to
 * driver B, driver A is told too (so the task disappears from A's list at
 * once instead of waiting for the next poll).
 */
function resolveAll(
  record: TaskRecord,
  oldRecord: TaskRecord | null,
): { targetUserId: string; msg: PushMessage }[] {
  const list: { targetUserId: string; msg: PushMessage }[] = [];
  const main = resolveNotification(record, oldRecord);
  if (main) list.push(main);

  if (
    oldRecord &&
    oldRecord.assigned_driver_id &&
    record.assigned_driver_id &&
    record.assigned_driver_id !== oldRecord.assigned_driver_id
  ) {
    list.push({
      targetUserId: oldRecord.assigned_driver_id,
      msg: {
        title: "Tugas Dialihkan",
        body: "Salah satu tugas Anda dialihkan ke driver lain.",
        data: { taskId: record.id, type: "TASK_UNASSIGNED" },
      },
    });
  }
  return list;
}

serve(async (req) => {
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  // ── Authenticate the caller (the database webhook) ─────────────────────
  const expectedSecret = Deno.env.get("WEBHOOK_SECRET");
  if (!expectedSecret) {
    console.error("WEBHOOK_SECRET is not configured; refusing to run.");
    return json({ error: "Server not configured" }, 500);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  const presented = authHeader.replace(/^Bearer\s+/i, "");
  if (!presented || !safeEqual(presented, expectedSecret)) {
    return json({ error: "Unauthorized" }, 401);
  }

  try {
    const payload = await req.json();
    const record = payload.record as TaskRecord | undefined;
    const oldRecord = (payload.old_record ?? null) as TaskRecord | null;

    if (!record) {
      return json({ message: "No record provided" }, 400);
    }

    const decisions = resolveAll(record, oldRecord);
    if (decisions.length === 0) {
      return json({ message: "No notification needed" });
    }

    const serviceAccount = loadServiceAccount();
    if (!serviceAccount) {
      console.error("Firebase service account is not configured:", lastServiceAccountError);
      return json({
        message: "No notification needed",
        reason: "fcm_not_configured",
        detail: lastServiceAccountError,
      });
    }

    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    );

    const results: Record<string, unknown>[] = [];
    for (const decision of decisions) {
      const { data: targetUser, error: lookupError } = await supabase
        .from("users")
        .select("id, fcm_token")
        .eq("id", decision.targetUserId)
        .maybeSingle();

      if (lookupError) {
        console.error("Failed to load target user:", lookupError.message);
        results.push({ to: decision.targetUserId, reason: "lookup_failed" });
        continue;
      }
      if (!targetUser?.fcm_token) {
        results.push({ to: decision.targetUserId, reason: "no_fcm_token" });
        continue;
      }

      const delivered = await sendToToken(serviceAccount, targetUser.fcm_token, decision.msg);

      // A dead token would otherwise be retried forever.
      if (!delivered) {
        await supabase
          .from("users")
          .update({ fcm_token: null })
          .eq("id", decision.targetUserId);
        results.push({ to: decision.targetUserId, delivered: false, tokenPruned: true });
        continue;
      }
      results.push({ to: decision.targetUserId, delivered: true });
    }

    return json({ message: "Sent", results });
  } catch (error) {
    // Always 200 for a handled failure: this endpoint is fire-and-forget from
    // the database's point of view, and a non-2xx only produces retry noise.
    console.error("send-fcm-notification error:", error?.message ?? error);
    return json({ message: "Notification failed", error: error?.message }, 200);
  }
});
