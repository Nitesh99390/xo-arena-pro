"use strict";

const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const { performance } = require("node:perf_hooks");

const { Server } = require("socket.io");

const XO = require("./public/engine.js");
const Speed = require("./public/speed.js");
const Ranks = require("./public/ranks.js");
const Database = require("./database.js");
const Telegram = require("./telegram-auth.js");
const TelegramBot = require("./telegram-bot.js");

const PUBLIC = path.join(__dirname, "public");
const MAX_ROOMS = 500;
const ROOM_TIMEOUT = 30 * 60 * 1000;
// The VS intro plays for ~1.2s; the first turn clock waits for it.
const INTRO_MS = 1300;
const EMOTE_GAP_MS = 800;
const EMOTE_BURST = 5;
const EMOTE_WINDOW_MS = 10000;

const clock = () => performance.now();

const rooms = new Map();
const waiting = new Set();

let storageHealthy = true;
let statsCache = null;
let statsUpdated = 0;
let boardCache = null;
let boardUpdated = 0;

const files = new Map([
  ["/", ["index.html", "text/html; charset=utf-8"]],
  ["/index.html", ["index.html", "text/html; charset=utf-8"]],
  ["/style.css", ["style.css", "text/css; charset=utf-8"]],
  ["/engine.js", ["engine.js", "text/javascript; charset=utf-8"]],
  ["/speed.js", ["speed.js", "text/javascript; charset=utf-8"]],
  ["/ranks.js", ["ranks.js", "text/javascript; charset=utf-8"]],
  ["/fx.js", ["fx.js", "text/javascript; charset=utf-8"]],
  ["/sound.js", ["sound.js", "text/javascript; charset=utf-8"]],
  ["/telegram.js", ["telegram.js", "text/javascript; charset=utf-8"]],
  ["/speed-ui.js", ["speed-ui.js", "text/javascript; charset=utf-8"]],
  ["/game.js", ["game.js", "text/javascript; charset=utf-8"]],
  ["/sw.js", ["sw.js", "text/javascript; charset=utf-8"]],
  ["/manifest.webmanifest", ["manifest.webmanifest", "application/manifest+json; charset=utf-8"]],
  ["/icon.svg", ["icon.svg", "image/svg+xml"]],
  ["/icon-192.png", ["icon-192.png", "image/png"]],
  ["/icon-512.png", ["icon-512.png", "image/png"]]
]);

// ------------------------------------------------------------
// Static assets: loaded once, content-hashed, cache-busted.
// index.html references every asset as /file?v=<hash>, so a new deploy
// always changes the URL and phones can never mix old CSS with new JS.
// ------------------------------------------------------------
const assets = new Map();
let BUILD = "dev";

function hash(content) {
  return crypto.createHash("sha256").update(content).digest("hex").slice(0, 12);
}

function loadAssets() {
  assets.clear();
  const versions = new Map();
  for (const [route, [name, type]] of files) {
    if (route === "/" || route === "/index.html" || route === "/sw.js") continue;
    const content = fs.readFileSync(path.join(PUBLIC, name));
    const version = hash(content);
    versions.set(route, version);
    assets.set(route, { content, type, version, etag: '"' + version + '"' });
  }

  BUILD = hash([...versions.entries()].map(e => e.join("=")).join("&"));

  const html = fs.readFileSync(path.join(PUBLIC, "index.html"), "utf8")
    .replace(/(\b(?:href|src)=")(\/[a-z0-9.-]+\.(?:css|js|svg|png|webmanifest))(")/gi, (all, start, route, end) =>
      versions.has(route) ? start + route + "?v=" + versions.get(route) + end : all)
    .replace(/__BUILD__/g, BUILD);
  const page = Buffer.from(html);
  const pageEntry = { content: page, type: files.get("/")[1], version: BUILD, etag: '"' + hash(page) + '"' };
  assets.set("/", pageEntry);
  assets.set("/index.html", pageEntry);

  // The service worker gets the build id and the exact versioned URLs to precache.
  const precache = ["/", ...[...versions.entries()]
    .filter(([route]) => !/\.png$/.test(route))
    .map(([route, version]) => route + "?v=" + version)];
  const worker = Buffer.from(
    fs.readFileSync(path.join(PUBLIC, "sw.js"), "utf8")
      .replace("__BUILD__", BUILD)
      .replace('"__PRECACHE__"', JSON.stringify(precache))
  );
  assets.set("/sw.js", { content: worker, type: files.get("/sw.js")[1], version: BUILD, etag: '"' + hash(worker) + '"' });
}

loadAssets();

// ------------------------------------------------------------
// Player profiles
// ------------------------------------------------------------
// The client keeps a random secret token; only its hash is stored, so nobody
// can claim another player's trophies from what the server ever reveals.
function readProfile(value) {
  if (!value || typeof value !== "object") return null;
  const name = Ranks.cleanName(value.name) || "Player";
  const avatar = Ranks.cleanAvatar(value.avatar);
  const token = typeof value.token === "string" && /^[a-f0-9]{32,64}$/i.test(value.token)
    ? value.token.toLowerCase()
    : null;
  return {
    id: token ? crypto.createHash("sha256").update("xo-player:" + token).digest("hex") : null,
    name,
    avatar,
    // Only a choice: the photo URL itself never comes from the client.
    usePhoto: typeof value.usePhoto === "boolean" ? value.usePhoto : undefined
  };
}

// ------------------------------------------------------------
// Telegram configuration (optional). Read lazily so a missing token
// simply disables Telegram sign-in; guest play is unaffected.
// ------------------------------------------------------------
const SESSION_COOKIE = "xo_session";

function telegramConfig() {
  const token = String(process.env.TELEGRAM_BOT_TOKEN || "").trim();
  const username = String(process.env.TELEGRAM_BOT_USERNAME || "").trim().replace(/^@/, "");
  const enabled = Boolean(token && /^[A-Za-z0-9_]{5,32}$/.test(username));
  return { enabled, token: enabled ? token : "", username: enabled ? username : null };
}

function publicAccount(account) {
  return account ? { id: account.id, firstName: account.firstName, username: account.username } : null;
}

// A verified Telegram session (cookie at handshake, or the signed token the
// page received from /auth) decides identity; the guest token is ignored.
function attachSession(socket, token) {
  const account = Telegram.verifySession(token, telegramConfig().token);
  if (account) {
    socket.data.account = account;
    socket.data.accountId = null;
  }
  return account;
}

function setProfile(socket, value) {
  if (value && typeof value === "object" && typeof value.session === "string") {
    attachSession(socket, value.session);
  }
  const profile = readProfile(value);
  if (!profile) return socket.data.profile;

  const account = socket.data.account;
  try {
    if (account) {
      if (!socket.data.accountId) {
        socket.data.accountId = Database.linkTelegram(account.id, null, profile).id;
      }
      profile.id = socket.data.accountId;
    } else if (profile.id && !Database.guestUsable(profile.id)) {
      // This guest token was bound to a Telegram account: it earns nothing now.
      profile.id = null;
    }
  } catch {
    profile.id = null;
  }

  socket.data.profile = profile;
  socket.data.trophies = 0;
  socket.data.photoUrl = null;
  if (profile.id) {
    try {
      const stored = Database.touchPlayer(profile.id, profile.name, profile.avatar, profile.usePhoto);
      socket.data.trophies = stored ? stored.trophies : 0;
      socket.data.photoUrl = stored?.photoUrl || null;
      socket.emit("profile", stored ? { ...stored, telegram: publicAccount(account) } : null);
    } catch {}
  }

  // Keep an active room in step (e.g. signing in between rounds).
  const room = rooms.get(socket.data.code);
  const symbol = socket.data.symbol;
  if (room && room.players[symbol] === socket.id) {
    room.profiles[symbol] = profile;
    const next = seat(socket);
    const changed = JSON.stringify(next) !== JSON.stringify(room.seats[symbol]);
    room.seats[symbol] = next;
    // Let the rival see a new name, avatar or photo straight away.
    if (changed) broadcast(room);
  }
  return profile;
}

// ------------------------------------------------------------
// HTTP helpers for the auth endpoints
// ------------------------------------------------------------
function fromLoopback(req) {
  const address = req.socket.remoteAddress || "";
  return address === "127.0.0.1" || address === "::1" || address === "::ffff:127.0.0.1" || address.startsWith("172.") || address.startsWith("::ffff:172.");
}

function clientIp(req) {
  // Trust X-Forwarded-For only from the local reverse proxy / Docker bridge.
  if (fromLoopback(req)) {
    const forwarded = String(req.headers["x-forwarded-for"] || "").split(",")[0].trim();
    if (forwarded) return forwarded;
  }
  return req.socket.remoteAddress || "unknown";
}

function isSecure(req) {
  if (req.socket.encrypted) return true;
  if (fromLoopback(req) && String(req.headers["x-forwarded-proto"] || "").split(",")[0].trim() === "https") return true;
  const host = String(req.headers.host || "").replace(/:\d+$/, "").replace(/^\[|\]$/g, "");
  return !(host === "localhost" || host === "::1" || /^127\./.test(host));
}

function sessionCookie(req, value, maxAge) {
  const secure = isSecure(req);
  return SESSION_COOKIE + "=" + encodeURIComponent(value) +
    "; Path=/; HttpOnly; Max-Age=" + maxAge +
    (secure ? "; SameSite=None; Secure" : "; SameSite=Lax");
}

const authHits = new Map();
function authAllowed(req) {
  const now = Date.now();
  const ip = clientIp(req);
  const entry = authHits.get(ip);
  if (!entry || now - entry.start > 60000) {
    authHits.set(ip, { start: now, count: 1 });
    if (authHits.size > 5000) {
      for (const [key, value] of authHits) if (now - value.start > 60000) authHits.delete(key);
    }
    return true;
  }
  entry.count++;
  return entry.count <= 20;
}

function readJson(req, limit = 8192) {
  return new Promise((resolve, reject) => {
    const type = String(req.headers["content-type"] || "").split(";")[0].trim().toLowerCase();
    if (type !== "application/json") return reject(Object.assign(new Error("json only"), { status: 415 }));
    let size = 0;
    const chunks = [];
    req.on("data", chunk => {
      size += chunk.length;
      if (size > limit) {
        reject(Object.assign(new Error("too large"), { status: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => {
      try { resolve(JSON.parse(Buffer.concat(chunks).toString("utf8"))); }
      catch { reject(Object.assign(new Error("bad json"), { status: 400 })); }
    });
    req.on("error", reject);
  });
}

function sendJson(res, status, body, headers = {}) {
  res.writeHead(status, { "Content-Type": "application/json", "Cache-Control": "no-store", ...headers });
  res.end(JSON.stringify(body));
}

function sessionFromRequest(req) {
  return Telegram.verifySession(Telegram.readCookie(req.headers.cookie, SESSION_COOKIE), telegramConfig().token);
}

// ------------------------------------------------------------
// Telegram bot webhook: /start and /play reply with a Play button.
// The secret header is checked first, before the body is even read.
// ------------------------------------------------------------
async function handleWebhook(req, res) {
  const config = telegramConfig();
  if (!config.enabled) return sendJson(res, 404, { error: "telegram_disabled" });
  if (req.method !== "POST") return sendJson(res, 405, { error: "method_not_allowed" });
  if (!TelegramBot.validSecret(req.headers["x-telegram-bot-api-secret-token"], config.token)) {
    req.resume();
    return sendJson(res, 403, { error: "forbidden" });
  }

  let update = null;
  try {
    update = await readJson(req, 256 * 1024);
  } catch {
    // Malformed body from a verified sender: acknowledge so Telegram does not retry forever.
    return sendJson(res, 200, { ok: true });
  }

  const reply = TelegramBot.handleUpdate(update, { botUsername: config.username, base: TelegramBot.publicUrl() });
  sendJson(res, 200, { ok: true });
  if (reply) {
    TelegramBot.callApi(config.token, "sendMessage", reply)
      .catch(error => console.error("Telegram reply failed:", error.message));
  }
}

async function handleAuth(req, res, pathname) {
  const config = telegramConfig();

  if (req.method === "GET" && pathname === "/auth/config") {
    // Never expose the bot token.
    return sendJson(res, 200, { telegramEnabled: config.enabled, botUsername: config.username });
  }

  if (req.method === "GET" && pathname === "/auth/me") {
    return sendJson(res, 200, { telegram: publicAccount(sessionFromRequest(req)) });
  }

  if (req.method === "POST" && pathname === "/auth/logout") {
    return sendJson(res, 200, { ok: true }, { "Set-Cookie": sessionCookie(req, "", 0) });
  }

  const flow = pathname === "/auth/telegram/webapp" ? "webapp" : pathname === "/auth/telegram/widget" ? "widget" : null;
  if (req.method !== "POST" || !flow) return sendJson(res, 404, { error: "not_found" });
  if (!config.enabled) return sendJson(res, 404, { error: "telegram_disabled" });
  if (!authAllowed(req)) return sendJson(res, 429, { error: "slow_down" });

  let body;
  try {
    body = await readJson(req);
  } catch (error) {
    return sendJson(res, error.status || 400, { error: "bad_request" });
  }

  const verdict = flow === "webapp"
    ? Telegram.verifyWebApp(body?.initData, config.token)
    : Telegram.verifyWidget(body?.user, config.token);
  if (!verdict.ok) return sendJson(res, 401, { error: verdict.reason });

  // The guest token is only honoured as proof of owning that guest row.
  const guest = readProfile({ token: body?.guestToken, name: body?.name, avatar: body?.avatar });
  const name = Ranks.cleanName(body?.name) || Ranks.cleanName(verdict.user.firstName) || "Player";
  const avatar = Ranks.cleanAvatar(body?.avatar);

  let linked;
  try {
    linked = Database.linkTelegram(verdict.user.id, guest?.id || null, {
      name, avatar, rename: Boolean(Ranks.cleanName(body?.name)),
      // From the verified payload only, already restricted to Telegram hosts.
      photoUrl: verdict.user.photoUrl || null
    });
  } catch (error) {
    console.error("Telegram link failed:", error.message);
    return sendJson(res, 503, { error: "unavailable" });
  }
  boardCache = null;

  const session = Telegram.signSession(verdict.user, config.token);
  return sendJson(res, 200, {
    ok: true,
    telegram: publicAccount(verdict.user),
    session,
    profile: linked.player,
    guest: linked.guest,
    startParam: verdict.startParam || null
  }, { "Set-Cookie": sessionCookie(req, session, Telegram.SESSION_TTL_SECONDS) });
}

function seat(socket) {
  const profile = socket.data.profile;
  return {
    name: profile?.name || "Player",
    avatar: profile?.avatar ?? 0,
    trophies: socket.data.trophies || 0,
    tier: Ranks.tier(socket.data.trophies || 0).id,
    photoUrl: socket.data.photoUrl || null
  };
}

function commitResult(room, game) {
  let rewards = null;
  if (game.result) {
    try {
      const players = {};
      for (const symbol of ["X", "O"]) {
        const profile = room.profiles[symbol];
        players[symbol] = profile?.id ? profile : null;
      }
      rewards = Database.record(room.sessionId + ":" + game.round, game, players).rewards;
      storageHealthy = true;
      statsCache = null;
      boardCache = null;
    } catch (error) {
      storageHealthy = false;
      console.error("Unable to store match:", error.message);
      io.to(room.code).emit("notice", "Database unavailable. Match paused.");
      return false;
    }
  }
  room.game = game;

  if (rewards) {
    for (const symbol of ["X", "O"]) {
      const reward = rewards[symbol];
      if (!reward) continue;
      room.seats[symbol].trophies = reward.player.trophies;
      room.seats[symbol].tier = reward.player.tier;
      const player = io.sockets.sockets.get(room.players[symbol]);
      if (!player) continue;
      player.data.trophies = reward.player.trophies;
      player.emit("reward", { round: game.round, delta: reward.delta, won: reward.won, profile: reward.player });
    }
  }
  return true;
}

// ------------------------------------------------------------
// HTTP server
// ------------------------------------------------------------

const server = http.createServer((req, res) => {
  let pathname;
  try {
    pathname = new URL(req.url, "http://localhost").pathname;
  } catch {
    res.writeHead(400);
    return res.end("Invalid request");
  }

  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("Referrer-Policy", "no-referrer");

  if (pathname === "/telegram/webhook") {
    handleWebhook(req, res).catch(() => {
      if (!res.headersSent) sendJson(res, 500, { error: "server_error" });
    });
    return;
  }

  if (pathname.startsWith("/auth/")) {
    handleAuth(req, res, pathname).catch(() => {
      if (!res.headersSent) sendJson(res, 500, { error: "server_error" });
    });
    return;
  }

  if (req.method !== "GET" && req.method !== "HEAD") {
    res.writeHead(405);
    return res.end();
  }

  if (pathname === "/health") {
    let healthy = false;
    try {
      healthy = Database.health() && storageHealthy;
    } catch {}

    res.writeHead(healthy ? 200 : 503, {
      "Content-Type": "application/json",
      "Cache-Control": "no-store"
    });
    return res.end(JSON.stringify({ status: healthy ? "online" : "degraded" }));
  }

  if (pathname === "/leaderboard") {
    try {
      if (!boardCache || Date.now() - boardUpdated > 10000) {
        boardCache = Database.leaderboard(25);
        boardUpdated = Date.now();
      }
      res.writeHead(200, {
        "Content-Type": "application/json",
        "Cache-Control": "no-store"
      });
      return res.end(JSON.stringify({ players: boardCache, updated: boardUpdated }));
    } catch {
      res.writeHead(503, { "Cache-Control": "no-store" });
      return res.end("Leaderboard unavailable");
    }
  }

  if (pathname === "/stats") {
    try {
      if (!statsCache || Date.now() - statsUpdated > 30000) {
        statsCache = Database.stats();
        statsUpdated = Date.now();
      }
      res.writeHead(200, {
        "Content-Type": "application/json",
        "Cache-Control": "no-store"
      });
      return res.end(JSON.stringify({
        ...statsCache,
        connected: io.engine.clientsCount
      }));
    } catch {
      res.writeHead(503);
      return res.end("Stats unavailable");
    }
  }

  if (pathname === "/lottie.js") {
    const file = path.join(
      __dirname,
      "node_modules/lottie-web/build/player/lottie_light.min.js"
    );
    return fs.readFile(file, (error, content) => {
      if (error) {
        console.error("Unable to serve:", pathname);
        res.writeHead(500);
        return res.end("File unavailable");
      }
      res.writeHead(200, {
        "Content-Type": "text/javascript; charset=utf-8",
        "Cache-Control": "no-cache"
      });
      res.end(req.method === "HEAD" ? undefined : content);
    });
  }

  const asset = assets.get(pathname);
  if (!asset) {
    res.writeHead(404);
    return res.end("Not found");
  }

  // A URL carrying the current content hash can be cached forever; anything
  // else (the page, the service worker, an old ?v=) must revalidate.
  const search = new URL(req.url, "http://localhost").searchParams;
  const immutable = search.get("v") === asset.version && pathname !== "/" && pathname !== "/index.html" && pathname !== "/sw.js";
  const headers = {
    "Content-Type": asset.type,
    "Cache-Control": immutable ? "public, max-age=31536000, immutable" : "no-cache",
    "ETag": asset.etag
  };
  if (pathname === "/sw.js") headers["Service-Worker-Allowed"] = "/";

  if (req.headers["if-none-match"] === asset.etag) {
    res.writeHead(304, headers);
    return res.end();
  }
  res.writeHead(200, headers);
  res.end(req.method === "HEAD" ? undefined : asset.content);
});

// ------------------------------------------------------------
// Socket.IO configuration
// ------------------------------------------------------------

const io = new Server(server, {
  maxHttpBufferSize: 8192,
  pingInterval: 15000,
  pingTimeout: 20000,
  perMessageDeflate: false
});

// ------------------------------------------------------------
// Room helpers
// ------------------------------------------------------------

function generateCode() {
  let code;
  do {
    code = crypto.randomBytes(4).toString("hex").toUpperCase();
  } while (rooms.has(code));
  return code;
}

function snapshot(room) {
  const now = clock();
  const active = Boolean(room.game.speed?.active);
  return {
    code: room.code,
    game: room.game,
    remainingMs: active ? Speed.remaining(room.game, now) : 0,
    graceMs: active ? Math.round(Speed.pending(room.game, now)) : 0,
    ready: Boolean(room.players.O),
    rematch: [...room.rematch],
    quick: room.quick,
    infinity: Boolean(room.game.infinity),
    players: room.seats
  };
}

function broadcast(room) {
  io.to(room.code).emit("state", snapshot(room));
}

function assign(socket, room, symbol) {
  socket.data.code = room.code;
  socket.data.symbol = symbol;
  room.players[symbol] = socket.id;
  room.profiles[symbol] = socket.data.profile || null;
  room.seats[symbol] = seat(socket);
  socket.join(room.code);
  socket.emit("assigned", {
    code: room.code,
    symbol,
    quick: room.quick,
    infinity: Boolean(room.game.infinity)
  });
}

function createRoom(socket, quick = false, infinity = false) {
  if (rooms.size >= MAX_ROOMS) {
    socket.emit("notice", "Server is busy. Try again.");
    return null;
  }

  const room = {
    code: generateCode(),
    sessionId: crypto.randomUUID(),
    game: XO.createGame({ infinity }),
    players: { X: null, O: null },
    profiles: { X: null, O: null },
    seats: { X: null, O: null },
    rematch: new Set(),
    quick,
    updated: Date.now(),
    emotes: new Map()
  };

  rooms.set(room.code, room);
  assign(socket, room, "X");
  if (quick) waiting.add(room.code);
  broadcast(room);
  return room;
}

function joinRoom(socket, room) {
  if (!room || room.players.O || socket.data.code) {
    socket.emit("notice", "Room unavailable or already full.");
    return false;
  }

  waiting.delete(room.code);
  assign(socket, room, "O");
  Speed.start(room.game, clock(), INTRO_MS);
  room.updated = Date.now();
  broadcast(room);
  return true;
}

function closeRoom(room, reason, leavingId = null) {
  if (!room || !rooms.has(room.code)) return;

  waiting.delete(room.code);
  rooms.delete(room.code);

  for (const id of Object.values(room.players)) {
    if (!id) continue;
    const player = io.sockets.sockets.get(id);
    if (!player) continue;

    player.leave(room.code);
    player.data.code = null;
    player.data.symbol = null;
    player.emit("closed", {
      code: room.code,
      reason: id === leavingId ? "You left the match." : reason
    });
  }
}

// ------------------------------------------------------------
// Multiplayer events
// ------------------------------------------------------------

io.on("connection", socket => {
  socket.data.code = null;
  // Telegram session from the HttpOnly cookie, or the signed token in auth.
  attachSession(socket, Telegram.readCookie(socket.request.headers.cookie, SESSION_COOKIE)) ||
    attachSession(socket, socket.handshake.auth?.session);
  socket.data.symbol = null;

  let requests = 0;
  let windowStart = Date.now();

  function allowed() {
    const now = Date.now();
    if (now - windowStart >= 1000) {
      requests = 0;
      windowStart = now;
    }
    requests++;
    if (requests > 25) {
      socket.emit("notice", "Please slow down.");
      return false;
    }
    return true;
  }

  // Clients send { token, name, avatar } on connect so Home can show
  // server-verified trophies, and again with create/join/quick.
  socket.on("hello", profile => {
    if (!allowed()) return;
    setProfile(socket, profile);
  });

  socket.on("create", options => {
    if (!allowed() || socket.data.code) return;
    setProfile(socket, options?.profile);
    createRoom(socket, false, Boolean(options?.infinity));
  });

  socket.on("join", payload => {
    if (!allowed() || socket.data.code) return;
    // Older clients send the bare code string.
    const code = typeof payload === "string" ? payload : payload?.code;
    if (payload && typeof payload === "object") setProfile(socket, payload.profile);
    if (typeof code !== "string" || !/^[A-F0-9]{8}$/i.test(code)) {
      socket.emit("notice", "Invalid room code.");
      return;
    }
    const room = rooms.get(code.toUpperCase());
    if (room?.quick) {
      socket.emit("notice", "Use quick play for this room.");
      return;
    }
    joinRoom(socket, room);
  });

  socket.on("quick", options => {
    if (!allowed() || socket.data.code) return;
    setProfile(socket, options?.profile);
    const infinity = Boolean(options?.infinity);
    for (const code of waiting) {
      const room = rooms.get(code);
      if (!room || !room.quick || room.players.O) {
        waiting.delete(code);
        continue;
      }
      // Only pair players who picked the same mode.
      if (Boolean(room.game.infinity) !== infinity) continue;
      joinRoom(socket, room);
      return;
    }
    createRoom(socket, true, infinity);
  });

  // Quick emotes: validated, rate limited per player, relayed to the rival.
  socket.on("emote", (index, acknowledge) => {
    const reply = ok => { if (typeof acknowledge === "function") acknowledge({ ok }); };
    if (!allowed()) return reply(false);

    const room = rooms.get(socket.data.code);
    const symbol = socket.data.symbol;
    if (!room || !room.players.O || room.players[symbol] !== socket.id) return reply(false);
    if (!Number.isInteger(index) || index < 0 || index >= Ranks.EMOTES.length) return reply(false);

    const now = Date.now();
    const recent = (room.emotes.get(symbol) || []).filter(t => now - t < EMOTE_WINDOW_MS);
    if ((recent.length && now - recent[recent.length - 1] < EMOTE_GAP_MS) || recent.length >= EMOTE_BURST) {
      room.emotes.set(symbol, recent);
      return reply(false);
    }
    recent.push(now);
    room.emotes.set(symbol, recent);

    socket.to(room.code).emit("emote", { symbol, index });
    reply(true);
  });

  socket.on("move", (payload, acknowledge) => {
    function reply(ok) {
      if (typeof acknowledge === "function") {
        acknowledge({ ok });
      }
    }

    if (!allowed()) return reply(false);

    const room = rooms.get(socket.data.code);
    if (!room || !room.players.O) return reply(false);

    const symbol = socket.data.symbol;
    if (room.players[symbol] !== socket.id) return reply(false);

    if (
      !payload ||
      typeof payload !== "object" ||
      payload.code !== room.code ||
      payload.round !== room.game.round
    ) {
      return reply(false);
    }

    const candidate = structuredClone(room.game);
    const decision = Speed.move(XO, candidate, symbol, payload.index, clock());

    if (!decision.changed) {
      socket.emit("state", snapshot(room));
      return reply(false);
    }

    if (!commitResult(room, candidate)) {
      return reply(false);
    }

    room.updated = Date.now();
    broadcast(room);
    reply(decision.accepted);
  });

  socket.on("rematch", payload => {
    if (!allowed()) return;

    const room = rooms.get(socket.data.code);
    if (
      !room ||
      !room.game.result ||
      !room.players.O ||
      payload?.round !== room.game.round ||
      payload?.code !== room.code
    ) return;

    const symbol = socket.data.symbol;
    if (room.players[symbol] !== socket.id) return;

    room.rematch.add(symbol);
    if (room.rematch.size === 2) {
      XO.nextRound(room.game, true);
      Speed.start(room.game, clock());
      room.rematch.clear();
    }

    room.updated = Date.now();
    broadcast(room);
  });

  socket.on("sync", () => {
    if (!allowed()) return;
    const room = rooms.get(socket.data.code);
    if (room) {
      socket.emit("state", snapshot(room));
    }
  });

  socket.on("leave", () => {
    const room = rooms.get(socket.data.code);
    if (room) {
      closeRoom(room, "Opponent left the match.", socket.id);
    }
  });

  socket.on("disconnect", () => {
    const room = rooms.get(socket.data.code);
    if (room) {
      closeRoom(room, "Opponent disconnected.", socket.id);
    }
  });
});

// ------------------------------------------------------------
// Automatic room cleanup & turn deadline scheduler
// ------------------------------------------------------------

const maintenance = setInterval(() => {
  const now = Date.now();
  for (const room of rooms.values()) {
    if (now - room.updated > ROOM_TIMEOUT) {
      closeRoom(room, "Room expired due to inactivity.");
    }
  }
}, 60000);
maintenance.unref();

const deadlineTimer = setInterval(() => {
  const now = clock();
  for (const room of rooms.values()) {
    if (
      !room.players.O ||
      room.game.result ||
      !room.game.speed?.active ||
      Speed.remaining(room.game, now) > 0
    ) continue;

    if (room.retryAfter && Date.now() < room.retryAfter) continue;

    const candidate = structuredClone(room.game);
    if (!Speed.timeout(candidate, now)) continue;

    if (!commitResult(room, candidate)) {
      room.retryAfter = Date.now() + 5000;
      continue;
    }

    room.updated = Date.now();
    broadcast(room);
  }
}, 100);
deadlineTimer.unref();

// ------------------------------------------------------------
// Start server & graceful shutdown
// ------------------------------------------------------------

if (require.main === module) {
  const port = Number(process.env.PORT || 3000);

  server.listen(port, "0.0.0.0", () => {
    console.log("====================================");
    console.log("XO ARENA PRO (Speed Clash) is online");
    console.log("Listening on port:", port);
    console.log("====================================");

    // Non-blocking: the game is up whatever Telegram says.
    const telegram = telegramConfig();
    if (telegram.enabled) {
      TelegramBot.register({ token: telegram.token, base: TelegramBot.publicUrl() })
        .catch(error => console.error("Telegram setup failed:", error.message));
    } else {
      console.log("Telegram bot: disabled (set TELEGRAM_BOT_TOKEN and TELEGRAM_BOT_USERNAME to enable)");
    }
  });

  function shutdown() {
    clearInterval(maintenance);
    clearInterval(deadlineTimer);
    io.close(() => {
      Database.close();
      process.exit(0);
    });
    setTimeout(() => {
      Database.close();
      process.exit(0);
    }, 3000).unref();
  }

  process.on("SIGTERM", shutdown);
  process.on("SIGINT", shutdown);
}

module.exports = { server, io, rooms };
