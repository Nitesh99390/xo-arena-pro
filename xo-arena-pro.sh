#!/usr/bin/env bash

# ============================================================
# XO ARENA PRO - NEON SPEED CLASH (All-in-One Unified Edition)
# Combines XO Arena Neon Clash + Speed Clash Pro into a single
# bug-free, production-ready Docker deployment for Linux/Oracle VPS.
#
# Requirements:
#   Ubuntu / Debian Linux (AMD64 or ARM64 / Oracle Ampere)
#   Docker Engine + Docker Compose v2
#   Python 3
#
# Usage:
#   bash xo-arena-pro.sh
#   PORT=8090 APP_DIR=~/xo-arena-pro bash xo-arena-pro.sh
# ============================================================

set -Eeuo pipefail

APP_DIR="${APP_DIR:-$HOME/xo-arena-pro}"
PORT="${PORT:-8090}"
BIND_ADDRESS="${BIND_ADDRESS:-127.0.0.1}"

RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;36m'
YELLOW='\033[1;33m'
RESET='\033[0m'

info()    { printf "${BLUE}[XO ARENA PRO]${RESET} %s\n" "$1"; }
success() { printf "${GREEN}[SUCCESS]${RESET} %s\n" "$1"; }
warn()    { printf "${YELLOW}[WARN]${RESET} %s\n" "$1"; }
fail()    { printf "${RED}[ERROR]${RESET} %s\n" "$1"; exit 1; }

trap 'printf "${RED}[ERROR]${RESET} Installation stopped at line %s.\n" "$LINENO"' ERR

echo
echo "=============================================="
echo "     XO ARENA PRO — NEON SPEED CLASH"
echo "    Unified Multiplayer & Speed Edition"
echo "=============================================="
echo

# ------------------------------------------------------------
# 1. System & port checks
# ------------------------------------------------------------

info "[1/9] Checking system requirements..."

if ! command -v docker >/dev/null 2>&1; then
    fail "Docker is not installed. Install it first:
  curl -fsSL https://get.docker.com | sh && sudo usermod -aG docker \$USER && newgrp docker"
fi

command -v python3 >/dev/null 2>&1 ||
    fail "Python 3 is required. Install with: sudo apt-get update && sudo apt-get install -y python3"

docker compose version >/dev/null 2>&1 ||
    fail "Docker Compose v2 is required."

docker info >/dev/null 2>&1 ||
    fail "Docker daemon unavailable or permission denied. Run: sudo usermod -aG docker \$USER && newgrp docker"

[[ "$PORT" =~ ^[0-9]{1,5}$ ]] ||
    fail "Invalid port: $PORT"

PORT=$((10#$PORT))

(( PORT >= 1024 && PORT <= 65535 )) ||
    fail "Use a port between 1024 and 65535."

if command -v ss >/dev/null 2>&1; then
    if ss -ltn "( sport = :$PORT )" 2>/dev/null | grep -q ":$PORT "; then
        fail "Port $PORT is already in use. Run with another port: PORT=8095 bash $0"
    fi
fi

if [[ -e "$APP_DIR" || -L "$APP_DIR" ]]; then
    fail "Directory already exists: $APP_DIR
Remove it or run with a different directory: APP_DIR=~/xo-arena-v2 bash $0"
fi

mkdir -p "$APP_DIR/public"
cd "$APP_DIR"

success "Project directory created: $APP_DIR"

# ------------------------------------------------------------
# 2. Package configuration
# ------------------------------------------------------------

info "[2/9] Creating package configuration..."

cat > package.json <<'PACKAGE'
{
  "name": "xo-arena-pro",
  "version": "4.0.0",
  "private": true,
  "description": "XO Arena Pro - Neon Speed Clash multiplayer Tic Tac Toe",
  "scripts": {
    "start": "node server.js",
    "test": "DB_PATH=:memory: node --test tests.js"
  },
  "dependencies": {
    "socket.io": "4.8.1",
    "socket.io-client": "4.8.1",
    "lottie-web": "5.12.2"
  }
}
PACKAGE

# ------------------------------------------------------------
# 3. Shared game engine & speed engine
# ------------------------------------------------------------

info "[3/9] Creating game engine and speed clash engine..."

cat > public/engine.js <<'ENGINE'
(function(root, factory) {
  const engine = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = engine;
  } else {
    root.XO = engine;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, () => {
  "use strict";

  const LINES = [
    [0, 1, 2],
    [3, 4, 5],
    [6, 7, 8],
    [0, 3, 6],
    [1, 4, 7],
    [2, 5, 8],
    [0, 4, 8],
    [2, 4, 6]
  ];

  function createGame() {
    return {
      board: Array(9).fill(""),
      turn: "X",
      round: 1,
      result: null,
      scores: { X: 0, O: 0, D: 0 }
    };
  }

  function winner(board) {
    for (const line of LINES) {
      const [a, b, c] = line;
      if (board[a] && board[a] === board[b] && board[a] === board[c]) {
        return { winner: board[a], line: [...line] };
      }
    }
    if (board.every(Boolean)) {
      return { winner: "D", line: null };
    }
    return null;
  }

  function move(game, player, index) {
    if (!game || game.result) return false;
    if (player !== "X" && player !== "O") return false;
    if (player !== game.turn) return false;
    if (!Number.isInteger(index) || index < 0 || index > 8) return false;
    if (game.board[index] !== "") return false;

    game.board[index] = player;
    const result = winner(game.board);

    if (result) {
      game.result = result;
      game.scores[result.winner]++;
    } else {
      game.turn = player === "X" ? "O" : "X";
    }
    return true;
  }

  function nextRound(game, alternate = true) {
    game.board = Array(9).fill("");
    game.result = null;
    game.round++;
    game.turn = alternate && game.round % 2 === 0 ? "O" : "X";
  }

  function available(board) {
    const result = [];
    for (let i = 0; i < 9; i++) {
      if (!board[i]) result.push(i);
    }
    return result;
  }

  function random(items) {
    return items[Math.floor(Math.random() * items.length)];
  }

  function minimax(board, maximizing, depth, cache) {
    const result = winner(board);
    if (result) {
      if (result.winner === "O") return 10 - depth;
      if (result.winner === "X") return depth - 10;
      return 0;
    }

    const key = board.map(v => v || "-").join("") + (maximizing ? "O" : "X");
    if (cache.has(key)) return cache.get(key);

    let best = maximizing ? -Infinity : Infinity;
    for (const index of available(board)) {
      board[index] = maximizing ? "O" : "X";
      const score = minimax(board, !maximizing, depth + 1, cache);
      board[index] = "";
      best = maximizing ? Math.max(best, score) : Math.min(best, score);
    }

    cache.set(key, best);
    return best;
  }

  function computerMove(original, difficulty = "hard") {
    const board = [...original];
    const free = available(board);
    if (!free.length || winner(board)) return null;

    if (difficulty === "easy") {
      return random(free);
    }

    if (difficulty === "medium") {
      for (const player of ["O", "X"]) {
        for (const index of free) {
          board[index] = player;
          const result = winner(board);
          board[index] = "";
          if (result && result.winner === player) return index;
        }
      }
      if (!board[4] && Math.random() < 0.75) return 4;
      return random(free);
    }

    const cache = new Map();
    let bestScore = -Infinity;
    let choices = [];

    for (const index of free) {
      board[index] = "O";
      const score = minimax(board, false, 0, cache);
      board[index] = "";

      if (score > bestScore) {
        bestScore = score;
        choices = [index];
      } else if (score === bestScore) {
        choices.push(index);
      }
    }
    return random(choices);
  }

  return {
    LINES,
    createGame,
    winner,
    move,
    nextRound,
    computerMove,
    available
  };
});
ENGINE

cat > public/speed.js <<'SPEED'
(function(root, factory) {
  const engine = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = engine;
  } else {
    root.Speed = engine;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, () => {
  "use strict";

  const LIMIT = 15000;

  function create() {
    return {
      X: [],
      O: [],
      history: [],
      started: null,
      active: false
    };
  }

  function start(game, now) {
    game.speed = create();
    game.speed.started = now;
    game.speed.active = true;
    return game;
  }

  function average(values) {
    if (!values.length) return null;
    return values.reduce((total, value) => total + value, 0) / values.length;
  }

  function elapsed(game, now) {
    if (!game.speed || !game.speed.active || game.speed.started === null) {
      return 0;
    }
    return Math.max(0, now - game.speed.started);
  }

  function remaining(game, now) {
    return Math.max(0, LIMIT - elapsed(game, now));
  }

  function compare(speed) {
    const x = speed.X;
    const o = speed.O;

    if (!x.length || !o.length) {
      throw new Error("Cannot compare incomplete timing data");
    }

    // Cross multiplication avoids floating-point average rounding errors.
    const sumX = x.reduce((a, b) => a + b, 0);
    const sumO = o.reduce((a, b) => a + b, 0);
    const left = sumX * o.length;
    const right = sumO * x.length;

    if (left !== right) {
      return {
        winner: left < right ? "X" : "O",
        method: "average"
      };
    }

    // Exact average tie: compare fastest individual moves.
    const fastX = [...x].sort((a, b) => a - b);
    const fastO = [...o].sort((a, b) => a - b);
    const count = Math.min(fastX.length, fastO.length);

    for (let i = 0; i < count; i++) {
      if (fastX[i] !== fastO[i]) {
        return {
          winner: fastX[i] < fastO[i] ? "X" : "O",
          method: "fastest-move"
        };
      }
    }

    // Final deterministic tie-breaker: earliest fastest move.
    const firstFast = speed.history.find(item => item.ms === fastX[0]);
    return {
      winner: firstFast ? firstFast.player : "X",
      method: "first-fastest"
    };
  }

  function timeout(game, now) {
    if (game.result || !game.speed?.active || elapsed(game, now) < LIMIT) {
      return false;
    }

    const winner = game.turn === "X" ? "O" : "X";
    game.result = {
      winner,
      reason: "timeout",
      line: null,
      loser: game.turn
    };
    game.scores[winner]++;
    game.speed.active = false;
    return true;
  }

  function move(XO, game, player, index, now) {
    if (
      !game.speed?.active ||
      game.result ||
      player !== game.turn ||
      !Number.isInteger(index) ||
      index < 0 ||
      index > 8 ||
      game.board[index]
    ) {
      return { accepted: false, changed: false };
    }

    if (timeout(game, now)) {
      return { accepted: false, changed: true };
    }

    const ms = Math.max(0, Math.round(elapsed(game, now)));

    if (!XO.move(game, player, index)) {
      return { accepted: false, changed: false };
    }

    game.speed[player].push(ms);
    game.speed.history.push({ player, index, ms });

    if (game.result) {
      game.speed.active = false;
      if (game.result.winner === "D") {
        const decision = compare(game.speed);
        game.scores.D--;
        game.scores[decision.winner]++;
        game.result = {
          winner: decision.winner,
          reason: "speed",
          method: decision.method,
          line: null
        };
      } else {
        game.result.reason = "classic";
      }
    } else {
      game.speed.started = now;
    }

    return { accepted: true, changed: true };
  }

  return {
    LIMIT,
    create,
    start,
    move,
    timeout,
    average,
    elapsed,
    remaining,
    compare
  };
});
SPEED

# ------------------------------------------------------------
# 4. Persistent SQLite database & daily backup worker
# ------------------------------------------------------------

info "[4/9] Creating SQLite database and daily backup service..."

cat > database.js <<'DATABASE'
"use strict";

const { DatabaseSync } = require("node:sqlite");
const fs = require("node:fs");
const path = require("node:path");

const filename = process.env.DB_PATH || ":memory:";

if (filename !== ":memory:") {
  fs.mkdirSync(path.dirname(filename), { recursive: true });
}

const db = new DatabaseSync(filename);

db.exec(`
  PRAGMA journal_mode = WAL;
  PRAGMA synchronous = FULL;
  PRAGMA busy_timeout = 2500;
  PRAGMA foreign_keys = ON;
  PRAGMA wal_autocheckpoint = 1000;

  CREATE TABLE IF NOT EXISTS matches (
    id TEXT PRIMARY KEY,
    created_at INTEGER NOT NULL,
    round_number INTEGER NOT NULL,
    winner TEXT NOT NULL CHECK (winner IN ('X','O')),
    reason TEXT NOT NULL CHECK (reason IN ('classic','speed','timeout')),
    x_average REAL,
    o_average REAL,
    x_moves INTEGER NOT NULL,
    o_moves INTEGER NOT NULL,
    board_json TEXT NOT NULL,
    history_json TEXT NOT NULL
  );

  CREATE INDEX IF NOT EXISTS matches_created ON matches(created_at DESC);
  CREATE INDEX IF NOT EXISTS matches_reason ON matches(reason);
`);

const insert = db.prepare(`
  INSERT INTO matches (
    id, created_at, round_number, winner, reason,
    x_average, o_average, x_moves, o_moves, board_json, history_json
  )
  VALUES (?,?,?,?,?,?,?,?,?,?,?)
  ON CONFLICT(id) DO NOTHING
`);

const statistics = db.prepare(`
  SELECT
    COUNT(*) AS matches,
    COALESCE(SUM(reason='classic'), 0) AS classicWins,
    COALESCE(SUM(reason='speed'), 0) AS speedWins,
    COALESCE(SUM(reason='timeout'), 0) AS timeoutWins
  FROM matches
`);

function average(values) {
  if (!values.length) return null;
  return values.reduce((a, b) => a + b, 0) / values.length;
}

function save(id, game) {
  if (!game.result) {
    throw new Error("Unfinished match");
  }
  return insert.run(
    id,
    Date.now(),
    game.round,
    game.result.winner,
    game.result.reason,
    average(game.speed.X),
    average(game.speed.O),
    game.speed.X.length,
    game.speed.O.length,
    JSON.stringify(game.board),
    JSON.stringify(game.speed.history)
  );
}

function stats() {
  return statistics.get();
}

function health() {
  return db.prepare("SELECT 1 AS ok").get().ok === 1;
}

function close() {
  try {
    db.close();
  } catch {}
}

module.exports = { save, stats, health, close };
DATABASE

cat > backup.js <<'BACKUP'
"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { DatabaseSync } = require("node:sqlite");

const database = process.env.DB_PATH || "/data/arena.db";
const folder = process.env.BACKUP_DIR || "/backups";
const DAY = 86400000;
const RETENTION = 7;

function run() {
  if (!fs.existsSync(database)) {
    throw new Error("Database is not initialized yet");
  }

  fs.mkdirSync(folder, { recursive: true });

  const date = new Date().toISOString().slice(0, 10);
  const name = "arena-" + date + ".db";
  const destination = path.join(folder, name);
  const temporary = destination + ".tmp";

  if (fs.existsSync(destination)) return;
  if (fs.existsSync(temporary)) fs.unlinkSync(temporary);

  const source = new DatabaseSync(database);
  try {
    source.exec("PRAGMA busy_timeout=5000");
    source.prepare("VACUUM INTO ?").run(temporary);
  } finally {
    source.close();
  }

  const check = new DatabaseSync(temporary, { readOnly: true });
  let valid = false;
  try {
    valid = check.prepare("PRAGMA quick_check").get().quick_check === "ok";
  } finally {
    check.close();
  }

  if (!valid) {
    if (fs.existsSync(temporary)) fs.unlinkSync(temporary);
    throw new Error("Backup verification failed");
  }

  fs.renameSync(temporary, destination);

  for (const file of fs.readdirSync(folder)) {
    if (!/^arena-\d{4}-\d{2}-\d{2}\.db$/.test(file)) continue;
    const absolute = path.join(folder, file);
    const age = Date.now() - fs.statSync(absolute).mtimeMs;
    if (age > RETENTION * DAY) {
      fs.unlinkSync(absolute);
    }
  }

  console.log("Verified backup created:", name);
}

function attempt() {
  try {
    run();
  } catch (error) {
    console.error("Backup error:", error.message);
  }
}

attempt();
const timer = setInterval(attempt, 3600000);

function shutdown() {
  clearInterval(timer);
  process.exit(0);
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
BACKUP

# ------------------------------------------------------------
# 5. Multiplayer authoritative server
# ------------------------------------------------------------

info "[5/9] Creating multiplayer server..."

cat > server.js <<'SERVER'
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
SERVER

# ------------------------------------------------------------
# 6. Frontend HTML, CSS, Speed UI & Game Controller
# ------------------------------------------------------------

info "[6/9] Creating premium Neon Speed Clash interface..."

cat > public/index.html <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover, interactive-widget=resizes-content">
  <meta name="theme-color" content="#0e0a24">
  <meta name="color-scheme" content="dark">
  <meta name="mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-capable" content="yes">
  <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
  <meta name="apple-mobile-web-app-title" content="XO Arena">
  <meta name="description" content="Tic tac toe on a 15-second clock. Play online, with a friend or against the computer.">
  <title>XO Arena Pro</title>
<meta name="claude:search" content="A mobile tic tac toe game on a 15-second clock. Tap a square to place your mark against the computer at three levels or pass the phone to a friend. If nobody gets three in a row, the faster player wins. Neon ice-blue X and pink O on a deep violet arena with a glowing timer ring around the board.">
  <link rel="preload" as="image" href="art/board.webp">
  <link rel="manifest" href="/manifest.webmanifest">
  <link rel="icon" href="/icon.svg" type="image/svg+xml">
  <link rel="apple-touch-icon" href="/icon-192.png">
  <link rel="stylesheet" href="/style.css">
  <script defer src="/engine.js"></script>
  <script defer src="/socket.io/socket.io.js"></script>
  <script defer src="/speed.js"></script>
  <script defer src="/speed-ui.js"></script>
  <script defer src="/game.js"></script>
</head>
<body>
  <!-- Shared gradients for every X and O on the page -->
  <svg class="defs" aria-hidden="true" focusable="false">
    <defs>
      <linearGradient id="gx" x1="0" y1="0" x2="1" y2="1">
        <stop offset="0" stop-color="#e9fffd"/>
        <stop offset=".3" stop-color="#6ffbee"/>
        <stop offset=".75" stop-color="#20c9d6"/>
        <stop offset="1" stop-color="#1497b8"/>
      </linearGradient>
      <linearGradient id="go" x1="0" y1="0" x2="1" y2="1">
        <stop offset="0" stop-color="#fff0f8"/>
        <stop offset=".3" stop-color="#ff86c0"/>
        <stop offset=".75" stop-color="#f2388f"/>
        <stop offset="1" stop-color="#b81d6c"/>
      </linearGradient>
      <linearGradient id="gv" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#fff6cc"/>
        <stop offset=".45" stop-color="#ffd447"/>
        <stop offset="1" stop-color="#ff9d2e"/>
      </linearGradient>
      <radialGradient id="glowx"><stop offset="0" stop-color="#3df5e4" stop-opacity=".55"/><stop offset="1" stop-color="#3df5e4" stop-opacity="0"/></radialGradient>
      <radialGradient id="glowo"><stop offset="0" stop-color="#ff5aa5" stop-opacity=".55"/><stop offset="1" stop-color="#ff5aa5" stop-opacity="0"/></radialGradient>
      <radialGradient id="glowv"><stop offset="0" stop-color="#ffcf3d" stop-opacity=".6"/><stop offset="1" stop-color="#ffcf3d" stop-opacity="0"/></radialGradient>
      <symbol id="sx" viewBox="0 0 100 100">
        <path d="M27 31L73 77M73 31L27 77" stroke="#06404d" stroke-width="17" stroke-linecap="round" fill="none"/>
        <path d="M27 27L73 73M73 27L27 73" stroke="url(#gx)" stroke-width="17" stroke-linecap="round" fill="none"/>
        <path d="M29 24L45 40M71 24L58 37" stroke="#fff" stroke-opacity=".7" stroke-width="3.2" stroke-linecap="round" fill="none"/>
      </symbol>
      <symbol id="so" viewBox="0 0 100 100">
        <circle cx="50" cy="54" r="25" stroke="#5c0c34" stroke-width="16" fill="none"/>
        <circle cx="50" cy="50" r="25" stroke="url(#go)" stroke-width="16" fill="none"/>
        <path d="M30 37A25 25 0 0 1 55 25.5" stroke="#fff" stroke-opacity=".75" stroke-width="3.2" stroke-linecap="round" fill="none"/>
      </symbol>
      <symbol id="sbolt" viewBox="0 0 100 100">
        <path d="M58 6L22 56h24l-8 38 40-54H52z" fill="#7a3d00" transform="translate(0 4)"/>
        <path d="M58 6L22 56h24l-8 38 40-54H52z" fill="url(#gv)"/>
        <path d="M54 14L32 50" stroke="#fff" stroke-opacity=".8" stroke-width="3" stroke-linecap="round"/>
      </symbol>
    </defs>
  </svg>

  <div class="backdrop" aria-hidden="true"></div>
  <canvas id="confetti" aria-hidden="true"></canvas>

  <main class="app">
    <!-- ======================= HOME ======================= -->
    <section id="home" class="screen is-active" aria-label="Home">
      <header class="topbar">
        <div class="brand">
          <svg class="brand-mark" viewBox="0 0 64 64" aria-hidden="true">
            <use href="#sx" x="-4" y="2" width="40" height="40"/>
            <use href="#so" x="26" y="22" width="40" height="40"/>
          </svg>
        </div>
        <div class="topbar-actions">
          <span class="net" id="net"><i id="networkDot"></i><span id="networkText">Connecting</span></span>
          <button id="sound" class="icon-btn" aria-label="Sound on" aria-pressed="true">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <path d="M11 5 6 9H3v6h3l5 4z" fill="currentColor" stroke-width="1.5"/>
              <g id="soundWaves"><path d="M15.5 9a4 4 0 0 1 0 6"/><path d="M18.5 6a8 8 0 0 1 0 12"/></g>
              <path id="mutedIcon" hidden d="m16 9 6 6m0-6-6 6"/>
            </svg>
          </button>
        </div>
      </header>

      <div class="hero">
        <svg class="hero-floor" viewBox="0 0 360 220" preserveAspectRatio="xMidYMax slice" aria-hidden="true">
          <defs>
            <linearGradient id="floorFade" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0" stop-color="#2b2170" stop-opacity="0"/>
              <stop offset="1" stop-color="#2b2170" stop-opacity=".9"/>
            </linearGradient>
            <radialGradient id="spot" cx=".5" cy="0" r=".9">
              <stop offset="0" stop-color="#8f7bff" stop-opacity=".45"/>
              <stop offset=".55" stop-color="#5a3fd6" stop-opacity=".12"/>
              <stop offset="1" stop-color="#5a3fd6" stop-opacity="0"/>
            </radialGradient>
          </defs>
          <rect width="360" height="220" fill="url(#spot)"/>
          <path d="M-40 220L120 120H240L400 220Z" fill="url(#floorFade)"/>
          <g stroke="#a99cff" stroke-opacity=".28" stroke-width="1.2" fill="none">
            <path d="M120 120H240M93 137H267M60 157H300M18 183H342"/>
            <path d="M160 120L140 220M200 120L220 220M120 120L40 220M240 120L320 220"/>
          </g>
          <ellipse cx="180" cy="196" rx="120" ry="10" fill="#000" opacity=".35"/>
        </svg>
        <img class="hero-art" src="art/hero.webp" alt="" width="1000" height="533" decoding="async" fetchpriority="high" draggable="false">
        <svg class="hero-streaks" viewBox="0 0 360 220" aria-hidden="true">
          <g stroke-linecap="round" fill="none">
            <path d="M22 70H88" stroke="#3df5e4" stroke-opacity=".5" stroke-width="3"/>
            <path d="M40 86H96" stroke="#3df5e4" stroke-opacity=".25" stroke-width="2"/>
            <path d="M270 150H338" stroke="#ff5aa5" stroke-opacity=".5" stroke-width="3"/>
            <path d="M282 166H330" stroke="#ff5aa5" stroke-opacity=".25" stroke-width="2"/>
          </g>
        </svg>
      </div>

      <div class="title-block">
        <h1>XO Arena</h1>
        <p>Tic tac toe on a 15-second clock. No line at the end? The faster player wins.</p>
      </div>

      <div class="lobby">
        <button id="quick" class="btn btn-hero">
          <span class="btn-hero-icon" aria-hidden="true">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18a14 14 0 0 1 0-18"/></svg>
          </span>
          <span class="btn-text">
            <strong>Play online</strong>
            <small>Match with a random player</small>
          </span>
          <span class="btn-hero-arrow" aria-hidden="true">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14M13 6l6 6-6 6"/></svg>
          </span>
        </button>

        <div class="pair">
          <button id="create" class="btn btn-tile">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg>
            Create room
          </button>
          <button id="joinToggle" class="btn btn-tile" aria-expanded="false" aria-controls="joinForm">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>
            Join with code
          </button>
        </div>

        <form id="joinForm" class="join" hidden>
          <input id="roomInput" autocomplete="off" autocapitalize="characters" spellcheck="false" inputmode="text" placeholder="8-letter room code" maxlength="8" aria-label="Room code" required>
          <button type="submit" class="btn btn-join">Join</button>
        </form>

        <h2 class="group-title">On this phone</h2>
        <div class="pair pair-offline">
          <button id="ai" class="btn btn-mode btn-mode-ai">
            <span class="mode-art" aria-hidden="true">
              <svg viewBox="0 0 48 48"><rect x="8" y="12" width="32" height="26" rx="9" fill="#1f5c66"/><rect x="8" y="10" width="32" height="26" rx="9" fill="url(#gx)"/><circle cx="18" cy="23" r="3.6" fill="#0e0a24"/><circle cx="30" cy="23" r="3.6" fill="#0e0a24"/><path d="M24 10V5" stroke="#6ffbee" stroke-width="3" stroke-linecap="round"/><circle cx="24" cy="4.5" r="2.8" fill="#e9fffd"/><path d="M19 30h10" stroke="#0e0a24" stroke-width="2.6" stroke-linecap="round"/></svg>
            </span>
            <strong>Play the computer</strong>
            <small>Easy to unbeatable</small>
          </button>
          <button id="local" class="btn btn-mode btn-mode-local">
            <span class="mode-art" aria-hidden="true">
              <svg viewBox="0 0 48 48"><use href="#sx" x="0" y="6" width="28" height="28"/><use href="#so" x="20" y="14" width="28" height="28"/></svg>
            </span>
            <strong>Pass and play</strong>
            <small>Two players, one phone</small>
          </button>
        </div>

        <div class="stats" id="platformStats" hidden>
          <div><strong id="activeUsers">--</strong><small>online now</small></div>
          <div><strong id="totalMatches">--</strong><small>matches played</small></div>
          <div><strong id="totalSpeed">--</strong><small>won on speed</small></div>
        </div>
      </div>
    </section>

    <!-- ======================= MATCH ======================= -->
    <section id="match" class="screen" aria-label="Match" hidden>
      <header class="match-bar">
        <button id="back" class="icon-btn" aria-label="Leave match">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg>
        </button>
        <div class="match-title">
          <h2 id="modeTitle">Match</h2>
          <small id="round">Round 1</small>
        </div>
        <button id="invite" class="chip-btn" hidden>
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="18" cy="5" r="2.5"/><circle cx="6" cy="12" r="2.5"/><circle cx="18" cy="19" r="2.5"/><path d="M8.2 10.8l7.6-4.4M8.2 13.2l7.6 4.4"/></svg>
          Invite
        </button>
        <button id="reset" class="icon-btn" aria-label="Reset scores">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 12a8 8 0 1 0 2.4-5.7"/><path d="M4 4v5h5"/></svg>
        </button>
      </header>

      <div id="roomPanel" class="room-panel" hidden>
        <span>Room code</span>
        <strong id="roomCode"></strong>
        <button id="copyCode" class="chip-btn chip-quiet">Copy</button>
      </div>

      <div id="levels" class="levels" role="radiogroup" aria-label="Computer level" hidden>
        <i class="levels-pill" aria-hidden="true"></i>
        <button data-level="easy" role="radio" aria-checked="false">Easy</button>
        <button data-level="medium" role="radio" aria-checked="true" class="selected">Medium</button>
        <button data-level="hard" role="radio" aria-checked="false">Unbeatable</button>
      </div>

      <div class="plates">
        <div class="plate plate-x" id="cardX">
          <img class="plate-mark" src="art/x.webp" alt="" width="40" height="40" draggable="false">
          <div class="plate-info">
            <small id="labelX">You</small>
            <span class="plate-avg">avg <b id="avgX">--</b></span>
          </div>
          <strong id="scoreX" class="plate-score">0</strong>
        </div>
        <div class="plate plate-o" id="cardO">
          <strong id="scoreO" class="plate-score">0</strong>
          <div class="plate-info">
            <small id="labelO">Computer</small>
            <span class="plate-avg">avg <b id="avgO">--</b></span>
          </div>
          <img class="plate-mark" src="art/o.webp" alt="" width="40" height="40" draggable="false">
        </div>
        <span class="plate-vs" id="scoreD" aria-label="Round">1</span>
      </div>

      <p class="turn" aria-live="polite"><i id="turnDot"></i><span id="status">Your turn</span></p>

      <div class="stage">
        <div class="board-shell" id="boardShell">
          <svg class="ring" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
            <path class="ring-track" d="M50 1.2H90.8A8 8 0 0 1 98.8 9.2V90.8A8 8 0 0 1 90.8 98.8H9.2A8 8 0 0 1 1.2 90.8V9.2A8 8 0 0 1 9.2 1.2Z"/>
            <path class="ring-bar" id="speedProgress" pathLength="1" d="M50 1.2H90.8A8 8 0 0 1 98.8 9.2V90.8A8 8 0 0 1 90.8 98.8H9.2A8 8 0 0 1 1.2 90.8V9.2A8 8 0 0 1 9.2 1.2Z"/>
          </svg>
          <div id="board" class="board" role="grid" aria-label="Board">
            <svg class="win-layer" viewBox="0 0 100 100" aria-hidden="true">
              <line id="winLineGlow" pathLength="1"/>
              <line id="winLine" pathLength="1"/>
            </svg>
          </div>
        </div>
        <div class="clock-row">
          <span class="clock-label">Turn clock</span>
          <strong id="speedClock" class="clock">15.0</strong>
          <span class="clock-unit">sec</span>
        </div>
      </div>

      <div class="actions">
        <button id="restart" class="btn btn-primary">Restart round</button>
      </div>
    </section>

    <!-- ======================= RESULT SHEET ======================= -->
    <div id="sheetScrim" class="scrim" hidden></div>
    <section id="speedResult" class="sheet" role="dialog" aria-modal="false" aria-labelledby="victoryTitle" hidden>
      <div class="sheet-grip" aria-hidden="true"></div>
      <div class="sheet-badge" id="victoryBadge" aria-hidden="true">
        <svg viewBox="0 0 120 120" id="victoryIcon"></svg>
      </div>
      <p id="victoryReason" class="sheet-kicker">Three in a row</p>
      <h2 id="victoryTitle">You win</h2>
      <p id="timeComparison" class="sheet-detail"></p>

      <div class="race" aria-label="Average time per move">
        <div class="race-row race-x">
          <span class="race-name">X</span>
          <span class="race-track"><i id="raceX"></i></span>
          <b id="raceXv">--</b>
        </div>
        <div class="race-row race-o">
          <span class="race-name">O</span>
          <span class="race-track"><i id="raceO"></i></span>
          <b id="raceOv">--</b>
        </div>
      </div>

      <div id="moveHistory" class="history" aria-label="Every move and its time"></div>

      <div class="sheet-actions">
        <button id="sheetHome" class="btn btn-ghost">Home</button>
        <button id="sheetNext" class="btn btn-primary">Next round</button>
      </div>
    </section>

    <div id="message" class="toast" role="status" aria-live="polite"></div>
  </main>
</body>
</html>
HTML

cat > public/style.css <<'CSS'
/* XO Arena Pro — mobile-first, compositor-friendly styles.
   Only transform and opacity animate; no animated blur, no backdrop-filter. */

@font-face { font-family: "Shoulders"; font-weight: 600; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }
@font-face { font-family: "Shoulders"; font-weight: 800; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }
@font-face { font-family: "Figtree"; font-weight: 500; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }
@font-face { font-family: "Figtree"; font-weight: 700; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }

:root {
  color-scheme: dark;
  --ink: #0e0a24;
  --court: #1a1440;
  --court-2: #241b57;
  --line: rgba(190, 178, 255, .14);
  --ice: #3df5e4;
  --rose: #ff5aa5;
  --volt: #ffcf3d;
  --alarm: #ff6a3d;
  --text: #f4f1ff;
  --haze: #b4add9;
  --dim: #8079ad;
  --display: "Shoulders", "Arial Narrow", Impact, system-ui, sans-serif;
  --ui: "Figtree", system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  --turn: var(--ice);
  --ease-out: cubic-bezier(.2, .9, .25, 1);
  --ease-spring: cubic-bezier(.34, 1.56, .64, 1);
  --safe-t: env(safe-area-inset-top, 0px);
  --safe-b: env(safe-area-inset-bottom, 0px);
}

*, *::before, *::after { margin: 0; padding: 0; box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
[hidden] { display: none !important; }

html, body { height: 100%; overflow: hidden; overscroll-behavior: none; background: var(--ink); }

body {
  color: var(--text);
  font: 500 15px/1.4 var(--ui);
  -webkit-font-smoothing: antialiased;
  -webkit-user-select: none;
  user-select: none;
  -webkit-touch-callout: none;
  text-rendering: optimizeLegibility;
}

button, input { font: inherit; color: inherit; }
button { border: 0; background: none; cursor: pointer; touch-action: manipulation; }
button:disabled { cursor: default; }
:focus { outline: none; }
:focus-visible { outline: 2px solid var(--ice); outline-offset: 3px; }
svg { display: block; }
.defs { position: absolute; width: 0; height: 0; overflow: hidden; }

/* ---------- Static backdrop: painted once, never animated ---------- */
.backdrop {
  position: fixed;
  inset: 0;
  z-index: 0;
  pointer-events: none;
  background:
    radial-gradient(120% 55% at 50% -8%, #3a2a9a 0%, #23186a 30%, transparent 62%),
    radial-gradient(70% 40% at 0% 100%, #3d0f45 0%, transparent 70%),
    radial-gradient(70% 40% at 100% 85%, #0b3b4f 0%, transparent 70%),
    var(--ink);
}
.backdrop::after {
  content: "";
  position: absolute;
  inset: 0;
  opacity: .5;
  background-image: radial-gradient(rgba(255,255,255,.09) 1px, transparent 1.2px);
  background-size: 22px 22px;
  -webkit-mask-image: linear-gradient(#000 0%, transparent 55%);
  mask-image: linear-gradient(#000 0%, transparent 55%);
}

#confetti { position: fixed; inset: 0; width: 100%; height: 100%; z-index: 40; pointer-events: none; }

/* ---------- App frame: phone-width column ---------- */
.app {
  position: relative;
  z-index: 1;
  height: 100%;
  width: min(100%, 460px);
  margin: 0 auto;
  overflow: hidden;
}

@media (min-width: 620px) {
  body { display: grid; place-items: center; }
  .app {
    height: min(100%, 900px);
    border-radius: 34px;
    border: 1px solid var(--line);
    box-shadow: 0 30px 80px rgba(0,0,0,.5);
  }
}

.screen {
  position: absolute;
  inset: 0;
  display: flex;
  flex-direction: column;
  padding: calc(var(--safe-t) + 14px) 18px calc(var(--safe-b) + 16px);
  opacity: 0;
  transform: translate3d(0, 18px, 0);
  transition: opacity .28s var(--ease-out), transform .38s var(--ease-out);
}
.screen.is-active { opacity: 1; transform: none; }
.screen.is-leaving { opacity: 0; transform: translate3d(0, -10px, 0) scale(.985); pointer-events: none; }

#home { overflow-y: auto; overscroll-behavior: contain; -webkit-overflow-scrolling: touch; scrollbar-width: none; }
#home::-webkit-scrollbar { display: none; }

/* ---------- Buttons: instant press feedback ---------- */
.btn, .icon-btn, .chip-btn, .cell, .levels button {
  transition: transform .16s var(--ease-out), opacity .2s ease;
  will-change: auto;
}
.btn.is-pressed, .icon-btn.is-pressed, .chip-btn.is-pressed { transform: scale(.95); transition-duration: .06s; }
.btn:disabled, .icon-btn:disabled { opacity: .42; }

.icon-btn {
  width: 44px;
  height: 44px;
  flex: none;
  display: grid;
  place-items: center;
  border-radius: 14px;
  background: rgba(255,255,255,.06);
  border: 1px solid var(--line);
}
.icon-btn svg { width: 22px; height: 22px; }

.chip-btn {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  height: 40px;
  padding: 0 14px;
  border-radius: 12px;
  font-weight: 700;
  font-size: 14px;
  color: var(--ice);
  background: rgba(61,245,228,.1);
  border: 1px solid rgba(61,245,228,.28);
}
.chip-btn svg { width: 17px; height: 17px; }
.chip-quiet { color: var(--haze); background: rgba(255,255,255,.06); border-color: var(--line); height: 34px; font-size: 13px; }

/* ---------- HOME ---------- */
.topbar { display: flex; align-items: center; justify-content: space-between; min-height: 46px; flex: none; }
.brand { display: flex; align-items: center; gap: 8px; font: 800 22px/1 var(--display); letter-spacing: .5px; text-transform: uppercase; }
.brand-mark { width: 36px; height: 36px; overflow: visible; }
.topbar-actions { display: flex; align-items: center; gap: 10px; }
.net { display: inline-flex; align-items: center; gap: 7px; font-size: 13px; color: var(--haze); padding: 0 4px; }
#networkDot { width: 8px; height: 8px; border-radius: 50%; background: #ff9b5e; box-shadow: 0 0 0 3px rgba(255,155,94,.16); }
#networkDot.connected { background: #4bf0a6; box-shadow: 0 0 0 3px rgba(75,240,166,.18); }

.hero {
  position: relative;
  flex: none;
  height: clamp(150px, 28dvh, 236px);
  margin: 6px -18px 0;
  overflow: hidden;
  contain: strict;
}
.hero-floor, .hero-streaks { position: absolute; inset: 0; width: 100%; height: 100%; }
.hero::after { content: ""; position: absolute; z-index: 2; left: 0; right: 0; bottom: 0; height: 24%; background: linear-gradient(rgba(14,10,36,0), var(--ink) 92%); pointer-events: none; }
.hero-art {
  position: absolute; z-index: 1; left: 0; right: 0; bottom: 2%; margin: auto;
  width: 94%; height: 94%; object-fit: contain;
  animation: heroFloat 3.4s ease-in-out infinite alternate; will-change: transform;
  user-select: none; -webkit-user-drag: none;
}
@keyframes heroFloat { from { transform: translate3d(0, 3px, 0); } to { transform: translate3d(0, -7px, 0); } }

.title-block { position: relative; z-index: 1; flex: none; margin: -18px 2px 18px; }
.title-block h1 {
  font: 800 clamp(54px, 17vw, 72px)/.86 var(--display);
  text-transform: uppercase;
  letter-spacing: .5px;
  background: linear-gradient(180deg, #ffffff 30%, #c9c0ff 100%);
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
}
.title-block p { margin-top: 10px; max-width: 32ch; color: var(--haze); font-size: 15px; line-height: 1.45; }

.lobby { display: flex; flex-direction: column; gap: 12px; flex: none; }

.btn-hero {
  position: relative;
  display: flex;
  align-items: center;
  gap: 14px;
  width: 100%;
  min-height: 78px;
  padding: 14px 16px 14px 14px;
  border-radius: 22px;
  text-align: left;
  color: #1a0f00;
  background: linear-gradient(180deg, #ffe27a 0%, #ffcf3d 45%, #ffad2e 100%);
  box-shadow: 0 6px 0 #b8651a, 0 14px 28px rgba(255, 170, 46, .28), inset 0 1px 0 rgba(255,255,255,.7);
  overflow: hidden;
}
.btn-hero.is-pressed { transform: translate3d(0, 4px, 0); box-shadow: 0 2px 0 #b8651a, 0 8px 18px rgba(255,170,46,.22), inset 0 1px 0 rgba(255,255,255,.7); }
.btn-hero::after {
  content: "";
  position: absolute;
  top: 0; bottom: 0; left: 0;
  width: 46%;
  background: linear-gradient(100deg, transparent, rgba(255,255,255,.55), transparent);
  transform: translate3d(-120%, 0, 0) skewX(-18deg);
  animation: sheen 5.5s 1.2s ease-in-out infinite;
  will-change: transform;
}
@keyframes sheen { 0%, 70% { transform: translate3d(-120%, 0, 0) skewX(-18deg); } 100% { transform: translate3d(320%, 0, 0) skewX(-18deg); } }
.btn-hero-icon { width: 50px; height: 50px; flex: none; display: grid; place-items: center; border-radius: 16px; background: rgba(26,15,0,.12); }
.btn-hero-icon svg { width: 28px; height: 28px; }
.btn-text { flex: 1; min-width: 0; }
.btn-text strong { display: block; font: 800 26px/1 var(--display); text-transform: uppercase; letter-spacing: .4px; }
.btn-text small { display: block; margin-top: 4px; font-size: 13px; font-weight: 700; color: rgba(26,15,0,.66); }
.btn-hero-arrow { width: 40px; height: 40px; flex: none; display: grid; place-items: center; border-radius: 50%; background: #1a0f00; color: #ffcf3d; }
.btn-hero-arrow svg { width: 20px; height: 20px; }
.btn-hero:disabled { opacity: 1; filter: grayscale(.85) brightness(.7); }
.btn-hero:disabled::after { animation: none; }

.pair { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }

.btn-tile {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-height: 54px;
  padding: 0 10px;
  border-radius: 16px;
  font-weight: 700;
  font-size: 15px;
  background: linear-gradient(180deg, #2d2370, #221a58);
  border: 1px solid var(--line);
  box-shadow: 0 4px 0 #130e36, inset 0 1px 0 rgba(255,255,255,.08);
}
.btn-tile svg { width: 19px; height: 19px; flex: none; color: var(--ice); }
#joinToggle svg { color: var(--rose); }
.btn-tile.is-pressed { transform: translate3d(0, 3px, 0); box-shadow: 0 1px 0 #130e36, inset 0 1px 0 rgba(255,255,255,.08); }
.btn-tile[aria-expanded="true"] { border-color: rgba(255,90,165,.45); }

.join { display: flex; gap: 10px; animation: drop .26s var(--ease-out); }
@keyframes drop { from { opacity: 0; transform: translate3d(0, -8px, 0); } to { opacity: 1; transform: none; } }
.join input {
  flex: 1;
  min-width: 0;
  height: 54px;
  padding: 0 16px;
  border-radius: 16px;
  background: #120d33;
  border: 1.5px solid var(--line);
  font: 800 22px/1 var(--display);
  letter-spacing: 3px;
  text-transform: uppercase;
  -webkit-user-select: text;
  user-select: text;
}
.join input::placeholder { font: 500 15px var(--ui); letter-spacing: 0; text-transform: none; color: var(--dim); }
.join input:focus { border-color: var(--rose); }
.btn-join { height: 54px; padding: 0 22px; border-radius: 16px; font: 800 20px/1 var(--display); text-transform: uppercase; background: var(--rose); color: #2a0016; box-shadow: 0 4px 0 #a3205f; }
.btn-join.is-pressed { transform: translate3d(0, 3px, 0); box-shadow: 0 1px 0 #a3205f; }

.group-title { margin: 12px 2px 0; font: 600 15px/1.2 var(--ui); color: var(--haze); }

.btn-mode {
  position: relative;
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 3px;
  min-height: 132px;
  padding: 14px;
  border-radius: 20px;
  text-align: left;
  background: linear-gradient(170deg, #2a2068, #1b1448);
  border: 1px solid var(--line);
  box-shadow: 0 5px 0 #110c30, inset 0 1px 0 rgba(255,255,255,.08);
  overflow: hidden;
}
.btn-mode::before {
  content: "";
  position: absolute;
  right: -30%;
  top: -40%;
  width: 90%;
  aspect-ratio: 1;
  border-radius: 50%;
  background: radial-gradient(closest-side, rgba(61,245,228,.22), transparent);
  pointer-events: none;
}
.btn-mode-local::before { background: radial-gradient(closest-side, rgba(255,90,165,.22), transparent); }
.btn-mode.is-pressed { transform: translate3d(0, 4px, 0); box-shadow: 0 1px 0 #110c30, inset 0 1px 0 rgba(255,255,255,.08); }
.mode-art { width: 52px; height: 52px; margin-bottom: auto; }
.mode-art svg { width: 100%; height: 100%; overflow: visible; }
.btn-mode strong { margin-top: 10px; font: 800 21px/1.02 var(--display); text-transform: uppercase; letter-spacing: .3px; }
.btn-mode small { font-size: 13px; color: var(--haze); }

.stats {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  margin-top: 6px;
  padding: 12px 4px;
  border-radius: 16px;
  border: 1px solid var(--line);
  background: rgba(255,255,255,.03);
}
.stats div { display: flex; flex-direction: column; align-items: center; min-width: 0; }
.stats div + div { border-left: 1px solid var(--line); }
.stats strong { font: 800 24px/1 var(--display); font-variant-numeric: tabular-nums; }
.stats div:first-child strong { color: #4bf0a6; }
.stats div:last-child strong { color: var(--volt); }
.stats small { margin-top: 4px; font-size: 12px; color: var(--dim); }

/* ---------- MATCH ---------- */
.match-bar { display: flex; align-items: center; gap: 10px; flex: none; min-height: 46px; }
.match-title { flex: 1; min-width: 0; }
.match-title h2 { font: 800 24px/1 var(--display); text-transform: uppercase; letter-spacing: .4px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.match-title small { display: block; margin-top: 3px; font-size: 13px; color: var(--haze); }

.room-panel {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-top: 12px;
  padding: 8px 8px 8px 14px;
  border-radius: 14px;
  background: rgba(255,255,255,.05);
  border: 1px dashed rgba(190,178,255,.3);
  flex: none;
}
.room-panel span { font-size: 13px; color: var(--haze); }
.room-panel strong { flex: 1; font: 800 24px/1 var(--display); letter-spacing: 3px; color: var(--volt); }

.levels {
  position: relative;
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  margin-top: 12px;
  padding: 4px;
  border-radius: 14px;
  background: rgba(0,0,0,.28);
  border: 1px solid var(--line);
  flex: none;
}
.levels button { position: relative; z-index: 1; height: 36px; border-radius: 10px; font-size: 14px; font-weight: 700; color: var(--haze); transition: color .2s ease; }
.levels button.selected { color: #08201f; }
.levels-pill {
  position: absolute;
  top: 4px; left: 4px; bottom: 4px;
  width: calc((100% - 8px) / 3);
  border-radius: 10px;
  background: linear-gradient(180deg, #8ffff4, var(--ice));
  box-shadow: 0 3px 10px rgba(61,245,228,.3);
  transform: translate3d(calc(var(--lv, 1) * 100%), 0, 0);
  transition: transform .32s var(--ease-spring);
  will-change: transform;
}

.plates { position: relative; display: grid; grid-template-columns: 1fr 1fr; gap: 12px; margin-top: 14px; flex: none; }
.plate {
  position: relative;
  display: flex;
  align-items: center;
  gap: 8px;
  height: 66px;
  padding: 0 12px;
  border-radius: 18px;
  background: linear-gradient(180deg, #261d5e, #1b1447);
  border: 1.5px solid var(--line);
  transition: transform .3s var(--ease-spring), opacity .3s ease;
}
.plate::after {
  content: "";
  position: absolute;
  inset: -1.5px;
  border-radius: inherit;
  border: 2px solid var(--pc);
  box-shadow: 0 0 22px -2px var(--pc), inset 0 0 18px -6px var(--pc);
  opacity: 0;
  transition: opacity .25s ease;
  pointer-events: none;
}
.plate-x { --pc: var(--ice); }
.plate-o { --pc: var(--rose); justify-content: flex-end; text-align: right; }
.plate.active { transform: translate3d(0, -3px, 0); }
.plate.active::after { opacity: 1; }
.plate.idle { opacity: .62; }
.plate.thinking .plate-mark { animation: think .7s ease-in-out infinite alternate; }
@keyframes think { from { transform: scale(.9) rotate(-8deg); } to { transform: scale(1.08) rotate(8deg); } }
.plate-mark { width: 40px; height: 40px; flex: none; margin: -3px; }
.plate-info { flex: 1; min-width: 0; }
.plate-info small { display: block; font-weight: 700; font-size: 14px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.plate-avg { display: block; font-size: 12px; color: var(--dim); white-space: nowrap; }
.plate-avg b { font-weight: 700; color: var(--haze); font-variant-numeric: tabular-nums; }
.plate-score { font: 800 40px/1 var(--display); font-variant-numeric: tabular-nums; min-width: 22px; text-align: center; }
.plate-x .plate-score { color: var(--ice); }
.plate-o .plate-score { color: var(--rose); }
.plate-score.bump { animation: bump .5s var(--ease-spring); }
@keyframes bump { 0% { transform: scale(1); } 35% { transform: scale(1.45); } 100% { transform: scale(1); } }
.plate-vs { display: none; }

.turn { display: flex; align-items: center; justify-content: center; gap: 9px; margin: 14px 0 4px; font-weight: 700; font-size: 16px; min-height: 24px; flex: none; }
#turnDot { width: 10px; height: 10px; border-radius: 50%; background: var(--turn); box-shadow: 0 0 0 4px color-mix(in srgb, var(--turn) 22%, transparent); transition: background .25s ease; }
#status { transition: opacity .15s ease; }

/* Board sits inside the clock ring; it sizes itself to the free space */
.stage { flex: 1; min-height: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 12px; container-type: size; padding: 6px 0; }
.board-shell {
  position: relative;
  width: min(100cqw, calc(100cqh - 64px), 440px);
  aspect-ratio: 1;
  padding: 12px;
  border-radius: 26px;
  background: linear-gradient(180deg, #1f1750, #150f3a);
  box-shadow: 0 18px 40px rgba(0,0,0,.45), inset 0 1px 0 rgba(255,255,255,.07);
}
@supports not (width: 1cqw) { .board-shell { width: min(88vw, 52dvh, 440px); } }

.ring { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; pointer-events: none; }
.ring path { fill: none; vector-effect: non-scaling-stroke; stroke-linecap: round; }
.ring-track { stroke: rgba(255,255,255,.07); stroke-width: 5; }
.ring-bar {
  stroke: var(--turn);
  stroke-width: 5;
  stroke-dasharray: 1 1;
  stroke-dashoffset: 0;
  transition: stroke .25s ease;
}
.board-shell.warn .ring-bar { stroke: var(--alarm); }
.board-shell.idle .ring-bar { stroke: rgba(255,255,255,.18); }

/* Board: one rendered tray image; cells sit exactly in its wells
   (frame 4.82%, wall 3.61%, well 27.71% of the tray width) */
.board {
  position: relative;
  display: grid;
  grid-template-columns: 4.82% 27.71% 3.61% 27.71% 3.61% 27.71% 4.82%;
  grid-template-rows: 4.82% 27.71% 3.61% 27.71% 3.61% 27.71% 4.82%;
  width: 100%;
  height: 100%;
  border-radius: 14px;
  background: #1a1342 url(art/board.webp) center / 100% 100% no-repeat;
  box-shadow: 0 10px 24px rgba(0,0,0,.45);
}
.cell:nth-child(3n+1) { grid-column: 2; }
.cell:nth-child(3n+2) { grid-column: 4; }
.cell:nth-child(3n) { grid-column: 6; }
.cell:nth-child(-n+3) { grid-row: 2; }
.cell:nth-child(n+4):nth-child(-n+6) { grid-row: 4; }
.cell:nth-child(n+7) { grid-row: 6; }

.cell {
  position: relative;
  border-radius: 8px;
  background: transparent;
  overflow: visible;
}
.cell::after {
  content: ""; position: absolute; inset: 0; border-radius: inherit; pointer-events: none;
  background: radial-gradient(circle at 50% 45%, rgba(255,255,255,.16), rgba(255,255,255,0) 70%);
  opacity: 0; transition: opacity .12s ease;
}
.cell.is-pressed::after { opacity: 1; transition-duration: .04s; }
.cell:disabled { cursor: default; }
.cell.is-pressed { transform: scale(.96); transition: transform .06s ease; }
.cell.dim .mark { opacity: .35; transition: opacity .4s ease; }
.cell.win { animation: winPulse .9s var(--ease-spring) both; animation-delay: calc(var(--wi, 0) * 90ms); z-index: 1; }
@keyframes winPulse { 0% { transform: scale(1); } 40% { transform: scale(1.12); } 100% { transform: scale(1.05); } }
.cell.win::before {
  content: "";
  position: absolute;
  inset: -2px;
  border-radius: 10px;
  background: radial-gradient(circle, var(--wc, var(--ice)) 0%, transparent 68%);
  opacity: .32;
  animation: fadeIn .3s ease both;
}
.cell.speedflash { animation: speedFlash .7s ease both; animation-delay: calc(var(--wi, 0) * 40ms); }
@keyframes speedFlash { 0% { transform: scale(1); } 30% { transform: scale(.92); } 70% { transform: scale(1.04); } 100% { transform: scale(1); } }
@keyframes fadeIn { from { opacity: 0; } to { opacity: 1; } }

/* Marks: rendered 3D pieces drop in with a squash and a splash ring */
.mark { position: absolute; inset: -4%; pointer-events: none; }
.mark img {
  position: absolute; inset: 0; width: 100%; height: 100%;
  animation: piece .46s var(--ease-spring) both; will-change: transform;
  user-select: none; -webkit-user-drag: none;
}
.mark .splash {
  position: absolute; inset: 14%; border-radius: 50%;
  border: 3px solid var(--sc, var(--ice)); opacity: 0;
  animation: splash .5s .1s ease-out both;
}
.cell[data-mark="O"] .mark { --sc: var(--rose); }
@keyframes piece {
  0% { transform: translate3d(0, -28%, 0) scale(1.25); opacity: 0; }
  45% { transform: translate3d(0, 0, 0) scale(.88, 1.1); opacity: 1; }
  70% { transform: scale(1.08, .92); }
  100% { transform: scale(1); }
}
@keyframes splash { 0% { transform: scale(.5); opacity: .8; } 100% { transform: scale(1.35); opacity: 0; } }
@keyframes draw { to { stroke-dashoffset: 0; } }

.win-layer { position: absolute; inset: 0; width: 100%; height: 100%; z-index: 3; pointer-events: none; overflow: visible; }
.win-layer line { stroke-linecap: round; stroke-dasharray: 1 1; stroke-dashoffset: 1; opacity: 0; }
#winLine { stroke-width: 3.2; stroke: #fff; }
#winLineGlow { stroke-width: 10; stroke: var(--wc, var(--ice)); stroke-opacity: .75; }
.win-layer line.show { opacity: 1; animation: draw .42s .1s var(--ease-out) forwards; }

.clock-row { display: flex; align-items: baseline; justify-content: center; gap: 8px; flex: none; }
.clock-label { font-size: 13px; color: var(--dim); }
.clock { font: 800 40px/1 var(--display); font-variant-numeric: tabular-nums; min-width: 2.6ch; text-align: center; color: var(--text); transition: color .2s ease; }
.clock-unit { font-size: 13px; color: var(--dim); }
.clock.warn { color: var(--alarm); }
.clock.tick { animation: tick .32s var(--ease-spring); }
@keyframes tick { 0% { transform: scale(1.22); } 100% { transform: scale(1); } }

.actions { display: flex; gap: 10px; margin-top: 12px; flex: none; }
.btn-primary {
  flex: 1;
  height: 56px;
  border-radius: 18px;
  font: 800 22px/1 var(--display);
  text-transform: uppercase;
  letter-spacing: .5px;
  color: #1a0f00;
  background: linear-gradient(180deg, #ffe27a, #ffcf3d 50%, #ffad2e);
  box-shadow: 0 5px 0 #b8651a, inset 0 1px 0 rgba(255,255,255,.7);
}
.btn-primary.is-pressed { transform: translate3d(0, 4px, 0); box-shadow: 0 1px 0 #b8651a, inset 0 1px 0 rgba(255,255,255,.7); }
.btn-primary:disabled { opacity: 1; color: var(--haze); background: rgba(255,255,255,.07); box-shadow: inset 0 0 0 1px var(--line); }
.btn-ghost {
  height: 56px;
  padding: 0 22px;
  border-radius: 18px;
  font-weight: 700;
  font-size: 16px;
  background: rgba(255,255,255,.07);
  border: 1px solid var(--line);
}

/* ---------- Result sheet ---------- */
.scrim {
  position: absolute;
  inset: 0;
  z-index: 20;
  background: rgba(6, 4, 20, .55);
  opacity: 0;
  transition: opacity .3s ease;
}
.scrim.open { opacity: 1; }

.sheet {
  position: absolute;
  left: 0; right: 0; bottom: 0;
  z-index: 21;
  display: flex;
  flex-direction: column;
  align-items: center;
  padding: 10px 18px calc(var(--safe-b) + 16px);
  border-radius: 28px 28px 0 0;
  background: linear-gradient(180deg, #2c2274 0%, #1c1550 40%, #160f40 100%);
  border-top: 1px solid rgba(255,255,255,.14);
  box-shadow: 0 -20px 50px rgba(0,0,0,.45);
  text-align: center;
  transform: translate3d(0, 105%, 0);
  transition: transform .46s var(--ease-out);
  will-change: transform;
  touch-action: pan-x;
}
.sheet.open { transform: translate3d(0, 0, 0); }
.sheet.dragging { transition: none; }
.sheet-grip { width: 42px; height: 5px; border-radius: 3px; background: rgba(255,255,255,.22); margin-bottom: 4px; }
.sheet-badge { width: 112px; height: 112px; margin-top: -58px; }
.sheet-badge svg { width: 100%; height: 100%; overflow: visible; }
.sheet.open .sheet-badge { animation: badgeIn .7s .1s var(--ease-spring) both; }
@keyframes badgeIn { 0% { transform: scale(.3) rotate(-25deg); opacity: 0; } 100% { transform: scale(1) rotate(0); opacity: 1; } }
.sheet-kicker { margin-top: 2px; font-weight: 700; font-size: 14px; color: var(--volt); }
.sheet h2 { margin-top: 4px; font: 800 48px/.95 var(--display); text-transform: uppercase; letter-spacing: .5px; }
.sheet-detail { margin-top: 8px; max-width: 34ch; color: var(--haze); font-size: 15px; min-height: 1.4em; }

.race { width: 100%; margin-top: 16px; display: grid; gap: 8px; }
.race-row { display: grid; grid-template-columns: 22px 1fr 64px; align-items: center; gap: 10px; }
.race-name { font: 800 20px/1 var(--display); }
.race-x .race-name { color: var(--ice); }
.race-o .race-name { color: var(--rose); }
.race-track { height: 12px; border-radius: 8px; background: rgba(255,255,255,.07); overflow: hidden; }
.race-track i { display: block; height: 100%; border-radius: inherit; transform-origin: left center; transform: scaleX(0); transition: transform .8s .35s var(--ease-out); }
.race-x i { background: linear-gradient(90deg, #1497b8, var(--ice)); }
.race-o i { background: linear-gradient(90deg, #b81d6c, var(--rose)); }
.race-row b { font: 800 20px/1 var(--display); text-align: right; font-variant-numeric: tabular-nums; }
.race-row.faster b::after { content: " ⚡"; font-size: 14px; }

.history { display: flex; flex-wrap: wrap; justify-content: center; gap: 6px; margin-top: 14px; max-height: 76px; overflow: hidden; }
.history span { padding: 5px 9px; border-radius: 9px; font-size: 12px; font-weight: 700; font-variant-numeric: tabular-nums; background: rgba(255,255,255,.06); }
.history .hx { color: var(--ice); }
.history .ho { color: var(--rose); }

.sheet-actions { display: flex; gap: 10px; width: 100%; margin-top: 18px; }

/* ---------- Toast ---------- */
.toast {
  position: absolute;
  left: 50%;
  bottom: calc(var(--safe-b) + 92px);
  z-index: 50;
  width: max-content;
  max-width: calc(100% - 36px);
  padding: 11px 16px;
  border-radius: 14px;
  background: #f4f1ff;
  color: #170f3d;
  font-weight: 700;
  font-size: 14px;
  box-shadow: 0 12px 30px rgba(0,0,0,.4);
  transform: translate3d(-50%, 30px, 0);
  opacity: 0;
  transition: transform .34s var(--ease-spring), opacity .2s ease;
  pointer-events: none;
  text-align: center;
}
.toast.show { transform: translate3d(-50%, 0, 0); opacity: 1; }

/* ---------- Short phones ---------- */
@media (max-height: 700px) {
  .plate { height: 58px; }
  .plate-score { font-size: 34px; }
  .clock { font-size: 34px; }
  .actions { margin-top: 8px; }
  .btn-primary { height: 52px; }
  .turn { margin-top: 10px; }
  .btn-mode { min-height: 118px; }
}

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after { animation-duration: .01ms !important; animation-iteration-count: 1 !important; transition-duration: .01ms !important; }
  .mark img, .mark .splash { animation: none; }
}
CSS

cat > public/speed-ui.js <<'UI'
(() => {
  "use strict";

  const $ = id => document.getElementById(id);

  const els = {
    clock: $("speedClock"),
    bar: $("speedProgress"),
    shell: $("boardShell"),
    avgX: $("avgX"),
    avgO: $("avgO")
  };

  let current = null;
  let frame = null;
  let onlineDeadline = 0;
  let lastText = "";
  let lastOffset = -1;
  let lastSecond = 99;
  let warnState = false;

  function format(ms) {
    if (ms === null || !Number.isFinite(ms)) return "--";
    return (ms / 1000).toFixed(2) + "s";
  }

  function sync(remaining) {
    onlineDeadline = performance.now() + Math.max(0, Number(remaining) || 0);
  }

  function setWarn(on) {
    if (on === warnState) return;
    warnState = on;
    els.shell.classList.toggle("warn", on);
    els.clock.classList.toggle("warn", on);
  }

  function setText(text) {
    if (text !== lastText) {
      lastText = text;
      els.clock.textContent = text;
    }
  }

  function setRing(fraction) {
    // Quantise to 1/600 of the ring: invisible steps, far fewer style writes.
    const offset = Math.round((1 - fraction) * 600) / 600;
    if (offset !== lastOffset) {
      lastOffset = offset;
      els.bar.style.strokeDashoffset = offset;
    }
  }

  function stopLoop() {
    if (frame !== null) cancelAnimationFrame(frame);
    frame = null;
  }

  function idle(text, fraction) {
    stopLoop();
    setWarn(false);
    setText(text);
    setRing(fraction);
    lastSecond = 99;
  }

  function stop() {
    current = null;
    idle("15.0", 1);
    els.shell.classList.remove("idle");
  }

  function loop(now) {
    frame = null;
    if (!current) return;
    const { game, mode, ready } = current;
    if (!ready || !game.speed?.active || game.result) return;

    const left = mode === "online"
      ? Math.max(0, onlineDeadline - now)
      : Speed.remaining(game, now);

    setRing(Math.max(0, Math.min(1, left / Speed.LIMIT)));
    setText((Math.ceil(left / 100) / 10).toFixed(1));

    const warn = left <= 5000;
    setWarn(warn);
    const second = Math.ceil(left / 1000);
    if (warn && second !== lastSecond && second > 0) {
      els.clock.classList.remove("tick");
      void els.clock.offsetWidth;
      els.clock.classList.add("tick");
      if (typeof SpeedUI.onWarn === "function") SpeedUI.onWarn(second, current);
    }
    lastSecond = second;

    frame = requestAnimationFrame(loop);
  }

  function render(game, mode, mySymbol, ready) {
    current = { game, mode, mySymbol, ready };
    const speed = game.speed;

    els.avgX.textContent = format(Speed.average(speed?.X || []));
    els.avgO.textContent = format(Speed.average(speed?.O || []));

    const waiting = !ready || !speed?.active;
    els.shell.classList.toggle("idle", Boolean(waiting && !game.result));

    if (game.result) {
      idle("0.0", 0);
      els.shell.classList.add("idle");
      fillResult(game, mode, mySymbol);
      return;
    }
    if (waiting) {
      idle("15.0", 1);
      return;
    }
    if (frame === null) {
      lastSecond = 99;
      frame = requestAnimationFrame(loop);
    }
  }

  // ---------- Result sheet content ----------
  const ICONS = {
    trophy:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/><image href="art/trophy.webp" x="4" y="2" width="112" height="112"/>',
    bolt:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/><image href="art/bolt.webp" x="6" y="4" width="108" height="108"/>',
    clock:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/>' +
      '<circle cx="60" cy="66" r="34" fill="#8a4a00"/>' +
      '<circle cx="60" cy="62" r="34" fill="url(#gv)"/>' +
      '<circle cx="60" cy="62" r="25" fill="#2a1a00"/>' +
      '<path d="M60 62V45M60 62l11 8" stroke="#ffe27a" stroke-width="5" stroke-linecap="round"/>' +
      '<rect x="52" y="18" width="16" height="10" rx="3" fill="url(#gv)"/>' +
      '<path d="M40 44a26 26 0 0 1 14-10" stroke="#fff" stroke-opacity=".8" stroke-width="4" stroke-linecap="round" fill="none"/>',
    lose:
      '<circle cx="60" cy="60" r="58" fill="url(#glowo)"/><image href="art/o.webp" x="8" y="8" width="104" height="104"/>',
    loseX:
      '<circle cx="60" cy="60" r="58" fill="url(#glowx)"/><image href="art/x.webp" x="8" y="8" width="104" height="104"/>'
  };

  function fillResult(game, mode, mySymbol) {
    const result = game.result;
    const speed = game.speed;
    const x = Speed.average(speed?.X || []);
    const o = Speed.average(speed?.O || []);

    const won =
      mode === "local" ||
      (mode === "ai" && result.winner === "X") ||
      (mode === "online" && result.winner === mySymbol);

    let icon = result.reason === "speed" ? "bolt" : result.reason === "timeout" ? "clock" : "trophy";
    if (!won) icon = result.winner === "O" ? "lose" : "loseX";
    $("victoryIcon").innerHTML = ICONS[icon];

    const names = mode === "local"
      ? { X: "Player 1", O: "Player 2" }
      : mode === "ai" ? { X: "You", O: "Computer" }
      : { X: mySymbol === "X" ? "You" : "Rival", O: mySymbol === "O" ? "You" : "Rival" };

    $("victoryTitle").textContent =
      mode === "local" ? names[result.winner] + " wins" :
      won ? "You win" :
      mode === "ai" ? "Computer wins" : "Rival wins";

    const reasons = { classic: "Three in a row", speed: "Won on speed", timeout: "Won on time" };
    $("victoryReason").textContent = reasons[result.reason] || "Match over";

    let detail = "";
    if (result.reason === "speed" && x !== null && o !== null) {
      const diff = Math.abs(x - o);
      detail = diff > 0
        ? "Board full with no line. " + names[result.winner] + " was " + format(diff) + " faster per move."
        : "Equal averages, so the single fastest move decided it.";
    } else if (result.reason === "timeout") {
      detail = names[result.loser] + " ran out of the 15 seconds.";
    } else if (result.reason === "classic") {
      detail = names[result.winner] + " lined up three " + result.winner + "s.";
    }
    $("timeComparison").textContent = detail;

    // Average-speed race bars: shorter time = longer bar.
    const best = Math.min(x ?? Infinity, o ?? Infinity);
    const bar = v => (v === null || !Number.isFinite(best)) ? 0 : Math.max(.08, Math.min(1, best / v));
    $("raceX").style.transform = "scaleX(0)";
    $("raceO").style.transform = "scaleX(0)";
    $("raceXv").textContent = format(x);
    $("raceOv").textContent = format(o);
    $("raceXv").parentElement.classList.toggle("faster", x !== null && o !== null && x < o);
    $("raceOv").parentElement.classList.toggle("faster", x !== null && o !== null && o < x);
    SpeedUI._bars = [bar(x), bar(o)];
    document.querySelector(".race").hidden = x === null && o === null;

    const history = $("moveHistory");
    history.replaceChildren();
    for (const item of speed?.history || []) {
      const chip = document.createElement("span");
      chip.className = item.player === "X" ? "hx" : "ho";
      chip.textContent = item.player + " " + format(item.ms);
      history.appendChild(chip);
    }
  }

  function playBars() {
    const [bx, bo] = SpeedUI._bars || [0, 0];
    $("raceX").style.transform = "scaleX(" + bx + ")";
    $("raceO").style.transform = "scaleX(" + bo + ")";
  }

  async function loadStats() {
    try {
      if (document.hidden || location.protocol === "file:") return;
      const response = await fetch("/stats", { cache: "no-store" });
      if (!response.ok) return;
      const data = await response.json();
      if (!Number.isFinite(Number(data.matches))) return;
      $("activeUsers").textContent = Number(data.connected).toLocaleString();
      $("totalMatches").textContent = Number(data.matches).toLocaleString();
      $("totalSpeed").textContent = Number(data.speedWins).toLocaleString();
      $("platformStats").hidden = false;
    } catch {}
  }

  window.SpeedUI = { render, stop, sync, playBars, onWarn: null, _bars: null };
  loadStats();
  setInterval(loadStats, 60000);
})();
UI

cat > public/game.js <<'GAME'
(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const ICE = "#3df5e4";
  const ROSE = "#ff5aa5";
  const VOLT = "#ffcf3d";

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const socket = typeof window.io === "function" ? window.io() : null;

  const cells = [];

  let game = XO.createGame();
  let mode = "home";
  let difficulty = "medium";
  let mySymbol = null;
  let roomCode = null;
  let quickRoom = false;
  let ready = false;
  let rematch = [];

  let aiTimer = null;
  let aiThinking = false;
  let pendingMove = false;
  let joining = false;
  let joinTimer = null;
  let sheetTimer = null;

  const store = {
    get(k) { try { return localStorage.getItem(k); } catch { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch {} }
  };
  let soundEnabled = store.get("xo-sound") !== "off";
  let celebrationFrame = 0;
  let version = 0;
  let moveRequest = 0;

  // ------------------------------------------------------------
  // Touch feedback: react on pointerdown, not on click
  // ------------------------------------------------------------
  const PRESSABLE = ".btn, .icon-btn, .chip-btn, .cell";
  let pressed = null;

  function release() {
    if (pressed) pressed.classList.remove("is-pressed");
    pressed = null;
  }

  document.addEventListener("pointerdown", event => {
    const target = event.target.closest(PRESSABLE);
    if (!target || target.disabled) return;
    release();
    pressed = target;
    target.classList.add("is-pressed");
    unlockAudio();
  }, { passive: true });
  ["pointerup", "pointercancel", "pointerleave"].forEach(type =>
    document.addEventListener(type, release, { passive: true })
  );
  document.addEventListener("contextmenu", event => {
    if (event.target.closest(PRESSABLE)) event.preventDefault();
  });

  function haptic(pattern) {
    if (!soundEnabled) return;
    try { navigator.vibrate?.(pattern); } catch {}
  }

  // ------------------------------------------------------------
  // Sound: recorded effects (CC0 studio pack) through Web Audio,
  // with a tiny synth fallback until the files are decoded
  // ------------------------------------------------------------
  const SFX_FILES = {
    x: "sfx/x.mp3", o: "sfx/o.mp3", ui: "sfx/ui.mp3", tick: "sfx/tick.mp3",
    win: "sfx/win.mp3", popper: "sfx/popper.mp3", speed: "sfx/speed.mp3", coin: "sfx/coin.mp3",
    lose: "sfx/lose.mp3", timeout: "sfx/timeout.mp3", boing: "sfx/boing.mp3", whoosh: "sfx/whoosh.mp3"
  };
  const rawSounds = {};   // ArrayBuffers fetched early
  const buffers = {};     // decoded AudioBuffers
  let audio = null;
  let master = null;
  let decoding = false;

  function fileBytes(src) {
    if (src.startsWith("data:")) {
      const bin = atob(src.slice(src.indexOf(",") + 1));
      const out = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
      return Promise.resolve(out.buffer);
    }
    return fetch(src).then(r => (r.ok ? r.arrayBuffer() : Promise.reject(r.status)));
  }

  // Download the clips while the player is still on the home screen
  const soundsReady = Promise.all(
    Object.entries(SFX_FILES).map(([name, src]) =>
      fileBytes(src).then(data => { rawSounds[name] = data; }).catch(() => {})
    )
  );

  function decodeAll() {
    if (decoding || !audio) return;
    decoding = true;
    soundsReady.then(() => {
      for (const [name, data] of Object.entries(rawSounds)) {
        try {
          const done = b => { buffers[name] = b; };
          const p = audio.decodeAudioData(data.slice(0), done, () => {});
          if (p && p.then) p.then(done, () => {});
        } catch {}
      }
    });
  }

  function unlockAudio() {
    if (!soundEnabled) return;
    try {
      const Context = window.AudioContext || window.webkitAudioContext;
      if (!Context) return;
      if (!audio) {
        audio = new Context({ latencyHint: "interactive" });
        master = audio.createDynamicsCompressor();
        master.threshold.value = -12;
        master.ratio.value = 4;
        const out = audio.createGain();
        out.gain.value = .9;
        master.connect(out);
        out.connect(audio.destination);
      }
      if (audio.state === "suspended") audio.resume().catch(() => {});
      decodeAll();
    } catch {}
  }

  function playSound(name, { at = 0, vol = 1, rate = 1 } = {}) {
    if (!soundEnabled || !audio || audio.state !== "running") return false;
    const buffer = buffers[name];
    if (!buffer) return false;
    try {
      const src = audio.createBufferSource();
      src.buffer = buffer;
      src.playbackRate.value = rate * (1 + (Math.random() - .5) * .06);
      const gain = audio.createGain();
      gain.gain.value = vol;
      src.connect(gain);
      gain.connect(master);
      src.start(audio.currentTime + at);
      return true;
    } catch {
      return false;
    }
  }

  function voice({ freq, to = null, type = "sine", at = 0, dur = .16, vol = .16, attack = .006 }) {
    if (!soundEnabled || !audio || audio.state !== "running") return;
    try {
      const t = audio.currentTime + at;
      const osc = audio.createOscillator();
      const gain = audio.createGain();
      osc.type = type;
      osc.frequency.setValueAtTime(freq, t);
      if (to) osc.frequency.exponentialRampToValueAtTime(to, t + dur * .8);
      gain.gain.setValueAtTime(.0001, t);
      gain.gain.exponentialRampToValueAtTime(vol, t + attack);
      gain.gain.exponentialRampToValueAtTime(.0001, t + dur);
      osc.connect(gain);
      gain.connect(master);
      osc.start(t);
      osc.stop(t + dur + .03);
    } catch {}
  }

  const sfx = {
    x() { playSound("x", { vol: .8 }) || voice({ freq: 880, to: 1320, type: "triangle", dur: .12, vol: .14 }); },
    o() { playSound("o", { vol: .8 }) || voice({ freq: 520, to: 780, type: "triangle", dur: .14, vol: .15 }); },
    ui() { playSound("ui", { vol: .55 }) || voice({ freq: 660, type: "sine", dur: .07, vol: .06 }); },
    whoosh() { playSound("whoosh", { vol: .45 }); },
    boing() { playSound("boing", { vol: .5 }); },
    tick(n) { playSound("tick", { vol: n <= 2 ? .9 : .6, rate: n <= 2 ? 1.25 : 1 }) || voice({ freq: n <= 2 ? 1180 : 940, type: "square", dur: .05, vol: .035, attack: .002 }); },
    win() {
      if (!playSound("popper", { vol: .8 })) {
        [523, 659, 784, 1047].forEach((f, i) => voice({ freq: f, type: "triangle", at: i * .085, dur: .3, vol: .13 }));
        return;
      }
      playSound("win", { at: .18, vol: .7 });
    },
    speed() {
      if (!playSound("coin", { vol: .7 })) {
        [784, 1047, 1568].forEach((f, i) => voice({ freq: f, type: "triangle", at: i * .08, dur: .26, vol: .12 }));
        return;
      }
      playSound("speed", { at: .16, vol: .75 });
      playSound("win", { at: .4, vol: .45 });
    },
    lose() {
      playSound("lose", { vol: .85 }) ||
        [392, 330, 262].forEach((f, i) => voice({ freq: f, to: f * .94, type: "triangle", at: i * .13, dur: .28, vol: .12 }));
    },
    timeout() { playSound("timeout", { vol: .8 }); }
  };

  function setSoundButton() {
    $("soundWaves").toggleAttribute("hidden", !soundEnabled);
    $("mutedIcon").toggleAttribute("hidden", soundEnabled);
    $("sound").setAttribute("aria-pressed", String(soundEnabled));
    $("sound").setAttribute("aria-label", soundEnabled ? "Sound on" : "Sound off");
  }

  $("sound").onclick = () => {
    soundEnabled = !soundEnabled;
    store.set("xo-sound", soundEnabled ? "on" : "off");
    setSoundButton();
    if (soundEnabled) {
      unlockAudio();
      sfx.ui();
      haptic(8);
    }
  };
  setSoundButton();

  // ------------------------------------------------------------
  // Screens and toast
  // ------------------------------------------------------------
  function showScreen(id) {
    const next = $(id);
    const prev = document.querySelector(".screen.is-active");
    if (prev === next) return;
    if (prev) {
      prev.classList.remove("is-active");
      prev.classList.add("is-leaving");
      setTimeout(() => {
        if (!prev.classList.contains("is-active")) prev.hidden = true;
        prev.classList.remove("is-leaving");
      }, reducedMotion ? 0 : 300);
    }
    next.hidden = false;
    void next.offsetWidth;
    next.classList.add("is-active");
  }

  let toastTimer = null;
  function message(text = "", hold = 2600) {
    const toast = $("message");
    clearTimeout(toastTimer);
    if (!text) {
      toast.classList.remove("show");
      return;
    }
    toast.textContent = text;
    toast.classList.add("show");
    toastTimer = setTimeout(() => toast.classList.remove("show"), hold);
  }

  // ------------------------------------------------------------
  // Marks: rendered 3D pieces that drop onto the board
  // ------------------------------------------------------------
  const ART = { X: "art/x.webp", O: "art/o.webp" };
  // Decode the pieces up front so the first move never waits on an image
  Object.values(ART).forEach(src => {
    const img = new Image();
    img.decoding = "async";
    img.src = src;
    img.decode?.().catch(() => {});
  });

  function clearMark(index) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.className = "cell";
    cell.style.removeProperty("--wi");
    cell.dataset.mark = "";
  }

  function drawMark(index, symbol) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.dataset.mark = symbol;
    const mark = document.createElement("span");
    mark.className = "mark";
    mark.setAttribute("aria-hidden", "true");
    const ring = document.createElement("i");
    ring.className = "splash";
    const img = document.createElement("img");
    img.src = ART[symbol];
    img.alt = "";
    img.draggable = false;
    img.decoding = "async";
    mark.append(ring, img);
    cell.appendChild(mark);
  }

  for (let i = 0; i < 9; i++) {
    const cell = document.createElement("button");
    cell.className = "cell";
    cell.dataset.mark = "";
    cell.setAttribute("role", "gridcell");
    cell.setAttribute("aria-label", "Square " + (i + 1) + ", empty");
    cell.addEventListener("click", () => play(i));
    cells.push(cell);
    $("board").appendChild(cell);
  }

  // ------------------------------------------------------------
  // Confetti (canvas, only runs for ~2.4s after a win)
  // ------------------------------------------------------------
  const canvas = $("confetti");
  const ctx = canvas.getContext("2d");

  function resizeCanvas() {
    if (!ctx) return;
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = Math.round(innerWidth * ratio);
    canvas.height = Math.round(innerHeight * ratio);
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
  }

  function stopConfetti() {
    cancelAnimationFrame(celebrationFrame);
    celebrationFrame = 0;
    if (ctx) ctx.clearRect(0, 0, innerWidth, innerHeight);
  }

  function celebrate(palette) {
    if (!ctx || reducedMotion) return;
    stopConfetti();
    resizeCanvas();
    const colors = palette || [ICE, ROSE, VOLT, "#ffffff", "#9b87ff"];
    const box = $("boardShell").getBoundingClientRect();
    const ox = box.left + box.width / 2;
    const oy = box.top + box.height * .45;
    const particles = Array.from({ length: 90 }, (_, i) => {
      const angle = -Math.PI / 2 + (Math.random() - .5) * 2.2;
      const speed = 380 + Math.random() * 520;
      return {
        x: ox, y: oy,
        vx: Math.cos(angle) * speed,
        vy: Math.sin(angle) * speed,
        w: 6 + Math.random() * 6,
        h: 3 + Math.random() * 4,
        a: Math.random() * 6.28,
        spin: (Math.random() - .5) * 14,
        flip: Math.random() * 6.28,
        color: colors[i % colors.length]
      };
    });

    const started = performance.now();
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    let last = started;

    function frame(now) {
      const dt = Math.min((now - last) / 1000, .033);
      last = now;
      const t = (now - started) / 1000;
      ctx.clearRect(0, 0, innerWidth, innerHeight);
      ctx.globalAlpha = Math.max(0, Math.min(1, (2.4 - t) * 2.2));
      for (const p of particles) {
        p.vx *= .985;
        p.vy = p.vy * .985 + 900 * dt;
        p.x += p.vx * dt;
        p.y += p.vy * dt;
        p.a += p.spin * dt;
        p.flip += 9 * dt;
        const c = Math.cos(p.a) * dpr, s = Math.sin(p.a) * dpr, sy = Math.cos(p.flip);
        ctx.setTransform(c, s, -s * sy, c * sy, p.x * dpr, p.y * dpr);
        ctx.fillStyle = p.color;
        ctx.fillRect(-p.w / 2, -p.h / 2, p.w, p.h);
      }
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.globalAlpha = 1;
      if (t < 2.4) celebrationFrame = requestAnimationFrame(frame);
      else stopConfetti();
    }
    celebrationFrame = requestAnimationFrame(frame);
  }

  window.addEventListener("resize", () => {
    if (celebrationFrame) resizeCanvas();
    drawWinningLine();
  });

  // ------------------------------------------------------------
  // Winning line, measured from the real cell positions
  // ------------------------------------------------------------
  function drawWinningLine() {
    const result = game.result;
    const lines = [$("winLine"), $("winLineGlow")];
    if (!result?.line || mode === "home") {
      lines.forEach(l => l.classList.remove("show"));
      return;
    }
    const rect = $("board").getBoundingClientRect();
    if (!rect.width) return;
    const center = index => {
      const b = cells[index].getBoundingClientRect();
      return {
        x: (b.left - rect.left + b.width / 2) / rect.width * 100,
        y: (b.top - rect.top + b.height / 2) / rect.height * 100
      };
    };
    const a = center(result.line[0]);
    const b = center(result.line[2]);
    const dx = b.x - a.x, dy = b.y - a.y;
    const len = Math.hypot(dx, dy) || 1;
    const ext = 9;
    for (const l of lines) {
      l.setAttribute("x1", a.x - dx / len * ext);
      l.setAttribute("y1", a.y - dy / len * ext);
      l.setAttribute("x2", b.x + dx / len * ext);
      l.setAttribute("y2", b.y + dy / len * ext);
      l.classList.add("show");
    }
  }

  // ------------------------------------------------------------
  // Network and lobby state
  // ------------------------------------------------------------
  function updateNetwork() {
    const connected = Boolean(socket?.connected);
    $("networkDot").classList.toggle("connected", connected);
    $("networkText").textContent = connected ? "Online" : socket ? "Offline" : "Offline mode";
    // Without a server at all (static preview), keep the buttons tappable so they can explain why.
    const blocked = (socket && !connected) || joining;
    for (const id of ["quick", "create", "joinToggle"]) $(id).disabled = blocked;
    $("joinForm").querySelector("button").disabled = blocked;
    $("ai").disabled = joining;
    $("local").disabled = joining;
  }

  function cancelPending() {
    version++;
    moveRequest++;
    clearTimeout(aiTimer);
    clearTimeout(sheetTimer);
    aiThinking = false;
    pendingMove = false;
    stopConfetti();
  }

  // ------------------------------------------------------------
  // Result sheet
  // ------------------------------------------------------------
  const sheet = $("speedResult");
  const scrim = $("sheetScrim");
  let sheetOpen = false;

  function openSheet() {
    if (!game.result || mode === "home") return;
    sheetOpen = true;
    sheet.hidden = false;
    scrim.hidden = false;
    sheet.style.transform = "";
    void sheet.offsetWidth;
    sheet.classList.add("open");
    scrim.classList.add("open");
    sfx.boing();
    setTimeout(() => SpeedUI.playBars(), 60);
    updateSheetButtons();
  }

  function closeSheet(instant = false) {
    if (!sheetOpen && sheet.hidden) return;
    sheetOpen = false;
    sheet.classList.remove("open");
    scrim.classList.remove("open");
    sheet.style.transform = "";
    const hide = () => { if (!sheetOpen) { sheet.hidden = true; scrim.hidden = true; } };
    if (instant || reducedMotion) hide();
    else setTimeout(hide, 460);
  }

  scrim.addEventListener("click", () => closeSheet());

  // Drag the sheet down to peek at the board
  let dragY = null;
  sheet.addEventListener("pointerdown", event => {
    if (event.target.closest("button")) return;
    dragY = event.clientY;
    sheet.classList.add("dragging");
    sheet.setPointerCapture?.(event.pointerId);
  });
  sheet.addEventListener("pointermove", event => {
    if (dragY === null) return;
    const dy = Math.max(0, event.clientY - dragY);
    sheet.style.transform = "translate3d(0," + dy + "px,0)";
  });
  const endDrag = event => {
    if (dragY === null) return;
    const dy = event.clientY - dragY;
    dragY = null;
    sheet.classList.remove("dragging");
    if (dy > 70) closeSheet();
    else sheet.style.transform = "";
  };
  sheet.addEventListener("pointerup", endDrag);
  sheet.addEventListener("pointercancel", endDrag);

  function updateSheetButtons() {
    const next = $("sheetNext");
    if (mode === "online") {
      const requested = rematch.includes(mySymbol);
      const rivalWants = rematch.length && !requested;
      next.disabled = requested;
      next.textContent = requested ? "Waiting for rival" : rivalWants ? "Accept rematch" : "Rematch";
    } else {
      next.disabled = false;
      next.textContent = "Next round";
    }
  }

  // ------------------------------------------------------------
  // Rendering
  // ------------------------------------------------------------
  function names() {
    if (mode === "local") return { X: "Player 1", O: "Player 2" };
    if (mode === "ai") return { X: "You", O: "Computer" };
    return { X: mySymbol === "X" ? "You" : "Rival", O: mySymbol === "O" ? "You" : "Rival" };
  }

  function statusText() {
    if (mode === "online" && !ready) {
      return quickRoom ? "Looking for a player…" : "Waiting for your friend to join…";
    }
    const n = names();
    if (game.result) {
      const { winner, reason } = game.result;
      const how = reason === "speed" ? " on speed" : reason === "timeout" ? " on time" : "";
      return (n[winner] === "You" ? "You win" : n[winner] + " wins") + how;
    }
    if (mode === "ai") return aiThinking || game.turn === "O" ? "Computer is thinking…" : "Your turn";
    if (mode === "local") return n[game.turn] + ", your turn";
    if (pendingMove) return "Sending your move…";
    return game.turn === mySymbol ? "Your turn" : "Rival's turn";
  }

  function canPlay(index) {
    if (mode === "home" || game.result || game.board[index] || aiThinking || pendingMove) return false;
    if (mode === "ai") return game.turn === "X";
    if (mode === "online") return Boolean(socket?.connected && ready && mySymbol === game.turn);
    return true;
  }

  const lastScores = { X: 0, O: 0 };

  function setScore(symbol) {
    const el = $("score" + symbol);
    const value = game.scores[symbol];
    if (String(value) !== el.textContent) {
      el.textContent = value;
      if (value > lastScores[symbol]) {
        el.classList.remove("bump");
        void el.offsetWidth;
        el.classList.add("bump");
      }
    }
    lastScores[symbol] = value;
  }

  function render() {
    if (mode === "home") return;

    setScore("X");
    setScore("O");
    $("scoreD").textContent = game.round;
    $("round").textContent = "Round " + game.round;

    SpeedUI.render(game, mode, mySymbol, ready);

    $("status").textContent = statusText();

    const n = names();
    $("labelX").textContent = n.X;
    $("labelO").textContent = n.O;

    const live = !game.result && (mode !== "online" || ready);
    $("cardX").classList.toggle("active", live && game.turn === "X");
    $("cardO").classList.toggle("active", live && game.turn === "O");
    $("cardX").classList.toggle("idle", live && game.turn !== "X");
    $("cardO").classList.toggle("idle", live && game.turn !== "O");

    $("match").style.setProperty("--turn", game.turn === "X" ? ICE : ROSE);

    const winLine = game.result?.line || null;
    const winColor = game.result?.winner === "O" ? ROSE : game.result?.reason === "speed" ? VOLT : ICE;
    $("boardShell").style.setProperty("--wc", winColor);

    cells.forEach((cell, index) => {
      const value = game.board[index];
      if (cell.dataset.mark !== value) {
        if (value) drawMark(index, value);
        else clearMark(index);
      }
      cell.disabled = !canPlay(index);
      const inLine = Boolean(winLine?.includes(index));
      if (inLine) cell.style.setProperty("--wi", winLine.indexOf(index));
      cell.classList.toggle("win", inLine);
      cell.classList.toggle("dim", Boolean(winLine) && !inLine);
      cell.setAttribute("aria-label", "Square " + (index + 1) + ", " + (value || "empty"));
    });

    drawWinningLine();
    $("reset").hidden = mode === "online";

    const restart = $("restart");
    if (mode === "online") {
      const requested = rematch.includes(mySymbol);
      restart.disabled = !ready || !game.result || requested;
      restart.textContent =
        !ready ? "Waiting for a player" :
        !game.result ? "Match in progress" :
        requested ? "Waiting for rival" :
        rematch.length ? "Accept rematch" : "Rematch";
    } else {
      restart.disabled = false;
      restart.textContent = game.result ? "Next round" : "Restart round";
    }
    if (sheetOpen) updateSheetButtons();
  }

  function gameFinished() {
    if (!game.result) return;
    const { winner, reason } = game.result;
    const won =
      mode === "local" ||
      (mode === "ai" && winner === "X") ||
      (mode === "online" && winner === mySymbol);

    if (reason === "speed") {
      cells.forEach((cell, i) => {
        cell.style.setProperty("--wi", i);
        cell.classList.remove("speedflash");
        void cell.offsetWidth;
        cell.classList.add("speedflash");
      });
    }

    if (won) {
      reason === "speed" ? sfx.speed() : sfx.win();
      haptic([18, 50, 18, 50, 40]);
      setTimeout(() => celebrate(
        winner === "X" ? [ICE, "#e9fffd", VOLT, "#20c9d6"] : [ROSE, "#fff0f8", VOLT, "#f2388f"]
      ), reason === "classic" ? 380 : 120);
    } else {
      if (reason === "timeout") sfx.timeout();
      setTimeout(() => sfx.lose(), reason === "timeout" ? 380 : 0);
      haptic([60, 40, 60]);
    }

    clearTimeout(sheetTimer);
    sheetTimer = setTimeout(openSheet, reason === "classic" ? 1100 : 750);
  }

  // ------------------------------------------------------------
  // Computer and pass-and-play
  // ------------------------------------------------------------
  function enterMatch(title) {
    $("modeTitle").textContent = title;
    lastScores.X = 0;
    lastScores.O = 0;
    $("scoreX").textContent = "0";
    $("scoreO").textContent = "0";
    closeSheet(true);
    sfx.whoosh();
    showScreen("match");
  }

  function startLocal(type) {
    if (joining || mode !== "home") return;
    cancelPending();
    mode = type;
    game = XO.createGame();
    Speed.start(game, performance.now());
    mySymbol = null;
    roomCode = null;
    ready = true;

    $("roomPanel").hidden = true;
    $("invite").hidden = true;
    $("levels").hidden = type !== "ai";
    enterMatch(type === "ai" ? "Vs computer" : "Pass and play");
    message();
    render();
  }

  function restartLocal(resetScores = false) {
    if (mode !== "ai" && mode !== "local") return;
    cancelPending();
    closeSheet();

    if (resetScores) {
      game = XO.createGame();
      lastScores.X = 0;
      lastScores.O = 0;
    } else if (game.result) {
      XO.nextRound(game, mode === "local");
    } else {
      game.board = Array(9).fill("");
      game.result = null;
      game.turn = mode === "local" && game.round % 2 === 0 ? "O" : "X";
    }
    cells.forEach((_, i) => clearMark(i));
    Speed.start(game, performance.now());
    message();
    render();
    sfx.ui();
  }

  function scheduleComputer() {
    if (mode !== "ai" || game.turn !== "O" || game.result) return;
    aiThinking = true;
    $("cardO").classList.add("thinking");
    render();

    const currentVersion = version;
    const delay =
      difficulty === "easy" ? 2200 + Math.random() * 1600 :
      difficulty === "medium" ? 1300 + Math.random() * 1100 :
      750 + Math.random() * 650;

    aiTimer = setTimeout(() => {
      $("cardO").classList.remove("thinking");
      if (currentVersion !== version || mode !== "ai" || game.result || game.turn !== "O") return;
      const index = XO.computerMove(game.board, difficulty);
      aiThinking = false;
      if (index === null) return;

      const decision = Speed.move(XO, game, "O", index, performance.now());
      if (decision.accepted) {
        sfx.o();
        render();
        if (game.result) gameFinished();
      } else if (decision.changed) {
        render();
        gameFinished();
      }
    }, delay);
  }

  function play(index) {
    if (!canPlay(index)) return;
    unlockAudio();

    if (mode === "online") {
      sendMove(index);
      return;
    }

    const symbol = game.turn;
    const decision = Speed.move(XO, game, symbol, index, performance.now());
    if (!decision.accepted) {
      if (decision.changed) {
        render();
        gameFinished();
      }
      return;
    }

    sfx[symbol === "X" ? "x" : "o"]();
    haptic(9);
    render();

    if (game.result) {
      gameFinished();
      return;
    }
    if (mode === "ai") scheduleComputer();
  }

  $("ai").onclick = () => { sfx.ui(); startLocal("ai"); };
  $("local").onclick = () => { sfx.ui(); startLocal("local"); };

  const levelButtons = [...document.querySelectorAll("[data-level]")];
  function selectLevel(button) {
    difficulty = button.dataset.level;
    levelButtons.forEach((item, i) => {
      const on = item === button;
      item.classList.toggle("selected", on);
      item.setAttribute("aria-checked", String(on));
      if (on) $("levels").style.setProperty("--lv", i);
    });
  }
  selectLevel(levelButtons[1]);
  levelButtons.forEach(button => {
    button.onclick = () => {
      if (mode !== "ai" || button.dataset.level === difficulty) return;
      selectLevel(button);
      haptic(6);
      restartLocal(true);
    };
  });

  function nextOrRematch() {
    if (mode === "online") {
      if (socket?.connected && game.result && !rematch.includes(mySymbol)) {
        socket.emit("rematch", { code: roomCode, round: game.round });
        haptic(8);
        sfx.ui();
      }
      return;
    }
    restartLocal(false);
  }

  $("restart").onclick = nextOrRematch;
  $("sheetNext").onclick = nextOrRematch;
  $("sheetHome").onclick = () => $("back").onclick();
  $("reset").onclick = () => restartLocal(true);

  // ------------------------------------------------------------
  // Online play
  // ------------------------------------------------------------
  function finishJoining() {
    joining = false;
    clearTimeout(joinTimer);
    updateNetwork();
  }

  function requestRoom(event, code) {
    if (mode !== "home" || joining) return;
    if (!socket?.connected) {
      message(socket ? "Not connected to the game server yet. Try again in a moment." : "Online play works when the game runs on your server. Try the computer here.", 3200);
      return;
    }
    joining = true;
    updateNetwork();
    message("Connecting…", 10000);
    socket.emit(event, code);

    clearTimeout(joinTimer);
    joinTimer = setTimeout(() => {
      if (!joining) return;
      finishJoining();
      message("Couldn't connect in time. Try again.");
      socket.disconnect();
      socket.connect();
    }, 10000);
  }

  function sendMove(index) {
    if (!socket?.connected || !roomCode) return;
    pendingMove = true;
    const request = ++moveRequest;
    const currentVersion = version;
    haptic(9);
    render();

    socket.timeout(5000).emit(
      "move",
      { code: roomCode, round: game.round, index },
      (error, response) => {
        if (request !== moveRequest || currentVersion !== version || mode !== "online") return;
        pendingMove = false;
        if (error || !response?.ok) {
          message(error ? "Slow connection. Syncing the board…" : "That move didn't count. Board refreshed.");
          if (socket.connected) socket.emit("sync");
        }
        render();
      }
    );
  }

  function returnHome(text = "") {
    cancelPending();
    finishJoining();
    closeSheet(true);
    mode = "home";
    SpeedUI.stop();
    game = XO.createGame();
    mySymbol = null;
    roomCode = null;
    quickRoom = false;
    ready = false;
    rematch = [];

    cells.forEach((_, i) => clearMark(i));
    $("winLine").classList.remove("show");
    $("winLineGlow").classList.remove("show");
    $("cardO").classList.remove("thinking");
    showScreen("home");
    $("joinForm").hidden = true;
    $("joinToggle").setAttribute("aria-expanded", "false");
    message(text);
    updateNetwork();
  }

  $("back").onclick = () => {
    if (mode === "online" && socket?.connected) socket.emit("leave");
    sfx.ui();
    returnHome();
  };

  $("quick").onclick = () => { sfx.ui(); requestRoom("quick"); };
  $("create").onclick = () => { sfx.ui(); requestRoom("create"); };

  $("joinToggle").onclick = () => {
    const form = $("joinForm");
    form.hidden = !form.hidden;
    $("joinToggle").setAttribute("aria-expanded", String(!form.hidden));
    if (!form.hidden) $("roomInput").focus();
  };

  $("roomInput").addEventListener("input", event => {
    const clean = event.target.value.toUpperCase().replace(/[^A-F0-9]/g, "").slice(0, 8);
    if (clean !== event.target.value) event.target.value = clean;
  });

  $("joinForm").onsubmit = event => {
    event.preventDefault();
    const code = $("roomInput").value.trim().toUpperCase();
    if (!/^[A-F0-9]{8}$/.test(code)) {
      message("Room codes are 8 letters and numbers (A–F, 0–9).");
      return;
    }
    $("roomInput").blur();
    requestRoom("join", code);
  };

  if (socket) {
    socket.on("connect", () => updateNetwork());
    socket.on("connect_error", () => { finishJoining(); updateNetwork(); });
    socket.on("disconnect", () => {
      finishJoining();
      if (mode === "online") returnHome("Connection lost. The match ended.");
      updateNetwork();
    });
    socket.on("notice", text => { finishJoining(); message(String(text)); });

    socket.on("assigned", data => {
      if (!joining || mode !== "home") {
        socket.emit("leave");
        return;
      }
      finishJoining();
      cancelPending();
      mode = "online";
      mySymbol = data.symbol;
      roomCode = data.code;
      quickRoom = data.quick;
      ready = false;
      rematch = [];
      game = XO.createGame();

      $("levels").hidden = true;
      $("invite").hidden = quickRoom;
      $("roomPanel").hidden = quickRoom;
      $("roomCode").textContent = roomCode;
      enterMatch(quickRoom ? "Online match" : "Private room");
      message("You play " + mySymbol);
      render();
    });

    socket.on("state", state => {
      if (mode !== "online" || state.code !== roomCode) return;
      const old = game;
      const newRound = state.game.round !== old.round;

      if (newRound) {
        cancelPending();
        closeSheet();
        cells.forEach((_, i) => clearMark(i));
      }

      const wasReady = ready;
      game = state.game;
      SpeedUI.sync(state.remainingMs);
      ready = state.ready;
      rematch = state.rematch;
      pendingMove = false;

      if (ready && !wasReady) {
        $("roomPanel").hidden = true;
        message("Player found. You play " + mySymbol);
        haptic([10, 40, 10]);
      }

      const freshResult = Boolean(game.result) && (!old.result || newRound);

      if (!newRound) {
        const placed = game.board.findIndex((v, i) => v && !old.board[i]);
        if (placed >= 0) sfx[game.board[placed] === "X" ? "x" : "o"]();
      }

      if (game.result && rematch.length && !rematch.includes(mySymbol)) {
        message("Your rival wants a rematch.");
      }

      render();
      if (freshResult) gameFinished();
    });

    socket.on("closed", data => {
      if (mode === "online" && data.code === roomCode) returnHome(data.reason);
    });
  }

  // Invite link and copy code
  $("invite").onclick = async () => {
    if (!roomCode || quickRoom) return;
    const url = new URL("/", location.origin);
    url.searchParams.set("room", roomCode);
    try {
      if (navigator.share) {
        await navigator.share({ title: "XO Arena", text: "Play me in XO Arena. Room " + roomCode, url: url.toString() });
      } else if (navigator.clipboard) {
        await navigator.clipboard.writeText(url.toString());
        message("Invite link copied");
      } else {
        message("Room code: " + roomCode);
      }
    } catch (error) {
      if (error.name !== "AbortError") message("Room code: " + roomCode);
    }
  };

  $("copyCode").onclick = async () => {
    if (!roomCode) return;
    try {
      await navigator.clipboard.writeText(roomCode);
      message("Room code copied");
      haptic(8);
    } catch {
      message("Room code: " + roomCode);
    }
  };

  const invite = new URLSearchParams(location.search).get("room");
  if (invite && /^[A-F0-9]{8}$/i.test(invite)) {
    $("joinForm").hidden = false;
    $("joinToggle").setAttribute("aria-expanded", "true");
    $("roomInput").value = invite.toUpperCase();
    message("You've been invited. Tap Join.", 4000);
    history.replaceState({}, "", location.pathname);
  }

  // Keys 1–9 still work with a keyboard
  document.addEventListener("keydown", event => {
    if (event.repeat || event.ctrlKey || event.altKey || event.metaKey || event.target instanceof HTMLInputElement) return;
    if (mode === "home") return;
    if (/^[1-9]$/.test(event.key)) play(Number(event.key) - 1);
    if (event.key === "Escape" && sheetOpen) closeSheet();
  });

  // Countdown ticks for the last five seconds of a human turn
  SpeedUI.onWarn = (second) => {
    const humanTurn =
      mode === "local" ||
      (mode === "ai" && game.turn === "X") ||
      (mode === "online" && game.turn === mySymbol);
    if (!humanTurn) return;
    sfx.tick(second);
    if (second <= 3) haptic(5);
  };

  // Local timeout check
  setInterval(() => {
    if ((mode !== "ai" && mode !== "local") || game.result || !game.speed?.active) return;
    if (Speed.timeout(game, performance.now())) {
      clearTimeout(aiTimer);
      aiThinking = false;
      $("cardO").classList.remove("thinking");
      render();
      gameFinished();
    }
  }, 100);

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible" && mode === "online" && socket?.connected) socket.emit("sync");
  });

  updateNetwork();
})();
GAME

cat > public/manifest.webmanifest <<'MANIFEST'
{
  "name": "XO Arena Pro",
  "short_name": "XO Arena",
  "description": "Tic tac toe on a 15-second clock.",
  "start_url": "/",
  "display": "standalone",
  "orientation": "portrait",
  "background_color": "#0e0a24",
  "theme_color": "#0e0a24",
  "icons": [
    { "src": "/icon-192.png", "sizes": "192x192", "type": "image/png" },
    { "src": "/icon-512.png", "sizes": "512x512", "type": "image/png", "purpose": "any" },
    { "src": "/icon.svg", "sizes": "any", "type": "image/svg+xml" }
  ]
}
MANIFEST

cat > public/icon.svg <<'ICONSVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3a2a9a"/><stop offset="1" stop-color="#0e0a24"/></linearGradient>
    <linearGradient id="gx" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#e9fffd"/><stop offset=".3" stop-color="#6ffbee"/><stop offset=".75" stop-color="#20c9d6"/><stop offset="1" stop-color="#1497b8"/></linearGradient>
    <linearGradient id="go" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff0f8"/><stop offset=".3" stop-color="#ff86c0"/><stop offset=".75" stop-color="#f2388f"/><stop offset="1" stop-color="#b81d6c"/></linearGradient>
    <linearGradient id="gv" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff6cc"/><stop offset=".45" stop-color="#ffd447"/><stop offset="1" stop-color="#ff9d2e"/></linearGradient>
  </defs>
  <rect width="512" height="512" rx="112" fill="url(#bg)"/>
  <g transform="translate(70 92) rotate(-12 110 110)" fill="none" stroke-linecap="round">
    <path d="M40 54L180 194M180 54L40 194" stroke="#06404d" stroke-width="52"/>
    <path d="M40 40L180 180M180 40L40 180" stroke="url(#gx)" stroke-width="52"/>
    <path d="M44 30L92 78M176 30L138 68" stroke="#fff" stroke-opacity=".7" stroke-width="10"/>
  </g>
  <g transform="translate(250 230) rotate(12 95 95)" fill="none" stroke-linecap="round">
    <circle cx="95" cy="107" r="72" stroke="#5c0c34" stroke-width="48"/>
    <circle cx="95" cy="95" r="72" stroke="url(#go)" stroke-width="48"/>
    <path d="M36 58A72 72 0 0 1 110 24" stroke="#fff" stroke-opacity=".75" stroke-width="10"/>
  </g>
  <path d="M300 40L238 128h40l-14 64 70-92h-42z" fill="url(#gv)" stroke="#7a3d00" stroke-width="4" stroke-linejoin="round"/>
</svg>
ICONSVG

base64 -d > public/icon-192.png <<'ICON192'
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
YII=
ICON192

base64 -d > public/icon-512.png <<'ICON512'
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
SURBVAMAGDh9pqyToVAAAAAASUVORK5CYII=
ICON512

mkdir -p public/art public/sfx
base64 -d > public/art/board.webp <<'ART_BOARD'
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
AAAmY9BGhC/9Eg/3Fyd1kTfJRAAAAA==
ART_BOARD
base64 -d > public/art/bolt.webp <<'ART_BOLT'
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
QhYK0cam/wIIJT/yR7uwW8KHBgBKzDRAAAAA
ART_BOLT
base64 -d > public/art/hero.webp <<'ART_HERO'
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
AAAAAAAAAAAAAA==
ART_HERO
base64 -d > public/art/o.webp <<'ART_O'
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
x2BHIK0T0AAAAAAAAAAAAAAAAA==
ART_O
base64 -d > public/art/trophy.webp <<'ART_TROPHY'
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
t8p5fvNpjVfOD0ZrqgmQo76Jw01BgD6qAAAA
ART_TROPHY
base64 -d > public/art/x.webp <<'ART_X'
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
ART_X
base64 -d > public/sfx/boing.mp3 <<'SFX_BOING'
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
/6IiTFo+EiIowcbG5snFXlP9k6EjYCZf9FMlmUxBTUUzLjEwMFVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVV//tYxOiDz/WLEgfoxIoAsF8AYRkBVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVV
SFX_BOING
base64 -d > public/sfx/coin.mp3 <<'SFX_COIN'
SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYwLjE2LjEwMAAAAAAAAAAAAAAA//tYwAAAAAAAAAAA
AAAAAAAAAAAASW5mbwAAAA8AAAAUAAAXoAAYGBgYJCQkJCQwMDAwMDw8PDw8SUlJSUlVVVVVVWFh
YWFhbW1tbW15eXl5eYaGhoaGkpKSkpKenp6enqqqqqqqtra2trbDw8PDw8/Pz8/P29vb29vn5+fn
5/Pz8/Pz//////8AAAAATGF2YzYwLjMxAAAAAAAAAAAAAAAAJALzAAAAAAAAF6AIla0TAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//tYxAAADXkX
WHTzgAIzsa33MSACAAAAs1l+nzTJ2abkXwI+EjIWo90eRKHnnnvnnkDDDDDDDGPPPPPPP8wwwz44
IgDAAAAAGCxDP///7aGDQaDQaA/G43P////+hhg3G43Pf//wff/9AIAgCAYB8HwfB8CAgCAIHP/+
CHE4f1BhpABJfiSoAARxAtNyQBmZMyOyDeKjy+H2ZbQwptq9js9wAGgt6MUcsh8ouUs3MXl0yLxN
f60TEyFeFt8gYxOsRMqkOGaIstRkYkBX/We/LpkQ4NViUi8Xlo9YuyQ/pksO3+tSQ6gyIJ+Ly0W/
YP8af9RuGXxgv/zo7n//yiJwb//LAuFD5ZbS06WFwkDSLQBTtuIAADH8mnatOi+rOXcB//tYxAkA
EJnBQ72KgBIVrGX1DtsAiTKxPp4WIxW5GrRMk6yTrMSAizRQRPJItTsnY6//XUbE0fHSAQCQMIBk
DbgtAx2CB3jKkSTICZt///+iiYEWFJARCoGiyQAwCQtJQLxedbf///y6RU8OkBAFACOBdRNf////
1JE0DUAPS9f/////9ZiVnAIAME1gAAAHpImRKiUQtSJRGyVjVzV2+pVaKNSZ1mf3TbU9Blfh25E2
kF5zAoRDq+4DEoHi0axBcgzYzAgx////s54rDtDLQGBwNIGlgLgAwTwMCwAwy0MyRYupI7///7mA
2hB5IingCBKAxPBhC5wgZcM0E/////cuAGggBQCBXM///8nVAASJblYAAAH9REhNC9LPt5lG//tY
xAkAUIVjK6V6uAIOLGToH1sAbo1DmKmOqUvOVWq/O2Yi9Sj5AAUFwazH6RzMAEDERAALnGbGgNsF
gGe///3rMCmQwY8QgAiDQAGMBlHIg2DwJE4ONGSIibGr1f//60jEZYOWFyhl0DA5WA3mHwJBIWEn
jV2r////opF0NVg4alZ3///JgAIHGAP9Gr//4jEBkzmaKYAVOHKljT7NJUOFADzABCAMBZXwwVQO
AoAC2QlhYhSoOAafb//71UEyKDnitAxWBgCAEBg7C2BrFKwBhGAoA4AAtZGHTi1L1e//+gXxvB0h
LihAMAISwMYIZgbnjmF8uJoIf/X/7bMkRoQgjBECE2b///yaAABbgAAv6U66+r05NqLXFun0R2NZ
//tYxAqAEPljIyF62AIcLGt1rcEzpoy5LDkTQCAYYEwO5lxrOmGABeCgImgj6Fah6QFgJGtm/q/r
rU6JsVSJC5QbSAwWCzA2UDKAwdgDAwXAPBucJRHOIqXkftb/99ZkLlDGIuYMRAYBgygY+gXANAVF
LEFNkXq9v9nr7fUUwIAtE6mBL///tm9vu21ACBgHIbFChMwOz9N/SNkoMLTDyR445oXYdQDmMh6O
xehGcvWtBNdmDJG5svjzWGcM/L8F5040ME1FV2XwY1yNMMhK523V6dBk3UykFl8pAFA71IKb//70
KboMggZm6RAB/KQzrqZP////9NI3JgcKam/ppqQof/601F8oFoZ8njQPzkd4iIiIjgEAsD46YBiQ
FhjM//tYxAiAD/Vfa+7lrRokK+Y1u1I4TAMMaRqMMSjNCDlMT2+N5HgOMTZNGiZBIwGL4RGBAXgc
0x2CZowyiIIGAoiqrIpQOhiYQIxCTeGakJJAgsBMraLbKrllmTggFVoVA/+60qLGQK2SyS0qP///
/6I7CG6/////+lHPV/////0h3mTYAAANJ0AAAAlzSYQ5UTfxdYsEmLgBn9Ib+SJ6wZQ3Lus7eHdb
JF0olVLupN1fu29ajEvEWIKKWC6kDAyBYDRwZYAIqQLAVE/jrH0KFFypf///WpMwIeH4AClSAgEI
LVg4CY7jU2Rf///90C+FyROIQlwMLkAabE8ipf///9aKrG4CDYb0Df///30AABEOVgQAAfUZlwL0
BKgbRTNH//tYxAmAT+lhK6b2uAIaLCSoL1sAa31tutq9TqdS02fW+8wzqbvP2rgFAGYVBgelwsZu
A8Bg3LsB8AjsOgFAJ/+ndBanZq1IpoqJ0gwgCBgnyAZtQYYcCReJ02R////0EyABq8sh9ANZG8AY
wFlBP////WipaJNCCAEhEeNP///6UYCaiACV2oaz73V/upZcqA7sotQn7mrhbnYBYQMgAgwB4wGQ
qzMEXzMH8GkwDAFAKACFz4YwDGYFgHlR6vVr/9aky4T45goMG4AMG6FAMzohACgeABBmH2WDFS6+
3//6zIlQ2YNuAFA8CI0wGB4AImhJGrs9X///uktZHBMDQDQFiRPf//+lWJdVeIiOxMpgOU4wMIkh
x9JtXxpkABhk//tYxAwAEZ1jZ+1hp9oPrCz93CmjxjSNDgrSc2plJIJbo5sgWu3BpjhuPHHIchsa
SCN6o0eFYFpuPJHcjTWJMyt11MtNadBk/0zgPB/MEEUXQZf+m6aai4iXzYkDw7B4DvEzHcCcBQh2
GASVf////0Jmod4bBmX1IU6fWmpChX//TUmcEIS6RpPmbxEREREcAMKAfdAIdCIUTHwGjKEpjCsg
TNQxTCNVDaY0DpU2zRIiwKKximDhgME4P6Y5FaQCZKItSnyrcnVG05S5JYiT9Nrh4wMODmsKQeZG
Xebcv6s1AV/+p01grAZMdf//95s5zTlJUHx4SQoBm6/////1nMMBCnPb9r///85xMFIpAAKCoAAA
CmcGQP9K4caeYMBq//tYxAkCUFVjLU2WrUIIrGSlP1cAvMnfDqTAuC6UdrBYw7t8xQiOfzpciOnt
ypF0nhzhWockAgIgYT0wH4DqAU9gRAUbZKkOGdIef////Y3LhBxOgGF7wBxcRAKAEBodFk4tX///
+iTQsoumoGJxkANCw44iJsz/////OnAKhoUstn///IhPwHZ2Pi5SZAeABswzJeRUvqTT6qklsnUp
WjSZ3Zkq0faWNOEtERgAAQCMwQSFjTxJGMCgDghADYAMgLeLAQhb//Zv7M6BfLg54fABhvwAapKA
DgKBYlE+ee+v/r/13ZMeRVGIroGCAmBnkgBqsihfQTb/73/6qrOMaHbDTD6///+lEtj///AAAQH/
EHET3YMlYlXATnQ5EwS0//tYxAwAUVljV6yJulnnLGg0ndMAGcnGWZ0Qo+EXHKCazwrGZpguIb65
hSABkm6OUs0JByM1yAWgb74EoMhsXPOtc0rgpScox6EZ6x7nhvuGdzG3TzEzPRgEirvprAhXY6f/
/Wx1RjkBgQDEKBcL6TJqv////oJrJMuGi7frt///WtzAkS+kjFsUbBQAE/ZAYJAiUNIVUB9CsuwT
ENw2NTxpVNhpVKeSVvJRqeNKpuaVSneppTQzkifkRiJnO4Ci59ZguFsnTRNkl/2SRWyR1A3NS8UT
MqkWHSOgZMN9AXmAixDtEHHUHRSWr///9aK0w1EBo6SBsir9////onA9oaS1fLquIAABC9bUs7Tu
3kT0LZ0dUBNKrTuZUXSrKoZc//tYxA8ADYVhJ0FyuAIjK+p9jUoTliSDpgcHGPrKbFwoDCo8PkzB
XBQodYSka///v6aBuThBxAADD82A3WQAbMgMCopnF1//9/+xFi+VRnQscAwYDRyjFVX//q//sJuO
P/6FArMzu7xHAAAQH+4DOEVExEhEJBeABDOtz30+9PvT3k71OLzSEug+pasztNm5N/HOTNOfTOfB
OlCN0yNQeMgCVKYcqYkiZc6aE6axQapUaxYapMaI8h1IIIIIIIIJuxQHNAHkQXImXzRD///0/ppl
8i4xxEi+bv////+gpAvm7/////000C4XEBAHeIiZiH4DpVA/552Wcs5QdRVRVVMxJ+p9pKJpZ0wD
MiUTkAyAZFZQZiT9dfWGnKYcu5dy//tYxBoCDg1faewBVhnEq+WQPlcQ7l3MSa9GbESa0w780wGk
m0OnHHf9TTTjkzTR6KorCKEUIoRQiioSia3/////kItHHf93d3//+pwrCSPRTUR////jN7KJUKqq
qszMzMzKqqqqoVgwEBAQFLqZ/qVlMOCgJECYMgz4xuHm3YE4sda6/NLS0tLS01NTU2VrLKtjjjjj
jjjjlayptP8jKBjRFg3IHQDgETqV////+kQ0UqCQNBQOBvpsi/////8pCUk6BWV3eImOggAwP+vK
1M0V3fmgAABTZsCBGYSrAuE/7EtgBhoTYQfBhAzx42gwwbE48k240wSA0KEy4ERDjQJDNBBUeYkW
EC1FDFiwcPQ6GKHAYpunz1T29Uljeffz//tYxC6AEJVjW+xor1nZLGt9gzYbz1UgCffix4ACii50
I3///kJEw0Dkaf/////UTFz/8////qcPgGLvIDw7OqqiIgwK4f6aRaYBOYmjyXJcWOl3Urbj/Q9X
f13c4Zf2kJBVgoBsFCcBgrzPmcqu8957VWjWixeCHKKkqkv/60XRRZIvOYj1ckR6monwWoZYxBlI
/////9FFIxC5Gy0W/WiykmUk//6zFJYgITg3LpozJ80WRNNJIhUOgfwfQwmdkSm2W0X7bLbH22y6
x9j5ew+x4fYfcZ+bUypycs9NMkOPE3enz///l5PAY6MCnsnEm5m+njQKslw4CWhJjhom7f///2XQ
OoIEwPoyigZpILdNTXQWmhrq99NTGZw8SBPc//tYxDaADnFpUaM9uJpGrOn89DdJOaZpGhm5YGiH
iHZmiDIXw/jKkgxmngQo9Wkek7C9D5QwyjtRiGrhHH6yHUuVk5mxCj9VB1L7ixP2ZtdK6HFhR3ss
VijsrdO9gRW5zQ0zgYY4n7KDomFizSrWK///2mo1imc0oeCkWQRIwqBstkrK///7JLRSNxxBWhxF
1BJbJXXLyzVJNJbKt9dJbGRmSwTEFaGFMDYxYo2qBUSaKIAFAAHVjwKBDCBaOEBso4tHgMMrDCHS
xTI3SxTL0rEaV8sM6mOayzBZR36OWHiuXCdSqZPX3OpE+XFoFMvGpeKo4Bc46B1iuC7SDqgctwNA
pGZxalqZv//+tRiikRwQgg7Rqkv////2yiLhPOHb//tYxDkADg1hNaHumAI9rGo1jLZbdt/+AQAw
P+7LlYVdLFWGVVWBFBFwy3hEsSaCjAgIhIM8MdTkQTuE5PbDZsG8GfgFc2BCuEBgm6kaEYVmBsJm
OGsIPpHQabrRmU63h3uOW9Z4X71mmmZiJq0KMRayXTJNB2dH//11uySKR0mBXrKRqktS2f////Us
zIhYkir+paDs3/+6KRkRRxDoUjUJohI0mAQADAGB7AIsEMBsBsIBiwhObmhOyV6cSnCcnNFeJRFF
hBAe/SXoxZhuCmuGTWkxRS86mcUt1N/pqTUgmbmB4mz5AzYgBOi5xuCCgQWDlGmOxE3Ugt1P///1
LdI1NQwKVTiL/67f//W6aYhKTozYK7MzvEPyEgoB/yp9//tYxD6ADhVfP6HmWAoVrCs9h57LU9C/
TAXkWGhhYzxlvUyi9SE1GkLgIimmQss3TLQHGQVCcnikC0KLwQYYCJFEIh4QIKhYACpAGMidZmP7
ZrmuN51jed1pCjiYR4uBqcSNNSv/60dWRjnHTBGHxFEskrf////Wco2A0A5TUdfmsda3/501BqBw
VKEppRNttbZCCQkB/mGJOBnDDTwhAGMxxgAZBYCZkHMtqIOXNuIISxhJWQtyT6Hxk4dDpPmmq1Oa
arUhoaze+b3xAp73zDj7Pwr1A8iGIIY5///o08yeeg0BYLACCdG////zz0MGhAwDRcNDGPPq////
0aUJYB1EokgBww/OBgoBuirqRdIk0mxJrlFaWbrzkVtyvcV0//tYxEkADj1dUaeI+hnLrGgwbMcB
kujTImudNYTMc98YJgQxI0VZBKDE8cSPuzW/e6SkTFZkUlFgjnH8aoygdQB8Cx0g500QSdbNZv//
UqtcwMhPIn0vmiDvZ/f//67KRJkUqYmiC+4b////VGMOgfsDSPSgRvGUUI4leLiZJIh6jnISTUnI
kqGD6HUuQ1KEizHSyGkdSJLbEYlVZPRlyodzpdct3Xt2tYNwrJx7HouVNWudz////VQ65dotUJy4
sPf////9HPHovBBC+PNNnfNQ7//5zqdBdBuPJTYWwUqm4zAn84NsolQoJUSbBMQqGhSITAaCqhoU
lm0SsGkKWoVqREKTSFabKFJohW2Ux6bjT6vVIxECdJT+O9DJiiXj//tYxFwADsllXaetVtnRLCfs
nLcAGkiqr/sqiktkknNTIzLomwCTA9gW41YvGKnRVSX///UtjIxFmDiOqdFVl9X//+rWgTUqIAAA
CAQ9wB1ZUGYGjLB1BoywdQTssHUE6hoOJCOFDUYSEFgIZ52mm5fEYCpgsKWIVLIGhkgJUIkYlw+Y
pO/r9lLpIoOcOol4xJwewDJC50WIZkyNzU4tFK7K//9d0ThuaikRayQSM2SRt////XRLyB8kQD9r
IlJOi6MEtNmkmJabhyTkXNw5JyMEsOSLIwS01IsjAMuUy2ajNI1qBhQ84jmXuLYJk8kktFlPV/U6
0WSdFFZdYmjYho5oJgBHIOOaVTIvLRZJlJUav/+pJZieJkZoPXIio2dF//tYxGwBTj1hPSHmWAnI
LCbUbMcBkWU9f//+jMSAEkjlAEAYAfmRwnqUyNLsRo8pkjpWI0exRycIDYUMLAA4KltTksht9HjF
Ez3kDrFL3IjkzKrFukr63y3hnrdazbv0mdyrfvdsUlegu3Os9DBgHVACoDJGugmgte7LUu9NXsr5
iyI/hcEA0WTZP//3/6/YY43sULaAFBIH9mRX/+3Xka6ZCB3R3ZWmDmR7xN0wr9r0cYoCQNOQbWAw
1FMpzOf1hnnrv8z7hLZ+5TxyWVaOaqV8q9uUSWmuq2BqYAMIKSJuhW6utTL/qQTdSmvUiYoj5Fmk
wefOMiBwnpCga6BCBrXOcoAVdfI50mNfhNx9duNwM6rhUBjQculDUq2dLffW//tYxH+CDlVhJMHm
mIG8IuRoPccQIRsKuH78GjKa0EtlVfHmXcbOPK3d3klorRU6K1OitFTual4JiAB0W48TZuXUqlos
pdlVVLUjdST6SNMkRyt1sq6i9Kya51nLH+N+V0FamS6f/2yCQAAABQxrHVqXtSak0NYaw1v9zWQ+
kyxz/7P1ZyZfsMp0mjk13/8jAwkNQ0ZSajAQVxLGsNYR6w1a0jWOQoKDGY79AUb1p1sMjGjCSQk2
RCQFCQFZ/4TASCISLIInRwFItHoS1/qTTEFNRTMuMTAwVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//tYxJQDDikt
FiHluEmWop8MMI+AVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
SFX_COIN
base64 -d > public/sfx/lose.mp3 <<'SFX_LOSE'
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
MDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqq//tYxL0D0K2Q6qGkd5gAADSAAAAEqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqq
SFX_LOSE
base64 -d > public/sfx/o.mp3 <<'SFX_O'
SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYwLjE2LjEwMAAAAAAAAAAAAAAA//tYwAAAAAAAAAAA
AAAAAAAAAAAASW5mbwAAAA8AAAAHAAAJAABAQEBAQEBAQEBAQEBAQGBgYGBgYGBgYGBgYGBggICA
gICAgICAgICAgICgoKCgoKCgoKCgoKCgoKDAwMDAwMDAwMDAwMDAwODg4ODg4ODg4ODg4ODg////
//////////////8AAAAATGF2YzYwLjMxAAAAAAAAAAAAAAAAJAOaAAAAAAAACQByvLmGAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//tYxAAADvwh
Y7TAgCoWq6p3N0ACAAAAUstt129JbOxDBuI6skABgBgfJ5+vuPd7v/w8PDwAAAAADDw8PHgAAAO3
//7v8ARh4eH7AAD8AMPDw8PAAAAAEYeHh48AAAAzMPD3+wAAAABh4eHh4AAAAAjDw8PHgAAAACMP
Dw88AAAAzYeHj/cAAH/0P//4AAAkYxIIBQKBAIAwEAucyhhgEUBaEqBRucUZuaHkZpnRabT0GyhB
iZIZWVNAvp5TgGehgbA2kngDES6ZIfD9hZozIyv+XkRniKojk//pGpHGqRGpI//+cRmLziMx///0
pkjMUpkiiYpf///9Ja0VJGSKKKkjJFEx///LC4SBoShIGhKEgaXwASANGAQgAQoAGmAg//tYxAaD
T0gtGj33gAILo2KF/Q1RARZgWgFGYEMBAkoLUYWCFZm2tI85g4Ij0YoaFTGCWgPgwA2mBIAN5gGw
AeOAAxgCYAMnUW0XF1alc2AAE5TQRcEAIoXJAqOJsmRAoqLsa9mgi1ATsEmXOIZWf1WOW98rIRRf
Dg+Kkyk0g2tOusiRpAAFA0AdMAEANjAFwGMwDQDAMBvB2TBehpYzXF8ONjyQwDEmAeowBoDVODoN
M3MicMELQTPDIn5i16kr5y/KaGxV0+upi4plQqrqlAqpH+6e6Wrr6IanX4XmacREOt9oaw+5JCyi
qYPK5dOqhD+UIHrEcnBfp6KzQawSjdKeisFSKkAbZjqF4cAKAIA/MA8AEBYDvMGuCNjD7RSA//tY
xA0AEJ0nFi/oawItkWk1rhmuwn4upNCGHPDCFgEsp9k00eNCxEeLByAIMAoWmI7cskcUft3IYm79
S7+ZEZNTEjjIO9Y7lKXUfhpLxL6eRkTetOZu0fOlhpotykVaZffL2bzqmdpttpVTzyDKsewCm3Dp
u2VAb1nXwZirNVRjAAv/2tbAA0+hjiZzSJqkRr5aCAGhSoUBpo9Wc4dcy4wFBUHjbS3Nfoo1QUT/
0JPWsg78jzq5eOYDM4aBhLoGyQWaoGRoYRGcRKZaEhkMPmMAwYfCZg4FGAQGX8ZBt22QKHpkJPpt
IFpapbKUrSYazoAhSM7DrRHIDx4ZMgTIA4J0KJCwIivsXXGbaklABuBkqMaKNGDDZYFjAyE0ipM2
//tYxAoDUNB/Gk34Z4nfjyMJnxkZeDC7DIMEYT4y9zRjFJlwO3k5U0ZjgjE2CnIhTzAgALBIChCA
gWrVoVrXQ47+PG2RozpvxI71oSBWkSByNyIusorBSkG5YDFR/UIvJ4ddkLv3UdK6rxeHvE7ijewn
+7SuPyqe/+vt9vlr/X+/t1vvWfu4lpKGHaW5DZQSavBqqjSgNlMGQIoyKz7jYfOxNMpmE2lAfTRB
MlMa0IEwGgGIQYEYGoCA/g4KRSf5v7NkPm3sc15nW3lpIJ7czKvgu5oBhiDUFP35vsuPkZbG+p6g
kV154RtyC26uP+90Hymfqnfve9cph9n/LXhvVda/C+X9WEWuzVN0EARGCWDKZDSUpmtGEGBEPcb/
wEfC//tYxBADT6ltFA90bInYqqKEXoyx/McvEsZTkiYkh+YoAu+k1V5jlhybrE5FFvYWVo3w18jV
8yBxWkehUXOo7ZMh7qz1+S5TJYdylbPLP5QvndTKrrTPQoV0j3L+WbrdzjA3HY3WWoS18c/sknFT
HO7+kUNgWPR2GmnJqmB4BGKBmmml5nwjMGLwYmKgZGm8bG7gQnB6JmQ4yjwvJAPfOT+CZGUrsp6k
wSKGuh36ZleFIcfyVtyOl/Unafi0/TTZ3rT1hP7zsMi9FJKj8yfLPBeyx1kVzlR+QsnsKYchrBK8
9xKhOZd2/2r9Zff5bpLcw7agBgOAZiwQpmNWpu4pEozLACMLjoAJk2EMjhJ9MWiEIEcMVajfCNSh
JoYTOKSc//tYxBuDzjTvFA7wbIm6neKBzQ3RPmPXpYx6k7/IZ5wEZxysNSKwnTpyPWfLmvtL2yjf
dquApPBlC3A58eKQ989RJDIXDJ9vu8cyRdF/6uYdx/893bk9Zg9oAKAxk5gn4p6bNKZisGrNdUx4
Aw08+1E85g0w4uhFMqko5b2GUz0j5nDmuR+3p180MZWzPPNi7Jpx7Tra5bwn3pHt0pkhGQbArE0w
5itnHzSEuu3Wln6cv7ZUavXxd5S14lG//CrLuPPytZ0u4lJVtK6MVZDtdA6teMhDDAJNAtbj7Ifn
F2fEYKVU1h6ml3/9VaqqvytVX4x96s1VtjjUmqrGsO6qpKXCh5qql+zbCuxqsNS2Y1hrFXZmq/lQ
Emy1VYBCqv9X//tYxDCCDg1jDg3kbok5rhoUEA5M8KKVS//2gYckd/wko3h0xgj/y7CRkZkZHeat
bL8WWxy+y2X+y2Ujzsl/VgoIFU+tZKn8slQ/7Jf/sn5HZbDL//n///srWxyP+/+yhgYMEHQPP6hY
VxUUFsWFf/xfrkxBTUUzLjEwMKqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqq
SFX_O
base64 -d > public/sfx/popper.mp3 <<'SFX_POPPER'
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
1iHFWtO7tDmwHj5iWansFdqYs7xyultcuMCciOA6H2+tM9mHRoy2csKvtlyfuF81Kxg8YDo9WtbW
OmXWlzt7z3U6+3k+djj1MoPIm4awbVnLNa2P/k1mkC/f9aQ6AISAAe9A+zY+gFwWHCViABC7Aqok
bJlxLGRALYXsiXcSEhIF2SIkdVCp6uyJDBMIUUCAUxTYFOuQQ2s6BhUS2fsw1kbhbmtzGI6kgY9Q
6eFoozN22IqKqSVlebNduEM97D7DmW5P6GLp3CKKUvKsaBUBHt/zRwCL8qKA4ZWqBpb9IA9/4Y+9
Q9yiloeqvIvK//tYxAkAEOGBLrj2gAoeJSa3HvABtXpprOhNQDDRNJNNjAByBEB9LrKcnEM3L4+C
GDGEwWdJAyTMiXKJJprcCCASsOILACjhPFG6KFa2TdFbT6hNg5pCHcLMLYMMP9Sa2da/s1+F7GKP
IxHeSBJkmXyn9WrX//nS+gs3LiRcTZaCXq////+s3JOkRNU1klku2TsjbiDAAAa6Z34AF1U+m1Ik
QcrOytbMxHu2wE+XNGnMW7TA4Pj/ZziupS4o1uVbY1iEF5V57HU7YtxYkKS9qLZzKlvZ0fATyiev
VDe0aXUWbyWV7/bPiZWaVu61exXvqy3x9axv6zdWSx9yW1DvjNd1/tb5z//////+53u/3msturBr
td9ft9vtrtbbQAAM//tYxAcAEMEBV7j3gBHVIOKDjMABQ8b/HAoavs0nPbfeVNUd2q3uVACKDitJ
CrPUU0GYCdABiHeRTatqAUgDcTUwS4CfUXi3QZldrdmBgiGQmTiQg/itKFJ2hW8Jiywud4+t3ze4
t6USGDreNKMXSdy9raE+gxYPv6b19frWJLtW6uWpG9mCoNKPIRwQywUAgoBCRQCnuAc5qJS12pyS
RFJq0kmUeHS8SVBKfJRaZUnQhCMTnseutTCUfNBMJMUJi61euVmarXazPWtNXdWrfrn6zVacvfWZ
m02ZqtWre13pmbWtMz0zlrWy1a1WugrsuBQUEs/kFTTddb8fvM/LmOJvahEjMolYbGUGlUpuaVWS
ezK4aytHVqhqGQcBDOMK//tYxA6DzWlg6ASM08gAADSAAAAEAQwQdYZTJZYZGoaOTLDEhgTjCgsc
S0cjWZfZSNWtJsmpH/KTKGBCxLX+2OR3NaTVDVgoNBStakjTTE1JGwtE2LROLQJAokgmpIlVSJBq
qkxBTUUzLjEwMKqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqq
SFX_POPPER
base64 -d > public/sfx/speed.mp3 <<'SFX_SPEED'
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
R2qPSLGpOsRaN6S846H0+uszSj+gcj34r9H4h/CHHW4Kc3ne3Yp4cYeYGB6aGA2YeFOdApUCQkx6
7Dp8UgzPRp9SABRlMkbgV/MljQCKeLaxG1ntsaBkTYllJVLEBAzUn1R/LpKZnV2S+QUIUduy8BGI
bh6Gov+hCQ//ABIA971j+6tOmHp0ZLbsvMVI//tYxG2DTiTzGE5saMnAGSLB3Y0Z1V9Vbw/9KgEO
BbdiGwYBhKsjIZPDAICBIuiTJ8KE0HHBxZMhLIUICg1VrX4v8Pletl90d8opE1IiLXxm1rfsE3gZ
NmnbF0WcJdcsUL8S5hZjW1NiW+L9P6Z5Opooudn0ttXDyt+aPswQ3YYaFQ1INHTw3oJCtKfnLqrh
RSDI4KFo9cwK0RjxiaMPGk9evI/ZUhb8wbxRAIJDgkeH3Vc6jnnuRUn85FcJIMrSs3mm+aTIyI8r
SnrfJD5kH7tYJG3QkBHNV0+Ya+uBcYtEwxlUVwWe6WpYAAzz1VmHrFVAEFhD0RbAEMZfA00m6Axa
SAmtCpI1TLsRcYyaeoYob1QuSqqqKUcHAUDghg8Y//tYxIICTISBGqDwY4mgn+MIHYxxQQRngHhK
8f7Ix8u+2bJr0KCH+U4vp60ynGOUd+26hlTJX+0xITj+kfTbqjPVcMyF//L0wtcQwClUXeMeA4HU
SFTPNXkOWcYQEp86zFKSiTnLjBgQKjBQvGvaJNiNkt8pQeaXbllFKrKsa5FTUpcUhs2iUw6osNYu
n6CS3+Q6jR6JLVhFI3WtU9mYwpFFMjuzl5xjMhoHJBODBIpJN9dhf/pMQU1FMy4xMDCqqqqqqqqq
qqqqqoUFGnL+HHFmLROp5NwkkFElSVeGpYZdgI1L4aw1nw6qxmrWCqqxoyw1/L9jUvOiY2GAiDAQ
qgInWiV1jMBEwEBGFAQETVUmZSaUBQCAhQUBaqsaquoC//tYxKEDTUR/GE1kaMm3rOKEPIypUDH0
/9tV6qwCNWBCuUSXApPCmwY4V/JMQU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq//tYxLCDzZl/AgEYYcgAADSAAAAE
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
SFX_SPEED
base64 -d > public/sfx/tick.mp3 <<'SFX_TICK'
SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYwLjE2LjEwMAAAAAAAAAAAAAAA//tYwAAAAAAAAAAA
AAAAAAAAAAAASW5mbwAAAA8AAAAFAAAGwABVVVVVVVVVVVVVVVVVVVVVVVVVgICAgICAgICAgICA
gICAgICAgICqqqqqqqqqqqqqqqqqqqqqqqqqqtXV1dXV1dXV1dXV1dXV1dXV1dXV////////////
//////////////8AAAAATGF2YzYwLjMxAAAAAAAAAAAAAAAAJALAAAAAAAAABsBKfyxpAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//tYxAAADpBn
XvRmAAIRrCyrMQAAgAAAwP/Hc8HAYDTYBgMLT2CBBB9tevfve/0pSlKTt6UowYCADQGgHAJgfEcz
X3eXP85//ggCHwICAIAhBAEAQBD//8oc7//0FAQOQfB8Hw+UBAEAQDAPg+D4PgQEAQBAMA+D4Pg+
BAQBAEAwD4Pg+D4EBAEARRrAAAA4whKNhgPab+W+JlKEzo6bsWTylLjU8IzHKFzEWI3HOIaOaYIm
XEKivBZ4AvM0iiLl6QNxCUhyidKJqTpAhuiEIzxN6KlsUC8VjNmQkSFyj6QJ4orNV//9ZDVX/R/8
WUbGKSSS2XqZbV3SWgYnCbL//9d//8kD5kS//+1Vqp0siLDV2urAT9CgCmBQKkwSmDgt//tYxAkD
z/jdFh3VgAn1ryHAjRiZmUylnSDrmgRZmPwomFQEr4QeXcCCCax27n201ZV7qt0lJq02HUmSicbE
olDuD0AkA+MAIgAgJgRicvKLo5vZ1zqx39Q6a+uOp6iLe+qd8zrLql/8Tl8DDAJSgHd9Ot/K2Pvg
/tlf/Ua6GO4A/vDCVIOCqApPNS0YCmCTHXUGpAI+uUASi5QS36Qc/Hyu/xPyeSZbeorIzTH1MyFV
mqSqUyoYcYzWhN35hzO32D7yKxz7hJN4ki+12Tno7talLyt1pGHeqEVB7eIeCloUUWtZ8Mlv3JMY
rPqPMtjHyWprfMakrv+Sxa8Re37b/VXuM7bjl+zPTNKpUClROtd5lg006KTs+7BCm0064Zj1//tY
xA+D0OWJCgwkz8n1MGFAMxmQVreo0mqozbVZa6idNJpLxkr5MwWPwXph8WsMIo0hTXxRovUXQe2L
NQsieVSO4wMUQlin8tuQjN0iV0aOoYRHBEGBzRi8b3DMuqeHdWm2nJl0hCRrHoF90YpBUNKyeR1g
etBZj25UDfMqWKdNTtNgioxjZSQw88ZSWMBUrvvhmeoIIEJI3lYmhF9ZsHpc5qNQa36c1TTaCkSq
SC2grFkEhF9PDULPTvXGmCBTLQMJn6ZeAXHyCmOehh9wUxkJpmFJlvlHsb5OPWYarUEpCrmr5XdW
3JMn0l1zE0iovHbDz4jB4PuD/WomPW62KOEBoHlBG6sgs9LTJhOFtCiod9NJhRRJCLo6gpBMNN4D
//tYxBKD0J2NCAMUyAnYsKDAYZtBFEMyE0sBTcL3ooFmauLKeSLWmNfdssuIxMdRCyQQqgM/SICl
wdDFMTRhZLEWzdHI1S9CRtmp0aJVpKh/MNSxCn5Rl8w0/CkyEpQnqZCDiANPgi51W6ipeT59OvlL
3Gv056Lo2jZFu2ykbAEUOdwlLaOsiRa3SSZsYjOFdPcLNRpCztRtjit0FakpWkcBo4NEWORS2yRI
cYnrxV5upZkW1bhbHzNLSk7cOw+Lmkc0pi1Eu+ykds99qlKh5ikXOu8ON+41HMqzq6dYk6tiMOqk
Wb2x1bJx2gx2Coui8LlHI9rlE4kaWpJyKJqIpVMSS9VRxIkl3xwVcmkVJdkita2BgrURKG9zZ53N
nHY1//tYxBqBDtV2+AGIxMm2MFpUMw54TvjsdXNAK0afP+2HVW4clkz2JaxxKNagYKJJHZeO/zSN
w5GCVUdlWyUzm0clu1vOwlVPKPemr86zTuRUUaY4Ud+ISCK1QyZQScqhnEho6GJYyKTrjcJFx5Of
EpzW+NRsJApaCU0+b6NhI3K0iWglLXlS7O15vl81//Ulxuft5eTrROTIgxS0af/+jY2cqTij0SR6
JK5eTrWHfyb1DA3Ljk1kqH8NVQ//1jiQq7USCtVMQU1FMy4xMDBVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVV
SFX_TICK
base64 -d > public/sfx/timeout.mp3 <<'SFX_TIMEOUT'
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
3PQMqRlG5QwMwlmzXYJTMl85/PXdK5TK1hxGCrjxGCUiHaRzNOBHHGIKp9LRoZqZbkgi01JSQJ19
ULcfQie1BB3MZBghO20YnYSbG6QcjNnyXO15mZozkNT88gy58nM0uSPDQ7LsumOf0Akf/44SVpta
7RPOYp8gu7Y5PkNjzMs8ZCAg8o83aK2WKwOx//tYxLWDTi1fGi6YbYGqqSNEPgyh0T9dCY+WNDQ6
R58uORICxgaSVKaNtMHvXL2M3KScC56IvU9DPeqTpBBqFLhIi9hzW5nFhG45HtmrxnApp8OyplwY
47s9Xtt14hgRJUVf1HozZlP5EFewMEkvUzkXJaZFie6Xuw1JQgyTQlZnjYujDPMQY/N2qg+YjUi7
6dLu0ZrVHHvLdHKMycVaSbxMNmU/ju2Ntb3lRHLvYa95lbpZVS9qav2rUzG5Tt4ppoyMxF0O9DIx
me4vf1QFNPh/fsPttJkvEY9CUdBhVYOXFlAYahnnycuGZbnMmBSkhBpeUtIwhK7p2FkcMD0G0mau
ummlZAmTJVqdQkZIc85EOMKUQk+F2rk9d5gWnlqc//tYxM0CTXFRGiRwZQmgq+Ohsw2h+tV8b3h+
VALl5UYSMaFpEESaMlEJRYLLnZym3rKIk8PiYkUuYo2jTcnpHCztm7ZZHCS3bCsF1IJ3Oe79Kq2d
LZ/G5f5iksc9BnodhrOt22cLCpohc1JWCbBMrCRCymzZLRVmty49DVpsEyagqFTVykRIpTciK6k2
SyiIiaWarm2qQuQiIejcZGxjkTi0LBVT64MOBTF6RiwWCVlBJW4dVa0sai8EgUJrWSNKspIsAxZH
KJUajzUTUak2EmSwGTgodJ2kk0alCkspNFNCa9gAEgAl8jNNnb7lSSIigMDIJqqW3Jp4vNROOLMu
NRJGmlHxcXG7LOztuZTxeJEThRZls5xZRVxvyjRQo8y8//tYxOiDzyV/GAZsxookMGKAzZkR3Kd/
/lGnCSzLQWjRpxRcWzs7M//yjTijzE1JEQYSJEE0Nx2d43KmnZtxrxIFFChZBNS0TjTTLMu9YpVM
QU1FMy4xMDBVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//tYxOyA0iF7Dgwkz8ndsBqgEBlA
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
SFX_TIMEOUT
base64 -d > public/sfx/ui.mp3 <<'SFX_UI'
SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYwLjE2LjEwMAAAAAAAAAAAAAAA//tYwAAAAAAAAAAA
AAAAAAAAAAAASW5mbwAAAA8AAAADAAAEgACAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA
gIDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMD/////////////////////////////
//////////////8AAAAATGF2YzYwLjMxAAAAAAAAAAAAAAAAJAaRAAAAAAAABIATpvIuAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//tYxAAAC9gt
X1THgBJ3q/A/JPACgAAAAAAA2cmlO1s7EgSBIBoDQRCYlBMNQIYSxUAMH+J4flHCQEAxB8EAQBA4
UOZQHwfD6gTB8H38T8uD70/4Pg+///gg7KAh+oB///BMHwfB8PggCAIAgkHwfB/BAEIiEACMBIni
ERbdJZLJZRwBqAY6cJJTiApAvI0OhWMrlTdsK+yONEixFQvBHQFUV+CzrjTkpd73XVb5UZKVLBwS
WI/aoMN41XmgxfFeMU7EqlaopKvou62/fPs1xvucOJCfvW6CzQ3usaly9x/n5ri1sfvo0Ku8MseJ
Z/nFt1hWhW1/vFcW3/n/f/9G2Ht7qDX7+N//5giEeAQrf/4UcgFMyABAAGf7XsHQi6qp//tYxAcA
ED0fN5yKAAmtrWGUHI2qIcgtNHSFroGIJgaqSCK4GFxmSIomRNE8bKSdFaReMWSWipNJIxZJZiXU
ZiaqSdHaTJdZM1UmkXnMTXRai1ReNlJK0S6TJOsoydki8Xi8bGSLVJJItq6KKlI1ostG6vWXUSZI
JBQUKyG8O4db/igpN2OXDopAAAmswhInwvtBs09xfk1YhTkfwPWggTLoK7d+GJfZ1vHLe8ct8u2b
UzXs5VcLQUmY/a9iwcBRy2DGXGsAo5ZGrWlSpMFJrBSw1hUjqyksNeGsKGsFbHS8+bE3nsbFtSNS
9VI/WRv9rAwF5KpMQU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq//tY
xBWDwAABpAAAACAAADSAAAAEqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
SFX_UI
base64 -d > public/sfx/whoosh.mp3 <<'SFX_WHOOSH'
SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYwLjE2LjEwMAAAAAAAAAAAAAAA//tYwAAAAAAAAAAA
AAAAAAAAAAAASW5mbwAAAA8AAAAHAAAJAABAQEBAQEBAQEBAQEBAQGBgYGBgYGBgYGBgYGBggICA
gICAgICAgICAgICgoKCgoKCgoKCgoKCgoKDAwMDAwMDAwMDAwMDAwODg4ODg4ODg4ODg4ODg////
//////////////8AAAAATGF2YzYwLjMxAAAAAAAAAAAAAAAAJALlAAAAAAAACQD1hE52AAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//tYxAAADnB9
QFSUgAIiHapXHvAAAAG4Za6NGjFYrAAAADAYJMnqgrJ3qCgEAQDBIToxWKxWK0aOcIQhD/+c5znO
e+c9qCiBg5E4Pg+CH+74nB8HwQBAEAQBMHwffxA74IHHf/+CBykHwffcCAIf+AwfB8Hw+CAIAgCC
QfB8H4wEAQdLg+fxAckAAAE4Rcxsp5hDAqYh4EkVapL6ZAdZPQE4PoXI9j8V4PoLXKh8UvRkltBt
gWzTON3FeHw3NTa/Vhf2GHTGHKVo06a2J1DP5geNbPI42iwM+sOHH8ek2mqLA3GrHibvnd9fO/NX
e6Yx9ee8nh13rUHTDjWLUCCy5O5AmAQcMkRK3/DaKPNPCAqYiRQCJAqoxiQwjFh+dsnB//tYxAeA
EJlxb5zEgDIPqK2oxI7hIooWLeOSQejwCMBQUyOUq5jfUEDZqtyKZtMN81Rh5ISVBAu25fkjl2m9
9oM68kGRXlCd/zlpu5qN43GqxcpFApGEILXbp3NR2T9XrextL5H3sZfyy556uc/CFvrJvSPI/F7C
5AxcJ1Gadb47D/MhJkHwfHWfu0tAAglxTCYDw90wOjAdRJKK+hZYToIhn1lR8YNmB2uCuN08YPDA
rmDohmb6cVpHvqh5B5qvkyRkZ+VEKNtUnnqN6i9sJR97BSAeJBQwvbSO3MvSJLhNDbG0jYYayZC3
TaRhibalv35pTNzYlbNq2hu5oFMjktObgZPYCt85GST8eEAMovQAAAAAColodg5MiuX2z5YR//tY
xAiBj/1zbUYYeIoOn2xE9hqbkE7xWZC5IOi4ug2NnxCOSeVD4elIvKY+mRutZHGI/KxUK50oLxki
eqUIChyIXx9okBzwntHnkpb5plpE2jC1HNpqo2VbtQITj25tohViLctKXkTWyQvz5/C8rC4CDaI2
1yPV0nWp58pXegkczr24LsCZa35vGeQ5HHySViLGmIJC0A6CBGgW01ZSDEqQ5VHyc5VmioS2h2BB
0dRYPIamJ9Ccm716HKpBjJQTMuqUWpIz66x4wWGUb6BAi9bK4nSaeBw7mjXiMuZnYJadXytLJXrt
Woxl+fsUXJIrwkVKpxMTg3x6EJKJeu9kl5K7f881+lW6AACOZxLyEn+Zo550UuYYmw1i+F9OEkox
//tYxAwDkLFxXEekdtoKnSpI9JrBBbqoINSkEoR4SklTEp52EsShQ0yWREOTEijqDwTLCEyGijQO
gZB5niFKm2bFXLNNDRoTKKoZNNLaqnVKJrTQsrT7WJIZxjgoFM+1SeRhTMZqTDoRLnIyx1aseUOs
1kl6Tdn1Xly8v//Ln0Rt7nAzCmLGXlcE+KQi0eCbEBVQLBD10F8ZaLNMLkXoCCbxRqcvJjkeT1tL
qly8rA2C/JGHCVsUhITCMEBCNNksigYgiiAaJBS0iVgUjmQbOQR31zlGrkSBUDEn7ZbXJVuvXbm+
vw9dtYkmGenbHLmqbOr3rwYaCTlpmDtc+/29r+uFupZFVYAAALmLnqMYeg1Ajo3S+H6/DNKwNMP8
BZIQ//tYxA0BjxUBTsekdInwGGiM9JpZNwdZfC5SBKi6HW6epRzLE9RhOQqjDINWWWBRGZQk0VqF
L8JnG5PwkELGzK0QBMPWMhgFW4KtmcZm4Q5kuxlSP2LSkrTKerUkYlFLAsivi57u0ud6XGMNqW/H
03//0LAGDK0SgA5HMLeiAJcJwvZtiRB0j7OofYaJNwrhSi9naSEdJtMxFICoQEoGkxE4yAwPhUCQ
VHSZlyMQqRjEEVVbXyaIjcwhuKMJFU1PqBOKeYNI3W4d/eTgo1HAEGhMFlGTxvx/zIfHOO/ZSQ3+
bsdPTLV7Nn85b+k9317SAAABglYQ4z+KM/kJMIfojgu4+RmgOQb44TXSZciwFAbhOBuTVRUOAPHr
iGTjtddx//tYxBgDjnSjPmew0MHDFecM9hnZcgw1PEbq4msLbwug2GKNSukyNSJQoaRiIiaM31rq
GA4MWQcMPKQ0FSSSYRMp0vnSsq1x0fChUiWAR54Kh5o1AE/aU3gqDS7CXBwlubQMRQIMsYyxHGoc
QnJJWxZLASDSHVlCIoE41Pi4nJoqPzTmIi4rZQok8jiVwmcgxHFlFybkfoUtOLamjHNyTOpzaVNZ
82+CschwjVEn0RaQM0FpLHPvp3m4pXLDVjKBv1K/9udcl92OVaZVVZqczBqF3XiR6AiTUcvy0p+m
VO+oCsUtUPiS4lOAbI7rSkAEPyYRnrWaHIRhKEotXOTJ+I6MlzzLkSKubMzV4cSJAwVRpHCRIlTH
I921q798reai//tYxCsDzkjFKgwwzwG1r18AYI+BISxKInFgK551AiKh0Syo129R5zQZcVCQNN1P
+sFM18o04sSKAyj4LOEiRB6F5snHWqnlkgUtRI8aDCwwMUOImLRp8xvLbMUdaJ1onLIlqJF5Rov+
aEZMyZqgoBDOJAgQ4DDXZahk1Jqawy4a1WNYYkMh9JlJo1JgYwoK4lrmUprD+GuscSGcZpSSTEFN
RTMuMTAwqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqq
SFX_WHOOSH
base64 -d > public/sfx/win.mp3 <<'SFX_WIN'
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
x/cWrXUz9zVN+vbE0x4aBkZi5HYZdQ8kFAKjGtQ7ym5RDtNKYzJpesXF0GZNebVrsMwmCmJPs01s
i8l7FAU9GJPg3JvkyI7LpI0NrQQ55nNd6adNuL8zMQG5WEo/MEp7ClWa9qx0wl15gvx1epZczQhu
F8iw6Wakdp/rP/2Nf4Z7SrqjqlMS2LquZQQ/O6xGDXWqcWBYFNK3XIaLAFdJDMqYK90wlWha6xcl
L1Klt2to0zkHPQsHBIwtH9pr//tYxBkDDozZGCww2EFcFiPMxJqI5PQm6W8XFNQY/Usa9Cp+VPnq
4BZNtjB2ZnBn7y4nYnPYG6rljTFmxgmc2SrdgKnYuV/l4/yXVsNAU7A17ux733X9AATaWE6hNunx
khmNiSvPTAfgElkeApiAUO46rDUtmK4lGYCj5ccRYZQuVVBgjAySojrEavZI2lj/Yzf0aBms5f/3
NtVZ8ajllg7wmgyyRr/6fO3fed/9igAGyzC2FuMpclxcZS/EuE9FJP46kWBlPBdIssLCW05AEoNK
EX1GnaIa0Ik6WAW5WKpuWnQcQdUZiYTlMmArnIhFJCKtWJphUSkT6QE4ChwCXUKWsAjqnv+VGI1f
np39R7Dv/+2HZbjCvKdUHkXEnxsm//tYxDiDTMii/kekeBGplZDE/BrJgjTmRZwE2FxFeGiSBDFe
1L6cS5kluJ6TEkBLyGjiG6IsMsdhmJFDiWhIi1IXMOLJFEqCEowBG9QBY7BG3cxxXSguHIvYr1Js
+NmnZ2Z/iREGEiAIso8wMDBKIlVXTbtNTEFNRTMuMTAwVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
SFX_WIN
base64 -d > public/sfx/x.mp3 <<'SFX_X'
SUQzBAAAAAAAI1RTU0UAAAAPAAADTGF2ZjYwLjE2LjEwMAAAAAAAAAAAAAAA//tYwAAAAAAAAAAA
AAAAAAAAAAAASW5mbwAAAA8AAAAFAAAGwABVVVVVVVVVVVVVVVVVVVVVVVVVgICAgICAgICAgICA
gICAgICAgICqqqqqqqqqqqqqqqqqqqqqqqqqqtXV1dXV1dXV1dXV1dXV1dXV1dXV////////////
//////////////8AAAAATGF2YzYwLjMxAAAAAAAAAAAAAAAAJATZAAAAAAAABsDLVZphAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA//tYxAAADvgD
f7QAgDoMq6k3OTAAjZABK9u1tt1AAZWACPDx36/3xw/oYAAAAIf/h4YAAAAAB4eHh4YAAAAAB4eH
h6QAAAAQHh//r///zDw8MAAAAAA8PDw8MAAAAAA8PDw8MAAAAAA8PDw9IAAAAIDw8PD0gAAAAgPD
w8foAAAD2w8Pf+AAZ/xx//4gAAAAAAAUDAYCgUBgIAYBAqEVKnKmbxjo3mT3lNgExeQCU/IcTAgq
PjiVlpravmoxWBiiBmGZSwwNkjlESbbGaWQ0QF/xlieKTJjp//L04yRRSX//5y5ilONMf//9KZIz
FJRkixil////0l0VJJLRRSSSWiY///UDQlCQNCUJA0JQkDQANdKBVjNa/lSBUAQwFQIg//tYxAgA
T9BzHt3uAAIoj6bxnmznEB8YBYIBg6hMGFaFYLB/mGQLqY2gaRux7iGsW4mbI5V5uDGmU26bCP5i
oGhwJp6S3rK9bwzw/C//M8ua1r+Ya3zLDlu7Vqm0lAsaAwIsGCYTxjJxRUmCiVICGTDCXvWsNir3
iR5tkac6Iv0+tj6wSmAAJ+uog1AEkiQRmEA3MBrGgjkYcVxgAAgYZmEA8Ig2YnCZjpRGjxkcxgBs
xRnM4KENowmZTaSExouMACw4nMCBjTeI9IjPPhTTqY0hXN/FTVlolSwhuM7GTDCYwAPGiswgCR3W
szSfrQhnbRHFYOuRuLnsTeCHXnhyhtVPRyBk5ZXr/8Yknw/tAAAAAoLtsAGmRFylPqAswYum//tY
xAkCEAi1LazwbQopoaLAPo1pCiEuwFBCIctACqjQhCgWMFhky0rzV64CGkaG6J+h0G7cQZuoZqdO
G1FMaGLh9G6kXPMnC4w4FzDoaCwPij9PrH5DGrvBS/s5NSFBXWVc/467odcoaHUa3uyQPNrZpwt2
uV5/8Pn3h+1x+6zZP4UIMaZ5rrK8AMmAAFjABMHRMHheMokfNEiVM1KNOZJaOMkBNci4NWWMMzh+
N+58M23hMumYM6AdMnyrMhxNEIUGFwCGAgCCEBVRzdoK3TeNGp76IpHFr01MrXvnkF7ys5NkZGlp
9JTmn9Y+WNqe+jbnP8XocILgHdRuaerGs8Xz5s0a40SjCl3Od6bicBM7QJBYzW7NTMOvct0FBIxY
//tYxAkDT9BrFiDzbIocKGIAbg4ZXTCygOn1YzVrTd5jN8QjAhYwklGnk2myO9qDpb48eCM0owY/
mdjxpSAZwTAIsTvW/FKfdi7u/jf0ua1Dh3Sx7vsgjUTNuvTE3fAtMTYyWgvBa1ClkblnZckIPNUe
P/bSWBqmj4uHAIVj5TQDs3zWbOPT5TnXlMiSBWlDABKgoMjgM3FbTTqPNsB8ySABoMs2ssqaKXtT
7MPD0xoEUZTFhPJkCYlAQQCWbRepz8s8Z4KGtMiZSaNVIGK2ILrAwmltB9sKCNodnKBSy7NVI44x
auyoDJnJajFwjzpTKKPMjN2s3MFB0TKmQMyA1UimCgalJ8WjGoUif/kLl/CXxR10uTOYwZHLmQRR
Yuiw//tYxAuDzeFe/gDgbwgAADSAAAAE6CZRarVJ7lt+XCemISuP0l/XaokEK9hVCkzfG6ufrGVd
v8mNfpfGqrBQVGzv//sTM4CTGtWNVJmJj9SjLAKiYxq6lGMKrFSY1UgywVSTaECi+NhTDf/5pUxB
TUUzLjEwMKqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq
qqqqqqqq
SFX_X

# ------------------------------------------------------------
# 7. Automated unit & integration tests
# ------------------------------------------------------------

info "[7/9] Creating automated test suite..."

cat > tests.js <<'TESTS'
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const { io: connect } = require("socket.io-client");

const XO = require("./public/engine.js");
const Speed = require("./public/speed.js");
const Database = require("./database.js");
const { server, io } = require("./server.js");

test("Initial board is empty", () => {
  const game = XO.createGame();
  assert.equal(game.board.length, 9);
  assert.ok(game.board.every(v => v === ""));
  assert.equal(game.turn, "X");
  assert.equal(game.result, null);
});

test("All eight winning patterns work", () => {
  for (const pattern of XO.LINES) {
    for (const symbol of ["X", "O"]) {
      const board = Array(9).fill("");
      pattern.forEach(i => { board[i] = symbol; });
      const result = XO.winner(board);
      assert.equal(result.winner, symbol);
      assert.deepEqual(result.line, pattern);
    }
  }
});

test("Draw detection works", () => {
  const board = ["X", "O", "X", "X", "O", "O", "O", "X", "X"];
  assert.equal(XO.winner(board).winner, "D");
});

test("Invalid moves are rejected", () => {
  const game = XO.createGame();
  for (const index of [-1, 9, 20, 1.25, null, "2"]) {
    assert.equal(XO.move(game, "X", index), false);
  }
  assert.equal(XO.move(game, "O", 0), false);
  assert.equal(XO.move(game, "X", 0), true);
  assert.equal(XO.move(game, "X", 1), false);
  assert.equal(XO.move(game, "O", 0), false);
});

test("Winner score increases once only", () => {
  const game = XO.createGame();
  for (const index of [0, 3, 1, 4, 2]) {
    assert.equal(XO.move(game, game.turn, index), true);
  }
  assert.equal(game.result.winner, "X");
  assert.equal(game.scores.X, 1);
  assert.equal(XO.move(game, "O", 5), false);
  assert.equal(game.scores.X, 1);
});

test("Next round preserves scores", () => {
  const game = XO.createGame();
  game.scores.X = 3;
  XO.nextRound(game, true);
  assert.equal(game.round, 2);
  assert.equal(game.turn, "O");
  assert.equal(game.scores.X, 3);
  assert.ok(game.board.every(v => !v));
});

test("AI takes immediate winning move & blocks opponent", () => {
  const winBoard = ["O", "O", "", "X", "X", "", "X", "", ""];
  assert.equal(XO.computerMove(winBoard, "hard"), 2);
  assert.equal(XO.computerMove(winBoard, "medium"), 2);

  const blockBoard = ["X", "X", "", "", "O", "", "", "", ""];
  assert.equal(XO.computerMove(blockBoard, "hard"), 2);
  assert.equal(XO.computerMove(blockBoard, "medium"), 2);
});

test("AI does not mutate original board", () => {
  const board = ["X", "", "", "", "", "", "", "", ""];
  const previous = [...board];
  const result = XO.computerMove(board, "hard");
  assert.equal(result, 4);
  assert.deepEqual(board, previous);
});

test("Speed: average time determines winner (X and O)", () => {
  const seq = [0, 1, 2, 4, 3, 5, 7, 6, 8];

  const g1 = XO.createGame();
  Speed.start(g1, 0);
  let t1 = 0;
  for (const idx of seq) {
    const p = g1.turn;
    t1 += p === "X" ? 1000 : 2000;
    assert.equal(Speed.move(XO, g1, p, idx, t1).accepted, true);
  }
  assert.equal(g1.result.reason, "speed");
  assert.equal(g1.result.winner, "X");
  assert.equal(g1.scores.X, 1);
  assert.equal(g1.scores.D, 0);

  const g2 = XO.createGame();
  Speed.start(g2, 0);
  let t2 = 0;
  for (const idx of seq) {
    const p = g2.turn;
    t2 += p === "X" ? 2200 : 1100;
    Speed.move(XO, g2, p, idx, t2);
  }
  assert.equal(g2.result.winner, "O");
  assert.equal(g2.result.reason, "speed");
});

test("Classic victory has priority over speed", () => {
  const game = XO.createGame();
  Speed.start(game, 0);
  let now = 0;
  for (const index of [0, 3, 1, 4, 2]) {
    const p = game.turn;
    now += p === "X" ? 4000 : 100;
    Speed.move(XO, game, p, index, now);
  }
  assert.equal(game.result.winner, "X");
  assert.equal(game.result.reason, "classic");
});

test("Timeout awards opponent once and blocks late moves", () => {
  const g1 = XO.createGame();
  Speed.start(g1, 100);
  assert.equal(Speed.timeout(g1, 15099), false);
  assert.equal(Speed.timeout(g1, 15100), true);
  assert.equal(g1.result.winner, "O");
  assert.equal(g1.result.reason, "timeout");
  assert.equal(Speed.timeout(g1, 20000), false);
  assert.equal(g1.scores.O, 1);

  const g2 = XO.createGame();
  Speed.start(g2, 0);
  const decision = Speed.move(XO, g2, "X", 0, 16000);
  assert.equal(decision.accepted, false);
  assert.equal(g2.result.winner, "O");
  assert.equal(g2.board[0], "");
});

test("Exact speed tie and unequal move counts resolve cleanly", () => {
  const game = XO.createGame();
  Speed.start(game, 0);
  let now = 0;
  for (const index of [0, 1, 2, 4, 3, 5, 7, 6, 8]) {
    now += 1000;
    Speed.move(XO, game, game.turn, index, now);
  }
  assert.equal(game.result.winner, "X");
  assert.equal(game.result.method, "first-fastest");

  const decision = Speed.compare({
    X: [1500, 1500, 1500, 1500, 1500],
    O: [1600, 1600, 1600, 1600],
    history: []
  });
  assert.equal(decision.winner, "X");
});

test("Database prevents duplicate match records", () => {
  const game = XO.createGame();
  Speed.start(game, 0);
  Speed.timeout(game, 16000);
  const first = Database.save("database-test-match", game);
  const second = Database.save("database-test-match", game);
  assert.equal(first.changes, 1);
  assert.equal(second.changes, 0);
  assert.equal(Database.health(), true);
});

test("Required frontend assets exist", () => {
  for (const asset of [
    "public/index.html",
    "public/game.js",
    "public/style.css",
    "public/engine.js",
    "public/speed.js",
    "public/speed-ui.js",
    "node_modules/lottie-web/build/player/lottie_light.min.js"
  ]) {
    assert.ok(fs.existsSync(asset), "Missing asset: " + asset);
  }
});

function waitFor(socket, event) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      socket.off(event, handler);
      reject(new Error("Timeout: " + event));
    }, 4000);
    function handler(data) {
      clearTimeout(timer);
      resolve(data);
    }
    socket.once(event, handler);
  });
}

function sendMove(socket, code, round, index) {
  return new Promise((resolve, reject) => {
    socket.timeout(3000).emit("move", { code, round, index }, (error, response) => {
      if (error) reject(error);
      else resolve(response.ok);
    });
  });
}

test("Two online players can complete a match and rematch", async t => {
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const address = "http://127.0.0.1:" + server.address().port;

  const a = connect(address, { autoConnect: false, reconnection: false });
  const b = connect(address, { autoConnect: false, reconnection: false });

  t.after(async () => {
    a.disconnect();
    b.disconnect();
    await new Promise(resolve => io.close(resolve));
  });

  const connections = Promise.all([waitFor(a, "connect"), waitFor(b, "connect")]);
  a.connect();
  b.connect();
  await connections;

  const assignedA = waitFor(a, "assigned");
  a.emit("create");
  const host = await assignedA;
  assert.equal(host.symbol, "X");
  assert.match(host.code, /^[A-F0-9]{8}$/);

  const assignedB = waitFor(b, "assigned");
  b.emit("join", host.code);
  const friend = await assignedB;
  assert.equal(friend.symbol, "O");

  assert.equal(await sendMove(b, host.code, 1, 0), false);
  assert.equal(await sendMove(a, host.code, 1, 0), true);
  assert.equal(await sendMove(b, host.code, 1, 0), false);
  assert.equal(await sendMove(b, host.code, 1, 3), true);
  assert.equal(await sendMove(a, host.code, 1, 1), true);
  assert.equal(await sendMove(b, host.code, 1, 4), true);

  const finalState = waitFor(a, "state");
  assert.equal(await sendMove(a, host.code, 1, 2), true);
  const state = await finalState;
  assert.equal(state.game.result.winner, "X");
  assert.equal(state.game.result.reason, "classic");
  assert.equal(state.game.scores.X, 1);

  const firstVote = waitFor(a, "state");
  a.emit("rematch", { code: host.code, round: 1 });
  assert.equal((await firstVote).rematch.length, 1);

  const nextRound = waitFor(a, "state");
  b.emit("rematch", { code: host.code, round: 1 });
  const next = await nextRound;
  assert.equal(next.game.round, 2);
  assert.equal(next.game.turn, "O");
  assert.equal(next.game.result, null);

  const closed = waitFor(a, "closed");
  b.emit("leave");
  assert.equal((await closed).code, host.code);

  assert.equal((await fetch(address + "/health")).status, 200);
  assert.equal((await fetch(address + "/stats")).status, 200);
  assert.equal((await fetch(address + "/lottie.js")).status, 200);
});
TESTS

# ------------------------------------------------------------
# 8. Docker, Compose, Caddy & README
# ------------------------------------------------------------

info "[8/9] Creating Docker, Compose, and Caddy configs..."

cat > Dockerfile <<'DOCKER'
FROM node:24-alpine

WORKDIR /app

COPY package.json package-lock.json ./

RUN npm ci --omit=dev --ignore-scripts

COPY server.js database.js backup.js tests.js ./
COPY public ./public

RUN node --check server.js \
    && node --check database.js \
    && node --check backup.js \
    && node --check public/engine.js \
    && node --check public/speed.js \
    && node --check public/speed-ui.js \
    && node --check public/game.js \
    && node --check tests.js

RUN DB_PATH=:memory: npm test

RUN mkdir -p /data /backups \
    && chown -R node:node /data /backups

ENV NODE_ENV=production
ENV PORT=3000

USER node
EXPOSE 3000

HEALTHCHECK --interval=20s --timeout=5s --start-period=15s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:3000/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "server.js"]
DOCKER

cat > compose.yaml <<'COMPOSE'
name: xo-arena-pro

services:
  game:
    image: xo-arena-pro:local
    build:
      context: .
      dockerfile: Dockerfile
    restart: unless-stopped
    init: true
    environment:
      NODE_ENV: production
      PORT: 3000
      DB_PATH: /data/arena.db
    ports:
      - "${BIND_ADDRESS:-127.0.0.1}:${HOST_PORT:-8090}:3000"
    volumes:
      - arena_data:/data
    read_only: true
    tmpfs:
      - /tmp
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    mem_limit: 512m
    cpus: "1.00"
    pids_limit: 128
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

  backup:
    image: xo-arena-pro:local
    restart: unless-stopped
    init: true
    command: ["node", "backup.js"]
    depends_on:
      game:
        condition: service_healthy
    volumes:
      - arena_data:/data
      - arena_backups:/backups
    read_only: true
    tmpfs:
      - /tmp
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    mem_limit: 256m
    cpus: "0.25"
    healthcheck:
      disable: true
    logging:
      driver: json-file
      options:
        max-size: "5m"
        max-file: "3"

volumes:
  arena_data:
  arena_backups:
COMPOSE

cat > .env <<ENVFILE
HOST_PORT=$PORT
BIND_ADDRESS=$BIND_ADDRESS
ENVFILE

cat > .dockerignore <<'IGNORE'
.git
.env
node_modules
*.db
*.db-shm
*.db-wal
*.log
*.zip
README.md
Caddyfile.example
IGNORE

cat > Caddyfile.example <<CADDY
game.yourdomain.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:$PORT
    header {
        X-Content-Type-Options nosniff
        Referrer-Policy no-referrer
        X-Frame-Options DENY
    }
}
CADDY

cat > README.md <<README
# XO Arena Pro — Neon Speed Clash

Unified multiplayer Tic Tac Toe with 15-second turn clock, speed average tie-breaker,
Minimax AI, Pass & Play, Lottie animations, confetti, Web Audio SFX, SQLite stats,
and automated daily verified backups.

## Manage
- Start / Rebuild: \`docker compose up -d --build\`
- Stop: \`docker compose down\`
- Logs: \`docker compose logs -f\`
- Tests: \`docker compose run --rm -e DB_PATH=:memory: game npm test\`

## Endpoints (local)
- Game: http://127.0.0.1:$PORT
- Stats: http://127.0.0.1:$PORT/stats
- Health: http://127.0.0.1:$PORT/health
README

# ------------------------------------------------------------
# 9. Lockfile, build, tests, launch & health verification
# ------------------------------------------------------------

info "[9/9] Generating lockfile, running tests, and starting containers..."

docker run --rm \
    --user "$(id -u):$(id -g)" \
    -e HOME=/tmp \
    -e npm_config_cache=/tmp/npm-cache \
    -v "$PWD:/work" \
    -w /work \
    node:24-alpine \
    npm install \
        --package-lock-only \
        --ignore-scripts \
        --no-audit \
        --no-fund

docker compose config -q
docker compose --progress plain build game
docker compose up -d

info "Waiting for server health check..."
OK=0
for _ in $(seq 1 40); do
    if docker compose exec -T game \
        node -e "fetch('http://127.0.0.1:3000/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" \
        >/dev/null 2>&1
    then
        OK=1
        break
    fi
    sleep 2
done

if [[ "$OK" != "1" ]]; then
    docker compose logs --tail=80
    fail "Server health check failed."
fi

ZIP_FILE="${APP_DIR%/}.zip"
python3 - "$PWD" "$ZIP_FILE" <<'PYTHON'
import sys
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(sys.argv[1]).resolve()
archive = Path(sys.argv[2]).expanduser().resolve()

with ZipFile(archive, "w", compression=ZIP_DEFLATED) as out:
    for file in sorted(root.rglob("*")):
        if not file.is_file() or file.is_symlink():
            continue
        rel = file.relative_to(root)
        if any(p in ("node_modules", ".git") for p in rel.parts):
            continue
        if file.suffix in (".db", ".log", ".zip"):
            continue
        out.write(file, Path("xo-arena-pro") / rel)
print("ZIP backup created:", archive)
PYTHON

echo
echo "=============================================="
echo "      XO ARENA PRO IS LIVE & VERIFIED"
echo "=============================================="
echo "Project : $APP_DIR"
echo "ZIP     : $ZIP_FILE"
echo "Game    : http://$BIND_ADDRESS:$PORT"
echo "Stats   : http://$BIND_ADDRESS:$PORT/stats"
echo "Health  : http://$BIND_ADDRESS:$PORT/health"
echo "=============================================="
docker compose ps
success "XO Arena Pro deployment complete!"
