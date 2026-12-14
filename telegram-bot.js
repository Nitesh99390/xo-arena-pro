"use strict";

// Minimal Telegram bot: /start and /play answer with a Web App button.
// Zero dependencies (native fetch + node:crypto). The bot token only ever
// appears in the Bot API URL; it is never logged or sent anywhere else.

const crypto = require("node:crypto");

const API = "https://api.telegram.org/bot";
const DEFAULT_PUBLIC_URL = "https://game.novelxplin.in";

// Deterministic webhook secret: same token -> same secret on every restart.
// 64 hex chars fit setWebhook's secret_token rules (1-256 of A-Za-z0-9_-).
function webhookSecret(botToken) {
  return crypto.createHmac("sha256", String(botToken)).update("xo-arena-webhook-v1").digest("hex");
}

// Constant-time header check. A missing or malformed header fails closed.
function validSecret(header, botToken) {
  if (!botToken || typeof header !== "string") return false;
  const expected = Buffer.from(webhookSecret(botToken));
  const provided = Buffer.from(header);
  return provided.length === expected.length && crypto.timingSafeEqual(provided, expected);
}

function publicUrl(value = process.env.PUBLIC_URL) {
  try {
    const url = new URL(String(value || DEFAULT_PUBLIC_URL).trim());
    if (url.protocol !== "https:" || url.username || url.password) throw new Error("https only");
    url.hash = "";
    url.search = "";
    return url.toString().replace(/\/$/, "");
  } catch {
    return DEFAULT_PUBLIC_URL;
  }
}

// "/start", "/start room_ABCDEF12", "/play", "/start@ThisBot ..." -> command.
// Commands addressed to another bot, or anything else, return null.
function parseCommand(text, botUsername) {
  if (typeof text !== "string" || text.length > 256) return null;
  const match = text.trim().match(/^\/(start|play)(?:@([A-Za-z0-9_]{5,32}))?(?:\s+(\S+))?\s*$/);
  if (!match) return null;
  if (match[2] && (!botUsername || match[2].toLowerCase() !== botUsername.toLowerCase())) return null;
  const arg = match[3] || "";
  const room = /^room_[A-F0-9]{8}$/i.test(arg) ? arg.slice(5).toUpperCase() : null;
  return { command: match[1], room };
}

// The reply contains only our own text: nothing the user typed is echoed,
// so the message cannot be made to read as something the bot did not say.
function welcome(chatId, base, room) {
  const url = room ? base + "/?room=" + room : base;
  const lines = [
    "🎮 Welcome to XO Arena Pro!",
    "",
    "⚡ Speed Clash: tic tac toe on a 15-second clock. No line? The faster player wins.",
    "∞ Infinity Mode: only your last 3 marks stay on the board. No draws, ever.",
    "",
    room ? "You've been invited to room " + room + ". Tap below to join." : "Tap below to play online, vs the computer, or with a friend."
  ];
  return {
    chat_id: chatId,
    text: lines.join("\n"),
    link_preview_options: { is_disabled: true },
    reply_markup: { inline_keyboard: [[{ text: "🎮 Play XO Arena", web_app: { url } }]] }
  };
}

// Bot API call. Errors are reduced to a method name and Telegram's own
// description, so a URL (and with it the token) can never reach a log line.
async function callApi(botToken, method, body, { timeout = 8000 } = {}) {
  let response;
  try {
    response = await fetch(API + botToken + "/" + method, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(timeout)
    });
  } catch (error) {
    throw new Error(method + " failed: " + (error?.name === "TimeoutError" ? "timeout" : "network error"));
  }
  let data = null;
  try { data = await response.json(); } catch {}
  if (!response.ok || !data?.ok) {
    const description = typeof data?.description === "string" ? data.description.slice(0, 200) : "HTTP " + response.status;
    throw new Error(method + " failed: " + description.split(botToken).join("<token>"));
  }
  return data.result;
}

// Small guards against loops and floods on the one ungated outbound path.
const seenUpdates = new Set();
const chatHits = new Map();

function duplicate(updateId) {
  if (!Number.isSafeInteger(updateId)) return false;
  if (seenUpdates.has(updateId)) return true;
  seenUpdates.add(updateId);
  if (seenUpdates.size > 2000) seenUpdates.delete(seenUpdates.values().next().value);
  return false;
}

function chatAllowed(chatId, now = Date.now()) {
  const last = chatHits.get(chatId) || 0;
  if (now - last < 2000) return false;
  chatHits.set(chatId, now);
  if (chatHits.size > 5000) {
    for (const [key, value] of chatHits) if (now - value > 60000) chatHits.delete(key);
  }
  return true;
}

// Decide what (if anything) to send for one update. Pure apart from the
// flood guards, so tests can call it directly.
function handleUpdate(update, { botUsername, base }) {
  if (!update || typeof update !== "object") return null;
  if (duplicate(update.update_id)) return null;
  const message = update.message;
  if (!message || typeof message.text !== "string") return null;
  const chat = message.chat;
  const from = message.from;
  // Private chat with a human: assert the property (chat id == sender id),
  // not just the chat type, and never answer other bots.
  if (!chat || !from || chat.type !== "private" || chat.id !== from.id || from.is_bot) return null;
  const command = parseCommand(message.text, botUsername);
  if (!command) return null;
  if (!chatAllowed(chat.id)) return null;
  return welcome(chat.id, base, command.room);
}

// Point Telegram at our webhook and set the chat menu button. Non-blocking
// by design: the caller does not await it, and failures are only logged.
async function register({ token, base, log = console }) {
  const secret = webhookSecret(token);
  const results = await Promise.allSettled([
    callApi(token, "setWebhook", {
      url: base + "/telegram/webhook",
      secret_token: secret,
      allowed_updates: ["message"],
      max_connections: 20
    }),
    callApi(token, "setChatMenuButton", {
      menu_button: { type: "web_app", text: "Play", web_app: { url: base } }
    })
  ]);
  const [hook, menu] = results;
  if (hook.status === "fulfilled") log.log("Telegram webhook registered:", base + "/telegram/webhook");
  else log.error("Telegram webhook registration failed:", hook.reason.message);
  if (menu.status === "fulfilled") log.log("Telegram menu button set: Play ->", base);
  else log.error("Telegram menu button failed:", menu.reason.message);
  return results.map(r => r.status === "fulfilled");
}

module.exports = {
  DEFAULT_PUBLIC_URL,
  webhookSecret,
  validSecret,
  publicUrl,
  parseCommand,
  welcome,
  callApi,
  handleUpdate,
  register,
  _reset() { seenUpdates.clear(); chatHits.clear(); }
};
