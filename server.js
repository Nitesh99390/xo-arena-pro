"use strict";

const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const { performance } = require("node:perf_hooks");

const { Server } = require("socket.io");

const XO = require("./public/engine.js");
const Speed = require("./public/speed.js");
const Database = require("./database.js");

const PUBLIC = path.join(__dirname, "public");
const MAX_ROOMS = 500;
const ROOM_TIMEOUT = 30 * 60 * 1000;

const clock = () => performance.now();

const rooms = new Map();
const waiting = new Set();

let storageHealthy = true;
let statsCache = null;
let statsUpdated = 0;

const files = new Map([
  ["/", ["index.html", "text/html; charset=utf-8"]],
  ["/index.html", ["index.html", "text/html; charset=utf-8"]],
  ["/style.css", ["style.css", "text/css; charset=utf-8"]],
  ["/engine.js", ["engine.js", "text/javascript; charset=utf-8"]],
  ["/speed.js", ["speed.js", "text/javascript; charset=utf-8"]],
  ["/speed-ui.js", ["speed-ui.js", "text/javascript; charset=utf-8"]],
  ["/game.js", ["game.js", "text/javascript; charset=utf-8"]],
  ["/manifest.webmanifest", ["manifest.webmanifest", "application/manifest+json; charset=utf-8"]],
  ["/icon.svg", ["icon.svg", "image/svg+xml"]],
  ["/icon-192.png", ["icon-192.png", "image/png"]],
  ["/icon-512.png", ["icon-512.png", "image/png"]]
]);

// Rendered art and recorded sound effects (long cache: names change with content)
const ART = ["x", "o", "board", "hero", "trophy", "bolt"];
const SFX = ["x", "o", "ui", "tick", "win", "popper", "speed", "lose", "timeout", "boing", "whoosh", "coin"];
for (const name of ART) files.set("/art/" + name + ".webp", ["art/" + name + ".webp", "image/webp"]);
for (const name of SFX) files.set("/sfx/" + name + ".mp3", ["sfx/" + name + ".mp3", "audio/mpeg"]);

function commitResult(room, game) {
  if (game.result) {
    try {
      Database.save(room.sessionId + ":" + game.round, game);
      storageHealthy = true;
      statsCache = null;
    } catch (error) {
      storageHealthy = false;
      console.error("Unable to store match:", error.message);
      io.to(room.code).emit("notice", "Database unavailable. Match paused.");
      return false;
    }
  }
  room.game = game;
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

  let file;
  let type;

  if (pathname === "/lottie.js") {
    file = path.join(
      __dirname,
      "node_modules/lottie-web/build/player/lottie_light.min.js"
    );
    type = "text/javascript; charset=utf-8";
  } else {
    const entry = files.get(pathname);
    if (!entry) {
      res.writeHead(404);
      return res.end("Not found");
    }
    file = path.join(PUBLIC, entry[0]);
    type = entry[1];
  }

  fs.readFile(file, (error, content) => {
    if (error) {
      console.error("Unable to serve:", pathname);
      res.writeHead(500);
      return res.end("File unavailable");
    }
    res.writeHead(200, {
      "Content-Type": type,
      "Cache-Control": /^\/(art|sfx)\//.test(pathname) ? "public, max-age=86400" : "no-cache"
    });
    res.end(req.method === "HEAD" ? undefined : content);
  });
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
  return {
    code: room.code,
    game: room.game,
    remainingMs: room.game.speed?.active
      ? Speed.remaining(room.game, clock())
      : 0,
    ready: Boolean(room.players.O),
    rematch: [...room.rematch],
    quick: room.quick
  };
}

function broadcast(room) {
  io.to(room.code).emit("state", snapshot(room));
}

function assign(socket, room, symbol) {
  socket.data.code = room.code;
  socket.data.symbol = symbol;
  room.players[symbol] = socket.id;
  socket.join(room.code);
  socket.emit("assigned", {
    code: room.code,
    symbol,
    quick: room.quick
  });
}

function createRoom(socket, quick = false) {
  if (rooms.size >= MAX_ROOMS) {
    socket.emit("notice", "Server is busy. Try again.");
    return null;
  }

  const room = {
    code: generateCode(),
    sessionId: crypto.randomUUID(),
    game: XO.createGame(),
    players: { X: null, O: null },
    rematch: new Set(),
    quick,
    updated: Date.now()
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
  Speed.start(room.game, clock());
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

  socket.on("create", () => {
    if (!allowed() || socket.data.code) return;
    createRoom(socket, false);
  });

  socket.on("join", code => {
    if (!allowed() || socket.data.code) return;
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

  socket.on("quick", () => {
    if (!allowed() || socket.data.code) return;
    for (const code of waiting) {
      const room = rooms.get(code);
      if (room && room.quick && !room.players.O) {
        joinRoom(socket, room);
        return;
      }
      waiting.delete(code);
    }
    createRoom(socket, true);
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
