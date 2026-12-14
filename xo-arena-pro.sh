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
  ["/game.js", ["game.js", "text/javascript; charset=utf-8"]]
]);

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
      "Cache-Control": "no-cache"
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
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
  <meta name="theme-color" content="#080a18">
  <meta name="description" content="Play XO Arena Pro Speed Clash with friends, online players or AI.">
  <title>XO Arena Pro — Speed Clash</title>
  <link rel="stylesheet" href="/style.css">
  <script defer src="/engine.js"></script>
  <script defer src="/socket.io/socket.io.js"></script>
  <script defer src="/lottie.js"></script>
  <script defer src="/speed.js"></script>
  <script defer src="/speed-ui.js"></script>
  <script defer src="/game.js"></script>
</head>
<body>
  <div class="background" aria-hidden="true">
    <div class="aurora a1"></div>
    <div class="aurora a2"></div>
    <div class="grid"></div>
    <div id="stars"></div>
  </div>

  <canvas id="confetti"></canvas>

  <main class="app">
    <header>
      <div class="brand">
        <div class="brand-logo">
          <span class="cyan">X</span>
          <span class="pink">O</span>
        </div>
        <div>
          <h1>ARENA</h1>
          <small>SPEED CLASH</small>
        </div>
      </div>

      <div class="header-actions">
        <div class="network">
          <span id="networkDot"></span>
          <small id="networkText">Connecting</small>
        </div>

        <button id="sound" class="icon-btn" aria-label="Toggle sound" aria-pressed="true">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">
            <path d="M11 5 6 9H3v6h3l5 4z"/>
            <g id="soundWaves">
              <path d="M15 9a4 4 0 0 1 0 6"/>
              <path d="M18 6a8 8 0 0 1 0 12"/>
            </g>
            <path id="mutedIcon" hidden d="m16 9 6 6m0-6-6 6"/>
          </svg>
        </button>
      </div>
    </header>

    <!-- HOME SCREEN -->
    <section id="home" class="screen">
      <div class="hero">
        <div class="hero-copy">
          <div class="eyebrow">THE CLASSIC. REIMAGINED.</div>
          <h2>YOUR<br><span>MOVE.</span></h2>
          <p>Make a line. Or beat the clock.</p>
        </div>

        <svg class="hero-art" viewBox="0 0 230 190" aria-hidden="true">
          <defs>
            <linearGradient id="ice" x1="0" y1="0" x2="1" y2="1">
              <stop stop-color="#ddffff"/>
              <stop offset=".35" stop-color="#54ffef"/>
              <stop offset="1" stop-color="#0aa8c1"/>
            </linearGradient>
            <linearGradient id="rose" x1="0" y1="0" x2="1" y2="1">
              <stop stop-color="#ffe4f5"/>
              <stop offset=".4" stop-color="#ff71bd"/>
              <stop offset="1" stop-color="#c91f74"/>
            </linearGradient>
          </defs>
          <ellipse cx="120" cy="156" rx="96" ry="19" fill="#080b22" opacity=".65"/>
          <ellipse cx="120" cy="154" rx="80" ry="15" fill="none" stroke="#ad7aff" opacity=".35"/>
          <g class="floating-x">
            <g transform="translate(78 80) rotate(-16)">
              <path d="M-32 -30L32 34M32 -30L-32 34" fill="none" stroke="#11677f" stroke-width="25" stroke-linecap="round" transform="translate(1 8)"/>
              <path d="M-32 -32L32 32M32 -32L-32 32" fill="none" stroke="url(#ice)" stroke-width="25" stroke-linecap="round"/>
              <path d="M-32 -37L-6 -11M32 -37L7 -12" fill="none" stroke="white" opacity=".55" stroke-width="4" stroke-linecap="round"/>
            </g>
          </g>
          <g class="floating-o">
            <g transform="translate(161 108) rotate(16)">
              <circle cy="8" r="36" fill="none" stroke="#972452" stroke-width="23"/>
              <circle r="36" fill="none" stroke="url(#rose)" stroke-width="23"/>
              <path d="M-33 -18A38 38 0 0 1 19 -33" fill="none" stroke="#fff0f9" opacity=".75" stroke-width="4" stroke-linecap="round"/>
            </g>
          </g>
          <g fill="#ffffff">
            <path d="M163 14l3 9 9 3-9 3-3 9-3-9-9-3 9-3z"/>
            <path d="M25 117l2 6 6 2-6 2-2 6-2-6-6-2 6-2z"/>
            <circle cx="202" cy="57" r="2"/>
            <circle cx="117" cy="22" r="2"/>
          </g>
        </svg>
      </div>

      <div class="platform-stats">
        <div>
          <strong id="activeUsers">--</strong>
          <small>CONNECTED</small>
        </div>
        <div>
          <strong id="totalMatches">--</strong>
          <small>MATCHES</small>
        </div>
        <div>
          <strong id="totalSpeed">--</strong>
          <small>SPEED WINS</small>
        </div>
      </div>

      <div class="section-label">
        <span>ONLINE ARENA</span>
        <span class="live-label">LIVE</span>
      </div>

      <button id="quick" class="primary quick">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8">
          <circle cx="12" cy="12" r="10"/>
          <path d="M2 12h20M12 2a15 15 0 0 1 0 20a15 15 0 0 1 0-20"/>
        </svg>
        <span>
          <strong>Play Online</strong>
          <small>Find a random opponent</small>
        </span>
        <b>→</b>
      </button>

      <div class="room-buttons">
        <button id="create" class="secondary">
          <span class="cyan">＋</span>
          Create Room
        </button>
        <button id="joinToggle" class="secondary">
          <span class="pink">↗</span>
          Join Room
        </button>
      </div>

      <form id="joinForm" hidden>
        <input id="roomInput" autocomplete="off" placeholder="ROOM CODE" maxlength="8" aria-label="Room code" required>
        <button type="submit">JOIN</button>
      </form>

      <div class="section-label">
        <span>PLAY OFFLINE</span>
      </div>

      <button id="ai" class="option">
        <span class="option-icon">AI</span>
        <span>
          <strong>Play with AI</strong>
          <small>Challenge the computer</small>
        </span>
        <b>›</b>
      </button>

      <button id="local" class="option">
        <span class="option-icon friend">2P</span>
        <span>
          <strong>Pass &amp; Play</strong>
          <small>Two players on one device</small>
        </span>
        <b>›</b>
      </button>
    </section>

    <!-- GAME SCREEN -->
    <section id="match" class="screen" hidden>
      <div class="match-header">
        <button id="back" class="icon-btn" aria-label="Return home">←</button>
        <div>
          <h3 id="modeTitle">Match</h3>
          <small id="round">ROUND 01</small>
        </div>
        <button id="invite" class="small-btn" hidden>Invite</button>
      </div>

      <div id="roomPanel" class="room-panel" hidden>
        <small>PRIVATE ROOM</small>
        <strong id="roomCode"></strong>
      </div>

      <div id="levels" class="levels" hidden>
        <button data-level="easy">Easy</button>
        <button data-level="medium" class="selected">Medium</button>
        <button data-level="hard">Impossible</button>
      </div>

      <div class="scores">
        <div class="score" id="cardX">
          <small id="labelX">YOU · X</small>
          <strong id="scoreX" class="cyan">0</strong>
        </div>
        <div class="score">
          <small>ROUND</small>
          <strong id="scoreD">1</strong>
        </div>
        <div class="score" id="cardO">
          <small id="labelO">CPU · O</small>
          <strong id="scoreO" class="pink">0</strong>
        </div>
      </div>

      <div class="turn" aria-live="polite">
        <span id="turnDot"></span>
        <span id="status">Your turn</span>
      </div>

      <div class="speed-panel">
        <div class="speed-row">
          <span>⚡ TURN CLOCK</span>
          <strong id="speedClock">15.00s</strong>
        </div>
        <div class="speed-track">
          <div id="speedProgress"></div>
        </div>
        <div class="speed-averages">
          <div>
            <small>X · AVG</small>
            <strong id="avgX">--</strong>
          </div>
          <div class="speed-center">VS</div>
          <div>
            <small>O · AVG</small>
            <strong id="avgO">--</strong>
          </div>
        </div>
      </div>

      <div class="board-shell">
        <div id="board" class="board">
          <svg class="win-layer" viewBox="0 0 100 100" aria-hidden="true">
            <line id="winLine" pathLength="1"/>
          </svg>
        </div>
      </div>

      <div id="speedResult" hidden>
        <div id="victoryIcon">🏆</div>
        <h2 id="victoryTitle"></h2>
        <p id="victoryReason"></p>
        <div id="timeComparison"></div>
        <div id="moveHistory"></div>
      </div>

      <p class="rule-description">
        Three in a row wins first. Otherwise, the faster average wins.
      </p>

      <div class="game-actions">
        <button id="restart" class="primary">Restart Round</button>
        <button id="reset" class="secondary" aria-label="Reset match">↻</button>
      </div>
    </section>

    <div id="message" role="status"></div>

    <footer>
      XO ARENA
      <span>✦</span>
      SPEED CLASH
    </footer>
  </main>
</body>
</html>
HTML

cat > public/style.css <<'CSS'
* {
  margin: 0;
  padding: 0;
  box-sizing: border-box;
  -webkit-tap-highlight-color: transparent;
}

:root {
  color-scheme: dark;
  --bg: #070918;
  --cyan: #49f9ea;
  --pink: #ff70b6;
  --purple: #a080ff;
  --muted: #929ab9;
  --border: rgba(255,255,255,.09);
}

[hidden] { display: none !important; }
html { min-height: 100%; }

body {
  min-height: 100vh;
  min-height: 100dvh;
  display: grid;
  place-items: center;
  padding: max(20px,env(safe-area-inset-top)) 17px max(24px,env(safe-area-inset-bottom));
  overflow-x: hidden;
  background: var(--bg);
  color: #f5f6ff;
  font-family: Inter, "Segoe UI", system-ui, sans-serif;
  -webkit-font-smoothing: antialiased;
}

button, input { font: inherit; }

button {
  color: inherit;
  border: 0;
  cursor: pointer;
  touch-action: manipulation;
  transition: transform .2s ease, background .25s ease, box-shadow .25s ease, opacity .2s ease;
}

button:active:not(:disabled) { transform: scale(.96); }
button:disabled { cursor: default; }

button:focus-visible, input:focus-visible {
  outline: 2px solid var(--cyan);
  outline-offset: 4px;
}

button svg { width: 23px; height: 23px; }
.cyan { color: var(--cyan); }
.pink { color: var(--pink); }

/* BACKGROUND */
.background {
  position: fixed;
  inset: 0;
  z-index: -1;
  overflow: hidden;
  pointer-events: none;
  background:
    radial-gradient(ellipse at 20% 0%, #14284c, transparent 50%),
    radial-gradient(ellipse at 90% 90%, #2e1040, transparent 55%),
    #070918;
}

.aurora {
  position: absolute;
  width: min(65vw, 520px);
  aspect-ratio: 1;
  border-radius: 50%;
  filter: blur(100px);
  opacity: .14;
}

.a1 { left: -15%; top: 15%; background: #00ffe1; animation: aurora 12s ease-in-out infinite alternate; }
.a2 { right: -12%; bottom: 0; background: #bc44ff; animation: aurora 15s ease-in-out infinite alternate-reverse; }

@keyframes aurora {
  to { transform: translate3d(45px, 65px, 0) scale(1.12); }
}

.grid {
  position: absolute;
  inset: 0;
  background-image: radial-gradient(#ffffff20 1px, transparent 1px);
  background-size: 30px 30px;
  opacity: .3;
}

.star {
  position: absolute;
  width: 3px;
  height: 3px;
  background: #fff;
  border-radius: 50%;
  animation: twinkle 4s infinite alternate;
}

@keyframes twinkle {
  from { opacity: .08; transform: scale(.6); }
  to { opacity: .65; transform: scale(1.25); }
}

/* MAIN LAYOUT */
.app { width: min(100%, 450px); min-width: 0; }
.screen { animation: enter .38s cubic-bezier(.2,.8,.2,1); }

@keyframes enter {
  from { opacity: 0; transform: translateY(14px); }
  to { opacity: 1; transform: translateY(0); }
}

header, .brand, .header-actions, .network { display: flex; align-items: center; }
header { justify-content: space-between; margin-bottom: 23px; }
.brand { gap: 12px; }

.brand-logo {
  display: flex;
  font-weight: 950;
  font-size: 34px;
  letter-spacing: -4px;
  transform: rotate(-9deg);
  filter: drop-shadow(0 0 12px #46ebfb30);
}

.brand h1 { font-size: 19px; letter-spacing: 3px; font-weight: 900; }
.brand small { display: block; margin-top: 3px; font-size: 9px; letter-spacing: 2.4px; color: var(--muted); }
.header-actions { gap: 13px; }
.network { gap: 6px; color: var(--muted); font-size: 12px; }

#networkDot { width: 7px; height: 7px; border-radius: 50%; background: #ffa16d; }
#networkDot.connected { background: #53efab; box-shadow: 0 0 12px #53efab90; }

.icon-btn {
  width: 43px;
  height: 43px;
  display: grid;
  place-items: center;
  border-radius: 15px;
  background: #ffffff09;
  border: 1px solid var(--border);
  font-size: 24px;
}

.icon-btn:hover { background: #ffffff15; }

/* HERO ARTWORK */
.hero {
  position: relative;
  isolation: isolate;
  min-height: 183px;
  aspect-ratio: 2.15;
  display: flex;
  align-items: center;
  padding: 22px;
  overflow: hidden;
  border-radius: 29px;
  border: 1px solid #ffffff15;
  background:
    radial-gradient(ellipse at 80% 35%, #44356d, transparent 50%),
    radial-gradient(ellipse at 70% 80%, #1c435a, transparent 55%),
    linear-gradient(135deg, #171e3b, #12102a);
  box-shadow: 0 20px 50px #00000030, inset 0 1px 1px #ffffff12;
}

.hero::before {
  content: "";
  position: absolute;
  right: -22%;
  top: -65%;
  width: 90%;
  aspect-ratio: 1;
  border: 1px solid #ffffff15;
  border-radius: 50%;
  box-shadow: 0 0 0 20px #ffffff03, 0 0 0 45px #ffffff03;
}

.hero-copy { position: relative; z-index: 2; }
.eyebrow { color: #c1c9ff; font-size: 8px; letter-spacing: 1.2px; font-weight: 700; }
.hero h2 { font-size: clamp(34px,9vw,47px); line-height: .99; margin: 12px 0; letter-spacing: -2px; font-weight: 950; }
.hero h2 span { color: var(--cyan); text-shadow: 0 0 25px #49f9ea35; }
.hero p { color: #aeb5d1; font-size: 11px; }
.hero-art { position: absolute; width: 54%; right: 0; z-index: 1; overflow: visible; }
.floating-x { animation: floatX 4s infinite ease-in-out alternate; }
.floating-o { animation: floatO 4.8s infinite ease-in-out alternate; }

@keyframes floatX { to { transform: translateY(-8px); } }
@keyframes floatO { to { transform: translateY(8px); } }

/* PLATFORM STATS */
.platform-stats {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 10px;
  margin-top: 18px;
  padding: 16px 7px;
  background: linear-gradient(135deg, #24294588, #11152b88);
  border: 1px solid #ffffff0e;
  border-radius: 21px;
  backdrop-filter: blur(14px);
}

.platform-stats > div {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  min-width: 0;
}

.platform-stats > div + div { border-left: 1px solid #ffffff12; }

.platform-stats strong {
  font-size: 20px;
  font-weight: 850;
  color: #e7e9ff;
  font-variant-numeric: tabular-nums;
  overflow-wrap: anywhere;
}

.platform-stats div:first-child strong { color: #64efba; }
.platform-stats div:last-child strong { color: #ffce67; }

.platform-stats small {
  font-size: 9px;
  font-weight: 700;
  letter-spacing: .8px;
  color: #8994b6;
  margin-top: 5px;
}

/* LOBBY */
.section-label {
  margin: 25px 2px 13px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 2px;
  color: var(--muted);
}

.live-label {
  font-size: 9px;
  color: #67edbc;
  padding: 4px 9px;
  border-radius: 20px;
  border: 1px solid #67edbc25;
  background: #67edbc0c;
}

.primary {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 13px;
  min-height: 57px;
  padding: 16px;
  border-radius: 19px;
  background: linear-gradient(115deg, #7049ee, #995cff, #b56aff);
  border: 1px solid #ffffff22;
  font-weight: 750;
  box-shadow: 0 12px 30px #8553ff30, inset 0 2px 0 #ffffff18;
}

.primary:hover:not(:disabled) { box-shadow: 0 14px 40px #8553ff55; }
.primary:disabled { opacity: .55; }

.quick {
  width: 100%;
  justify-content: flex-start;
  text-align: left;
  padding: 19px 23px;
  min-height: 81px;
  position: relative;
  overflow: hidden;
}

.quick::after {
  content: "";
  position: absolute;
  inset: 0;
  background: linear-gradient(110deg, transparent 30%, #ffffff20 50%, transparent 70%);
  transform: translateX(-110%);
  animation: shine 6s infinite;
}

@keyframes shine {
  0%, 65% { transform: translateX(-110%); }
  100% { transform: translateX(110%); }
}

.quick svg { width: 31px; height: 31px; }
.quick strong, .option strong { display: block; font-size: 16px; }
.quick small, .option small { display: block; font-size: 12px; font-weight: 400; margin-top: 4px; }
.quick small { color: #eee5ff; }
.quick b, .option b { margin-left: auto; font-size: 24px; font-weight: 400; }

.room-buttons { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; margin-top: 13px; }

.secondary {
  min-height: 57px;
  border-radius: 18px;
  background: linear-gradient(145deg, #242943, #171b33);
  border: 1px solid var(--border);
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  font-size: 14px;
  font-weight: 650;
}

.secondary span { font-size: 23px; }
.secondary:hover:not(:disabled), .option:hover { background: #2b3050; border-color: #a78cff55; }
.secondary:disabled { opacity: .5; }

.option {
  width: 100%;
  display: flex;
  align-items: center;
  gap: 15px;
  padding: 16px;
  margin-bottom: 12px;
  background: linear-gradient(130deg, #20243ecc, #13162dcc);
  border: 1px solid var(--border);
  border-radius: 21px;
  text-align: left;
}

.option small { color: var(--muted); }

.option-icon {
  width: 46px;
  height: 46px;
  display: grid;
  place-items: center;
  color: var(--cyan);
  background: #49f9ea10;
  border: 1px solid #49f9ea25;
  border-radius: 15px;
  font-size: 16px;
  font-weight: 900;
}

.option-icon.friend { color: var(--pink); background: #ff70b610; border-color: #ff70b625; }
.option b { color: var(--muted); }

#joinForm { margin-top: 13px; display: flex; gap: 9px; }

#joinForm input {
  flex: 1;
  min-width: 0;
  background: #101329;
  border: 1px solid #ffffff18;
  border-radius: 15px;
  padding: 15px;
  color: white;
  letter-spacing: 2px;
  text-transform: uppercase;
}

#joinForm button {
  padding: 0 22px;
  background: var(--cyan);
  color: #08212a;
  border-radius: 15px;
  font-weight: 800;
}

/* MATCH SCREEN */
.match-header { display: flex; align-items: center; gap: 14px; margin-bottom: 20px; }
.match-header h3 { font-size: 17px; }
.match-header small { color: var(--muted); letter-spacing: 1.6px; font-size: 10px; }

.small-btn {
  margin-left: auto;
  padding: 11px 17px;
  background: #49f9ea13;
  border: 1px solid #49f9ea30;
  color: var(--cyan);
  border-radius: 14px;
  font-size: 13px;
  font-weight: 700;
}

.room-panel {
  display: flex;
  justify-content: space-between;
  align-items: center;
  padding: 15px 18px;
  background: #151a33;
  border: 1px solid var(--border);
  border-radius: 18px;
  margin-bottom: 16px;
}

.room-panel small { color: var(--muted); font-size: 10px; letter-spacing: 1.4px; }
.room-panel strong { color: var(--cyan); letter-spacing: 3px; font-size: 19px; }

.levels {
  display: flex;
  padding: 5px;
  background: #101329;
  border: 1px solid var(--border);
  border-radius: 17px;
  gap: 5px;
}

.levels button {
  flex: 1;
  background: transparent;
  border-radius: 12px;
  padding: 11px 4px;
  font-size: 13px;
  font-weight: 650;
  color: var(--muted);
}

.levels .selected {
  color: #fff;
  background: linear-gradient(135deg, #7553e6, #9c66fa);
  box-shadow: 0 5px 15px #7653ef30;
}

/* SCOREBOARD */
.scores { display: grid; grid-template-columns: 1fr .8fr 1fr; gap: 10px; margin: 19px 0; }

.score {
  position: relative;
  overflow: hidden;
  padding: 15px 4px;
  text-align: center;
  border: 1px solid var(--border);
  border-radius: 20px;
  background: #ffffff07;
  transition: background .3s, border-color .3s;
}

.score small { display: block; font-size: 10px; font-weight: 650; color: var(--muted); letter-spacing: 1px; }
.score strong { display: block; margin-top: 5px; font-size: 28px; font-weight: 850; font-variant-numeric: tabular-nums; }

#cardX.active { background: #49f9ea0d; border-color: #49f9ea55; }
#cardO.active { background: #ff70b60d; border-color: #ff70b655; }

.score.active::after {
  content: "";
  position: absolute;
  bottom: 0;
  left: 30%;
  width: 40%;
  height: 3px;
  border-radius: 12px;
  background: var(--cyan);
  box-shadow: 0 0 13px var(--cyan);
}

#cardO.active::after { background: var(--pink); box-shadow: 0 0 13px var(--pink); }

.turn {
  min-height: 29px;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 9px;
  margin-bottom: 17px;
  font-size: 15px;
  font-weight: 650;
  text-align: center;
}

#turnDot {
  display: block;
  width: 8px;
  height: 8px;
  border-radius: 50%;
  background: var(--cyan);
  box-shadow: 0 0 14px currentColor;
  animation: pulse 1.2s infinite alternate;
}

@keyframes pulse { to { opacity: .4; transform: scale(.75); } }

/* SPEED PANEL */
.speed-panel {
  margin: 0 0 17px;
  padding: 16px 18px;
  border-radius: 22px;
  border: 1px solid #ffffff12;
  background: linear-gradient(145deg, #222744b0, #13162db0);
  box-shadow: inset 0 1px 1px #ffffff08, 0 8px 25px #00000015;
}

.speed-row { display: flex; justify-content: space-between; align-items: center; margin-bottom: 12px; }
.speed-row > span { color: #a4adce; font-size: 11px; font-weight: 750; letter-spacing: 1.4px; }

#speedClock {
  color: #64f7e8;
  font-size: 19px;
  font-weight: 850;
  font-variant-numeric: tabular-nums;
  text-shadow: 0 0 16px #49f9ea35;
}

.speed-track { height: 7px; border-radius: 100px; overflow: hidden; background: #ffffff0d; }

#speedProgress {
  height: 100%;
  width: 100%;
  border-radius: 100px;
  transform-origin: left center;
  background: linear-gradient(90deg, #6c70ff, #49f9ea);
  box-shadow: 0 0 15px #49f9ea55;
  will-change: transform;
}

#speedProgress.danger { background: linear-gradient(90deg, #ff3f71, #ff9068); }
#speedClock.danger { color: #ff6589; text-shadow: 0 0 16px #ff658940; }

.speed-averages { display: flex; align-items: center; justify-content: space-between; margin-top: 14px; }
.speed-averages > div { display: flex; align-items: center; gap: 9px; }
.speed-averages small { color: #96a1c1; font-size: 10px; font-weight: 650; }
.speed-averages strong { font-size: 14px; font-weight: 800; font-variant-numeric: tabular-nums; }
#avgX { color: #49f9ea; }
#avgO { color: #ff70b6; }
.speed-center { font-size: 10px; color: #697294; font-weight: 800; }

/* 3D BOARD */
.board-shell {
  padding: 13px;
  border-radius: 31px;
  border: 1px solid #ffffff1a;
  background: linear-gradient(145deg, #2b3050cc, #12152bdd);
  box-shadow: 0 28px 58px #00000055, inset 0 2px 0 #ffffff0d, 0 0 45px #9970ff0a;
  backdrop-filter: blur(18px);
}

.board {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  grid-template-rows: repeat(3, 1fr);
  gap: 10px;
  aspect-ratio: 1;
  position: relative;
}

.cell {
  position: relative;
  min-width: 0;
  min-height: 0;
  border-radius: 21px;
  border: 1px solid #ffffff0c;
  overflow: hidden;
  display: grid;
  place-items: center;
  background:
    radial-gradient(ellipse at 30% 0%, #303654, transparent 75%),
    linear-gradient(145deg, #242845, #151831);
  box-shadow: inset 0 2px 1px #ffffff08, inset 0 -5px 10px #00000015, 0 5px 10px #00000028;
  transition: transform .22s cubic-bezier(.2,.8,.2,1), background .25s, box-shadow .25s, border-color .25s;
}

.cell:disabled { opacity: 1; }

@media (hover:hover) {
  .cell:not(:disabled):hover {
    transform: translateY(-3px);
    background: #32395c;
    border-color: #ffffff25;
    box-shadow: 0 10px 25px #00000030;
  }
}

.cell.X {
  border-color: #49f9ea30;
  background: radial-gradient(circle at 50% 45%, #194f56, #14263c 85%);
}

.cell.O {
  border-color: #ff70b630;
  background: radial-gradient(circle at 50% 45%, #532742, #281c37 85%);
}

.mark { position: absolute; inset: 9%; pointer-events: none; display: grid; place-items: center; }
.mark svg { width: 100%; height: 100%; overflow: visible; }

.X .mark {
  filter: drop-shadow(0 3px 0 #138d93) drop-shadow(0 0 8px #49f9ea70) drop-shadow(0 0 16px #49f9ea25);
}

.O .mark {
  filter: drop-shadow(0 3px 0 #a82c69) drop-shadow(0 0 8px #ff70b670) drop-shadow(0 0 16px #ff70b625);
}

.cell.winner { border-color: var(--winning-color); animation: winner .8s infinite alternate; }

@keyframes winner {
  to {
    transform: scale(1.025);
    box-shadow: inset 0 0 28px var(--winning-glow), 0 0 18px var(--winning-glow);
  }
}

.win-layer { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; z-index: 5; overflow: visible; }

#winLine {
  stroke-width: 1.6;
  stroke-linecap: round;
  stroke-dasharray: 1;
  stroke-dashoffset: 1;
  filter: drop-shadow(0 0 5px currentColor);
}

#winLine.show { animation: winningLine .48s ease-out forwards; }
@keyframes winningLine { to { stroke-dashoffset: 0; } }

/* SPEED RESULT CARD */
#speedResult {
  margin-top: 20px;
  padding: 25px 18px;
  text-align: center;
  border-radius: 26px;
  border: 1px solid #a68aff35;
  background:
    radial-gradient(ellipse at 50% 0%, #493875, transparent 75%),
    linear-gradient(145deg, #242749, #14172e);
  box-shadow: 0 20px 55px #00000035;
  animation: resultEntrance .45s cubic-bezier(.2,1.3,.4,1);
}

@keyframes resultEntrance {
  from { transform: translateY(14px) scale(.95); opacity: 0; }
  to { transform: translateY(0) scale(1); opacity: 1; }
}

#victoryIcon {
  display: inline-block;
  font-size: 48px;
  filter: drop-shadow(0 0 16px #ffda6255);
  animation: trophyFloat 1.4s ease-in-out infinite alternate;
}

@keyframes trophyFloat { to { transform: translateY(-6px) rotate(5deg); } }

#victoryTitle { margin-top: 12px; color: #fff; font-size: 27px; font-weight: 950; letter-spacing: -.5px; }
#victoryReason { margin-top: 7px; color: #ffda72; font-size: 12px; font-weight: 800; letter-spacing: 2px; }
#timeComparison { margin-top: 11px; color: #c1c8e5; font-size: 14px; }

#moveHistory { display: flex; flex-wrap: wrap; justify-content: center; gap: 6px; margin-top: 17px; }
#moveHistory span { padding: 7px 10px; border-radius: 12px; font-size: 11px; font-weight: 650; }
.history-x { color: #49f9ea; background: #49f9ea10; border: 1px solid #49f9ea20; }
.history-o { color: #ff70b6; background: #ff70b610; border: 1px solid #ff70b620; }

.rule-description {
  font-size: 12px;
  color: #929ab9;
  text-align: center;
  margin: 16px 8px 0;
  line-height: 1.55;
}

.game-actions { display: flex; gap: 12px; margin-top: 23px; }
.game-actions .primary { flex: 1; }
.game-actions .secondary { width: 57px; font-size: 25px; }

#message { text-align: center; color: #d0c4ff; font-size: 13px; margin-top: 16px; overflow-wrap: anywhere; }
#message:empty { display: none; }

footer { margin-top: 24px; display: flex; justify-content: center; gap: 10px; font-size: 10px; letter-spacing: 2px; color: #7982a5; }
footer span { color: var(--purple); }

#confetti { position: fixed; inset: 0; width: 100%; height: 100%; pointer-events: none; z-index: 50; }

@media (max-width: 380px) {
  body { padding-left: 13px; padding-right: 13px; }
  .hero { min-height: 155px; padding: 16px; }
  .hero-art { width: 52%; }
  .hero h2 { font-size: 32px; }
  .hero p { font-size: 10px; }
  .network small { display: none; }
  .board { gap: 8px; }
  .board-shell { padding: 10px; }
  .cell { border-radius: 17px; }
  .score { padding: 11px 3px; }
  .secondary { font-size: 13px; }
  .speed-panel { padding: 13px; }
  .speed-averages > div { gap: 5px; }
  .speed-averages strong { font-size: 12px; }
  .speed-averages small { font-size: 9px; }
}

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after {
    animation-duration: .01ms !important;
    animation-iteration-count: 1 !important;
    transition-duration: .01ms !important;
  }
}
CSS

cat > public/speed-ui.js <<'UI'
(() => {
  "use strict";

  const $ = id => document.getElementById(id);

  let current = null;
  let frame = null;
  let onlineDeadline = 0;
  let lastPaint = 0;

  function format(ms) {
    if (ms === null || !Number.isFinite(ms)) return "--";
    return (ms / 1000).toFixed(3) + "s";
  }

  function sync(remaining) {
    onlineDeadline = performance.now() + Math.max(0, Number(remaining) || 0);
  }

  function resetClockStyle() {
    $("speedProgress").classList.remove("danger");
    $("speedClock").classList.remove("danger");
  }

  function stop() {
    cancelAnimationFrame(frame);
    frame = null;
    current = null;
    resetClockStyle();
    $("speedResult").hidden = true;
  }

  function clock(now) {
    if (!current) return;
    const { game, mode, ready } = current;

    if (!ready || !game.speed?.active || game.result) {
      frame = null;
      return;
    }

    if (now - lastPaint >= 33) {
      lastPaint = now;
      const left = mode === "online"
        ? Math.max(0, onlineDeadline - now)
        : Speed.remaining(game, now);

      $("speedClock").textContent = (left / 1000).toFixed(2) + "s";
      const percent = Math.max(0, Math.min(1, left / Speed.LIMIT));
      $("speedProgress").style.transform = "scaleX(" + percent + ")";
      $("speedProgress").classList.toggle("danger", left <= 5000);
      $("speedClock").classList.toggle("danger", left <= 5000);
    }

    frame = requestAnimationFrame(clock);
  }

  function render(game, mode, mySymbol, ready) {
    current = { game, mode, mySymbol, ready };
    const speed = game.speed;
    const result = game.result;

    const x = Speed.average(speed?.X || []);
    const o = Speed.average(speed?.O || []);

    $("avgX").textContent = format(x);
    $("avgO").textContent = format(o);
    $("speedResult").hidden = !result;

    if (!result) {
      if (!ready || !speed?.active) {
        resetClockStyle();
        $("speedClock").textContent = "WAIT";
        $("speedProgress").style.transform = "scaleX(1)";
      } else {
        if (frame === null) {
          lastPaint = 0;
          frame = requestAnimationFrame(clock);
        }
      }
      return;
    }

    cancelAnimationFrame(frame);
    frame = null;
    resetClockStyle();

    $("speedClock").textContent = "FINISHED";
    $("speedProgress").style.transform = "scaleX(0)";

    const won =
      mode === "local" ||
      (mode === "ai" && result.winner === "X") ||
      (mode === "online" && result.winner === mySymbol);

    $("victoryIcon").textContent =
      result.reason === "speed" ? "⚡" :
      result.reason === "timeout" ? "⏱" : "🏆";

    $("victoryTitle").textContent =
      mode === "local" ? result.winner + " WINS" :
      won ? "YOU WIN!" : "OPPONENT WINS";

    const reasons = {
      classic: "CLASSIC VICTORY",
      speed: "SPEED VICTORY",
      timeout: "TIMEOUT VICTORY"
    };

    $("victoryReason").textContent = reasons[result.reason] || "MATCH COMPLETE";

    let detail = "";
    if (result.reason === "speed" && x !== null && o !== null) {
      const difference = Math.abs(x - o);
      detail = difference > 0
        ? result.winner + " was " + format(difference) + " faster per move."
        : "Equal average. Fastest-move tie-break applied.";
    } else if (result.reason === "timeout") {
      detail = result.loser + " exceeded the 15 second limit.";
    } else if (result.reason === "classic") {
      detail = "Three in a row. Brilliant play!";
    }

    $("timeComparison").textContent = detail;

    const history = $("moveHistory");
    history.replaceChildren();
    for (const item of speed?.history || []) {
      const chip = document.createElement("span");
      chip.className = item.player === "X" ? "history-x" : "history-o";
      chip.textContent = item.player + " " + format(item.ms);
      history.appendChild(chip);
    }
  }

  async function loadStats() {
    try {
      if (document.hidden) return;
      const response = await fetch("/stats", { cache: "no-store" });
      if (!response.ok) return;
      const data = await response.json();
      $("activeUsers").textContent = Number(data.connected).toLocaleString();
      $("totalMatches").textContent = Number(data.matches).toLocaleString();
      $("totalSpeed").textContent = Number(data.speedWins).toLocaleString();
    } catch {}
  }

  window.SpeedUI = { render, stop, sync };
  loadStats();
  setInterval(loadStats, 60000);
})();
UI

cat > public/game.js <<'GAME'
(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const CYAN = "#49f9ea";
  const PINK = "#ff70b6";

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const socket = typeof window.io === "function" ? window.io() : null;

  const cells = [];
  const animations = new Map();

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

  let soundEnabled = true;
  let audio = null;
  let celebrationFrame = 0;
  let version = 0;
  let moveRequest = 0;

  // Decorative starfield
  if (!reducedMotion) {
    const fragment = document.createDocumentFragment();
    for (let i = 0; i < 32; i++) {
      const star = document.createElement("i");
      star.className = "star";
      star.style.left = Math.random() * 100 + "%";
      star.style.top = Math.random() * 100 + "%";
      star.style.animationDelay = -Math.random() * 5 + "s";
      star.style.animationDuration = 2 + Math.random() * 4 + "s";
      fragment.appendChild(star);
    }
    $("stars").appendChild(fragment);
  }

  // Sound engine
  function unlockAudio() {
    if (!soundEnabled) return;
    try {
      const Context = window.AudioContext || window.webkitAudioContext;
      if (!Context) return;
      if (!audio) audio = new Context();
      if (audio.state === "suspended") audio.resume().catch(() => {});
    } catch {}
  }

  function tone(frequency, duration = .14, delay = 0) {
    if (!soundEnabled || !audio) return;
    try {
      const oscillator = audio.createOscillator();
      const gain = audio.createGain();
      const start = audio.currentTime + delay;
      oscillator.type = "sine";
      oscillator.frequency.setValueAtTime(frequency, start);
      gain.gain.setValueAtTime(.0001, start);
      gain.gain.exponentialRampToValueAtTime(.08, start + .015);
      gain.gain.exponentialRampToValueAtTime(.0001, start + duration);
      oscillator.connect(gain);
      gain.connect(audio.destination);
      oscillator.start(start);
      oscillator.stop(start + duration + .02);
    } catch {}
  }

  function playMoveSound(symbol) {
    if (symbol === "X") {
      tone(520);
      tone(780, .12, .05);
    } else {
      tone(390);
      tone(590, .12, .05);
    }
  }

  function playVictorySound() {
    [523, 659, 784, 1047].forEach((note, idx) => tone(note, .32, idx * .105));
  }

  $("sound").onclick = () => {
    soundEnabled = !soundEnabled;
    $("soundWaves").toggleAttribute("hidden", !soundEnabled);
    $("mutedIcon").toggleAttribute("hidden", soundEnabled);
    $("sound").setAttribute("aria-pressed", String(soundEnabled));
    if (soundEnabled) {
      unlockAudio();
      tone(680);
    }
  };

  // Lottie mark animation data
  const fixed = value => ({ a: 0, k: value });

  function animated(frames) {
    return {
      a: 1,
      k: frames.map((frame, idx) => {
        const key = { t: frame[0], s: frame[1] };
        if (idx < frames.length - 1) {
          key.e = frames[idx + 1][1];
          key.i = { x: [.35], y: [1] };
          key.o = { x: [.25], y: [0] };
        }
        return key;
      })
    };
  }

  function lottieMark(symbol) {
    const color = symbol === "X"
      ? [73 / 255, 249 / 255, 234 / 255, 1]
      : [1, 112 / 255, 182 / 255, 1];

    function path(start, end) {
      return {
        ty: "sh",
        ks: fixed({ i: [[0, 0], [0, 0]], o: [[0, 0], [0, 0]], v: [start, end], c: false })
      };
    }

    function group(shape, start, end) {
      return {
        ty: "gr",
        it: [
          shape,
          { ty: "st", c: fixed([...color]), o: fixed(100), w: fixed(10), lc: 2, lj: 2, ml: 4 },
          { ty: "tm", s: fixed(0), e: animated([[start, [0]], [end, [100]]]), o: fixed(0), m: 1 },
          { ty: "tr", p: fixed([0, 0]), a: fixed([0, 0]), s: fixed([100, 100]), r: fixed(0), o: fixed(100), sk: fixed(0), sa: fixed(0) }
        ]
      };
    }

    const shapes = symbol === "X"
      ? [group(path([24, 24], [76, 76]), 0, 11), group(path([76, 24], [24, 76]), 6, 17)]
      : [group({ ty: "el", p: fixed([50, 50]), s: fixed([58, 58]), d: 1 }, 0, 19)];

    return {
      v: "5.12.2", fr: 60, ip: 0, op: 28, w: 100, h: 100, ddd: 0, assets: [],
      layers: [{
        ddd: 0, ind: 1, ty: 4, nm: symbol, sr: 1,
        ks: {
          o: fixed(100),
          r: animated([[0, [-8]], [16, [3]], [26, [0]]]),
          p: fixed([50, 50, 0]),
          a: fixed([50, 50, 0]),
          s: animated([[0, [68, 68, 100]], [16, [109, 109, 100]], [26, [100, 100, 100]]])
        },
        ao: 0, shapes, ip: 0, op: 28, st: 0, bm: 0
      }],
      markers: []
    };
  }

  function svgMark(element, symbol) {
    const shape = symbol === "X"
      ? '<path d="M24 24L76 76M76 24L24 76"/>'
      : '<circle cx="50" cy="50" r="29"/>';
    element.innerHTML =
      '<svg viewBox="0 0 100 100" fill="none" stroke="' +
      (symbol === "X" ? CYAN : PINK) +
      '" stroke-linecap="round" stroke-width="10">' + shape + '</svg>';

    if (!reducedMotion && element.animate) {
      element.animate(
        [{ transform: "scale(.5)", opacity: 0 }, { transform: "scale(1.1)", opacity: 1 }, { transform: "scale(1)", opacity: 1 }],
        { duration: 300, easing: "ease-out" }
      );
    }
  }

  function clearMark(index) {
    const animation = animations.get(index);
    if (animation) {
      try { animation.destroy(); } catch {}
      animations.delete(index);
    }
    const cell = cells[index];
    cell.replaceChildren();
    cell.className = "cell";
    cell.dataset.mark = "";
  }

  function drawMark(index, symbol) {
    const cell = cells[index];
    clearMark(index);
    cell.dataset.mark = symbol;
    cell.classList.add(symbol);

    const mark = document.createElement("div");
    mark.className = "mark";
    mark.setAttribute("aria-hidden", "true");
    cell.appendChild(mark);

    if (!window.lottie || reducedMotion) {
      svgMark(mark, symbol);
      return;
    }

    try {
      const animation = lottie.loadAnimation({
        container: mark,
        renderer: "svg",
        loop: false,
        autoplay: true,
        animationData: lottieMark(symbol),
        rendererSettings: { preserveAspectRatio: "xMidYMid meet" }
      });
      animations.set(index, animation);
      animation.addEventListener("data_failed", () => {
        if (mark.isConnected) svgMark(mark, symbol);
      });
    } catch {
      svgMark(mark, symbol);
    }
  }

  // Board cells
  for (let i = 0; i < 9; i++) {
    const cell = document.createElement("button");
    cell.className = "cell";
    cell.dataset.mark = "";
    cell.setAttribute("aria-label", "Cell " + (i + 1) + ", empty");
    cell.onclick = () => play(i);
    cells.push(cell);
    $("board").appendChild(cell);
  }

  // Confetti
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
    if (ctx) ctx.clearRect(0, 0, innerWidth, innerHeight);
  }

  function celebrate() {
    if (!ctx || reducedMotion) return;
    stopConfetti();

    const colors = [CYAN, PINK, "#b28cff", "#ffda70", "#ffffff"];
    const particles = Array.from({ length: 110 }, () => ({
      x: innerWidth / 2,
      y: innerHeight * .45,
      vx: (Math.random() - .5) * 720,
      vy: -(Math.random() * 560 + 160),
      size: 4 + Math.random() * 7,
      angle: Math.random() * Math.PI,
      spin: (Math.random() - .5) * 12,
      color: colors[Math.floor(Math.random() * colors.length)]
    }));

    const started = performance.now();
    let last = started;

    function frame(now) {
      const delta = Math.min((now - last) / 1000, .04);
      last = now;
      const elapsed = (now - started) / 1000;
      ctx.clearRect(0, 0, innerWidth, innerHeight);

      for (const p of particles) {
        p.x += p.vx * delta;
        p.y += p.vy * delta;
        p.vy += 790 * delta;
        p.angle += p.spin * delta;
        ctx.save();
        ctx.translate(p.x, p.y);
        ctx.rotate(p.angle);
        ctx.globalAlpha = Math.max(0, Math.min(1, (2.6 - elapsed) * 2));
        ctx.fillStyle = p.color;
        ctx.fillRect(-p.size / 2, -p.size / 3, p.size, p.size * .65);
        ctx.restore();
      }

      if (elapsed < 2.6) {
        celebrationFrame = requestAnimationFrame(frame);
      } else {
        stopConfetti();
      }
    }

    celebrationFrame = requestAnimationFrame(frame);
  }

  resizeCanvas();

  // Winning line
  function drawWinningLine() {
    const result = game.result;
    const line = $("winLine");

    if (!result?.line || mode === "home") {
      line.classList.remove("show");
      line.removeAttribute("stroke");
      return;
    }

    const rect = $("board").getBoundingClientRect();
    if (!rect.width) return;

    const color = result.winner === "X" ? CYAN : PINK;
    document.documentElement.style.setProperty("--winning-color", color);
    document.documentElement.style.setProperty("--winning-glow", color + "55");

    function center(index) {
      const box = cells[index].getBoundingClientRect();
      return {
        x: (box.left - rect.left + box.width / 2) / rect.width * 100,
        y: (box.top - rect.top + box.height / 2) / rect.height * 100
      };
    }

    const start = center(result.line[0]);
    const end = center(result.line[2]);
    line.setAttribute("x1", start.x);
    line.setAttribute("y1", start.y);
    line.setAttribute("x2", end.x);
    line.setAttribute("y2", end.y);
    line.setAttribute("stroke", color);
    line.style.color = color;
    line.classList.add("show");
  }

  window.addEventListener("resize", () => {
    resizeCanvas();
    drawWinningLine();
  });

  // UI helpers
  function message(text = "") {
    $("message").textContent = text;
  }

  function updateNetwork() {
    const connected = Boolean(socket?.connected);
    $("networkDot").classList.toggle("connected", connected);
    $("networkText").textContent = connected ? "Online" : "Offline";
    $("quick").disabled = !connected || joining;
    $("create").disabled = !connected || joining;
    $("joinToggle").disabled = !connected || joining;
    $("joinForm").querySelector("button").disabled = !connected || joining;
    $("ai").disabled = joining;
    $("local").disabled = joining;
  }

  function cancelPending() {
    version++;
    moveRequest++;
    clearTimeout(aiTimer);
    aiThinking = false;
    pendingMove = false;
    stopConfetti();
  }

  function statusText() {
    if (mode === "online" && !ready) {
      return quickRoom ? "Finding an opponent..." : "Waiting for your friend...";
    }

    if (game.result) {
      const { winner, reason } = game.result;
      const tag = reason === "speed" ? " on speed! ⚡" : reason === "timeout" ? " (timeout) ⏱" : "!";
      if (mode === "local") {
        return (winner === "X" ? "Player 1 wins" : "Player 2 wins") + tag;
      }
      if (mode === "ai") {
        return (winner === "X" ? "You win" : "Computer wins") + tag;
      }
      return (winner === mySymbol ? "You win" : "Opponent wins") + tag;
    }

    if (mode === "ai") {
      return aiThinking || game.turn === "O" ? "Computer is thinking..." : "Your turn";
    }
    if (mode === "local") {
      return game.turn === "X" ? "Player 1's turn" : "Player 2's turn";
    }
    if (pendingMove) return "Sending move...";
    return game.turn === mySymbol ? "Your turn" : "Opponent's turn";
  }

  function canPlay(index) {
    if (mode === "home" || game.result || game.board[index] || aiThinking || pendingMove) {
      return false;
    }
    if (mode === "ai") return game.turn === "X";
    if (mode === "online") {
      return Boolean(socket?.connected && ready && mySymbol === game.turn);
    }
    return true;
  }

  function render() {
    if (mode === "home") return;

    $("scoreX").textContent = game.scores.X;
    $("scoreO").textContent = game.scores.O;
    $("scoreD").textContent = game.round;

    SpeedUI.render(game, mode, mySymbol, ready);

    $("round").textContent = "ROUND " + String(game.round).padStart(2, "0");
    $("status").textContent = statusText();

    $("labelX").textContent =
      mode === "local" ? "PLAYER 1 · X" :
      mode === "online" && mySymbol === "O" ? "RIVAL · X" : "YOU · X";

    $("labelO").textContent =
      mode === "local" ? "PLAYER 2 · O" :
      mode === "ai" ? "CPU · O" :
      mySymbol === "O" ? "YOU · O" : "RIVAL · O";

    $("cardX").classList.toggle("active", !game.result && game.turn === "X");
    $("cardO").classList.toggle("active", !game.result && game.turn === "O");

    const color = game.turn === "X" ? CYAN : PINK;
    $("turnDot").style.color = color;
    $("turnDot").style.background = color;

    cells.forEach((cell, index) => {
      const value = game.board[index];
      if (cell.dataset.mark !== value) {
        if (value) drawMark(index, value);
        else clearMark(index);
      }
      cell.disabled = !canPlay(index);
      cell.classList.toggle("winner", Boolean(game.result?.line?.includes(index)));
      cell.setAttribute("aria-label", "Cell " + (index + 1) + ", " + (value || "empty"));
    });

    drawWinningLine();
    $("reset").hidden = mode === "online";

    if (mode === "online") {
      const requested = rematch.includes(mySymbol);
      $("restart").disabled = !game.result || requested;
      $("restart").textContent =
        !ready ? "Waiting for player" :
        !game.result ? "Match in progress" :
        requested ? "Waiting for rematch..." : "Play Again";
    } else {
      $("restart").disabled = false;
      $("restart").textContent = game.result ? "Next Round" : "Restart Round";
    }
  }

  function gameFinished() {
    if (!game.result) return;
    const winner = game.result.winner;
    const won =
      mode === "local" ||
      (mode === "ai" && winner === "X") ||
      (mode === "online" && winner === mySymbol);

    if (won) {
      playVictorySound();
      celebrate();
    } else {
      tone(420, .25);
      tone(330, .25, .12);
      tone(260, .25, .24);
    }
  }

  // Local & AI modes
  function startLocal(type) {
    if (joining || mode !== "home") return;
    unlockAudio();
    cancelPending();

    mode = type;
    game = XO.createGame();
    Speed.start(game, performance.now());

    mySymbol = null;
    roomCode = null;
    ready = true;

    $("home").hidden = true;
    $("match").hidden = false;
    $("roomPanel").hidden = true;
    $("invite").hidden = true;
    $("levels").hidden = type !== "ai";
    $("modeTitle").textContent = type === "ai" ? "Computer Match" : "Pass & Play";

    message();
    render();
  }

  function restartLocal(resetScores = false) {
    if (mode !== "ai" && mode !== "local") return;
    cancelPending();

    if (resetScores) {
      game = XO.createGame();
    } else if (game.result) {
      XO.nextRound(game, mode === "local");
    } else {
      game.board = Array(9).fill("");
      game.result = null;
      game.turn = mode === "local" && game.round % 2 === 0 ? "O" : "X";
    }

    Speed.start(game, performance.now());
    message();
    render();
    tone(500);
  }

  function scheduleComputer() {
    if (mode !== "ai" || game.turn !== "O" || game.result) return;
    aiThinking = true;
    render();

    const currentVersion = version;
    const delay =
      difficulty === "easy" ? 2200 + Math.random() * 1600 :
      difficulty === "medium" ? 1300 + Math.random() * 1100 :
      750 + Math.random() * 650;

    aiTimer = setTimeout(() => {
      if (currentVersion !== version || mode !== "ai" || game.result || game.turn !== "O") return;
      const index = XO.computerMove(game.board, difficulty);
      aiThinking = false;
      if (index === null) return;

      const aiDecision = Speed.move(XO, game, "O", index, performance.now());
      if (aiDecision.accepted) {
        playMoveSound("O");
        render();
        if (game.result) gameFinished();
      } else if (aiDecision.changed) {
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

    playMoveSound(symbol);
    render();

    if (game.result) {
      gameFinished();
      return;
    }

    if (mode === "ai") scheduleComputer();
  }

  $("ai").onclick = () => startLocal("ai");
  $("local").onclick = () => startLocal("local");

  document.querySelectorAll("[data-level]").forEach(button => {
    button.onclick = () => {
      if (mode !== "ai") return;
      unlockAudio();
      difficulty = button.dataset.level;
      document.querySelectorAll("[data-level]").forEach(item => {
        item.classList.toggle("selected", item === button);
      });
      restartLocal(true);
    };
  });

  $("restart").onclick = () => {
    unlockAudio();
    if (mode === "online") {
      if (socket?.connected && game.result && !rematch.includes(mySymbol)) {
        socket.emit("rematch", { code: roomCode, round: game.round });
      }
      return;
    }
    restartLocal(false);
  };

  $("reset").onclick = () => {
    unlockAudio();
    restartLocal(true);
  };

  // Multiplayer
  function finishJoining() {
    joining = false;
    clearTimeout(joinTimer);
    updateNetwork();
  }

  function requestRoom(event, code) {
    if (mode !== "home" || joining) return;
    if (!socket?.connected) {
      message("Game server is offline.");
      return;
    }

    unlockAudio();
    joining = true;
    updateNetwork();
    message("Connecting to the arena...");
    socket.emit(event, code);

    clearTimeout(joinTimer);
    joinTimer = setTimeout(() => {
      if (!joining) return;
      finishJoining();
      message("Connection timed out. Try again.");
      socket.disconnect();
      socket.connect();
    }, 10000);
  }

  function sendMove(index) {
    if (!socket?.connected || !roomCode) return;
    pendingMove = true;
    const request = ++moveRequest;
    const currentVersion = version;
    render();

    socket.timeout(5000).emit(
      "move",
      { code: roomCode, round: game.round, index },
      (error, response) => {
        if (request !== moveRequest || currentVersion !== version || mode !== "online") return;
        pendingMove = false;
        if (error || !response?.ok) {
          message(error ? "Network delay. Synchronizing..." : "Move rejected. Board refreshed.");
          if (socket.connected) socket.emit("sync");
        }
        render();
      }
    );
  }

  function returnHome(text = "") {
    cancelPending();
    finishJoining();
    mode = "home";
    SpeedUI.stop();
    game = XO.createGame();
    mySymbol = null;
    roomCode = null;
    quickRoom = false;
    ready = false;
    rematch = [];

    cells.forEach((_, idx) => clearMark(idx));
    $("winLine").classList.remove("show");
    $("winLine").removeAttribute("stroke");
    $("match").hidden = true;
    $("home").hidden = false;
    $("joinForm").hidden = true;
    message(text);
    updateNetwork();
  }

  $("back").onclick = () => {
    if (mode === "online" && socket?.connected) socket.emit("leave");
    returnHome();
  };

  $("quick").onclick = () => requestRoom("quick");
  $("create").onclick = () => requestRoom("create");

  $("joinToggle").onclick = () => {
    $("joinForm").hidden = !$("joinForm").hidden;
    if (!$("joinForm").hidden) $("roomInput").focus();
  };

  $("joinForm").onsubmit = event => {
    event.preventDefault();
    const code = $("roomInput").value.trim().toUpperCase();
    if (!/^[A-F0-9]{8}$/.test(code)) {
      message("Enter a valid 8-character room code.");
      return;
    }
    requestRoom("join", code);
  };

  if (socket) {
    socket.on("connect", () => updateNetwork());
    socket.on("connect_error", () => { finishJoining(); updateNetwork(); });
    socket.on("disconnect", () => {
      finishJoining();
      if (mode === "online") returnHome("Connection lost. Match ended.");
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

      $("home").hidden = true;
      $("match").hidden = false;
      $("levels").hidden = true;
      $("invite").hidden = quickRoom;
      $("roomPanel").hidden = quickRoom;
      $("roomCode").textContent = roomCode;
      $("modeTitle").textContent = quickRoom ? "Online Arena" : "Private Match";
      message("You are " + mySymbol);
      render();
    });

    socket.on("state", state => {
      if (mode !== "online" || state.code !== roomCode) return;
      const old = game;
      const newRound = state.game.round !== old.round;

      if (newRound) {
        cancelPending();
        cells.forEach((_, idx) => clearMark(idx));
      }

      game = state.game;
      SpeedUI.sync(state.remainingMs);
      ready = state.ready;
      rematch = state.rematch;
      pendingMove = false;

      const freshResult = Boolean(game.result) && (!old.result || newRound);

      if (!newRound) {
        const placed = game.board.findIndex((val, idx) => val && !old.board[idx]);
        if (placed >= 0) playMoveSound(game.board[placed]);
      }

      if (rematch.includes(mySymbol)) {
        message("Waiting for opponent's confirmation.");
      } else if (rematch.length) {
        message("Opponent wants a rematch!");
      } else {
        message("You are " + mySymbol);
      }

      render();
      if (freshResult) gameFinished();
    });

    socket.on("closed", data => {
      if (mode === "online" && data.code === roomCode) {
        returnHome(data.reason);
      }
    });
  }

  // Invite link
  $("invite").onclick = async () => {
    if (!roomCode || quickRoom) return;
    const url = new URL("/", location.origin);
    url.searchParams.set("room", roomCode);

    try {
      if (navigator.share) {
        await navigator.share({
          title: "XO Arena Pro",
          text: "Join my Speed Clash Tic Tac Toe match!",
          url: url.toString()
        });
      } else if (navigator.clipboard) {
        await navigator.clipboard.writeText(url.toString());
        message("Invitation link copied!");
      } else {
        message("Room code: " + roomCode);
      }
    } catch (error) {
      if (error.name !== "AbortError") {
        message("Share room code: " + roomCode);
      }
    }
  };

  const invite = new URLSearchParams(location.search).get("room");
  if (invite && /^[A-F0-9]{8}$/i.test(invite)) {
    $("joinForm").hidden = false;
    $("roomInput").value = invite.toUpperCase();
    message("Room invitation received. Tap JOIN.");
    history.replaceState({}, "", location.pathname);
  }

  // Keyboard 1-9 support
  document.addEventListener("keydown", event => {
    if (
      event.repeat || event.ctrlKey || event.altKey || event.metaKey ||
      event.target instanceof HTMLInputElement
    ) return;
    if (mode === "home") return;
    if (/^[1-9]$/.test(event.key)) play(Number(event.key) - 1);
  });

  // Local timeout checker
  setInterval(() => {
    if ((mode !== "ai" && mode !== "local") || game.result || !game.speed?.active) return;
    if (Speed.timeout(game, performance.now())) {
      clearTimeout(aiTimer);
      aiThinking = false;
      render();
      gameFinished();
    }
  }, 100);

  // Resync online timer when returning from background tab
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible" && mode === "online" && socket?.connected) {
      socket.emit("sync");
    }
  });

  updateNetwork();
})();
GAME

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
