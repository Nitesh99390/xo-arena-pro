"use strict";

// Telegram identity verification and signed sessions.
// Identity is trusted ONLY after the HMAC is verified here, on the server.
// Nothing from initDataUnsafe, query strings or separate client fields is
// ever believed. All functions are pure: the bot token is passed in.

const crypto = require("node:crypto");

const MAX_AGE_SECONDS = 24 * 60 * 60;
const FUTURE_SKEW_SECONDS = 300;
const SESSION_TTL_SECONDS = 180 * 24 * 60 * 60;
const MAX_INIT_DATA = 4096;

function hmac(key, data) {
  return crypto.createHmac("sha256", key).update(data).digest();
}

function safeEqualHex(expectedBuffer, providedHex) {
  if (typeof providedHex !== "string" || !/^[a-f0-9]{64}$/i.test(providedHex)) return false;
  const provided = Buffer.from(providedHex, "hex");
  return provided.length === expectedBuffer.length && crypto.timingSafeEqual(provided, expectedBuffer);
}

function freshness(authDate, now, maxAge) {
  const value = Number(authDate);
  if (!Number.isSafeInteger(value) || value <= 0) return "bad_auth_date";
  const nowSeconds = Math.floor(now / 1000);
  if (value > nowSeconds + FUTURE_SKEW_SECONDS) return "auth_date_in_future";
  if (nowSeconds - value > maxAge) return "expired";
  return null;
}

// Telegram profile photos: https only, Telegram-owned hosts only, no
// credentials or custom ports, at most 512 characters. Anything else -> null.
const PHOTO_HOSTS = [/^t\.me$/, /\.t\.me$/, /\.telegram\.org$/, /\.cdn-telegram\.org$/, /\.telesco\.pe$/];

function cleanPhotoUrl(value) {
  if (typeof value !== "string" || !value || value.length > 512) return null;
  let url;
  try { url = new URL(value); } catch { return null; }
  if (url.protocol !== "https:" || url.username || url.password || url.port) return null;
  const host = url.hostname.toLowerCase();
  if (!PHOTO_HOSTS.some(pattern => pattern.test(host))) return null;
  const href = url.href;
  return href.length <= 512 ? href : null;
}

function cleanUser(user) {
  if (!user || typeof user !== "object") return null;
  const id = Number(user.id);
  if (!Number.isSafeInteger(id) || id <= 0) return null;
  const text = (value, max) => typeof value === "string" ? value.slice(0, max) : null;
  return {
    id: String(id),
    firstName: text(user.first_name, 64) || "",
    lastName: text(user.last_name, 64),
    username: typeof user.username === "string" && /^[A-Za-z0-9_]{3,32}$/.test(user.username) ? user.username : null,
    photoUrl: cleanPhotoUrl(user.photo_url)
  };
}

// Mini App: data_check_string = every field except `hash`, sorted, "k=v" joined by "\n".
// secret_key = HMAC_SHA256(key = "WebAppData", msg = bot_token)
// hash       = hex(HMAC_SHA256(key = secret_key, msg = data_check_string))
function verifyWebApp(initData, botToken, { now = Date.now(), maxAge = MAX_AGE_SECONDS } = {}) {
  if (!botToken) return { ok: false, reason: "disabled" };
  if (typeof initData !== "string" || !initData || initData.length > MAX_INIT_DATA) {
    return { ok: false, reason: "bad_init_data" };
  }

  const fields = new Map();
  for (const [key, value] of new URLSearchParams(initData)) {
    if (fields.has(key)) return { ok: false, reason: "duplicate_field" };
    fields.set(key, value);
  }
  const hash = fields.get("hash");
  fields.delete("hash");

  const checkString = [...fields.keys()].sort().map(key => key + "=" + fields.get(key)).join("\n");
  const secret = hmac("WebAppData", botToken);
  if (!safeEqualHex(hmac(secret, checkString), hash)) return { ok: false, reason: "bad_hash" };

  const stale = freshness(fields.get("auth_date"), now, maxAge);
  if (stale) return { ok: false, reason: stale };

  let user = null;
  try { user = cleanUser(JSON.parse(fields.get("user") || "null")); } catch {}
  if (!user) return { ok: false, reason: "no_user" };

  // The launch parameter is attacker-written: accept only the room format.
  const start = fields.get("start_param") || "";
  const startParam = /^room_[A-F0-9]{8}$/i.test(start) ? "room_" + start.slice(5).toUpperCase() : null;

  return { ok: true, user, authDate: Number(fields.get("auth_date")), startParam };
}

// Login Widget: same data_check_string rule, but secret_key = SHA256(bot_token).
function verifyWidget(payload, botToken, { now = Date.now(), maxAge = MAX_AGE_SECONDS } = {}) {
  if (!botToken) return { ok: false, reason: "disabled" };
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return { ok: false, reason: "bad_payload" };

  const fields = new Map();
  for (const [key, value] of Object.entries(payload)) {
    if (key === "hash") continue;
    if (!/^[a-z_]{1,32}$/.test(key)) return { ok: false, reason: "bad_payload" };
    if (typeof value !== "string" && typeof value !== "number") return { ok: false, reason: "bad_payload" };
    const text = String(value);
    if (text.length > 512) return { ok: false, reason: "bad_payload" };
    fields.set(key, text);
  }
  if (fields.size > 16) return { ok: false, reason: "bad_payload" };

  const checkString = [...fields.keys()].sort().map(key => key + "=" + fields.get(key)).join("\n");
  const secret = crypto.createHash("sha256").update(botToken).digest();
  if (!safeEqualHex(hmac(secret, checkString), payload.hash)) return { ok: false, reason: "bad_hash" };

  const stale = freshness(fields.get("auth_date"), now, maxAge);
  if (stale) return { ok: false, reason: stale };

  const user = cleanUser({
    id: fields.get("id"),
    first_name: fields.get("first_name"),
    last_name: fields.get("last_name"),
    username: fields.get("username"),
    photo_url: fields.get("photo_url")
  });
  if (!user) return { ok: false, reason: "no_user" };
  return { ok: true, user, authDate: Number(fields.get("auth_date")) };
}

// ------------------------------------------------------------
// Sessions: base64url(JSON payload) + "." + base64url(HMAC)
// The key is derived from the bot token, so rotating the token in
// BotFather also revokes every session.
// ------------------------------------------------------------
function sessionKey(botToken) {
  return hmac("xo-arena-session-v1", botToken);
}

function signSession(user, botToken, { now = Date.now(), ttl = SESSION_TTL_SECONDS } = {}) {
  const issued = Math.floor(now / 1000);
  const body = Buffer.from(JSON.stringify({
    v: 1,
    tid: user.id,
    fn: (user.firstName || "").slice(0, 64),
    un: user.username || null,
    iat: issued,
    exp: issued + ttl
  })).toString("base64url");
  return body + "." + hmac(sessionKey(botToken), body).toString("base64url");
}

function verifySession(token, botToken, { now = Date.now() } = {}) {
  if (!botToken || typeof token !== "string" || token.length > 1024) return null;
  const parts = token.split(".");
  if (parts.length !== 2) return null;
  // Compare the canonical base64url text, so no alternate spelling of the
  // same signature bytes (unused trailing bits) is ever accepted.
  const expected = Buffer.from(hmac(sessionKey(botToken), parts[0]).toString("base64url"));
  const provided = Buffer.from(parts[1]);
  if (provided.length !== expected.length || !crypto.timingSafeEqual(provided, expected)) return null;
  let data;
  try { data = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8")); } catch { return null; }
  if (!data || data.v !== 1 || !/^\d{1,20}$/.test(String(data.tid))) return null;
  if (!Number.isSafeInteger(data.exp) || data.exp < Math.floor(now / 1000)) return null;
  return { id: String(data.tid), firstName: data.fn || "", username: data.un || null };
}

function readCookie(header, name) {
  if (typeof header !== "string") return null;
  for (const part of header.split(";")) {
    const index = part.indexOf("=");
    if (index < 0) continue;
    if (part.slice(0, index).trim() === name) {
      try { return decodeURIComponent(part.slice(index + 1).trim()); } catch { return null; }
    }
  }
  return null;
}

module.exports = {
  cleanPhotoUrl,
  MAX_AGE_SECONDS,
  SESSION_TTL_SECONDS,
  verifyWebApp,
  verifyWidget,
  signSession,
  verifySession,
  readCookie
};
