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

  // Infinity Mode: each player keeps at most this many marks on the board.
  const INFINITY_LIMIT = 3;

  function createGame(options = {}) {
    const game = {
      board: Array(9).fill(""),
      turn: "X",
      round: 1,
      result: null,
      scores: { X: 0, O: 0, D: 0 }
    };
    if (options.infinity) {
      game.infinity = true;
      game.queue = { X: [], O: [] };
    }
    return game;
  }

  // Index of the mark that will vanish when `player` places their next mark,
  // or -1 when nothing will be removed.
  function fading(game, player = game?.turn) {
    if (!game?.infinity || game.result || !game.queue) return -1;
    const queue = game.queue[player];
    return queue && queue.length >= INFINITY_LIMIT ? queue[0] : -1;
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

    if (game.infinity) {
      if (!game.queue) game.queue = { X: [], O: [] };
      const queue = game.queue[player];
      while (queue.length >= INFINITY_LIMIT) {
        game.board[queue.shift()] = "";
      }
      queue.push(index);
    }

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
    if (game.infinity) game.queue = { X: [], O: [] };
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

  // ---------- Infinity Mode AI ----------
  // The game tree never ends, so search a bounded number of plies and let the
  // queues decide which marks disappear.
  function place(board, queues, player, index) {
    const nextBoard = [...board];
    const nextQueues = { X: [...queues.X], O: [...queues.O] };
    const queue = nextQueues[player];
    while (queue.length >= INFINITY_LIMIT) nextBoard[queue.shift()] = "";
    queue.push(index);
    nextBoard[index] = player;
    return { board: nextBoard, queues: nextQueues };
  }

  function infinitySearch(board, queues, player, depth, cache) {
    const result = winner(board);
    if (result && result.winner !== "D") {
      return result.winner === "O" ? 100 + depth : -100 - depth;
    }
    if (depth === 0) return 0;

    const key = board.map(v => v || "-").join("") + queues.X.join("") + "|" + queues.O.join("") + player + depth;
    if (cache.has(key)) return cache.get(key);

    const maximizing = player === "O";
    let best = maximizing ? -Infinity : Infinity;
    for (const index of available(board)) {
      const next = place(board, queues, player, index);
      const score = infinitySearch(next.board, next.queues, maximizing ? "X" : "O", depth - 1, cache);
      best = maximizing ? Math.max(best, score) : Math.min(best, score);
      if (maximizing ? best > 100 : best < -100) break;
    }
    cache.set(key, best);
    return best;
  }

  function infinityMove(board, queues, difficulty) {
    const free = available(board);
    if (!free.length) return null;
    if (difficulty === "easy") return random(free);

    const wins = player => free.filter(index => {
      const next = place(board, queues, player, index);
      const result = winner(next.board);
      return result && result.winner === player;
    });

    if (difficulty === "medium") {
      const own = wins("O");
      if (own.length) return own[0];
      const block = wins("X");
      if (block.length && Math.random() < 0.85) return block[0];
      if (!board[4] && Math.random() < 0.7) return 4;
      return random(free);
    }

    // Open boards branch widely: search a little shallower to stay well
    // under a frame budget on budget phones.
    const depth = free.length >= 7 ? 3 : 5;
    const cache = new Map();
    let bestScore = -Infinity;
    let choices = [];
    for (const index of free) {
      const next = place(board, queues, "O", index);
      const score = infinitySearch(next.board, next.queues, "X", depth, cache);
      if (score > bestScore) {
        bestScore = score;
        choices = [index];
      } else if (score === bestScore) {
        choices.push(index);
      }
    }
    return random(choices);
  }

  function computerMove(original, difficulty = "hard", options = {}) {
    if (options.queues) {
      if (winner(original)) return null;
      return infinityMove([...original], options.queues, difficulty);
    }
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
    INFINITY_LIMIT,
    createGame,
    fading,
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

  // `grace` delays the first clock (e.g. while the VS intro plays).
  function start(game, now, grace = 0) {
    game.speed = create();
    game.speed.started = now + Math.max(0, grace);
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

  // Milliseconds until the clock starts running (intro grace), else 0.
  function pending(game, now) {
    if (!game.speed?.active || game.speed.started === null) return 0;
    return Math.max(0, game.speed.started - now);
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

    // No moves while the intro grace is still running.
    if (pending(game, now) > 0) {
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
    pending,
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
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const Ranks = require("./public/ranks.js");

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

  CREATE TABLE IF NOT EXISTS players (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    avatar INTEGER NOT NULL DEFAULT 0,
    trophies INTEGER NOT NULL DEFAULT 0,
    wins INTEGER NOT NULL DEFAULT 0,
    losses INTEGER NOT NULL DEFAULT 0,
    matches INTEGER NOT NULL DEFAULT 0,
    streak INTEGER NOT NULL DEFAULT 0,
    best_streak INTEGER NOT NULL DEFAULT 0,
    speed_total_ms REAL NOT NULL DEFAULT 0,
    speed_moves INTEGER NOT NULL DEFAULT 0,
    best_avg_ms REAL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
  );

  CREATE INDEX IF NOT EXISTS players_rank ON players(trophies DESC, wins DESC);
`);

// ------------------------------------------------------------
// Safe, additive migrations for databases created by older builds.
// Only ADD COLUMN with defaults: existing rows and readers keep working.
// ------------------------------------------------------------
function addColumn(table, column, definition) {
  const columns = db.prepare("PRAGMA table_info(" + table + ")").all().map(c => c.name);
  if (!columns.includes(column)) {
    db.exec("ALTER TABLE " + table + " ADD COLUMN " + column + " " + definition);
  }
}

addColumn("matches", "mode", "TEXT NOT NULL DEFAULT 'speed'");
addColumn("matches", "x_player", "TEXT");
addColumn("matches", "o_player", "TEXT");
addColumn("players", "telegram_id", "TEXT");
// Verified Telegram photo (server-validated URL) and whether the player
// shows it (1, the default) or one of the built-in avatars (0).
addColumn("players", "telegram_photo_url", "TEXT");
addColumn("players", "use_telegram_photo", "INTEGER NOT NULL DEFAULT 1");

// ALTER TABLE cannot add UNIQUE, so a partial unique index enforces
// "one player row per Telegram account" while guests keep NULL.
db.exec("CREATE UNIQUE INDEX IF NOT EXISTS players_telegram ON players(telegram_id) WHERE telegram_id IS NOT NULL");

const insert = db.prepare(`
  INSERT INTO matches (
    id, created_at, round_number, winner, reason,
    x_average, o_average, x_moves, o_moves, board_json, history_json,
    mode, x_player, o_player
  )
  VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)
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

const selectPlayer = db.prepare("SELECT * FROM players WHERE id = ?");

const selectByTelegram = db.prepare("SELECT * FROM players WHERE telegram_id = ?");
const setTelegramPhoto = db.prepare("UPDATE players SET telegram_photo_url = ? WHERE id = ?");
const setPhotoChoice = db.prepare("UPDATE players SET use_telegram_photo = ? WHERE id = ? AND use_telegram_photo != ?");
const bindTelegram = db.prepare("UPDATE players SET telegram_id = ?, updated_at = ? WHERE id = ? AND telegram_id IS NULL");
const deletePlayer = db.prepare("DELETE FROM players WHERE id = ? AND telegram_id IS NULL");
const createTelegramPlayer = db.prepare(`
  INSERT INTO players (id, name, avatar, telegram_id, created_at, updated_at)
  VALUES (?,?,?,?,?,?)
  ON CONFLICT(id) DO NOTHING
`);
const mergeInto = db.prepare(`
  UPDATE players SET
    trophies = trophies + ?, wins = wins + ?, losses = losses + ?, matches = matches + ?,
    streak = MAX(streak, ?), best_streak = MAX(best_streak, ?),
    speed_total_ms = speed_total_ms + ?, speed_moves = speed_moves + ?,
    best_avg_ms = CASE
      WHEN ? IS NULL THEN best_avg_ms
      WHEN best_avg_ms IS NULL THEN ?
      ELSE MIN(best_avg_ms, ?) END,
    updated_at = ?
  WHERE id = ?
`);

const createPlayer = db.prepare(`
  INSERT INTO players (id, name, avatar, created_at, updated_at)
  VALUES (?,?,?,?,?)
  ON CONFLICT(id) DO NOTHING
`);

const renamePlayer = db.prepare(`
  UPDATE players SET name = ?, avatar = ?, updated_at = ?
  WHERE id = ? AND (name != ? OR avatar != ?)
`);

const updatePlayer = db.prepare(`
  UPDATE players SET
    name = ?, avatar = ?, trophies = ?, wins = ?, losses = ?, matches = ?,
    streak = ?, best_streak = ?, speed_total_ms = ?, speed_moves = ?,
    best_avg_ms = ?, updated_at = ?
  WHERE id = ?
`);

const topPlayers = db.prepare(`
  SELECT name, avatar, trophies, wins, losses, matches, streak, best_streak,
         best_avg_ms, speed_total_ms, speed_moves, telegram_id,
         telegram_photo_url, use_telegram_photo
  FROM players
  WHERE matches > 0
  ORDER BY trophies DESC, wins DESC, COALESCE(best_avg_ms, 1e12) ASC, created_at ASC
  LIMIT ?
`);

function average(values) {
  if (!values.length) return null;
  return values.reduce((a, b) => a + b, 0) / values.length;
}

function sum(values) {
  return values.reduce((a, b) => a + b, 0);
}

function insertMatch(id, game, xPlayer = null, oPlayer = null) {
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
    JSON.stringify(game.speed.history),
    game.infinity ? "infinity" : "speed",
    xPlayer,
    oPlayer
  );
}

// Backwards-compatible: store a finished match without player stats.
function save(id, game) {
  return insertMatch(id, game);
}

function publicPlayer(row) {
  if (!row) return null;
  const avgMs = row.speed_moves > 0 ? row.speed_total_ms / row.speed_moves : null;
  return {
    name: row.name,
    avatar: row.avatar,
    trophies: row.trophies,
    wins: row.wins,
    losses: row.losses,
    matches: row.matches,
    streak: row.streak,
    bestStreak: row.best_streak,
    avgMs: avgMs === null ? null : Math.round(avgMs),
    bestAvgMs: row.best_avg_ms === null || row.best_avg_ms === undefined ? null : Math.round(row.best_avg_ms),
    tier: Ranks.tier(row.trophies).id,
    verified: Boolean(row.telegram_id),
    photoUrl: activePhoto(row)
  };
}

// The photo is only ever one validated at sign-in; the player's choice
// decides whether it is shown.
function activePhoto(row) {
  return row.telegram_id && row.telegram_photo_url && row.use_telegram_photo !== 0 ? row.telegram_photo_url : null;
}

// `owner` adds what only the player themself should see: their stored
// Telegram photo even when they currently show a built-in avatar.
function getPlayer(id, { owner = false } = {}) {
  const row = selectPlayer.get(id);
  const player = publicPlayer(row);
  if (player && owner) {
    player.telegramPhotoUrl = row.telegram_id ? row.telegram_photo_url || null : null;
    player.usePhoto = row.use_telegram_photo !== 0;
  }
  return player;
}

// Keep a returning player's name/avatar fresh. Never creates rows:
// players are created only when they finish an online match.
function touchPlayer(id, name, avatar, usePhoto) {
  renamePlayer.run(name, avatar, Date.now(), id, name, avatar);
  if (typeof usePhoto === "boolean") setPhotoChoice.run(usePhoto ? 1 : 0, id, usePhoto ? 1 : 0);
  return getPlayer(id, { owner: true });
}

// A guest token may only drive an unbound row. Once a guest row is bound
// to (or merged into) a Telegram account, the guest token stops counting.
function guestUsable(id) {
  const row = selectPlayer.get(id);
  return !row || !row.telegram_id;
}

function telegramPlayerId(telegramId) {
  return crypto.createHash("sha256").update("xo-telegram:" + telegramId).digest("hex");
}

// Find or create the single player row for a verified Telegram account and,
// when the caller proves a guest identity (by its secret token), fold that
// guest's progress in. Never touches a guest row bound to another account.
// Returns { id, player, guest: "none" | "bound" | "merged" | "skipped" }.
function linkTelegram(telegramId, guestId, { name, avatar, rename = false, photoUrl }) {
  const tid = String(telegramId);
  if (!/^\d{1,20}$/.test(tid)) throw new Error("Invalid Telegram id");
  const now = Date.now();

  db.exec("BEGIN IMMEDIATE");
  try {
    let account = selectByTelegram.get(tid);
    let guest = guestId ? selectPlayer.get(guestId) : null;
    let outcome = "none";

    if (guest && guest.telegram_id) {
      // Already ours (same device again) or someone else's: never move it.
      outcome = guest.telegram_id === tid ? "none" : "skipped";
      guest = null;
    }

    if (!account && guest) {
      bindTelegram.run(tid, now, guest.id);
      account = selectByTelegram.get(tid);
      outcome = "bound";
    } else if (!account) {
      createTelegramPlayer.run(telegramPlayerId(tid), name, avatar, tid, now, now);
      account = selectByTelegram.get(tid);
    } else if (guest && guest.id !== account.id) {
      const bestAvg = guest.best_avg_ms === undefined ? null : guest.best_avg_ms;
      mergeInto.run(
        guest.trophies, guest.wins, guest.losses, guest.matches,
        guest.streak, guest.best_streak, guest.speed_total_ms, guest.speed_moves,
        bestAvg, bestAvg, bestAvg, now, account.id
      );
      deletePlayer.run(guest.id);
      outcome = "merged";
    }

    if (!account) throw new Error("Unable to create Telegram player");
    // A freshly bound row takes the sign-in name; an existing account is
    // renamed only when the player explicitly chose a nickname.
    if (outcome === "bound" || rename) {
      renamePlayer.run(name, avatar, now, account.id, name, avatar);
    }
    // Every verified sign-in refreshes the photo (or clears it when absent).
    if (photoUrl !== undefined) setTelegramPhoto.run(photoUrl || null, account.id);
    db.exec("COMMIT");
    return { id: account.id, player: getPlayer(account.id, { owner: true }), guest: outcome };
  } catch (error) {
    try { db.exec("ROLLBACK"); } catch {}
    throw error;
  }
}

function applyResult(player, symbol, game) {
  const now = Date.now();
  createPlayer.run(player.id, player.name, player.avatar, now, now);
  const row = selectPlayer.get(player.id);

  const won = game.result.winner === symbol;
  const delta = Ranks.reward(won, row.streak);
  const times = game.speed[symbol] || [];
  const matchAvg = times.length >= 3 ? average(times) : null;

  const next = {
    trophies: Math.max(0, row.trophies + delta),
    wins: row.wins + (won ? 1 : 0),
    losses: row.losses + (won ? 0 : 1),
    matches: row.matches + 1,
    streak: won ? row.streak + 1 : 0,
    speedTotal: row.speed_total_ms + sum(times),
    speedMoves: row.speed_moves + times.length
  };
  const bestStreak = Math.max(row.best_streak, next.streak);
  const bestAvg = matchAvg === null
    ? row.best_avg_ms
    : row.best_avg_ms === null ? matchAvg : Math.min(row.best_avg_ms, matchAvg);

  updatePlayer.run(
    player.name, player.avatar, next.trophies, next.wins, next.losses, next.matches,
    next.streak, bestStreak, next.speedTotal, next.speedMoves, bestAvg, now, player.id
  );

  return { delta: next.trophies - row.trophies, won, player: getPlayer(player.id) };
}

// Store a finished online match and update both players' trophies in one
// transaction. Player stats change only if the match row is new, so a retry
// can never double-count. `players` is { X: {id,name,avatar} | null, O: ... }.
function record(id, game, players = {}) {
  const x = players.X || null;
  const o = players.O || null;
  // The same person on both sides (two tabs) never earns trophies.
  const rated = Boolean(x && o && x.id !== o.id);

  db.exec("BEGIN IMMEDIATE");
  try {
    const result = insertMatch(id, game, x?.id || null, o?.id || null);
    const rewards = {};
    if (result.changes === 1 && rated) {
      rewards.X = applyResult(x, "X", game);
      rewards.O = applyResult(o, "O", game);
    }
    db.exec("COMMIT");
    return { changes: result.changes, rewards };
  } catch (error) {
    try { db.exec("ROLLBACK"); } catch {}
    throw error;
  }
}

function leaderboard(limit = 25) {
  const count = Math.max(1, Math.min(100, Number(limit) || 25));
  return topPlayers.all(count).map((row, index) => ({ rank: index + 1, ...publicPlayer(row) }));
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

module.exports = {
  save, record, getPlayer, touchPlayer, leaderboard, stats, health, close,
  linkTelegram, guestUsable, telegramPlayerId
};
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
SERVER

# ------------------------------------------------------------
# 6. Frontend HTML, CSS, Speed UI & Game Controller
# ------------------------------------------------------------

info "[6/9] Creating premium Neon Speed Clash interface..."

cat > public/index.html <<'HTML'
<!DOCTYPE html>
<html lang="en" data-theme="ice">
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
  <meta name="claude:search" content="A mobile arcade tic tac toe game on a 15-second clock. Play online with a nickname, avatar and trophy rank, against the computer or pass the phone. Infinity Mode keeps only three marks per player. Four arena themes, quick emotes, and a global leaderboard.">
  <meta name="xo-build" content="__BUILD__">
  <script>
    // Apply the saved theme before first paint: no flash, no layout shift.
    try {
      var t = localStorage.getItem("xo-theme");
      if (t === "gold" || t === "crimson" || t === "emerald") document.documentElement.dataset.theme = t;
    } catch (e) {}
  </script>
  <link rel="manifest" href="/manifest.webmanifest">
  <link rel="icon" href="/icon.svg" type="image/svg+xml">
  <link rel="apple-touch-icon" href="/icon-192.png">
  <link rel="stylesheet" href="/style.css">
  <!-- Telegram Mini App SDK: async, never blocks first paint -->
  <script async id="tgWebAppSdk" src="https://telegram.org/js/telegram-web-app.js"></script>
  <script defer src="/engine.js"></script>
  <script defer src="/socket.io/socket.io.js"></script>
  <script defer src="/speed.js"></script>
  <script defer src="/ranks.js"></script>
  <script defer src="/fx.js"></script>
  <script defer src="/sound.js"></script>
  <script defer src="/telegram.js"></script>
  <script defer src="/speed-ui.js"></script>
  <script defer src="/game.js"></script>
</head>
<body>
  <!-- Shared gradients for every X and O on the page -->
  <svg class="defs" aria-hidden="true" focusable="false">
    <defs>
      <!-- Stop colours come from the theme's CSS variables -->
      <linearGradient id="gx" x1="0" y1="0" x2="1" y2="1">
        <stop class="x1" offset="0"/>
        <stop class="x2" offset=".3"/>
        <stop class="x3" offset=".75"/>
        <stop class="x4" offset="1"/>
      </linearGradient>
      <linearGradient id="go" x1="0" y1="0" x2="1" y2="1">
        <stop class="o1" offset="0"/>
        <stop class="o2" offset=".3"/>
        <stop class="o3" offset=".75"/>
        <stop class="o4" offset="1"/>
      </linearGradient>
      <linearGradient id="gv" x1="0" y1="0" x2="0" y2="1">
        <stop offset="0" stop-color="#fff6cc"/>
        <stop offset=".45" stop-color="#ffd447"/>
        <stop offset="1" stop-color="#ff9d2e"/>
      </linearGradient>
      <radialGradient id="glowx"><stop class="gx-a" offset="0"/><stop class="gx-b" offset="1"/></radialGradient>
      <radialGradient id="glowo"><stop class="go-a" offset="0"/><stop class="go-b" offset="1"/></radialGradient>
      <radialGradient id="glowv"><stop offset="0" stop-color="#ffcf3d" stop-opacity=".6"/><stop offset="1" stop-color="#ffcf3d" stop-opacity="0"/></radialGradient>
      <symbol id="sx" viewBox="0 0 100 100">
        <path class="xs" d="M27 31L73 77M73 31L27 77" stroke-width="17" stroke-linecap="round" fill="none"/>
        <path d="M27 27L73 73M73 27L27 73" stroke="url(#gx)" stroke-width="17" stroke-linecap="round" fill="none"/>
        <path d="M29 24L45 40M71 24L58 37" stroke="#fff" stroke-opacity=".7" stroke-width="3.2" stroke-linecap="round" fill="none"/>
      </symbol>
      <symbol id="so" viewBox="0 0 100 100">
        <circle class="os" cx="50" cy="54" r="25" stroke-width="16" fill="none"/>
        <circle cx="50" cy="50" r="25" stroke="url(#go)" stroke-width="16" fill="none"/>
        <path d="M30 37A25 25 0 0 1 55 25.5" stroke="#fff" stroke-opacity=".75" stroke-width="3.2" stroke-linecap="round" fill="none"/>
      </symbol>
      <symbol id="sbolt" viewBox="0 0 100 100">
        <path d="M58 6L22 56h24l-8 38 40-54H52z" fill="#7a3d00" transform="translate(0 4)"/>
        <path d="M58 6L22 56h24l-8 38 40-54H52z" fill="url(#gv)"/>
        <path d="M54 14L32 50" stroke="#fff" stroke-opacity=".8" stroke-width="3" stroke-linecap="round"/>
      </symbol>
      <symbol id="strophy" viewBox="0 0 24 24">
        <path d="M7 3h10v4a5 5 0 0 1-10 0z" fill="currentColor"/>
        <path d="M7 5H4a3 3 0 0 0 3 4M17 5h3a3 3 0 0 1-3 4" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round"/>
        <path d="M10.5 12h3v4h-3zM8 17h8v3H8z" fill="currentColor"/>
      </symbol>
      <symbol id="stg" viewBox="0 0 24 24">
        <circle cx="12" cy="12" r="11" fill="#2aabee"/>
        <path d="M5.6 11.7l10.6-4.3c.5-.2 1 .1.8.9l-1.8 8.5c-.1.6-.5.7-1 .5l-2.8-2.1-1.4 1.3c-.2.2-.3.3-.6.3l.2-2.9 5.2-4.7c.2-.2 0-.3-.3-.1l-6.4 4-2.8-.9c-.6-.2-.6-.6.3-.5z" fill="#fff"/>
      </symbol>
      <symbol id="sshield" viewBox="0 0 24 24">
        <path d="M12 2l8 3v6c0 5-3.4 9.3-8 11-4.6-1.7-8-6-8-11V5z" fill="currentColor"/>
        <path d="M12 2l8 3v6c0 5-3.4 9.3-8 11z" fill="#000" fill-opacity=".18"/>
        <path d="M12 7l1.6 3.3 3.6.5-2.6 2.5.6 3.6L12 15.2l-3.2 1.7.6-3.6-2.6-2.5 3.6-.5z" fill="#fff" fill-opacity=".9"/>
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
          <button id="install" class="chip-btn chip-install" hidden>
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 4v11M7 10l5 5 5-5M5 20h14"/></svg>
            Install
          </button>
          <button id="leaderboardBtn" class="icon-btn icon-gold" aria-label="Leaderboard">
            <svg viewBox="0 0 24 24" aria-hidden="true"><use href="#strophy"/></svg>
          </button>
          <button id="sound" class="icon-btn" aria-label="Sound on" aria-pressed="true">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <path d="M11 5 6 9H3v6h3l5 4z" fill="currentColor" stroke-width="1.5"/>
              <g id="soundWaves"><path d="M15.5 9a4 4 0 0 1 0 6"/><path d="M18.5 6a8 8 0 0 1 0 12"/></g>
              <path id="mutedIcon" hidden d="m16 9 6 6m0-6-6 6"/>
            </svg>
          </button>
        </div>
      </header>

      <button id="profileBar" class="profile-bar" aria-label="Edit your profile">
        <span class="avatar avatar-lg" id="homeAvatar" data-avatar="0" aria-hidden="true">🦊</span>
        <span class="profile-main">
          <strong><span id="homeName">Player</span><svg class="tg-check" id="homeVerified" viewBox="0 0 24 24" aria-label="Telegram verified" hidden><use href="#stg"/></svg></strong>
          <span class="profile-sub">
            <span class="rank-badge" id="homeRank" data-tier="bronze"><svg aria-hidden="true"><use href="#sshield"/></svg><span>Bronze</span></span>
            <span class="rank-progress" aria-hidden="true"><i id="homeProgress"></i></span>
          </span>
        </span>
        <span class="profile-stats">
          <span class="trophies"><svg aria-hidden="true"><use href="#strophy"/></svg><b id="homeTrophies">0</b></span>
          <span class="streak" id="homeStreak" hidden>🔥 <b id="homeStreakValue">0</b></span>
        </span>
      </button>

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
        <div class="hero-piece hero-x" aria-hidden="true">
          <svg viewBox="0 0 120 120"><circle cx="60" cy="60" r="58" fill="url(#glowx)"/><use href="#sx" x="10" y="10" width="100" height="100"/></svg>
        </div>
        <div class="hero-piece hero-o" aria-hidden="true">
          <svg viewBox="0 0 120 120"><circle cx="60" cy="60" r="58" fill="url(#glowo)"/><use href="#so" x="10" y="10" width="100" height="100"/></svg>
        </div>
        <div class="hero-piece hero-bolt" aria-hidden="true">
          <svg viewBox="0 0 120 120"><circle cx="60" cy="60" r="56" fill="url(#glowv)"/><use href="#sbolt" x="22" y="18" width="76" height="76"/></svg>
        </div>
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
        <p id="modeBlurb">Tic tac toe on a 15-second clock. No line at the end? The faster player wins.</p>
      </div>

      <div class="lobby">
        <div class="mode-toggle" role="radiogroup" aria-label="Game mode">
          <i class="mode-pill" aria-hidden="true"></i>
          <button data-mode="speed" role="radio" aria-checked="true" class="selected">⚡ Speed Clash</button>
          <button data-mode="infinity" role="radio" aria-checked="false">∞ Infinity</button>
        </div>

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

        <div class="theme-row">
          <h2 class="group-title">Arena theme</h2>
          <div class="themes" role="radiogroup" aria-label="Arena theme">
            <button class="swatch" data-theme-pick="ice" role="radio" aria-checked="true" aria-label="Cyber Ice"><i></i><span>Cyber Ice</span></button>
            <button class="swatch" data-theme-pick="gold" role="radio" aria-checked="false" aria-label="Royal Gold"><i></i><span>Royal Gold</span></button>
            <button class="swatch" data-theme-pick="crimson" role="radio" aria-checked="false" aria-label="Crimson Fury"><i></i><span>Crimson Fury</span></button>
            <button class="swatch" data-theme-pick="emerald" role="radio" aria-checked="false" aria-label="Emerald Matrix"><i></i><span>Emerald Matrix</span></button>
          </div>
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
          <span class="plate-face">
            <span class="avatar" id="avatarX" aria-hidden="true">🦊</span>
            <svg class="plate-mark" viewBox="0 0 100 100" aria-hidden="true"><use href="#sx"/></svg>
          </span>
          <div class="plate-info">
            <small id="labelX">You</small>
            <span class="plate-avg"><i class="tier-dot" id="tierX" data-tier="bronze"></i>avg <b id="avgX">--</b></span>
          </div>
          <strong id="scoreX" class="plate-score">0</strong>
        </div>
        <div class="plate plate-o" id="cardO">
          <strong id="scoreO" class="plate-score">0</strong>
          <div class="plate-info">
            <small id="labelO">Computer</small>
            <span class="plate-avg">avg <b id="avgO">--</b><i class="tier-dot" id="tierO" data-tier="bronze"></i></span>
          </div>
          <span class="plate-face">
            <span class="avatar" id="avatarO" aria-hidden="true">🤖</span>
            <svg class="plate-mark" viewBox="0 0 100 100" aria-hidden="true"><use href="#so"/></svg>
          </span>
        </div>
        <span class="plate-vs" id="scoreD" aria-label="Round">1</span>
      </div>

      <p class="turn" aria-live="polite"><i id="turnDot"></i><span id="status">Your turn</span></p>

      <div class="stage">
        <div class="board-shell" id="boardShell" data-turn="X">
          <i class="turn-glow glow-x" aria-hidden="true"></i>
          <i class="turn-glow glow-o" aria-hidden="true"></i>
          <svg class="ring" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
            <path class="ring-track" d="M50 1.2H90.8A8 8 0 0 1 98.8 9.2V90.8A8 8 0 0 1 90.8 98.8H9.2A8 8 0 0 1 1.2 90.8V9.2A8 8 0 0 1 9.2 1.2Z"/>
            <path class="ring-bar" id="speedProgress" pathLength="1" d="M50 1.2H90.8A8 8 0 0 1 98.8 9.2V90.8A8 8 0 0 1 90.8 98.8H9.2A8 8 0 0 1 1.2 90.8V9.2A8 8 0 0 1 9.2 1.2Z"/>
          </svg>
          <div class="emote-layer" id="emoteLayer" aria-hidden="true"></div>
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

      <div class="emotes" id="emotes" role="group" aria-label="Quick emotes" hidden></div>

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
      <p id="rewardChip" class="reward-chip" hidden></p>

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

    <!-- ======================= VS CLASH INTRO ======================= -->
    <div id="vsIntro" class="vs" aria-hidden="true" hidden>
      <div class="vs-side vs-x">
        <span class="avatar avatar-xl" id="vsAvatarX">🦊</span>
        <strong id="vsNameX">You</strong>
        <span class="rank-badge" id="vsRankX" data-tier="bronze"><svg><use href="#sshield"/></svg><span>Bronze</span></span>
      </div>
      <div class="vs-mark"><span>VS</span></div>
      <div class="vs-side vs-o">
        <span class="avatar avatar-xl" id="vsAvatarO">🤖</span>
        <strong id="vsNameO">Rival</strong>
        <span class="rank-badge" id="vsRankO" data-tier="bronze"><svg><use href="#sshield"/></svg><span>Bronze</span></span>
      </div>
      <p class="vs-mode" id="vsMode">Speed Clash</p>
    </div>

    <!-- ======================= MODALS ======================= -->
    <div id="modalScrim" class="scrim modal-scrim" hidden></div>

    <section id="profileModal" class="modal" role="dialog" aria-modal="true" aria-labelledby="profileTitle" hidden>
      <header class="modal-head">
        <h2 id="profileTitle">Your profile</h2>
        <button class="icon-btn" data-close aria-label="Close">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>
        </button>
      </header>
      <label class="field">
        <span>Nickname</span>
        <input id="nameInput" maxlength="16" autocomplete="nickname" spellcheck="false" placeholder="Pick a nickname">
      </label>
      <div class="field">
        <span>Avatar</span>
        <div class="avatar-grid" id="avatarGrid" role="radiogroup" aria-label="Avatar"></div>
      </div>
      <div class="tg-card" id="tgCard" hidden>
        <div class="tg-verified" id="tgVerified" hidden>
          <svg aria-hidden="true"><use href="#stg"/></svg>
          <span><strong>Telegram Verified</strong><small id="tgWho"></small></span>
          <button type="button" class="chip-btn chip-quiet" id="tgLogout">Sign out</button>
        </div>
        <div class="tg-signin" id="tgSignin" hidden>
          <p>Sign in with Telegram to keep your trophies on every device.</p>
          <div class="tg-widget" id="tgWidget"></div>
        </div>
      </div>
      <div class="rank-card">
        <span class="rank-badge rank-badge-lg" id="profileRank" data-tier="bronze"><svg aria-hidden="true"><use href="#sshield"/></svg><span>Bronze</span></span>
        <div class="rank-meter"><i id="profileProgress"></i></div>
        <small id="profileNext">100 trophies to Silver</small>
        <dl class="rank-stats">
          <div><dt>Trophies</dt><dd id="pTrophies">0</dd></div>
          <div><dt>Wins</dt><dd id="pWins">0</dd></div>
          <div><dt>Streak</dt><dd id="pStreak">0</dd></div>
          <div><dt>Best</dt><dd id="pBest">0</dd></div>
        </dl>
        <small class="rank-note">Trophies come from online matches: win +30 (+5 per streak), lose −12.</small>
      </div>
      <button id="profileSave" class="btn btn-primary">Save</button>
    </section>

    <section id="leaderboardModal" class="modal modal-tall" role="dialog" aria-modal="true" aria-labelledby="boardTitle" hidden>
      <header class="modal-head">
        <h2 id="boardTitle">Leaderboard</h2>
        <button class="icon-btn" data-close aria-label="Close">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>
        </button>
      </header>
      <p class="modal-sub">Top 25 players by trophies</p>
      <ol class="board-list" id="boardList"></ol>
      <p class="board-empty" id="boardEmpty" hidden>No ranked matches yet. Win online to be first!</p>
    </section>

    <div id="message" class="toast" role="status" aria-live="polite"></div>
  </main>
</body>
</html>
HTML

cat > public/style.css <<'CSS'
/* XO Arena Pro — studio arcade build. Mobile-first, compositor-friendly:
   only transform and opacity animate; no animated blur, no backdrop-filter,
   no layout-affecting properties in any keyframes. Themes swap colour
   variables only, so changing theme never shifts layout. */

@font-face { font-family: "Shoulders"; font-weight: 600; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }
@font-face { font-family: "Shoulders"; font-weight: 800; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }
@font-face { font-family: "Figtree"; font-weight: 500; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }
@font-face { font-family: "Figtree"; font-weight: 700; font-display: swap; src: url(data:font/woff2;base64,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) format("woff2"); }

:root {
  color-scheme: dark;
  --alarm: #ff6a3d;
  --text: #f4f1ff;
  --display: "Shoulders", "Arial Narrow", Impact, system-ui, sans-serif;
  --ui: "Figtree", system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  --turn: var(--ice);
  --ease-out: cubic-bezier(.2, .9, .25, 1);
  --ease-spring: cubic-bezier(.34, 1.56, .64, 1);
  --safe-t: env(safe-area-inset-top, 0px);
  --safe-b: env(safe-area-inset-bottom, 0px);
}


/* ---------- Arena themes (colour variables only) ---------- */
:root, [data-theme="ice"] {
  --ink: #0e0a24;
  --line: rgba(190, 178, 255, .14);
  --haze: #b4add9;
  --dim: #8079ad;
  --volt: #ffcf3d;
  --ice: #3df5e4; --x-1: #e9fffd; --x-2: #6ffbee; --x-3: #20c9d6; --x-4: #1497b8; --x-shade: #06404d;
  --rose: #ff5aa5; --o-1: #fff0f8; --o-2: #ff86c0; --o-3: #f2388f; --o-4: #b81d6c; --o-shade: #5c0c34;
  --bg-1: #3a2a9a; --bg-2: #23186a; --bg-3: #3d0f45; --bg-4: #0b3b4f;
  --panel-hi: #2d2370; --panel-lo: #221a58; --panel-edge: #130e36;
  --shell-hi: #241b5e; --shell-lo: #130d36;
  --cell-1: #30277a; --cell-2: #231b5c; --cell-3: #1b1449; --cell-edge: #0d0928;
  --sheet-1: #2c2274; --sheet-2: #1c1550; --sheet-3: #160f40;
  --field: #120d33;
}
[data-theme="gold"] {
  --ink: #0c0a17;
  --line: rgba(255, 222, 160, .15);
  --haze: #d9ccab;
  --dim: #9c8f72;
  --volt: #ffe9a8;
  --ice: #ffcc4d; --x-1: #fff8dc; --x-2: #ffe07a; --x-3: #f2b01f; --x-4: #b5760c; --x-shade: #4a2e00;
  --rose: #b48cff; --o-1: #f4eeff; --o-2: #cfb5ff; --o-3: #9a6bff; --o-4: #6a3fd1; --o-shade: #2a1260;
  --bg-1: #5a4513; --bg-2: #2a1f3d; --bg-3: #3a1644; --bg-4: #16264a;
  --panel-hi: #2c2542; --panel-lo: #1f1a31; --panel-edge: #0d0b18;
  --shell-hi: #241e38; --shell-lo: #110e1f;
  --cell-1: #2f2849; --cell-2: #221d38; --cell-3: #1a162c; --cell-edge: #090712;
  --sheet-1: #2e2645; --sheet-2: #1f1a31; --sheet-3: #171326;
  --field: #110e1f;
}
[data-theme="crimson"] {
  --ink: #12060a;
  --line: rgba(255, 175, 175, .14);
  --haze: #e2b5b9;
  --dim: #a3737a;
  --volt: #ffe14d;
  --ice: #ff4d5e; --x-1: #ffe9eb; --x-2: #ff8f99; --x-3: #ef2a3e; --x-4: #a6101f; --x-shade: #470610;
  --rose: #ffa63d; --o-1: #fff4e0; --o-2: #ffc87c; --o-3: #f58a12; --o-4: #b05800; --o-shade: #4a2400;
  --bg-1: #7a1626; --bg-2: #3a0a14; --bg-3: #4a1c05; --bg-4: #2a0a2c;
  --panel-hi: #3b1521; --panel-lo: #2a0f18; --panel-edge: #14050a;
  --shell-hi: #300f19; --shell-lo: #17060c;
  --cell-1: #431826; --cell-2: #30101b; --cell-3: #250b14; --cell-edge: #0f0307;
  --sheet-1: #3d1622; --sheet-2: #2a0f18; --sheet-3: #200b12;
  --field: #1a070d;
}
[data-theme="emerald"] {
  --ink: #03110b;
  --line: rgba(140, 255, 190, .13);
  --haze: #a9dabf;
  --dim: #6b9b81;
  --volt: #e6ff5c;
  --ice: #3dff8a; --x-1: #e8fff1; --x-2: #8dffbb; --x-3: #1fd46b; --x-4: #0e8c44; --x-shade: #023b19;
  --rose: #3dd2ff; --o-1: #e8fbff; --o-2: #8ae6ff; --o-3: #1fb0e6; --o-4: #0a74a6; --o-shade: #022d40;
  --bg-1: #0d5c34; --bg-2: #06301c; --bg-3: #08393a; --bg-4: #1c3a07;
  --panel-hi: #103526; --panel-lo: #0a251a; --panel-edge: #03100a;
  --shell-hi: #0c2c1e; --shell-lo: #05170f;
  --cell-1: #113f2b; --cell-2: #0b2d1f; --cell-3: #082317; --cell-edge: #020b06;
  --sheet-1: #113726; --sheet-2: #0a251a; --sheet-3: #071c13;
  --field: #061a11;
}

/* SVG gradient stops follow the theme */
.x1 { stop-color: var(--x-1); } .x2 { stop-color: var(--x-2); } .x3 { stop-color: var(--x-3); } .x4 { stop-color: var(--x-4); }
.o1 { stop-color: var(--o-1); } .o2 { stop-color: var(--o-2); } .o3 { stop-color: var(--o-3); } .o4 { stop-color: var(--o-4); }
.gx-a { stop-color: var(--ice); stop-opacity: .55; } .gx-b { stop-color: var(--ice); stop-opacity: 0; }
.go-a { stop-color: var(--rose); stop-opacity: .55; } .go-b { stop-color: var(--rose); stop-opacity: 0; }
.xs { stroke: var(--x-shade); }
.os { stroke: var(--o-shade); }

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
    radial-gradient(120% 55% at 50% -8%, var(--bg-1) 0%, var(--bg-2) 30%, transparent 62%),
    radial-gradient(70% 40% at 0% 100%, var(--bg-3) 0%, transparent 70%),
    radial-gradient(70% 40% at 100% 85%, var(--bg-4) 0%, transparent 70%),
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
  background: color-mix(in srgb, var(--ice) 10%, transparent);
  border: 1px solid color-mix(in srgb, var(--ice) 28%, transparent);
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
  height: clamp(124px, 23dvh, 210px);
  margin: 6px -18px 0;
  overflow: hidden;
  contain: strict;
}
.hero-floor, .hero-streaks { position: absolute; inset: 0; width: 100%; height: 100%; }
/* Static mask on the floor art only: softens the top edge under the profile bar */
.hero-floor { -webkit-mask-image: linear-gradient(transparent, #000 30%); mask-image: linear-gradient(transparent, #000 30%); }
.hero::after { content: ""; position: absolute; left: 0; right: 0; bottom: 0; height: 45%; background: linear-gradient(transparent, var(--ink) 92%); pointer-events: none; }
.hero-piece { z-index: 1; }
.hero-piece { position: absolute; will-change: transform; }
.hero-piece svg { width: 100%; height: 100%; overflow: visible; }
.hero-x { width: 40%; max-width: 168px; aspect-ratio: 1; left: 9%; top: 6%; animation: bobX 3.6s ease-in-out infinite alternate; }
.hero-o { width: 38%; max-width: 160px; aspect-ratio: 1; right: 8%; top: 22%; animation: bobO 4.2s ease-in-out infinite alternate; }
.hero-bolt { width: 21%; max-width: 92px; aspect-ratio: 1; left: 41%; top: 2%; animation: bobB 2.8s ease-in-out infinite alternate; }

@keyframes bobX { from { transform: translate3d(0, 0, 0) rotate(-14deg); } to { transform: translate3d(0, -10px, 0) rotate(-8deg); } }
@keyframes bobO { from { transform: translate3d(0, 0, 0) rotate(12deg); } to { transform: translate3d(0, 9px, 0) rotate(4deg); } }
@keyframes bobB { from { transform: translate3d(0, 4px, 0) rotate(-6deg) scale(.96); } to { transform: translate3d(0, -6px, 0) rotate(6deg) scale(1.04); } }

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
  background: linear-gradient(180deg, var(--panel-hi), var(--panel-lo));
  border: 1px solid var(--line);
  box-shadow: 0 4px 0 var(--panel-edge), inset 0 1px 0 rgba(255,255,255,.08);
}
.btn-tile svg { width: 19px; height: 19px; flex: none; color: var(--ice); }
#joinToggle svg { color: var(--rose); }
.btn-tile.is-pressed { transform: translate3d(0, 3px, 0); box-shadow: 0 1px 0 var(--panel-edge), inset 0 1px 0 rgba(255,255,255,.08); }
.btn-tile[aria-expanded="true"] { border-color: color-mix(in srgb, var(--rose) 45%, transparent); }

.join { display: flex; gap: 10px; animation: drop .26s var(--ease-out); }
@keyframes drop { from { opacity: 0; transform: translate3d(0, -8px, 0); } to { opacity: 1; transform: none; } }
.join input {
  flex: 1;
  min-width: 0;
  height: 54px;
  padding: 0 16px;
  border-radius: 16px;
  background: var(--field);
  border: 1.5px solid var(--line);
  font: 800 22px/1 var(--display);
  letter-spacing: 3px;
  text-transform: uppercase;
  -webkit-user-select: text;
  user-select: text;
}
.join input::placeholder { font: 500 15px var(--ui); letter-spacing: 0; text-transform: none; color: var(--dim); }
.join input:focus { border-color: var(--rose); }
.btn-join { height: 54px; padding: 0 22px; border-radius: 16px; font: 800 20px/1 var(--display); text-transform: uppercase; background: var(--rose); color: var(--o-shade); box-shadow: 0 4px 0 var(--o-4); }
.btn-join.is-pressed { transform: translate3d(0, 3px, 0); box-shadow: 0 1px 0 var(--o-4); }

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
  background: linear-gradient(170deg, var(--panel-hi), var(--panel-lo));
  border: 1px solid var(--line);
  box-shadow: 0 5px 0 var(--panel-edge), inset 0 1px 0 rgba(255,255,255,.08);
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
  background: radial-gradient(closest-side, color-mix(in srgb, var(--ice) 22%, transparent), transparent);
  pointer-events: none;
}
.btn-mode-local::before { background: radial-gradient(closest-side, color-mix(in srgb, var(--rose) 22%, transparent), transparent); }
.btn-mode.is-pressed { transform: translate3d(0, 4px, 0); box-shadow: 0 1px 0 var(--panel-edge), inset 0 1px 0 rgba(255,255,255,.08); }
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
.levels button.selected { color: var(--x-shade); }
.levels-pill {
  position: absolute;
  top: 4px; left: 4px; bottom: 4px;
  width: calc((100% - 8px) / 3);
  border-radius: 10px;
  background: linear-gradient(180deg, var(--x-2), var(--ice));
  box-shadow: 0 3px 10px color-mix(in srgb, var(--ice) 30%, transparent);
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
  background: linear-gradient(180deg, var(--panel-hi), var(--panel-lo));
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
.plate-mark { width: 34px; height: 34px; flex: none; overflow: visible; }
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
  /* Dark glass slab: lit top edge, bevelled sides, deep inner well */
  background:
    linear-gradient(160deg, rgba(255,255,255,.10) 0%, rgba(255,255,255,0) 28%),
    linear-gradient(180deg, var(--shell-hi), var(--shell-lo));
  box-shadow:
    0 2px 0 rgba(255,255,255,.04),
    0 10px 0 -2px var(--cell-edge),
    0 24px 44px rgba(0,0,0,.5),
    inset 0 1.5px 0 rgba(255,255,255,.16),
    inset 0 -2px 0 rgba(0,0,0,.35),
    inset 0 0 0 1px rgba(255,255,255,.05);
}
/* Specular rim: a static sheen along the top-left edge */
.board-shell::after {
  content: "";
  position: absolute;
  inset: 0;
  border-radius: inherit;
  pointer-events: none;
  background: linear-gradient(135deg, rgba(255,255,255,.22) 0%, rgba(255,255,255,0) 14%, rgba(255,255,255,0) 86%, rgba(255,255,255,.06) 100%);
  -webkit-mask: linear-gradient(#000 0 0) content-box, linear-gradient(#000 0 0);
  -webkit-mask-composite: xor;
  mask: linear-gradient(#000 0 0) content-box exclude, linear-gradient(#000 0 0);
  padding: 1.5px;
}
/* Turn glow: two static glows cross-faded with opacity only */
.turn-glow {
  position: absolute;
  inset: -2px;
  border-radius: 28px;
  pointer-events: none;
  opacity: 0;
  transition: opacity .35s ease;
  will-change: opacity;
}
.glow-x { box-shadow: 0 0 26px 2px color-mix(in srgb, var(--ice) 45%, transparent), 0 0 70px 6px color-mix(in srgb, var(--ice) 16%, transparent); }
.glow-o { box-shadow: 0 0 26px 2px color-mix(in srgb, var(--rose) 45%, transparent), 0 0 70px 6px color-mix(in srgb, var(--rose) 16%, transparent); }
.board-shell[data-turn="X"]:not(.idle) .glow-x,
.board-shell[data-turn="O"]:not(.idle) .glow-o { opacity: 1; animation: breathe 2.4s ease-in-out infinite alternate; }
.board-shell.warn .turn-glow { animation-duration: .5s; }
@keyframes breathe { from { opacity: .55; } to { opacity: 1; } }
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

.board {
  position: relative;
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  grid-template-rows: repeat(3, 1fr);
  gap: 8px;
  width: 100%;
  height: 100%;
}

.cell {
  position: relative;
  border-radius: 16px;
  /* Bevelled glass key: top sheen, inner depth, a hard drop edge */
  background:
    linear-gradient(180deg, rgba(255,255,255,.09) 0%, rgba(255,255,255,0) 42%),
    linear-gradient(160deg, var(--cell-1) 0%, var(--cell-2) 55%, var(--cell-3) 100%);
  box-shadow:
    inset 0 1.5px 0 rgba(255,255,255,.14),
    inset 0 -4px 0 rgba(0,0,0,.28),
    inset 0 0 0 1px rgba(255,255,255,.04),
    0 4px 0 var(--cell-edge),
    0 8px 14px -6px rgba(0,0,0,.6);
  overflow: visible;
}
.cell:disabled { cursor: default; }
.cell.is-pressed { transform: scale(.93); transition-duration: .06s; }
.cell.dim { opacity: .38; transition: opacity .4s ease; }
.cell.win { animation: winPulse .9s var(--ease-spring) both; animation-delay: calc(var(--wi, 0) * 90ms); z-index: 1; }
@keyframes winPulse { 0% { transform: scale(1); } 40% { transform: scale(1.1); } 100% { transform: scale(1.03); } }
.cell.win::before {
  content: "";
  position: absolute;
  inset: 0;
  border-radius: inherit;
  border: 2px solid var(--wc, var(--ice));
  box-shadow: 0 0 24px -2px var(--wc, var(--ice)), inset 0 0 22px -8px var(--wc, var(--ice));
  animation: fadeIn .3s ease both;
}
.cell.speedflash { animation: speedFlash .7s ease both; animation-delay: calc(var(--wi, 0) * 40ms); }
@keyframes speedFlash { 0% { transform: scale(1); } 30% { transform: scale(.92); } 70% { transform: scale(1.04); } 100% { transform: scale(1); } }
@keyframes fadeIn { from { opacity: 0; } to { opacity: 1; } }

/* Marks: shared symbols + stroke-draw entry */
.mark { position: absolute; inset: 8%; pointer-events: none; animation: pop .42s var(--ease-spring) both; }
.mark svg { width: 100%; height: 100%; overflow: visible; }
.mark .draw { stroke-dasharray: 1 1; stroke-dashoffset: 1; animation: draw .2s ease-out forwards; }
.mark .draw.d2 { animation-delay: .1s; }
.mark .after { opacity: 0; animation: fadeIn .2s .22s ease forwards; }
.mark .glow { opacity: 0; animation: glowIn .5s .05s ease forwards; }
@keyframes draw { to { stroke-dashoffset: 0; } }
@keyframes pop { 0% { transform: scale(.55) rotate(-10deg); } 60% { transform: scale(1.08) rotate(2deg); } 100% { transform: scale(1) rotate(0); } }
@keyframes glowIn { 0% { opacity: 0; } 40% { opacity: 1; } 100% { opacity: .55; } }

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
  background: linear-gradient(180deg, var(--sheet-1) 0%, var(--sheet-2) 40%, var(--sheet-3) 100%);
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
.race-x i { background: linear-gradient(90deg, var(--x-4), var(--ice)); }
.race-o i { background: linear-gradient(90deg, var(--o-4), var(--rose)); }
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

/* ---------- Profile, ranks & avatars ---------- */
.avatar {
  display: inline-grid;
  place-items: center;
  flex: none;
  width: 34px;
  height: 34px;
  border-radius: 50%;
  font-size: 19px;
  line-height: 1;
  background: radial-gradient(circle at 35% 30%, rgba(255,255,255,.35), transparent 55%), var(--av, #4a3fb0);
  box-shadow: inset 0 -2px 0 rgba(0,0,0,.25), 0 0 0 2px rgba(255,255,255,.12);
}
.avatar[data-avatar="0"] { --av: #e0662a; } .avatar[data-avatar="1"] { --av: #3a7bd5; }
.avatar[data-avatar="2"] { --av: #1f9d6b; } .avatar[data-avatar="3"] { --av: #7a3fd1; }
.avatar[data-avatar="4"] { --av: #d99a1e; } .avatar[data-avatar="5"] { --av: #8a5a3a; }
.avatar[data-avatar="6"] { --av: #2d2d48; } .avatar[data-avatar="7"] { --av: #d14a9a; }
.avatar[data-avatar="ai"] { --av: #1f5c66; }
/* Telegram photo laid over the emoji; it fades in once loaded and removes
   itself on error, so the emoji underneath is the fallback. */
.avatar { position: relative; overflow: hidden; }
.avatar-photo {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  border-radius: 50%;
  object-fit: cover;
  opacity: 0;
  transition: opacity .2s ease;
  pointer-events: none;
  user-select: none;
}
.avatar-photo.is-loaded { opacity: 1; }
.avatar-grid .photo-choice { position: relative; gap: 2px; }
.avatar-grid .photo-choice small { font-size: 10px; font-weight: 700; letter-spacing: .04em; color: #7cc8ff; }
.avatar-grid .photo-choice[hidden] { display: none; }
.avatar-lg { width: 46px; height: 46px; font-size: 26px; }
.avatar-xl { width: 92px; height: 92px; font-size: 52px; box-shadow: inset 0 -4px 0 rgba(0,0,0,.25), 0 0 0 4px rgba(255,255,255,.16), 0 14px 30px rgba(0,0,0,.45); }

.rank-badge {
  --tier: #c98a4b;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  height: 20px;
  padding: 0 8px 0 4px;
  border-radius: 10px;
  font-size: 11px;
  font-weight: 700;
  letter-spacing: .3px;
  text-transform: uppercase;
  white-space: nowrap;
  color: var(--tier);
  background: color-mix(in srgb, var(--tier) 16%, transparent);
  box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--tier) 38%, transparent);
}
.rank-badge svg { width: 14px; height: 14px; color: var(--tier); }
.rank-badge-lg { height: 30px; font-size: 14px; padding: 0 12px 0 6px; border-radius: 15px; }
.rank-badge-lg svg { width: 20px; height: 20px; }
[data-tier="bronze"] { --tier: #e09155; }
[data-tier="silver"] { --tier: #c9d3e6; }
[data-tier="gold"] { --tier: #ffd04a; }
[data-tier="diamond"] { --tier: #7fe4ff; }
[data-tier="neon"] { --tier: #ff6bf2; }
.tier-dot { display: inline-block; width: 7px; height: 7px; margin: 0 5px 1px; border-radius: 50%; background: var(--tier); box-shadow: 0 0 0 2px color-mix(in srgb, var(--tier) 25%, transparent); vertical-align: middle; }

.profile-bar {
  display: flex;
  align-items: center;
  gap: 12px;
  flex: none;
  margin-top: 10px;
  padding: 9px 12px 9px 9px;
  border-radius: 20px;
  text-align: left;
  background: linear-gradient(180deg, var(--panel-hi), var(--panel-lo));
  border: 1px solid var(--line);
  box-shadow: 0 4px 0 var(--panel-edge), inset 0 1px 0 rgba(255,255,255,.08);
  transition: transform .16s var(--ease-out);
}
.profile-bar.is-pressed { transform: translate3d(0, 3px, 0); }
.profile-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 4px; }
.profile-main strong { font: 800 21px/1 var(--display); letter-spacing: .3px; text-transform: uppercase; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.profile-sub { display: flex; align-items: center; gap: 8px; min-width: 0; }
.rank-progress { flex: 1; max-width: 90px; height: 5px; border-radius: 3px; background: rgba(255,255,255,.08); overflow: hidden; }
.rank-progress i, .rank-meter i { display: block; height: 100%; border-radius: inherit; background: var(--tier, var(--volt)); transform-origin: left; transform: scaleX(var(--p, 0)); transition: transform .6s var(--ease-out); }
.profile-stats { display: flex; flex-direction: column; align-items: flex-end; gap: 3px; flex: none; }
.trophies { display: inline-flex; align-items: center; gap: 5px; font: 800 22px/1 var(--display); color: var(--volt); font-variant-numeric: tabular-nums; }
.trophies svg { width: 18px; height: 18px; color: var(--volt); }
.streak { font-size: 13px; font-weight: 700; color: #ffb35c; }
.streak.hot { animation: flame 1.2s ease-in-out infinite alternate; }
@keyframes flame { from { transform: scale(1); } to { transform: scale(1.12); } }

.icon-gold { color: var(--volt); }
.icon-gold svg { width: 21px; height: 21px; }
.chip-install { height: 36px; padding: 0 11px; font-size: 13px; }

/* ---------- Mode toggle ---------- */
.mode-toggle {
  position: relative;
  display: grid;
  grid-template-columns: 1fr 1fr;
  padding: 4px;
  border-radius: 16px;
  background: rgba(0,0,0,.28);
  border: 1px solid var(--line);
}
.mode-toggle button { position: relative; z-index: 1; height: 40px; border-radius: 12px; font-weight: 700; font-size: 15px; color: var(--haze); transition: color .2s ease; }
.mode-toggle button.selected { color: var(--x-shade); }
.mode-pill {
  position: absolute;
  top: 4px; left: 4px; bottom: 4px;
  width: calc((100% - 8px) / 2);
  border-radius: 12px;
  background: linear-gradient(180deg, var(--x-2), var(--ice));
  box-shadow: 0 3px 12px color-mix(in srgb, var(--ice) 30%, transparent), inset 0 1px 0 rgba(255,255,255,.5);
  transform: translate3d(calc(var(--m, 0) * 100%), 0, 0);
  transition: transform .32s var(--ease-spring);
  will-change: transform;
}

/* ---------- Theme picker ---------- */
.theme-row { display: flex; flex-direction: column; gap: 8px; }
.themes { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; }
.swatch {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  padding: 8px 4px 7px;
  border-radius: 14px;
  font-size: 11px;
  font-weight: 700;
  color: var(--haze);
  background: rgba(255,255,255,.04);
  border: 1.5px solid var(--line);
  transition: transform .16s var(--ease-out), border-color .2s ease;
}
.swatch i { width: 34px; height: 34px; border-radius: 50%; box-shadow: inset 0 -3px 0 rgba(0,0,0,.25), 0 0 0 2px rgba(255,255,255,.1); }
.swatch[data-theme-pick="ice"] i { background: conic-gradient(from 200deg, #3df5e4 0 50%, #ff5aa5 50% 100%); }
.swatch[data-theme-pick="gold"] i { background: conic-gradient(from 200deg, #ffcc4d 0 50%, #b48cff 50% 100%); }
.swatch[data-theme-pick="crimson"] i { background: conic-gradient(from 200deg, #ff4d5e 0 50%, #ffa63d 50% 100%); }
.swatch[data-theme-pick="emerald"] i { background: conic-gradient(from 200deg, #3dff8a 0 50%, #3dd2ff 50% 100%); }
.swatch span { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 100%; }
.swatch[aria-checked="true"] { border-color: var(--ice); color: var(--text); }
.swatch.is-pressed { transform: scale(.94); }

/* ---------- Plates: avatar + mark ---------- */
.plate-face { position: relative; flex: none; width: 38px; height: 38px; }
.plate-face .avatar { width: 38px; height: 38px; font-size: 21px; }
.plate-face .plate-mark { position: absolute; width: 20px; height: 20px; right: -6px; bottom: -5px; }
.plate-o .plate-face .plate-mark { right: auto; left: -6px; }

/* ---------- Infinity: oldest mark warning + clean vanish ---------- */
.cell.fading .mark { animation: pop .42s var(--ease-spring) both, fadeWarn .8s ease-in-out .2s infinite alternate; }
@keyframes fadeWarn { from { opacity: 1; } to { opacity: .32; } }
.mark.vanish { animation: vanish .28s var(--ease-out) forwards !important; }
@keyframes vanish { to { opacity: 0; transform: scale(.4) rotate(14deg); } }
.match-title .mode-tag { display: inline-block; margin-left: 6px; padding: 1px 7px; border-radius: 8px; font-size: 11px; font-weight: 700; color: var(--ice); background: color-mix(in srgb, var(--ice) 14%, transparent); vertical-align: 1px; }

/* ---------- Quick emotes ---------- */
.emotes { display: flex; justify-content: center; gap: 8px; margin-top: 10px; flex: none; }
.emotes button {
  width: 46px;
  height: 40px;
  border-radius: 13px;
  font-size: 22px;
  line-height: 1;
  background: rgba(255,255,255,.06);
  border: 1px solid var(--line);
  transition: transform .16s var(--ease-out), opacity .2s ease;
}
.emotes button.is-pressed { transform: scale(.88); }
.emotes.cooling button { opacity: .4; }
.emote-layer { position: absolute; inset: 0; z-index: 6; pointer-events: none; overflow: visible; }
.emote-float {
  position: absolute;
  bottom: 18%;
  font-size: 44px;
  line-height: 1;
  opacity: 0;
  will-change: transform, opacity;
  animation: emoteUp 1.5s var(--ease-out) forwards;
}
.emote-float.from-x { left: 10%; }
.emote-float.from-o { right: 10%; }
@keyframes emoteUp {
  0% { opacity: 0; transform: translate3d(0, 20px, 0) scale(.4); }
  15% { opacity: 1; transform: translate3d(0, -10px, 0) scale(1.25); }
  30% { transform: translate3d(0, -30px, 0) scale(1); }
  80% { opacity: 1; }
  100% { opacity: 0; transform: translate3d(var(--dx, 0), -180px, 0) scale(.9); }
}

/* ---------- VS Clash intro (transform + opacity only) ---------- */
.vs {
  position: absolute;
  inset: 0;
  z-index: 60;
  display: grid;
  grid-template-rows: 1fr auto 1fr auto;
  align-items: center;
  justify-items: center;
  padding: calc(var(--safe-t) + 30px) 24px calc(var(--safe-b) + 40px);
  background:
    linear-gradient(160deg, color-mix(in srgb, var(--ice) 30%, var(--ink)) 0 50%, color-mix(in srgb, var(--rose) 30%, var(--ink)) 50% 100%);
  pointer-events: auto;
}
.vs.play { animation: vsOut .25s 1.05s ease forwards; }
@keyframes vsOut { to { opacity: 0; } }
.vs-side { display: flex; flex-direction: column; align-items: center; gap: 10px; text-align: center; max-width: 100%; }
.vs-side strong { font: 800 34px/1 var(--display); text-transform: uppercase; letter-spacing: .5px; max-width: 12ch; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; text-shadow: 0 3px 0 rgba(0,0,0,.35); }
.vs-x { color: var(--x-1); }
.vs-o { color: var(--o-1); }
.vs.play .vs-x { animation: vsInL .42s var(--ease-spring) both; }
.vs.play .vs-o { animation: vsInR .42s .06s var(--ease-spring) both; }
@keyframes vsInL { from { transform: translate3d(-120%, 0, 0) rotate(-8deg); opacity: 0; } to { transform: none; opacity: 1; } }
@keyframes vsInR { from { transform: translate3d(120%, 0, 0) rotate(8deg); opacity: 0; } to { transform: none; opacity: 1; } }
.vs-mark span {
  display: block;
  font: 800 92px/1 var(--display);
  color: var(--volt);
  text-shadow: 0 6px 0 rgba(0,0,0,.4), 0 0 30px color-mix(in srgb, var(--volt) 60%, transparent);
}
.vs.play .vs-mark span { animation: vsSlam .5s .26s var(--ease-spring) both; }
@keyframes vsSlam { 0% { transform: scale(3) rotate(-12deg); opacity: 0; } 60% { transform: scale(.9) rotate(3deg); opacity: 1; } 100% { transform: scale(1) rotate(0); opacity: 1; } }
.vs-mode { font-weight: 700; font-size: 14px; letter-spacing: 2px; text-transform: uppercase; color: var(--text); opacity: .8; }

/* ---------- Modals ---------- */
.modal-scrim { z-index: 70; }
.modal {
  position: absolute;
  left: 12px; right: 12px;
  top: 50%;
  z-index: 71;
  max-height: calc(100% - var(--safe-t) - var(--safe-b) - 40px);
  display: flex;
  flex-direction: column;
  gap: 14px;
  padding: 16px;
  border-radius: 26px;
  background: linear-gradient(180deg, var(--sheet-1), var(--sheet-3));
  border: 1px solid rgba(255,255,255,.12);
  box-shadow: 0 30px 60px rgba(0,0,0,.55);
  opacity: 0;
  transform: translate3d(0, -46%, 0) scale(.94);
  transition: opacity .2s ease, transform .3s var(--ease-spring);
  overflow: hidden;
}
.modal.open { opacity: 1; transform: translate3d(0, -50%, 0); }
.modal-tall { height: calc(100% - var(--safe-t) - var(--safe-b) - 60px); }
.modal-head { display: flex; align-items: center; justify-content: space-between; gap: 10px; }
.modal-head h2 { font: 800 30px/1 var(--display); text-transform: uppercase; letter-spacing: .5px; }
.modal-sub { margin-top: -8px; font-size: 13px; color: var(--dim); }
.field { display: flex; flex-direction: column; gap: 7px; }
.field > span { font-size: 13px; font-weight: 700; color: var(--haze); }
.field input {
  height: 50px;
  padding: 0 14px;
  border-radius: 14px;
  background: var(--field);
  border: 1.5px solid var(--line);
  font: 800 22px/1 var(--display);
  letter-spacing: .5px;
  -webkit-user-select: text;
  user-select: text;
}
.field input:focus { border-color: var(--ice); }
.avatar-grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 10px; }
.avatar-grid button { display: grid; place-items: center; padding: 6px 0; border-radius: 16px; border: 2px solid transparent; transition: transform .16s var(--ease-out), border-color .2s ease; }
.avatar-grid button .avatar { width: 50px; height: 50px; font-size: 28px; }
.avatar-grid button[aria-checked="true"] { border-color: var(--ice); background: color-mix(in srgb, var(--ice) 10%, transparent); }
.avatar-grid button.is-pressed { transform: scale(.92); }
.rank-card { display: flex; flex-direction: column; align-items: center; gap: 8px; padding: 12px; border-radius: 18px; background: rgba(0,0,0,.2); border: 1px solid var(--line); }
.rank-meter { width: 100%; height: 8px; border-radius: 4px; background: rgba(255,255,255,.08); overflow: hidden; }
.rank-card small { font-size: 12px; color: var(--dim); text-align: center; }
.rank-stats { display: grid; grid-template-columns: repeat(4, 1fr); width: 100%; }
.rank-stats div { display: flex; flex-direction: column-reverse; align-items: center; }
.rank-stats dd { font: 800 22px/1 var(--display); font-variant-numeric: tabular-nums; }
.rank-stats dt { font-size: 11px; color: var(--dim); margin-top: 3px; }
.modal .btn-primary { flex: none; }

.board-list { list-style: none; flex: 1; min-height: 0; overflow-y: auto; overscroll-behavior: contain; display: flex; flex-direction: column; gap: 6px; scrollbar-width: none; }
.board-list::-webkit-scrollbar { display: none; }
.board-list li {
  display: grid;
  grid-template-columns: 30px 38px 1fr auto;
  align-items: center;
  gap: 10px;
  min-height: 56px;
  padding: 8px 12px 8px 8px;
  border-radius: 16px;
  background: rgba(255,255,255,.04);
  border: 1px solid var(--line);
}
.board-list li:nth-child(1) { background: linear-gradient(90deg, rgba(255,208,74,.18), rgba(255,255,255,.03)); }
.board-list li:nth-child(2) { background: linear-gradient(90deg, rgba(201,211,230,.14), rgba(255,255,255,.03)); }
.board-list li:nth-child(3) { background: linear-gradient(90deg, rgba(224,145,85,.15), rgba(255,255,255,.03)); }
.board-list .pos { font: 800 22px/1 var(--display); text-align: center; color: var(--haze); font-variant-numeric: tabular-nums; }
.board-list .who { min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.board-list .who strong { font-weight: 700; font-size: 15px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.board-list .who small { font-size: 12px; color: var(--dim); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.board-list .score { display: flex; flex-direction: column; align-items: flex-end; gap: 4px; }
.board-list .score .trophies { font-size: 20px; }
.board-list .score .trophies svg { width: 15px; height: 15px; }
.board-list .skeleton { opacity: .5; }
.board-empty { text-align: center; color: var(--haze); padding: 30px 10px; }

.reward-chip {
  margin-top: 10px;
  padding: 6px 14px;
  border-radius: 14px;
  font: 800 20px/1.1 var(--display);
  letter-spacing: .4px;
  color: var(--volt);
  background: color-mix(in srgb, var(--volt) 13%, transparent);
  box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--volt) 35%, transparent);
}
.reward-chip.loss { color: var(--haze); background: rgba(255,255,255,.06); box-shadow: inset 0 0 0 1px var(--line); }
.sheet.open .reward-chip { animation: badgeIn .6s .35s var(--ease-spring) both; }

/* ---------- Telegram ---------- */
.tg-check { display: inline-block; width: 16px; height: 16px; margin-left: 6px; vertical-align: 1px; }
.tg-card { padding: 12px; border-radius: 18px; background: rgba(42,171,238,.08); border: 1px solid rgba(42,171,238,.3); }
.tg-verified { display: flex; align-items: center; gap: 10px; }
.tg-verified > svg { width: 30px; height: 30px; flex: none; }
.tg-verified span { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.tg-verified strong { font-size: 15px; color: #7fd4ff; }
.tg-verified small { font-size: 13px; color: var(--haze); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.tg-signin { display: flex; flex-direction: column; align-items: center; gap: 10px; text-align: center; }
.tg-signin p { font-size: 13px; color: var(--haze); }
.tg-widget { min-height: 40px; display: grid; place-items: center; }

/* ---------- Short phones ---------- */
@media (max-height: 700px) {
  .plate { height: 58px; }
  .plate-score { font-size: 34px; }
  .clock { font-size: 34px; }
  .actions { margin-top: 8px; }
  .btn-primary { height: 52px; }
  .turn { margin-top: 10px; }
  .btn-mode { min-height: 118px; }
  .emotes button { height: 36px; }
  .avatar-xl { width: 76px; height: 76px; font-size: 42px; }
}

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after { animation-duration: .01ms !important; animation-iteration-count: 1 !important; transition-duration: .01ms !important; }
  .mark .draw { stroke-dashoffset: 0; }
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

  // `grace` is the VS-intro delay before the server clock starts.
  function sync(remaining, grace = 0) {
    onlineDeadline = performance.now() + Math.max(0, Number(remaining) || 0) + Math.max(0, Number(grace) || 0);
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

    const left = Math.min(Speed.LIMIT, mode === "online"
      ? Math.max(0, onlineDeadline - now)
      : Speed.remaining(game, now));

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
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/>' +
      '<path d="M38 26h44v14c0 18-9 30-22 30S38 58 38 40z" fill="#8a4a00" transform="translate(0 4)"/>' +
      '<path d="M38 26h44v14c0 18-9 30-22 30S38 58 38 40z" fill="url(#gv)"/>' +
      '<path d="M38 32H26c0 14 7 20 15 21M82 32h12c0 14-7 20-15 21" stroke="url(#gv)" stroke-width="6" fill="none" stroke-linecap="round"/>' +
      '<rect x="54" y="68" width="12" height="14" fill="#e08a1e"/>' +
      '<rect x="40" y="82" width="40" height="12" rx="4" fill="#8a4a00" transform="translate(0 3)"/>' +
      '<rect x="40" y="82" width="40" height="12" rx="4" fill="url(#gv)"/>' +
      '<path d="M46 32v10c0 8 3 14 8 18" stroke="#fff" stroke-opacity=".8" stroke-width="4" stroke-linecap="round" fill="none"/>',
    bolt:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/><use href="#sbolt" x="14" y="12" width="92" height="92"/>',
    clock:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/>' +
      '<circle cx="60" cy="66" r="34" fill="#8a4a00"/>' +
      '<circle cx="60" cy="62" r="34" fill="url(#gv)"/>' +
      '<circle cx="60" cy="62" r="25" fill="#2a1a00"/>' +
      '<path d="M60 62V45M60 62l11 8" stroke="#ffe27a" stroke-width="5" stroke-linecap="round"/>' +
      '<rect x="52" y="18" width="16" height="10" rx="3" fill="url(#gv)"/>' +
      '<path d="M40 44a26 26 0 0 1 14-10" stroke="#fff" stroke-opacity=".8" stroke-width="4" stroke-linecap="round" fill="none"/>',
    lose:
      '<circle cx="60" cy="60" r="58" fill="url(#glowo)"/><use href="#so" x="18" y="18" width="84" height="84"/>',
    loseX:
      '<circle cx="60" cy="60" r="58" fill="url(#glowx)"/><use href="#sx" x="18" y="18" width="84" height="84"/>'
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

    const names = typeof SpeedUI.names === "function"
      ? SpeedUI.names()
      : { X: "Player 1", O: "Player 2" };

    $("victoryTitle").textContent =
      mode === "local" ? names[result.winner] + " wins" :
      won ? "You win" : names[result.winner] + " wins";

    const reasons = { classic: game.infinity ? "Infinity line" : "Three in a row", speed: "Won on speed", timeout: "Won on time" };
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

  window.SpeedUI = { render, stop, sync, playBars, onWarn: null, names: null, _bars: null };
  loadStats();
  setInterval(loadStats, 60000);
})();
UI

cat > public/game.js <<'GAME'
(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const { sfx, haptic, HAPTIC } = Sound;
  const INTRO_MS = 1300;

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

  let seats = { X: null, O: null };
  let introTimer = null;
  let introUntil = 0;
  let lastReward = null;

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
  let infinityPref = store.get("xo-mode") === "infinity";
  let version = 0;
  let moveRequest = 0;

  // ------------------------------------------------------------
  // Touch feedback: react on pointerdown, not on click
  // ------------------------------------------------------------
  const PRESSABLE = ".btn, .icon-btn, .chip-btn, .cell, .profile-bar, .swatch, .emotes button, .avatar-grid button";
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
    Sound.unlock();
  }, { passive: true });
  ["pointerup", "pointercancel", "pointerleave"].forEach(type =>
    document.addEventListener(type, release, { passive: true })
  );
  document.addEventListener("contextmenu", event => {
    if (event.target.closest(PRESSABLE)) event.preventDefault();
  });

  // ------------------------------------------------------------
  // Sound toggle (audio + haptics live in sound.js)
  // ------------------------------------------------------------
  function setSoundButton() {
    const on = Sound.enabled;
    $("soundWaves").toggleAttribute("hidden", !on);
    $("mutedIcon").toggleAttribute("hidden", on);
    $("sound").setAttribute("aria-pressed", String(on));
    $("sound").setAttribute("aria-label", on ? "Sound on" : "Sound off");
  }

  $("sound").onclick = () => {
    Sound.setEnabled(!Sound.enabled);
    setSoundButton();
    if (Sound.enabled) {
      sfx.ui();
      haptic(8);
    }
  };
  setSoundButton();

  // ------------------------------------------------------------
  // Themes: CSS variables only, so switching never shifts layout
  // ------------------------------------------------------------
  const THEMES = ["ice", "gold", "crimson", "emerald"];
  let palette = { X: [], O: [], volt: "#ffcf3d" };

  function readPalette() {
    const css = getComputedStyle(document.documentElement);
    const v = name => css.getPropertyValue(name).trim();
    palette = {
      X: [v("--ice"), v("--x-1"), v("--x-2"), v("--x-3")],
      O: [v("--rose"), v("--o-1"), v("--o-2"), v("--o-3")],
      volt: v("--volt"),
      ink: v("--ink")
    };
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta && palette.ink) meta.setAttribute("content", palette.ink);
  }

  function applyTheme(id, save = true) {
    if (!THEMES.includes(id)) id = "ice";
    document.documentElement.dataset.theme = id;
    if (save) store.set("xo-theme", id);
    document.querySelectorAll("[data-theme-pick]").forEach(button =>
      button.setAttribute("aria-checked", String(button.dataset.themePick === id)));
    readPalette();
    TG.setColors(palette.ink);
  }

  document.querySelectorAll("[data-theme-pick]").forEach(button => {
    button.onclick = () => {
      if (document.documentElement.dataset.theme === button.dataset.themePick) return;
      applyTheme(button.dataset.themePick);
      sfx.ui();
      haptic(6);
      FX.sparkAt(button, [palette.X[0], palette.O[0], palette.volt], 10);
    };
  });
  applyTheme(store.get("xo-theme") || "ice", false);

  // ------------------------------------------------------------
  // Mode toggle: Speed Clash (default) or Infinity
  // ------------------------------------------------------------
  const BLURBS = {
    speed: "Tic tac toe on a 15-second clock. No line at the end? The faster player wins.",
    infinity: "Only your last 3 marks stay on the board. Your oldest fades out as you place a 4th. No draws, ever."
  };
  const modeButtons = [...document.querySelectorAll("[data-mode]")];
  function setModePref(infinity, save = true) {
    infinityPref = infinity;
    if (save) store.set("xo-mode", infinity ? "infinity" : "speed");
    modeButtons.forEach(button => {
      const on = (button.dataset.mode === "infinity") === infinity;
      button.classList.toggle("selected", on);
      button.setAttribute("aria-checked", String(on));
    });
    document.querySelector(".mode-toggle").style.setProperty("--m", infinity ? 1 : 0);
    $("modeBlurb").textContent = BLURBS[infinity ? "infinity" : "speed"];
  }
  modeButtons.forEach(button => {
    button.onclick = () => {
      const infinity = button.dataset.mode === "infinity";
      if (infinity === infinityPref) return;
      setModePref(infinity);
      sfx.ui();
      haptic(6);
    };
  });
  setModePref(infinityPref, false);

  // ------------------------------------------------------------
  // Player profile (nickname, avatar, secret token) + ranked stats
  // ------------------------------------------------------------
  function randomToken() {
    const bytes = new Uint8Array(24);
    (window.crypto || window.msCrypto).getRandomValues(bytes);
    return Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
  }

  const NICKS = ["Blaze", "Nova", "Pixel", "Volt", "Comet", "Ace", "Rogue", "Echo", "Jinx", "Turbo"];
  let profile = (() => {
    let saved = null;
    try { saved = JSON.parse(store.get("xo-profile") || "null"); } catch {}
    const savedName = Ranks.cleanName(saved?.name);
    const generated = new RegExp("^(" + NICKS.join("|") + ")\\d{2}$");
    const value = {
      name: savedName || NICKS[Math.floor(Math.random() * NICKS.length)] + Math.floor(10 + Math.random() * 90),
      avatar: Ranks.cleanAvatar(saved?.avatar ?? Math.floor(Math.random() * Ranks.AVATARS.length)),
      token: typeof saved?.token === "string" && /^[a-f0-9]{48}$/.test(saved.token) ? saved.token : randomToken(),
      // Whether the player picked this name (a Telegram first name never overrides it).
      custom: typeof saved?.custom === "boolean" ? saved.custom : Boolean(savedName && !generated.test(savedName)),
      // Set only once the player picks: Telegram photo (true) or emoji (false).
      usePhoto: typeof saved?.usePhoto === "boolean" ? saved.usePhoto : undefined
    };
    store.set("xo-profile", JSON.stringify(value));
    return value;
  })();

  let stats = (() => {
    try { return JSON.parse(store.get("xo-stats") || "null"); } catch { return null; }
  })() || { trophies: 0, wins: 0, losses: 0, streak: 0, bestStreak: 0 };

  function profilePayload() {
    const payload = { token: profile.token, name: profile.name, avatar: profile.avatar };
    if (typeof profile.usePhoto === "boolean") payload.usePhoto = profile.usePhoto;
    if (TG.session) payload.session = TG.session;
    return payload;
  }

  // Telegram photo of this player (server-validated) and whether they show it.
  let tgPhoto = { url: null, use: true };
  const myPhoto = () => (tgPhoto.use ? tgPhoto.url : null);
  const failedPhotos = new Set();

  // The built-in emoji avatar is always rendered; a photo, when there is one,
  // is laid over it and removes itself if it fails, so a missing, private or
  // blocked photo falls back to the emoji with no broken-image icon. Only
  // touches the DOM when something changed (it runs on every render).
  function setAvatar(el, avatar, photoUrl) {
    let key;
    let emoji;
    if (avatar === "ai") { key = "ai"; emoji = "🤖"; }
    else if (avatar === null || avatar === undefined) { key = "6"; emoji = "❔"; }
    else { const index = Ranks.cleanAvatar(avatar); key = String(index); emoji = Ranks.AVATARS[index]; }
    if (el.dataset.avatar !== key) el.dataset.avatar = key;

    let text = el.firstChild && el.firstChild.nodeType === 3 ? el.firstChild : null;
    if (!text) { el.textContent = ""; text = document.createTextNode(""); el.appendChild(text); }
    if (text.data !== emoji) text.data = emoji;

    const url = typeof photoUrl === "string" && /^https:\/\//.test(photoUrl) && !failedPhotos.has(photoUrl) ? photoUrl : null;
    let img = el.querySelector("img");
    if (!url) {
      if (img) img.remove();
      return;
    }
    if (img && img.dataset.src === url) return;
    if (!img) {
      img = document.createElement("img");
      img.alt = "";
      img.className = "avatar-photo";
      img.decoding = "async";
      img.loading = "lazy";
      img.draggable = false;
      img.referrerPolicy = "no-referrer";
      img.setAttribute("referrerpolicy", "no-referrer");
      el.appendChild(img);
    }
    img.classList.remove("is-loaded");
    img.onload = () => img.classList.add("is-loaded");
    img.onerror = () => { failedPhotos.add(url); img.remove(); };
    img.dataset.src = url;
    img.src = url;
  }

  function setRank(el, tierId) {
    const tier = Ranks.TIERS.find(t => t.id === tierId) || Ranks.TIERS[0];
    el.dataset.tier = tier.id;
    const label = el.querySelector("span");
    if (label) label.textContent = tier.name;
  }

  function updateHome() {
    const tier = Ranks.tier(stats.trophies);
    setAvatar($("homeAvatar"), profile.avatar, myPhoto());
    $("homeName").textContent = profile.name;
    setRank($("homeRank"), tier.id);
    $("homeProgress").parentElement.dataset.tier = tier.id;
    $("homeProgress").style.setProperty("--p", tier.progress.toFixed(3));
    $("homeTrophies").textContent = Number(stats.trophies || 0).toLocaleString();
    $("homeStreak").hidden = !(stats.streak > 0);
    $("homeStreak").classList.toggle("hot", stats.streak >= 3);
    $("homeStreakValue").textContent = stats.streak || 0;
  }

  function setStats(next) {
    if (!next) return;
    const before = Ranks.tier(stats.trophies).index;
    stats = {
      trophies: next.trophies || 0,
      wins: next.wins || 0,
      losses: next.losses || 0,
      streak: next.streak || 0,
      bestStreak: next.bestStreak || 0
    };
    store.set("xo-stats", JSON.stringify(stats));
    // Owner-only fields: present on our own profile, never on other players'.
    if ("telegramPhotoUrl" in next) {
      tgPhoto = { url: next.telegramPhotoUrl || null, use: next.usePhoto !== false };
    }
    updateHome();
    return Ranks.tier(stats.trophies).index > before;
  }
  updateHome();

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
  // Marks: inline SVG drawn with stroke animation
  // ------------------------------------------------------------
  const MARKS = {
    X:
      '<svg viewBox="0 0 100 100" fill="none" stroke-linecap="round">' +
      '<circle class="glow" cx="50" cy="50" r="50" fill="url(#glowx)" stroke="none"/>' +
      '<path class="after xs" d="M27 31L73 77M73 31L27 77" stroke-width="17"/>' +
      '<path class="draw" pathLength="1" d="M27 27L73 73" stroke="url(#gx)" stroke-width="17"/>' +
      '<path class="draw d2" pathLength="1" d="M73 27L27 73" stroke="url(#gx)" stroke-width="17"/>' +
      '<path class="after" d="M29 24L45 40M71 24L58 37" stroke="#fff" stroke-opacity=".7" stroke-width="3.2"/>' +
      "</svg>",
    O:
      '<svg viewBox="0 0 100 100" fill="none" stroke-linecap="round">' +
      '<circle class="glow" cx="50" cy="50" r="50" fill="url(#glowo)" stroke="none"/>' +
      '<circle class="after os" cx="50" cy="54" r="25" stroke-width="16"/>' +
      '<circle class="draw" pathLength="1" cx="50" cy="50" r="25" stroke="url(#go)" stroke-width="16" transform="rotate(-120 50 50)"/>' +
      '<path class="after" d="M30 37A25 25 0 0 1 55 25.5" stroke="#fff" stroke-opacity=".75" stroke-width="3.2"/>' +
      "</svg>"
  };

  function clearMark(index) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.className = "cell";
    cell.style.removeProperty("--wi");
    cell.dataset.mark = "";
  }

  // Infinity: the oldest mark shrinks away instead of blinking out.
  function vanishMark(index) {
    const cell = cells[index];
    const mark = cell.querySelector(".mark");
    cell.dataset.mark = "";
    cell.className = "cell";
    if (!mark || reducedMotion) {
      cell.replaceChildren();
      return;
    }
    mark.classList.add("vanish");
    sfx.vanish();
    setTimeout(() => { if (mark.parentNode) mark.remove(); }, 300);
  }

  function drawMark(index, symbol) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.dataset.mark = symbol;
    const mark = document.createElement("span");
    mark.className = "mark";
    mark.setAttribute("aria-hidden", "true");
    mark.innerHTML = MARKS[symbol];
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

  window.addEventListener("resize", () => drawWinningLine(), { passive: true });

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
    FX.stop();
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
    setTimeout(() => SpeedUI.playBars(), 60);
    updateSheetButtons();
    renderReward();
  }

  // Trophy change for online matches (arrives from the server).
  function renderReward() {
    const chip = $("rewardChip");
    if (mode !== "online" || !lastReward || !game.result || lastReward.round !== game.round || lastReward.code !== roomCode) {
      chip.hidden = true;
      return;
    }
    const { delta, profile: p } = lastReward;
    const parts = [delta === 0 && !lastReward.won ? "No trophies lost" : (delta >= 0 ? "+" : "−") + Math.abs(delta) + " 🏆"];
    if (p.streak > 1) parts.push("🔥 " + p.streak + " streak");
    parts.push(Ranks.tier(p.trophies).name);
    chip.textContent = parts.join("  ·  ");
    chip.classList.toggle("loss", delta < 0 || !lastReward.won);
    chip.hidden = false;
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
    const rival = symbol => seats[symbol]?.name || "Rival";
    return { X: mySymbol === "X" ? "You" : rival("X"), O: mySymbol === "O" ? "You" : rival("O") };
  }
  SpeedUI.names = names;

  const AI_TIER = { easy: "bronze", medium: "gold", hard: "neon" };

  // Who sits behind each plate: name, avatar and rank tier.
  function players() {
    const me = { name: profile.name, avatar: profile.avatar, photoUrl: myPhoto(), tier: Ranks.tier(stats.trophies).id };
    if (mode === "ai") return { X: me, O: { name: "Computer", avatar: "ai", tier: AI_TIER[difficulty] } };
    if (mode === "local") {
      return {
        X: { name: "Player 1", avatar: profile.avatar, photoUrl: myPhoto(), tier: null },
        O: { name: "Player 2", avatar: (profile.avatar + 4) % Ranks.AVATARS.length, tier: null }
      };
    }
    const seat = symbol => {
      const value = seats[symbol];
      if (!value) return { name: "Waiting…", avatar: null, tier: null };
      return { name: value.name, avatar: value.avatar, photoUrl: value.photoUrl || null, tier: value.tier };
    };
    return { X: seat("X"), O: seat("O") };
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
    return game.turn === mySymbol ? "Your turn" : n[game.turn] + "'s turn";
  }

  function canPlay(index) {
    if (mode === "home" || game.result || game.board[index] || aiThinking || pendingMove) return false;
    if (performance.now() < introUntil) return false;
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
    $("round").textContent = "Round " + game.round + (game.infinity ? " · ∞ Infinity" : " · ⚡ Speed Clash");

    SpeedUI.render(game, mode, mySymbol, ready);

    $("status").textContent = statusText();

    const who = players();
    for (const symbol of ["X", "O"]) {
      const label = $("label" + symbol);
      if (label.textContent !== who[symbol].name) label.textContent = who[symbol].name;
      setAvatar($("avatar" + symbol), who[symbol].avatar, who[symbol].photoUrl);
      const dot = $("tier" + symbol);
      dot.hidden = !who[symbol].tier;
      if (who[symbol].tier) dot.dataset.tier = who[symbol].tier;
    }
    $("emotes").hidden = !(mode === "online" && ready);

    const live = !game.result && (mode !== "online" || ready);
    $("cardX").classList.toggle("active", live && game.turn === "X");
    $("cardO").classList.toggle("active", live && game.turn === "O");
    $("cardX").classList.toggle("idle", live && game.turn !== "X");
    $("cardO").classList.toggle("idle", live && game.turn !== "O");

    $("match").style.setProperty("--turn", game.turn === "X" ? "var(--ice)" : "var(--rose)");
    $("boardShell").dataset.turn = game.turn;

    const winLine = game.result?.line || null;
    const winColor = game.result?.winner === "O" ? "var(--rose)" : game.result?.reason === "speed" ? "var(--volt)" : "var(--ice)";
    $("boardShell").style.setProperty("--wc", winColor);

    // Infinity: warn which mark disappears when the player to move places a 4th.
    const fade = live ? XO.fading(game) : -1;

    cells.forEach((cell, index) => {
      const value = game.board[index];
      if (cell.dataset.mark !== value) {
        if (value) drawMark(index, value);
        else if (game.infinity && cell.dataset.mark) vanishMark(index);
        else clearMark(index);
      }
      cell.disabled = !canPlay(index);
      const inLine = Boolean(winLine?.includes(index));
      if (inLine) cell.style.setProperty("--wi", winLine.indexOf(index));
      cell.classList.toggle("win", inLine);
      cell.classList.toggle("dim", Boolean(winLine) && !inLine);
      cell.classList.toggle("fading", index === fade);
      cell.setAttribute("aria-label", "Square " + (index + 1) + ", " + (value ? value + (index === fade ? ", fading" : "") : "empty"));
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
      haptic(HAPTIC.win);
      const colors = [...palette[winner], palette.volt, "#ffffff"];
      setTimeout(() => FX.celebrate($("boardShell"), colors), reason === "classic" ? 380 : 120);
    } else {
      sfx.lose();
      haptic(HAPTIC.lose);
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
    showScreen("match");
    TG.backButton(true, () => $("back").onclick());
  }

  // ------------------------------------------------------------
  // VS Clash intro (~1.2s), shown when an online or AI match begins
  // ------------------------------------------------------------
  function showIntro(who, infinity) {
    const overlay = $("vsIntro");
    clearTimeout(introTimer);
    for (const symbol of ["X", "O"]) {
      setAvatar($("vsAvatar" + symbol), who[symbol].avatar, who[symbol].photoUrl);
      $("vsName" + symbol).textContent = who[symbol].name;
      const badge = $("vsRank" + symbol);
      badge.hidden = !who[symbol].tier;
      if (who[symbol].tier) setRank(badge, who[symbol].tier);
    }
    $("vsMode").textContent = infinity ? "∞ Infinity Mode" : "⚡ Speed Clash · 15s";
    introUntil = performance.now() + (reducedMotion ? 400 : INTRO_MS - 60);
    overlay.hidden = false;
    overlay.classList.remove("play");
    void overlay.offsetWidth;
    overlay.classList.add("play");
    sfx.whoosh();
    haptic([12, 60, 24]);
    introTimer = setTimeout(hideIntro, reducedMotion ? 400 : INTRO_MS);
  }

  function hideIntro() {
    clearTimeout(introTimer);
    introUntil = 0;
    $("vsIntro").hidden = true;
    $("vsIntro").classList.remove("play");
    if (mode !== "home") render();
  }

  function startLocal(type) {
    if (joining || mode !== "home") return;
    cancelPending();
    mode = type;
    game = XO.createGame({ infinity: infinityPref });
    // The computer match opens with the VS intro; the clock waits for it.
    Speed.start(game, performance.now(), type === "ai" ? INTRO_MS : 0);
    mySymbol = null;
    roomCode = null;
    seats = { X: null, O: null };
    ready = true;

    $("roomPanel").hidden = true;
    $("invite").hidden = true;
    $("levels").hidden = type !== "ai";
    enterMatch(type === "ai" ? "Vs computer" : "Pass and play");
    message();
    if (type === "ai") showIntro(players(), game.infinity);
    render();
  }

  function restartLocal(resetScores = false) {
    if (mode !== "ai" && mode !== "local") return;
    cancelPending();
    closeSheet();

    if (resetScores) {
      game = XO.createGame({ infinity: game.infinity });
      lastScores.X = 0;
      lastScores.O = 0;
    } else if (game.result) {
      XO.nextRound(game, mode === "local");
    } else {
      game.board = Array(9).fill("");
      game.result = null;
      game.turn = mode === "local" && game.round % 2 === 0 ? "O" : "X";
      if (game.infinity) game.queue = { X: [], O: [] };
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
      const index = XO.computerMove(game.board, difficulty, game.infinity ? { queues: game.queue } : {});
      aiThinking = false;
      if (index === null) return;

      const decision = Speed.move(XO, game, "O", index, performance.now());
      if (decision.accepted) {
        sfx.o();
        render();
        FX.sparkAt(cells[index], palette.O, 12);
        if (game.result) gameFinished();
      } else if (decision.changed) {
        render();
        gameFinished();
      }
    }, delay);
  }

  function play(index) {
    if (!canPlay(index)) return;
    Sound.unlock();

    if (mode === "online") {
      // Instant feedback while the server confirms.
      sfx.tap();
      FX.sparkAt(cells[index], palette[mySymbol], 10);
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
    haptic(HAPTIC.tap);
    render();
    FX.sparkAt(cells[index], palette[symbol], 16);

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

  function requestRoom(event, payload) {
    if (mode !== "home" || joining) return;
    if (!socket?.connected) {
      message(socket ? "Not connected to the game server yet. Try again in a moment." : "Online play works when the game runs on your server. Try the computer here.", 3200);
      return;
    }
    joining = true;
    updateNetwork();
    message("Connecting…", 10000);
    socket.emit(event, payload);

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
    haptic(HAPTIC.tap);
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
    seats = { X: null, O: null };
    lastReward = null;
    hideIntro();
    $("emoteLayer").replaceChildren();
    $("emotes").hidden = true;

    cells.forEach((_, i) => clearMark(i));
    $("winLine").classList.remove("show");
    $("winLineGlow").classList.remove("show");
    $("cardO").classList.remove("thinking");
    showScreen("home");
    TG.backButton(false);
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

  $("quick").onclick = () => { sfx.ui(); requestRoom("quick", { infinity: infinityPref, profile: profilePayload() }); };
  $("create").onclick = () => { sfx.ui(); requestRoom("create", { infinity: infinityPref, profile: profilePayload() }); };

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
    requestRoom("join", { code, profile: profilePayload() });
  };

  if (socket) {
    socket.on("connect", () => {
      updateNetwork();
      socket.emit("hello", profilePayload());
    });
    socket.on("profile", data => { if (data) setStats(data); });
    socket.on("reward", data => {
      if (mode !== "online" || !data?.profile) return;
      lastReward = { ...data, code: roomCode };
      const promoted = setStats(data.profile);
      if (promoted) setTimeout(() => message("Promoted to " + Ranks.tier(data.profile.trophies).name + "!", 3200), 1400);
      if (sheetOpen) renderReward();
    });
    socket.on("emote", data => {
      if (mode !== "online" || !data || !Number.isInteger(data.index)) return;
      floatEmote(data.index, data.symbol);
      sfx.emote();
      haptic(HAPTIC.emote);
    });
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
      game = XO.createGame({ infinity: Boolean(data.infinity) });
      seats = { X: null, O: null };
      lastReward = null;

      $("levels").hidden = true;
      $("invite").hidden = quickRoom;
      $("roomPanel").hidden = quickRoom;
      $("roomCode").textContent = roomCode;
      enterMatch(quickRoom ? "Online match" : "Private room");
      message("You play " + mySymbol + (data.infinity ? " · Infinity Mode" : ""));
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
      SpeedUI.sync(state.remainingMs, state.graceMs);
      ready = state.ready;
      rematch = state.rematch;
      if (state.players) seats = state.players;
      pendingMove = false;

      if (ready && !wasReady) {
        $("roomPanel").hidden = true;
        message();
        if (state.graceMs > 0) showIntro(players(), game.infinity);
      }

      const freshResult = Boolean(game.result) && (!old.result || newRound);

      let placed = -1;
      if (!newRound) {
        placed = game.board.findIndex((v, i) => v && !old.board[i]);
        if (placed >= 0) sfx[game.board[placed] === "X" ? "x" : "o"]();
      }

      if (game.result && rematch.length && !rematch.includes(mySymbol)) {
        message("Your rival wants a rematch.");
      }

      render();
      if (placed >= 0) FX.sparkAt(cells[placed], palette[game.board[placed]], game.board[placed] === mySymbol ? 8 : 14);
      if (freshResult) gameFinished();
    });

    socket.on("closed", data => {
      if (mode === "online" && data.code === roomCode) returnHome(data.reason);
    });
  }

  // Invite link and copy code
  $("invite").onclick = async () => {
    if (!roomCode || quickRoom) return;
    // Inside Telegram: a t.me/<bot>?startapp=room_<CODE> link via the native share sheet.
    const link = TG.inviteLink(roomCode);
    const text = "Play me in XO Arena. Room " + roomCode;
    if (TG.isMiniApp && TG.share(link, text)) return;
    try {
      if (navigator.share) {
        await navigator.share({ title: "XO Arena", text, url: link });
      } else if (navigator.clipboard) {
        await navigator.clipboard.writeText(link);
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
    if (event.key === "Escape" && openModalEl) { closeModal(); return; }
    if (event.repeat || event.ctrlKey || event.altKey || event.metaKey || event.target instanceof HTMLInputElement) return;
    if (mode === "home") return;
    if (/^[1-9]$/.test(event.key)) play(Number(event.key) - 1);
    if (event.key === "Escape" && sheetOpen) closeSheet();
  });

  // Heartbeat for the last five seconds of a human turn
  SpeedUI.onWarn = (second) => {
    const humanTurn =
      mode === "local" ||
      (mode === "ai" && game.turn === "X") ||
      (mode === "online" && game.turn === mySymbol);
    if (!humanTurn) return;
    sfx.heartbeat(second);
    if (second === 5) haptic(HAPTIC.warn);
    else if (second <= 3) haptic(HAPTIC.tick);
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

  // ------------------------------------------------------------
  // Quick emotes (online only; the server rate-limits too)
  // ------------------------------------------------------------
  const EMOTE_GAP = 850;
  const sentEmotes = [];

  function floatEmote(index, symbol) {
    const layer = $("emoteLayer");
    while (layer.childElementCount >= 6) layer.firstElementChild.remove();
    const el = document.createElement("span");
    el.className = "emote-float from-" + (symbol === "O" ? "o" : "x");
    el.textContent = Ranks.EMOTES[index] || "";
    el.style.setProperty("--dx", Math.round((Math.random() - .5) * 60) + "px");
    el.addEventListener("animationend", () => el.remove(), { once: true });
    layer.appendChild(el);
  }

  Ranks.EMOTES.forEach((emoji, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = emoji;
    button.setAttribute("aria-label", "Send " + emoji);
    button.onclick = () => {
      if (mode !== "online" || !ready || !socket?.connected) return;
      const now = Date.now();
      while (sentEmotes.length && now - sentEmotes[0] > 10000) sentEmotes.shift();
      if ($("emotes").classList.contains("cooling") || sentEmotes.length >= 5) return;
      sentEmotes.push(now);
      floatEmote(index, mySymbol);
      sfx.emote();
      haptic(HAPTIC.emote);
      socket.emit("emote", index, () => {});
      $("emotes").classList.add("cooling");
      setTimeout(() => $("emotes").classList.remove("cooling"), EMOTE_GAP);
    };
    $("emotes").appendChild(button);
  });

  // ------------------------------------------------------------
  // Modals: profile editor and leaderboard
  // ------------------------------------------------------------
  let openModalEl = null;
  let modalReturn = null;

  function openModal(el) {
    if (openModalEl) closeModal(true);
    openModalEl = el;
    modalReturn = document.activeElement;
    $("modalScrim").hidden = false;
    el.hidden = false;
    void el.offsetWidth;
    el.classList.add("open");
    $("modalScrim").classList.add("open");
    sfx.ui();
  }

  function closeModal(instant = false) {
    const el = openModalEl;
    if (!el) return;
    openModalEl = null;
    el.classList.remove("open");
    $("modalScrim").classList.remove("open");
    const hide = () => {
      if (openModalEl === el) return;
      el.hidden = true;
      if (!openModalEl) $("modalScrim").hidden = true;
    };
    if (instant || reducedMotion) hide();
    else setTimeout(hide, 260);
    modalReturn?.focus?.({ preventScroll: true });
  }

  $("modalScrim").addEventListener("click", () => closeModal());
  document.querySelectorAll("[data-close]").forEach(button => { button.onclick = () => closeModal(); });

  // Profile editor
  let draftAvatar = profile.avatar;
  const PHOTO = "photo";
  const photoButton = document.createElement("button");
  photoButton.type = "button";
  photoButton.className = "photo-choice";
  photoButton.setAttribute("role", "radio");
  photoButton.setAttribute("aria-label", "Telegram photo");
  photoButton.hidden = true;
  const photoFace = document.createElement("span");
  photoFace.className = "avatar";
  const photoLabel = document.createElement("small");
  photoLabel.textContent = "Telegram";
  photoButton.append(photoFace, photoLabel);
  photoButton.onclick = () => {
    draftAvatar = PHOTO;
    markAvatar();
    sfx.ui();
    haptic(6);
  };
  $("avatarGrid").appendChild(photoButton);

  function markAvatar() {
    photoButton.setAttribute("aria-checked", String(draftAvatar === PHOTO));
    avatarButtons.forEach((b, i) => b.setAttribute("aria-checked", String(i === draftAvatar)));
  }

  const avatarButtons = Ranks.AVATARS.map((emoji, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.setAttribute("role", "radio");
    button.setAttribute("aria-label", "Avatar " + (index + 1));
    const face = document.createElement("span");
    face.className = "avatar";
    setAvatar(face, index);
    button.appendChild(face);
    button.onclick = () => {
      draftAvatar = index;
      markAvatar();
      sfx.ui();
      haptic(6);
    };
    $("avatarGrid").appendChild(button);
    return button;
  });

  function fillProfile() {
    const tier = Ranks.tier(stats.trophies);
    $("nameInput").value = profile.name;
    photoButton.hidden = !tgPhoto.url;
    if (tgPhoto.url) setAvatar(photoFace, profile.avatar, tgPhoto.url);
    draftAvatar = tgPhoto.url && tgPhoto.use ? PHOTO : profile.avatar;
    markAvatar();
    setRank($("profileRank"), tier.id);
    $("profileProgress").parentElement.dataset.tier = tier.id;
    $("profileProgress").style.setProperty("--p", tier.progress.toFixed(3));
    $("profileNext").textContent = tier.next === null
      ? "Top tier reached. Stay on top of the leaderboard!"
      : (tier.next - stats.trophies) + " trophies to " + Ranks.TIERS[tier.index + 1].name;
    $("pTrophies").textContent = stats.trophies;
    $("pWins").textContent = stats.wins;
    $("pStreak").textContent = stats.streak;
    $("pBest").textContent = stats.bestStreak;
  }

  $("profileBar").onclick = () => {
    fillProfile();
    refreshTelegram();
    openModal($("profileModal"));
    if (!$("tgSignin").hidden) TG.mountWidget($("tgWidget"), signInWithWidget);
  };

  $("profileSave").onclick = () => {
    const name = Ranks.cleanName($("nameInput").value);
    if (!name) {
      message("Pick a nickname first.");
      $("nameInput").focus();
      return;
    }
    const usePhoto = draftAvatar === PHOTO;
    profile = { ...profile, name, avatar: usePhoto ? profile.avatar : draftAvatar, custom: true };
    if (tgPhoto.url) {
      profile.usePhoto = usePhoto;
      tgPhoto = { ...tgPhoto, use: usePhoto };
    }
    store.set("xo-profile", JSON.stringify(profile));
    updateHome();
    if (socket?.connected) socket.emit("hello", profilePayload());
    closeModal();
    haptic(8);
    message("Profile saved");
  };

  $("nameInput").addEventListener("keydown", event => {
    if (event.key === "Enter") $("profileSave").click();
  });

  // Leaderboard
  function boardRow(player) {
    const li = document.createElement("li");
    const pos = document.createElement("span");
    pos.className = "pos";
    pos.textContent = player.rank;
    const face = document.createElement("span");
    face.className = "avatar";
    setAvatar(face, player.avatar, player.photoUrl);
    const who = document.createElement("span");
    who.className = "who";
    const name = document.createElement("strong");
    name.textContent = player.name;
    const meta = document.createElement("small");
    const avg = player.bestAvgMs ? " · best avg " + (player.bestAvgMs / 1000).toFixed(2) + "s" : "";
    meta.textContent = player.wins + " W · " + player.losses + " L" + (player.streak > 1 ? " · 🔥" + player.streak : "") + avg;
    who.append(name, meta);
    const score = document.createElement("span");
    score.className = "score";
    const trophies = document.createElement("span");
    trophies.className = "trophies";
    trophies.innerHTML = '<svg aria-hidden="true"><use href="#strophy"/></svg>';
    const b = document.createElement("b");
    b.textContent = Number(player.trophies).toLocaleString();
    trophies.appendChild(b);
    const badge = document.createElement("span");
    badge.className = "rank-badge";
    badge.innerHTML = '<svg aria-hidden="true"><use href="#sshield"/></svg><span></span>';
    setRank(badge, player.tier);
    score.append(trophies, badge);
    li.append(pos, face, who, score);
    return li;
  }

  async function loadLeaderboard() {
    const list = $("boardList");
    $("boardEmpty").hidden = true;
    if (!list.childElementCount) {
      list.replaceChildren(...Array.from({ length: 5 }, () => {
        const li = document.createElement("li");
        li.className = "skeleton";
        return li;
      }));
    }
    try {
      if (location.protocol === "file:") throw new Error("offline");
      const response = await fetch("/leaderboard", { cache: "no-store" });
      if (!response.ok) throw new Error("unavailable");
      const data = await response.json();
      const rows = Array.isArray(data.players) ? data.players.slice(0, 25) : [];
      list.replaceChildren(...rows.map(boardRow));
      $("boardEmpty").textContent = "No ranked matches yet. Win online to be first!";
      $("boardEmpty").hidden = rows.length > 0;
    } catch {
      list.replaceChildren();
      $("boardEmpty").textContent = "Leaderboard needs a connection. Try again soon.";
      $("boardEmpty").hidden = false;
    }
  }

  $("leaderboardBtn").onclick = () => {
    openModal($("leaderboardModal"));
    loadLeaderboard();
  };

  // ------------------------------------------------------------
  // PWA: service worker + Install button
  // ------------------------------------------------------------
  let installPrompt = null;
  const standalone = window.matchMedia("(display-mode: standalone)").matches || navigator.standalone === true;

  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    if (standalone) return;
    installPrompt = event;
    $("install").hidden = false;
  });
  window.addEventListener("appinstalled", () => {
    installPrompt = null;
    $("install").hidden = true;
    message("Installed! Find XO Arena on your home screen.");
  });
  $("install").onclick = async () => {
    if (!installPrompt) return;
    const prompt = installPrompt;
    installPrompt = null;
    $("install").hidden = true;
    try {
      await prompt.prompt();
      await prompt.userChoice;
    } catch {}
  };

  if ("serviceWorker" in navigator && (location.protocol === "https:" || location.hostname === "localhost" || location.hostname === "127.0.0.1")) {
    window.addEventListener("load", () => {
      navigator.serviceWorker.register("/sw.js", { scope: "/" }).catch(() => {});
    });
  }

  // ------------------------------------------------------------
  // Telegram: Mini App auto sign-in, browser Login Widget, deep links
  // ------------------------------------------------------------
  let pendingRoom = null;

  // Proof that this device owns its guest progress, so the server can fold
  // it into the Telegram account. A chosen nickname travels too.
  function guestProof() {
    return { guestToken: profile.token, name: profile.custom ? profile.name : "", avatar: profile.avatar };
  }

  function refreshTelegram() {
    const account = TG.account;
    const canSignIn = TG.config.telegramEnabled && !TG.isMiniApp && !account;
    $("homeVerified").hidden = !account;
    $("tgCard").hidden = !account && !canSignIn;
    $("tgVerified").hidden = !account;
    $("tgWho").textContent = account ? (account.username ? "@" + account.username : account.firstName) : "";
    $("tgLogout").hidden = TG.isMiniApp;
    $("tgSignin").hidden = !canSignIn;
  }
  TG.onChange(refreshTelegram);

  function signedIn(data) {
    // The server bound or merged this guest: start a fresh guest identity.
    if (data.guest === "bound" || data.guest === "merged") profile.token = randomToken();
    const first = Ranks.cleanName(data.telegram?.firstName || "");
    if (!profile.custom && first) profile.name = first;
    store.set("xo-profile", JSON.stringify(profile));
    if (data.profile) setStats(data.profile);
    updateHome();
    refreshTelegram();
    if (socket?.connected) socket.emit("hello", profilePayload());
    if (data.guest === "merged") message("Guest progress added to your Telegram account");
  }

  function signInWithWidget(user) {
    TG.authWidget(user, guestProof())
      .then(data => {
        signedIn(data);
        fillProfile();
        message("Signed in with Telegram");
        haptic(HAPTIC.win);
      })
      .catch(() => message("Telegram sign-in failed. Please try again."));
  }

  $("tgLogout").onclick = async () => {
    await TG.logout();
    stats = { trophies: 0, wins: 0, losses: 0, streak: 0, bestStreak: 0 };
    store.set("xo-stats", JSON.stringify(stats));
    tgPhoto = { url: null, use: true };
    delete profile.usePhoto;
    store.set("xo-profile", JSON.stringify(profile));
    updateHome();
    fillProfile();
    // Reconnect so the server forgets the Telegram session on this socket.
    if (socket && mode === "home") {
      socket.disconnect();
      socket.connect();
    }
    message("Signed out of Telegram");
  };

  function joinPendingRoom() {
    if (!pendingRoom || mode !== "home" || joining) return;
    if (!socket?.connected) {
      socket?.once("connect", () => setTimeout(joinPendingRoom, 50));
      return;
    }
    const code = pendingRoom;
    pendingRoom = null;
    requestRoom("join", { code, profile: profilePayload() });
  }

  async function initTelegram() {
    const [, sdk] = await Promise.all([TG.loadConfig(), TG.whenSdk()]);
    if (sdk && TG.boot()) {
      TG.setColors(palette.ink);
      try {
        const data = await TG.authWebApp(guestProof());
        signedIn(data);
        // start_param comes back from the server, read from verified initData.
        // The bot's /start room_<CODE> button opens /?room=<CODE>: inside
        // Telegram the player already tapped "Play", so join straight away.
        const fromLink = invite && /^[A-F0-9]{8}$/i.test(invite) ? invite.toUpperCase() : null;
        const room = data.startParam ? data.startParam.slice(5) : fromLink;
        if (room) {
          pendingRoom = room;
          joinPendingRoom();
        }
      } catch {
        message("Telegram sign-in failed. Playing as a guest.");
      }
    } else {
      await TG.loadMe();
    }
    refreshTelegram();
  }
  initTelegram();

  updateNetwork();
})();
GAME

cat > telegram-bot.js <<'TELEGRAM_BOT_JS'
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
TELEGRAM_BOT_JS

cat > public/telegram.js <<'TELEGRAM_JS'
(() => {
  "use strict";

  // Telegram Mini App + Login Widget glue. The server verifies every
  // identity; this file only forwards the raw signed data (never
  // initDataUnsafe) and keeps the returned session token in memory.

  const hinted = /tgWebApp/.test(location.hash) || /tgWebApp/.test(location.search);
  let config = { telegramEnabled: false, botUsername: null };
  let account = null;
  let session = null;
  const listeners = new Set();

  function webApp() {
    const app = window.Telegram?.WebApp;
    return app && typeof app.initData === "string" && app.initData ? app : null;
  }

  // telegram-web-app.js loads async; inside Telegram, wait for it briefly.
  function whenSdk(timeout = 4000) {
    if (window.Telegram?.WebApp || !hinted) return Promise.resolve(window.Telegram?.WebApp || null);
    return new Promise(resolve => {
      const script = document.getElementById("tgWebAppSdk");
      const done = () => resolve(window.Telegram?.WebApp || null);
      if (!script) return done();
      script.addEventListener("load", done, { once: true });
      script.addEventListener("error", done, { once: true });
      setTimeout(done, timeout);
    });
  }

  function emit() {
    for (const listener of listeners) {
      try { listener(account); } catch {}
    }
  }

  async function post(path, body) {
    const response = await fetch(path, {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body)
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok || !data.ok) throw new Error(data.error || "auth_failed");
    return data;
  }

  function accept(data) {
    account = data.telegram || null;
    session = data.session || null;
    emit();
    return data;
  }

  async function loadConfig() {
    if (location.protocol === "file:") return config;
    try {
      const response = await fetch("/auth/config", { cache: "no-store", credentials: "same-origin" });
      if (response.ok) config = await response.json();
    } catch {}
    return config;
  }

  // Browser reload with a valid HttpOnly cookie: ask who we are.
  async function loadMe() {
    if (location.protocol === "file:") return null;
    try {
      const response = await fetch("/auth/me", { cache: "no-store", credentials: "same-origin" });
      const data = await response.json();
      if (data.telegram) {
        account = data.telegram;
        emit();
      }
    } catch {}
    return account;
  }

  function authWebApp(guest) {
    const app = webApp();
    if (!app) return Promise.reject(new Error("not_mini_app"));
    return post("/auth/telegram/webapp", { initData: app.initData, ...guest }).then(accept);
  }

  function authWidget(user, guest) {
    return post("/auth/telegram/widget", { user, ...guest }).then(accept);
  }

  async function logout() {
    try { await fetch("/auth/logout", { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json" }, body: "{}" }); } catch {}
    account = null;
    session = null;
    emit();
  }

  // Official Login Widget, injected on demand into `container`.
  function mountWidget(container, onUser) {
    if (!config.telegramEnabled || !config.botUsername || webApp()) return false;
    if (container.querySelector("script, iframe")) return true;
    window.XOTelegramAuth = user => onUser(user);
    const script = document.createElement("script");
    script.async = true;
    script.src = "https://telegram.org/js/telegram-widget.js?22";
    script.setAttribute("data-telegram-login", config.botUsername);
    script.setAttribute("data-size", "large");
    script.setAttribute("data-radius", "14");
    script.setAttribute("data-userpic", "false");
    script.setAttribute("data-onauth", "XOTelegramAuth(user)");
    container.appendChild(script);
    return true;
  }

  // ---------- Mini App chrome ----------
  function supports(version) {
    const app = webApp();
    try { return Boolean(app?.isVersionAtLeast?.(version)); } catch { return false; }
  }

  function setColors(color) {
    const app = webApp();
    if (!app || !/^#[0-9a-f]{6}$/i.test(color || "")) return;
    try {
      if (supports("6.9")) {
        app.setHeaderColor(color);
        app.setBackgroundColor(color);
      }
      if (supports("7.10") && typeof app.setBottomBarColor === "function") app.setBottomBarColor(color);
    } catch {}
  }

  function haptic(kind) {
    const feedback = webApp()?.HapticFeedback;
    if (!feedback || !supports("6.1")) return false;
    try {
      if (kind === "success" || kind === "error" || kind === "warning") feedback.notificationOccurred(kind);
      else if (kind === "select") feedback.selectionChanged();
      else feedback.impactOccurred(kind || "light");
      return true;
    } catch {
      return false;
    }
  }

  function backButton(show, handler) {
    const button = webApp()?.BackButton;
    if (!button || !supports("6.1")) return;
    try {
      button.offClick(backButton.handler || (() => {}));
      if (show) {
        backButton.handler = handler;
        button.onClick(handler);
        button.show();
      } else {
        button.hide();
      }
    } catch {}
  }

  function inviteLink(code) {
    if (webApp() && config.botUsername) {
      return "https://t.me/" + config.botUsername + "?startapp=room_" + code;
    }
    const url = new URL("/", location.origin);
    url.searchParams.set("room", code);
    return url.toString();
  }

  // Inside Telegram, open the native share sheet.
  function share(link, text) {
    const app = webApp();
    if (!app) return false;
    try {
      app.openTelegramLink("https://t.me/share/url?url=" + encodeURIComponent(link) + "&text=" + encodeURIComponent(text));
      return true;
    } catch {
      return false;
    }
  }

  function boot() {
    const app = webApp();
    if (!app) return false;
    try {
      app.ready();
      app.expand();
      if (supports("7.7") && typeof app.disableVerticalSwipes === "function") app.disableVerticalSwipes();
    } catch {}
    document.documentElement.classList.add("tg-mini-app");
    return true;
  }

  window.TG = {
    whenSdk,
    boot,
    loadConfig,
    loadMe,
    authWebApp,
    authWidget,
    logout,
    mountWidget,
    setColors,
    haptic,
    backButton,
    inviteLink,
    share,
    onChange(listener) { listeners.add(listener); },
    get isMiniApp() { return Boolean(webApp()); },
    get config() { return config; },
    get account() { return account; },
    get session() { return session; }
  };
})();
TELEGRAM_JS

cat > telegram-auth.js <<'TELEGRAM_AUTH_JS'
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
TELEGRAM_AUTH_JS

cat > public/ranks.js <<'RANKS_JS'
(function(root, factory) {
  const ranks = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = ranks;
  } else {
    root.Ranks = ranks;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, () => {
  "use strict";

  // Shared by the server (authoritative trophies) and the client (display).
  const TIERS = [
    { id: "bronze", name: "Bronze", min: 0 },
    { id: "silver", name: "Silver", min: 100 },
    { id: "gold", name: "Gold", min: 300 },
    { id: "diamond", name: "Diamond", min: 600 },
    { id: "neon", name: "Neon Master", min: 1000 }
  ];

  const AVATARS = ["🦊", "🤖", "🐉", "👾", "🐯", "🦉", "🥷", "🦄"];
  const EMOTES = ["🔥", "😂", "👏", "😱", "😎"];

  const WIN_TROPHIES = 30;
  const LOSS_TROPHIES = 12;
  const STREAK_BONUS = 5;
  const STREAK_BONUS_MAX = 20;
  const NAME_MAX = 16;

  function tier(trophies) {
    const value = Math.max(0, Number(trophies) || 0);
    let found = TIERS[0];
    for (const item of TIERS) {
      if (value >= item.min) found = item;
    }
    const index = TIERS.indexOf(found);
    const next = TIERS[index + 1] || null;
    return {
      id: found.id,
      name: found.name,
      index,
      min: found.min,
      next: next ? next.min : null,
      progress: next ? (value - found.min) / (next.min - found.min) : 1
    };
  }

  // Strip control characters, collapse whitespace, cap the length.
  function cleanName(value) {
    if (typeof value !== "string") return "";
    const clean = value
      .normalize("NFC")
      .replace(/[\u0000-\u001f\u007f-\u009f​-‏‪-‮⁦-⁩<>]/g, "")
      .replace(/\s+/g, " ")
      .trim();
    return Array.from(clean).slice(0, NAME_MAX).join("").trim();
  }

  function cleanAvatar(value) {
    const index = Number(value);
    return Number.isInteger(index) && index >= 0 && index < AVATARS.length ? index : 0;
  }

  // Trophy change for one finished online match. `streak` is the streak
  // before this match.
  function reward(won, streak) {
    if (!won) return -LOSS_TROPHIES;
    const bonus = Math.min(STREAK_BONUS_MAX, Math.max(0, streak) * STREAK_BONUS);
    return WIN_TROPHIES + bonus;
  }

  return {
    TIERS,
    AVATARS,
    EMOTES,
    NAME_MAX,
    WIN_TROPHIES,
    LOSS_TROPHIES,
    tier,
    cleanName,
    cleanAvatar,
    reward
  };
});
RANKS_JS

cat > public/fx.js <<'FX_JS'
(() => {
  "use strict";

  // One canvas, one requestAnimationFrame loop that exists only while
  // particles are alive: zero idle repaints. Sparks and confetti share it.
  const canvas = document.getElementById("confetti");
  const ctx = canvas ? canvas.getContext("2d") : null;
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  const MAX_PARTICLES = 260;
  const sparks = [];
  const confetti = [];
  let frame = 0;
  let last = 0;
  let width = 0;
  let height = 0;
  let ratio = 1;
  let dirty = false;

  function resize() {
    if (!ctx) return;
    // Budget phones: cap the backing store at 2x.
    ratio = Math.min(window.devicePixelRatio || 1, 2);
    width = innerWidth;
    height = innerHeight;
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
  }

  window.addEventListener("resize", () => {
    if (frame) resize();
    else width = 0; // resize lazily on the next burst
  }, { passive: true });

  function ensureCanvas() {
    if (!width || width !== innerWidth || height !== innerHeight) resize();
  }

  function startLoop() {
    if (frame) return;
    last = performance.now();
    frame = requestAnimationFrame(tick);
  }

  function clear() {
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, canvas.width, canvas.height);
  }

  function tick(now) {
    const dt = Math.min((now - last) / 1000, 1 / 30);
    last = now;
    clear();

    // Sparks: short additive streaks.
    if (sparks.length) {
      ctx.globalCompositeOperation = "lighter";
      ctx.lineCap = "round";
      for (let i = sparks.length - 1; i >= 0; i--) {
        const p = sparks[i];
        p.life -= dt;
        if (p.life <= 0) {
          sparks[i] = sparks[sparks.length - 1];
          sparks.pop();
          continue;
        }
        p.vx *= 0.9;
        p.vy = p.vy * 0.9 + 260 * dt;
        p.x += p.vx * dt;
        p.y += p.vy * dt;
        const k = p.life / p.max;
        ctx.globalAlpha = k;
        ctx.strokeStyle = p.color;
        ctx.lineWidth = p.size * ratio * (0.5 + k * 0.5);
        ctx.beginPath();
        ctx.moveTo(p.x * ratio, p.y * ratio);
        ctx.lineTo((p.x - p.vx * 0.035) * ratio, (p.y - p.vy * 0.035) * ratio);
        ctx.stroke();
      }
      ctx.globalCompositeOperation = "source-over";
    }

    // Confetti: tumbling paper strips.
    for (let i = confetti.length - 1; i >= 0; i--) {
      const p = confetti[i];
      p.life -= dt;
      if (p.life <= 0 || p.y > height + 40) {
        confetti[i] = confetti[confetti.length - 1];
        confetti.pop();
        continue;
      }
      p.vx *= 0.985;
      p.vy = p.vy * 0.985 + 900 * dt;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.a += p.spin * dt;
      p.flip += 9 * dt;
      const c = Math.cos(p.a) * ratio;
      const s = Math.sin(p.a) * ratio;
      const sy = Math.cos(p.flip);
      ctx.globalAlpha = Math.min(1, p.life * 2.2);
      ctx.setTransform(c, s, -s * sy, c * sy, p.x * ratio, p.y * ratio);
      ctx.fillStyle = p.color;
      ctx.fillRect(-p.w / 2, -p.h / 2, p.w, p.h);
    }
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalAlpha = 1;

    if (sparks.length || confetti.length) {
      dirty = true;
      frame = requestAnimationFrame(tick);
    } else {
      // Final clear, then the loop stops completely.
      clear();
      dirty = false;
      frame = 0;
    }
  }

  // Micro-spark burst at a viewport point (a tapped cell, a placed mark).
  function spark(x, y, colors, count = 14) {
    if (!ctx || reducedMotion) return;
    ensureCanvas();
    const room = MAX_PARTICLES - sparks.length - confetti.length;
    const n = Math.min(count, Math.max(0, room));
    for (let i = 0; i < n; i++) {
      const angle = Math.random() * Math.PI * 2;
      const speed = 220 + Math.random() * 420;
      const life = 0.22 + Math.random() * 0.22;
      sparks.push({
        x, y,
        vx: Math.cos(angle) * speed,
        vy: Math.sin(angle) * speed - 60,
        life, max: life,
        size: 1.6 + Math.random() * 2.2,
        color: colors[i % colors.length]
      });
    }
    startLoop();
  }

  function sparkAt(element, colors, count) {
    if (!element) return;
    const box = element.getBoundingClientRect();
    spark(box.left + box.width / 2, box.top + box.height / 2, colors, count);
  }

  function celebrate(element, colors) {
    if (!ctx || reducedMotion) return;
    ensureCanvas();
    const box = element ? element.getBoundingClientRect() : { left: 0, top: 0, width: width, height: height };
    const ox = box.left + box.width / 2;
    const oy = box.top + box.height * 0.45;
    const room = MAX_PARTICLES - sparks.length - confetti.length;
    const n = Math.min(90, Math.max(0, room));
    for (let i = 0; i < n; i++) {
      const angle = -Math.PI / 2 + (Math.random() - 0.5) * 2.2;
      const speed = 380 + Math.random() * 520;
      confetti.push({
        x: ox, y: oy,
        vx: Math.cos(angle) * speed,
        vy: Math.sin(angle) * speed,
        w: 6 + Math.random() * 6,
        h: 3 + Math.random() * 4,
        a: Math.random() * 6.28,
        spin: (Math.random() - 0.5) * 14,
        flip: Math.random() * 6.28,
        life: 2.1 + Math.random() * 0.4,
        color: colors[i % colors.length]
      });
    }
    startLoop();
  }

  function stop() {
    sparks.length = 0;
    confetti.length = 0;
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    if (ctx && dirty) clear();
    dirty = false;
  }

  window.FX = { spark, sparkAt, celebrate, stop, isRunning: () => frame !== 0 };
})();
FX_JS

cat > public/sound.js <<'SOUND_JS'
(() => {
  "use strict";

  // Layered arcade SFX synthesised with Web Audio: no files to download.
  // Every sound and every vibration goes through `enabled`, so Mute is absolute.
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch {} }
  };

  let enabled = store.get("xo-sound") !== "off";
  let audio = null;
  let master = null;
  let noise = null;

  function unlock() {
    if (!enabled) return;
    try {
      const Context = window.AudioContext || window.webkitAudioContext;
      if (!Context) return;
      if (!audio) {
        audio = new Context({ latencyHint: "interactive" });
        master = audio.createDynamicsCompressor();
        master.threshold.value = -16;
        master.knee.value = 10;
        master.ratio.value = 5;
        master.attack.value = 0.002;
        master.release.value = 0.12;
        const out = audio.createGain();
        out.gain.value = 0.9;
        master.connect(out);
        out.connect(audio.destination);

        // One short white-noise buffer, reused for every transient.
        const length = Math.floor(audio.sampleRate * 0.25);
        noise = audio.createBuffer(1, length, audio.sampleRate);
        const data = noise.getChannelData(0);
        for (let i = 0; i < length; i++) data[i] = Math.random() * 2 - 1;
      }
      if (audio.state === "suspended") audio.resume().catch(() => {});
    } catch {}
  }

  function live() {
    return enabled && audio && audio.state === "running";
  }

  function tone({ freq, to = null, type = "sine", at = 0, dur = 0.16, vol = 0.16, attack = 0.005, filter = null }) {
    if (!live()) return;
    try {
      const t = audio.currentTime + at;
      const osc = audio.createOscillator();
      const gain = audio.createGain();
      osc.type = type;
      osc.frequency.setValueAtTime(freq, t);
      if (to) osc.frequency.exponentialRampToValueAtTime(to, t + dur * 0.8);
      gain.gain.setValueAtTime(0.0001, t);
      gain.gain.exponentialRampToValueAtTime(vol, t + attack);
      gain.gain.exponentialRampToValueAtTime(0.0001, t + dur);
      let node = osc;
      if (filter) {
        const lp = audio.createBiquadFilter();
        lp.type = "lowpass";
        lp.frequency.value = filter;
        osc.connect(lp);
        node = lp;
      }
      node.connect(gain);
      gain.connect(master);
      osc.start(t);
      osc.stop(t + dur + 0.03);
    } catch {}
  }

  function hiss({ at = 0, dur = 0.05, vol = 0.08, freq = 3000, q = 0.8, type = "bandpass" }) {
    if (!live() || !noise) return;
    try {
      const t = audio.currentTime + at;
      const src = audio.createBufferSource();
      src.buffer = noise;
      const band = audio.createBiquadFilter();
      band.type = type;
      band.frequency.value = freq;
      band.Q.value = q;
      const gain = audio.createGain();
      gain.gain.setValueAtTime(vol, t);
      gain.gain.exponentialRampToValueAtTime(0.0001, t + dur);
      src.connect(band);
      band.connect(gain);
      gain.connect(master);
      src.start(t);
      src.stop(t + dur + 0.02);
    } catch {}
  }

  const sfx = {
    // Crisp tactile pop: noise click + a fast pitch-drop body.
    tap() {
      hiss({ dur: 0.025, vol: 0.09, freq: 4200, q: 1.2 });
      tone({ freq: 420, to: 180, type: "sine", dur: 0.07, vol: 0.12, attack: 0.002 });
    },
    // X: bright glassy bell (fundamental + inharmonic partial + shimmer).
    x() {
      sfx.tap();
      tone({ freq: 988, to: 1318, type: "triangle", dur: 0.16, vol: 0.12 });
      tone({ freq: 2637, type: "sine", at: 0.01, dur: 0.12, vol: 0.035 });
      tone({ freq: 3950, type: "sine", at: 0.02, dur: 0.07, vol: 0.015 });
    },
    // O: rounder, lower chime with a soft sub.
    o() {
      sfx.tap();
      tone({ freq: 587, to: 784, type: "triangle", dur: 0.2, vol: 0.13 });
      tone({ freq: 1175, type: "sine", at: 0.015, dur: 0.14, vol: 0.04 });
      tone({ freq: 196, type: "sine", dur: 0.12, vol: 0.06, filter: 600 });
    },
    // Oldest Infinity mark disappearing: a soft reverse swish.
    vanish() {
      hiss({ dur: 0.18, vol: 0.05, freq: 1800, q: 0.6 });
      tone({ freq: 660, to: 330, type: "sine", dur: 0.18, vol: 0.05 });
    },
    ui() {
      tone({ freq: 740, type: "sine", dur: 0.06, vol: 0.06 });
      hiss({ dur: 0.015, vol: 0.03, freq: 5000 });
    },
    // Final-5-seconds heartbeat: lub-dub thump, tighter and brighter at the end.
    heartbeat(second) {
      const urgent = second <= 2;
      tone({ freq: 70, to: 48, type: "sine", dur: 0.14, vol: urgent ? 0.34 : 0.26, attack: 0.004, filter: 260 });
      tone({ freq: 62, to: 44, type: "sine", at: 0.16, dur: 0.12, vol: urgent ? 0.24 : 0.17, attack: 0.004, filter: 240 });
      tone({ freq: urgent ? 1320 : 1040, type: "square", dur: 0.035, vol: 0.022, attack: 0.002, filter: 4000 });
    },
    // Victory fanfare: rising arpeggio landing on a sustained major chord.
    win() {
      [523, 659, 784, 1047].forEach((f, i) => {
        tone({ freq: f, type: "triangle", at: i * 0.075, dur: 0.22, vol: 0.11 });
        tone({ freq: f * 2, type: "sine", at: i * 0.075 + 0.01, dur: 0.14, vol: 0.025 });
      });
      [523, 659, 784, 1047, 1319].forEach(f => {
        tone({ freq: f, type: "sawtooth", at: 0.32, dur: 0.85, vol: 0.035, attack: 0.02, filter: 2600 });
        tone({ freq: f, type: "triangle", at: 0.32, dur: 0.9, vol: 0.05, attack: 0.01 });
      });
      tone({ freq: 131, type: "sine", at: 0.32, dur: 0.8, vol: 0.12, filter: 400 });
      hiss({ at: 0.32, dur: 0.4, vol: 0.05, freq: 7000, q: 0.5 });
    },
    // Speed win: whoosh riser into the fanfare chord.
    speed() {
      hiss({ dur: 0.32, vol: 0.06, freq: 2400, q: 0.4 });
      tone({ freq: 300, to: 2200, type: "sawtooth", dur: 0.28, vol: 0.04, filter: 3000 });
      [784, 1047, 1568].forEach((f, i) => tone({ freq: f, type: "triangle", at: 0.22 + i * 0.07, dur: 0.5, vol: 0.1 }));
    },
    // Soft defeat: low descending minor tones through a dark filter.
    lose() {
      [392, 311, 262].forEach((f, i) =>
        tone({ freq: f, to: f * 0.94, type: "triangle", at: i * 0.16, dur: 0.34, vol: 0.09, filter: 1400 }));
      tone({ freq: 98, type: "sine", at: 0.32, dur: 0.6, vol: 0.08, filter: 300 });
    },
    emote() {
      tone({ freq: 880, to: 1760, type: "sine", dur: 0.12, vol: 0.06 });
    },
    whoosh() {
      hiss({ dur: 0.35, vol: 0.07, freq: 1200, q: 0.5 });
      tone({ freq: 90, to: 60, type: "sine", at: 0.3, dur: 0.3, vol: 0.25, filter: 300 });
      hiss({ at: 0.3, dur: 0.12, vol: 0.12, freq: 900, q: 0.7 });
    }
  };

  // Safe haptics: feature-checked, swallowed errors, off when muted.
  // Inside Telegram the native HapticFeedback API is used instead.
  function hapticKind(pattern) {
    if (pattern === HAPTIC.win) return "success";
    if (pattern === HAPTIC.lose) return "error";
    if (pattern === HAPTIC.warn) return "warning";
    if (typeof pattern === "number") return pattern <= 6 ? "select" : "light";
    return "medium";
  }

  function haptic(pattern) {
    if (!enabled) return;
    if (window.TG && window.TG.haptic(hapticKind(pattern))) return;
    try {
      if (typeof navigator.vibrate === "function") navigator.vibrate(pattern);
    } catch {}
  }

  const HAPTIC = {
    tap: 10,
    warn: [30, 60, 30],
    tick: 6,
    win: [20, 50, 20, 50, 60],
    lose: [70, 50, 70],
    emote: 8
  };

  function setEnabled(value) {
    enabled = Boolean(value);
    store.set("xo-sound", enabled ? "on" : "off");
    if (enabled) unlock();
    else {
      try { navigator.vibrate?.(0); } catch {}
    }
  }

  window.Sound = {
    unlock,
    sfx,
    haptic,
    HAPTIC,
    setEnabled,
    get enabled() { return enabled; }
  };
})();
SOUND_JS

cat > public/sw.js <<'SW_JS'
/* XO Arena Pro service worker.
   - The page is network-first, so a deploy shows up on the next load.
   - Assets are requested with ?v=<content hash>; those URLs never change
     content, so they are served cache-first.
   - Live endpoints are never touched: the browser handles them directly. */
"use strict";

const BUILD = "__BUILD__";
const CACHE = "xo-arena-" + BUILD;
const PRECACHE = "__PRECACHE__";
const BYPASS = ["/socket.io", "/health", "/stats", "/leaderboard", "/auth"];

self.addEventListener("install", event => {
  event.waitUntil(
    caches.open(CACHE)
      .then(cache => cache.addAll(Array.isArray(PRECACHE) ? PRECACHE : ["/"]))
      .catch(() => {})
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(key => key.startsWith("xo-arena-") && key !== CACHE).map(key => caches.delete(key))))
      .then(() => self.clients.claim())
  );
});

function bypassed(url) {
  return BYPASS.some(path => url.pathname === path || url.pathname.startsWith(path + "/"));
}

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET") return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin || bypassed(url)) return;

  // Page: always try the network first so updates land immediately.
  if (request.mode === "navigate") {
    event.respondWith(
      fetch(request)
        .then(response => {
          if (response.ok) {
            const copy = response.clone();
            caches.open(CACHE).then(cache => cache.put("/", copy)).catch(() => {});
          }
          return response;
        })
        .catch(() => caches.match("/").then(cached => cached || Response.error()))
    );
    return;
  }

  // Content-hashed assets: cache-first, they are immutable.
  if (url.searchParams.has("v")) {
    event.respondWith(
      caches.match(request).then(cached => cached || fetch(request).then(response => {
        if (response.ok) {
          const copy = response.clone();
          caches.open(CACHE).then(cache => cache.put(request, copy)).catch(() => {});
        }
        return response;
      }))
    );
  }
  // Everything else (icons, manifest, sw.js itself) goes to the network.
});
SW_JS

cat > public/manifest.webmanifest <<'MANIFEST'
{
  "id": "/",
  "name": "XO Arena Pro",
  "short_name": "XO Arena",
  "description": "Arcade tic tac toe: 15-second Speed Clash, Infinity Mode, online ranks and emotes.",
  "start_url": "/",
  "scope": "/",
  "display": "standalone",
  "orientation": "portrait",
  "background_color": "#0e0a24",
  "theme_color": "#0e0a24",
  "categories": [
    "games"
  ],
  "icons": [
    {
      "src": "/icon-192.png",
      "sizes": "192x192",
      "type": "image/png"
    },
    {
      "src": "/icon-512.png",
      "sizes": "512x512",
      "type": "image/png",
      "purpose": "any"
    },
    {
      "src": "/icon.svg",
      "sizes": "any",
      "type": "image/svg+xml"
    }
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

# ------------------------------------------------------------
# 7. Automated unit & integration tests
# ------------------------------------------------------------

info "[7/9] Creating automated test suite..."

cat > tests.js <<'TESTS'
"use strict";

const test = require("node:test");
const { after } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const crypto = require("node:crypto");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { io: connect } = require("socket.io-client");

const XO = require("./public/engine.js");
const Speed = require("./public/speed.js");
const Ranks = require("./public/ranks.js");
const Database = require("./database.js");
const Telegram = require("./telegram-auth.js");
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


// ------------------------------------------------------------
// Infinity Mode
// ------------------------------------------------------------

test("Infinity: oldest mark vanishes when the 4th lands", () => {
  const game = XO.createGame({ infinity: true });
  // X: 0, 1, 5 ; O: 3, 4, 8  (no lines yet)
  for (const index of [0, 3, 1, 4, 5, 8]) {
    assert.equal(XO.move(game, game.turn, index), true);
  }
  assert.deepEqual(game.queue.X, [0, 1, 5]);
  assert.equal(XO.fading(game), 0, "X's oldest mark warns before the 4th");
  assert.equal(XO.fading(game, "O"), 3);

  assert.equal(XO.move(game, "X", 6), true);
  assert.equal(game.board[0], "", "oldest X removed");
  assert.equal(game.board[6], "X");
  assert.deepEqual(game.queue.X, [1, 5, 6]);
  assert.equal(game.board.filter(v => v === "X").length, 3);
  assert.equal(game.result, null);
});

test("Infinity: cannot place on your own fading mark, and wins still count", () => {
  const game = XO.createGame({ infinity: true });
  for (const index of [0, 3, 1, 4, 8, 7]) XO.move(game, game.turn, index);
  assert.equal(XO.fading(game), 0);
  assert.equal(XO.move(game, "X", 0), false, "fading cell is still occupied");

  // X places at 2: 0 vanishes, X holds 1, 8, 2 — no line. O completes 3-4-5.
  assert.equal(XO.move(game, "X", 2), true);
  assert.equal(game.board[0], "");
  assert.equal(XO.move(game, "O", 5), true);
  assert.equal(game.board[3], "", "O's oldest (3) vanished before the line was checked");
  assert.equal(game.result, null);

  const win = XO.createGame({ infinity: true });
  for (const index of [0, 3, 1, 4, 2]) XO.move(win, win.turn, index);
  assert.equal(win.result.winner, "X");
  assert.equal(XO.fading(win), -1, "no fading warning after the game ends");
});

test("Infinity: a long game never ends in a draw and nextRound resets queues", () => {
  const game = XO.createGame({ infinity: true });
  Speed.start(game, 0);
  let now = 0;
  // Cycle through cells avoiding lines for many turns.
  const cycle = [0, 1, 2, 4, 3, 5, 7, 6, 8];
  let moves = 0;
  for (let i = 0; moves < 40 && !game.result; i++) {
    const index = cycle[i % cycle.length];
    if (game.board[index]) continue;
    now += 500;
    if (Speed.move(XO, game, game.turn, index, now).accepted) moves++;
  }
  assert.ok(!game.result || game.result.reason !== "speed", "infinity never falls to a speed draw");
  assert.ok(game.board.filter(Boolean).length <= 6);

  XO.nextRound(game, true);
  assert.deepEqual(game.queue, { X: [], O: [] });
  assert.equal(game.infinity, true);
});

test("Infinity AI wins, blocks, and never mutates input", () => {
  // O holds 0 and 4; 8 completes the diagonal (O has only two marks, nothing vanishes).
  const board = ["O", "X", "", "X", "O", "", "", "X", ""];
  const queues = { X: [1, 3, 7], O: [0, 4] };
  const before = [...board];
  assert.equal(XO.computerMove(board, "hard", { queues }), 8);
  assert.equal(XO.computerMove(board, "medium", { queues }), 8);
  assert.deepEqual(board, before);
  assert.deepEqual(queues, { X: [1, 3, 7], O: [0, 4] });

  // O holds 3, 4, 8 with 3 oldest: 5 would complete 3-4-5 only if 3 stayed,
  // so the AI must see that 0 (diagonal 0-4-8) is the real winning cell.
  const vanishing = ["", "X", "", "O", "O", "", "X", "X", "O"];
  assert.equal(XO.computerMove(vanishing, "hard", { queues: { X: [1, 6, 7], O: [3, 4, 8] } }), 0);

  const block = ["X", "X", "", "", "O", "", "", "", ""];
  assert.equal(XO.computerMove(block, "hard", { queues: { X: [0, 1], O: [4] } }), 2);

  const easy = XO.computerMove(board, "easy", { queues });
  assert.ok(XO.available(board).includes(easy));
});

test("Speed: moves are rejected during the intro grace", () => {
  const game = XO.createGame();
  Speed.start(game, 1000, 1300);
  assert.equal(Speed.pending(game, 1500), 800);
  assert.equal(Speed.remaining(game, 1500), Speed.LIMIT);
  assert.deepEqual(Speed.move(XO, game, "X", 0, 2000), { accepted: false, changed: false });
  assert.equal(Speed.move(XO, game, "X", 0, 2400).accepted, true);
  assert.equal(game.speed.X[0], 100);
});

// ------------------------------------------------------------
// Ranks & profiles
// ------------------------------------------------------------

test("Rank tiers, rewards and name cleaning", () => {
  assert.equal(Ranks.tier(0).id, "bronze");
  assert.equal(Ranks.tier(99).id, "bronze");
  assert.equal(Ranks.tier(100).id, "silver");
  assert.equal(Ranks.tier(300).id, "gold");
  assert.equal(Ranks.tier(600).id, "diamond");
  assert.equal(Ranks.tier(1000).name, "Neon Master");
  assert.equal(Ranks.tier(5000).next, null);

  assert.equal(Ranks.reward(true, 0), 30);
  assert.equal(Ranks.reward(true, 2), 40);
  assert.equal(Ranks.reward(true, 99), 50);
  assert.equal(Ranks.reward(false, 5), -12);

  assert.equal(Ranks.cleanName("  <b>Neo</b>\u0000  \n Ace "), "bNeo/b Ace");
  assert.equal(Array.from(Ranks.cleanName("x".repeat(40))).length, Ranks.NAME_MAX);
  assert.equal(Ranks.cleanAvatar(7), 7);
  assert.equal(Ranks.cleanAvatar(8), 0);
  assert.equal(Ranks.cleanAvatar("2; drop"), 0);
});

function finishedGame(winner) {
  const game = XO.createGame();
  Speed.start(game, 0);
  let now = 0;
  const seq = winner === "X" ? [0, 3, 1, 4, 2] : [0, 3, 1, 4, 8, 5];
  for (const index of seq) {
    now += 900;
    Speed.move(XO, game, game.turn, index, now);
  }
  return game;
}

test("Database records trophies once per match and ranks the leaderboard", () => {
  const alice = { id: "a".repeat(64), name: "Alice", avatar: 1 };
  const bob = { id: "b".repeat(64), name: "Bob", avatar: 2 };

  const first = Database.record("rank-test-1", finishedGame("X"), { X: alice, O: bob });
  assert.equal(first.changes, 1);
  assert.equal(first.rewards.X.delta, 30);
  assert.equal(first.rewards.O.delta, 0, "trophies never go below zero");

  const replay = Database.record("rank-test-1", finishedGame("X"), { X: alice, O: bob });
  assert.equal(replay.changes, 0);
  assert.deepEqual(replay.rewards, {}, "duplicate match never double-counts");

  const second = Database.record("rank-test-2", finishedGame("X"), { X: alice, O: bob });
  assert.equal(second.rewards.X.delta, 35, "win streak bonus");
  assert.equal(second.rewards.X.player.streak, 2);

  const third = Database.record("rank-test-3", finishedGame("O"), { X: alice, O: bob });
  assert.equal(third.rewards.X.delta, -12);
  assert.equal(third.rewards.X.player.streak, 0);
  assert.equal(third.rewards.X.player.bestStreak, 2);

  const self = Database.record("rank-test-4", finishedGame("X"), { X: alice, O: alice });
  assert.deepEqual(self.rewards, {}, "playing yourself is unrated");

  const board = Database.leaderboard(25);
  assert.equal(board[0].name, "Alice");
  assert.equal(board[0].trophies, 53);
  assert.equal(board[0].wins, 2);
  assert.equal(board[0].tier, "bronze");
  assert.ok(board[0].avgMs > 0);
  assert.equal(board[0].rank, 1);
  assert.equal(board[1].name, "Bob");
  assert.ok(!("id" in board[0]), "player ids are never exposed");

  Database.touchPlayer(alice.id, "Alicia", 3);
  assert.equal(Database.getPlayer(alice.id).name, "Alicia");
  assert.equal(Database.getPlayer("c".repeat(64)), null);
});

test("Database migrates a legacy arena.db without losing matches", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "xo-legacy-"));
  const file = path.join(dir, "arena.db");
  const script = `
    const { DatabaseSync } = require("node:sqlite");
    const db = new DatabaseSync(${JSON.stringify(file)});
    db.exec(\`CREATE TABLE matches (
      id TEXT PRIMARY KEY, created_at INTEGER NOT NULL, round_number INTEGER NOT NULL,
      winner TEXT NOT NULL CHECK (winner IN ('X','O')),
      reason TEXT NOT NULL CHECK (reason IN ('classic','speed','timeout')),
      x_average REAL, o_average REAL, x_moves INTEGER NOT NULL, o_moves INTEGER NOT NULL,
      board_json TEXT NOT NULL, history_json TEXT NOT NULL)\`);
    db.prepare("INSERT INTO matches VALUES ('old',1,1,'X','classic',1,1,3,2,'[]','[]')").run();
    db.close();
  `;
  execFileSync(process.execPath, ["-e", script]);

  const check = `
    const Database = require(${JSON.stringify(path.join(__dirname, "database.js"))});
    const before = Database.stats().matches;
    Database.record("new", ${JSON.stringify(finishedGame("X"))}, {
      X: { id: "${"d".repeat(64)}", name: "Dee", avatar: 0 },
      O: { id: "${"e".repeat(64)}", name: "Eve", avatar: 0 }
    });
    process.stdout.write(JSON.stringify({ before, after: Database.stats().matches, top: Database.leaderboard()[0].name }));
    Database.close();
  `;
  const out = JSON.parse(execFileSync(process.execPath, ["-e", check], {
    env: { ...process.env, DB_PATH: file }
  }).toString());
  assert.deepEqual(out, { before: 1, after: 2, top: "Dee" });
  fs.rmSync(dir, { recursive: true, force: true });
});

test("Required frontend assets exist", () => {
  for (const asset of [
    "public/index.html",
    "public/game.js",
    "public/style.css",
    "public/engine.js",
    "public/speed.js",
    "public/ranks.js",
    "public/fx.js",
    "public/sound.js",
    "public/telegram.js",
    "public/speed-ui.js",
    "public/sw.js",
    "node_modules/lottie-web/build/player/lottie_light.min.js"
  ]) {
    assert.ok(fs.existsSync(asset), "Missing asset: " + asset);
  }
});

// ------------------------------------------------------------
// Integration: real server + Socket.IO clients
// ------------------------------------------------------------

let address = null;
async function start() {
  if (!address) {
    await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
    address = "http://127.0.0.1:" + server.address().port;
  }
  return address;
}

after(async () => {
  if (address) await new Promise(resolve => io.close(resolve));
});

function waitFor(socket, event, predicate = () => true) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      socket.off(event, handler);
      reject(new Error("Timeout: " + event));
    }, 4000);
    function handler(data) {
      if (!predicate(data)) return;
      clearTimeout(timer);
      socket.off(event, handler);
      resolve(data);
    }
    socket.on(event, handler);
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

function sendEmote(socket, index) {
  return new Promise((resolve, reject) => {
    socket.timeout(3000).emit("emote", index, (error, response) => {
      if (error) reject(error);
      else resolve(response.ok);
    });
  });
}

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

async function pair(t) {
  const base = await start();
  const a = connect(base, { autoConnect: false, reconnection: false });
  const b = connect(base, { autoConnect: false, reconnection: false });
  t.after(() => { a.disconnect(); b.disconnect(); });
  const connections = Promise.all([waitFor(a, "connect"), waitFor(b, "connect")]);
  a.connect();
  b.connect();
  await connections;
  return [a, b];
}

test("Two online players can complete a match and rematch", async t => {
  const [a, b] = await pair(t);

  const assignedA = waitFor(a, "assigned");
  a.emit("create");
  const host = await assignedA;
  assert.equal(host.symbol, "X");
  assert.match(host.code, /^[A-F0-9]{8}$/);

  // Older clients join with a bare code string.
  const assignedB = waitFor(b, "assigned");
  const readyState = waitFor(a, "state", s => s.ready);
  b.emit("join", host.code);
  const friend = await assignedB;
  assert.equal(friend.symbol, "O");
  const ready = await readyState;
  assert.ok(ready.graceMs > 0, "VS intro grace is announced");

  assert.equal(await sendMove(a, host.code, 1, 0), false, "no moves during the intro");
  await sleep(ready.graceMs + 60);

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

  const base = await start();
  assert.equal((await fetch(base + "/health")).status, 200);
  assert.equal((await fetch(base + "/stats")).status, 200);
  assert.equal((await fetch(base + "/lottie.js")).status, 200);
});

test("Profiles, Infinity rooms, trophies and /leaderboard work online", async t => {
  const [a, b] = await pair(t);
  const tokenA = "1".repeat(48);
  const tokenB = "2".repeat(48);

  // Quick play pairs only players who picked the same mode.
  const assignedA = waitFor(a, "assigned");
  a.emit("quick", { infinity: true, profile: { token: tokenA, name: "Nova", avatar: 4 } });
  const host = await assignedA;
  assert.equal(host.infinity, true);

  const assignedB = waitFor(b, "assigned");
  const readyState = waitFor(b, "state", s => s.ready);
  b.emit("quick", { infinity: true, profile: { token: tokenB, name: "<Rex>", avatar: 99 } });
  assert.equal((await assignedB).code, host.code);
  const ready = await readyState;
  assert.equal(ready.infinity, true);
  assert.equal(ready.game.infinity, true);
  assert.deepEqual(
    [ready.players.X.name, ready.players.X.avatar, ready.players.O.name, ready.players.O.avatar],
    ["Nova", 4, "Rex", 0]
  );
  assert.equal(ready.players.X.tier, "bronze");
  await sleep(ready.graceMs + 60);

  // X: 0, 1, 6 ; O: 3, 4, 8 ; then X places 7 and its oldest mark (0) vanishes.
  for (const [player, index] of [[a, 0], [b, 3], [a, 1], [b, 4], [a, 6], [b, 8]]) {
    assert.equal(await sendMove(player, host.code, 1, index), true);
  }
  const vanish = waitFor(a, "state", s => s.game.board[0] === "");
  assert.equal(await sendMove(a, host.code, 1, 7), true);
  const afterVanish = await vanish;
  assert.deepEqual(afterVanish.game.queue.X, [1, 6, 7]);
  assert.equal(afterVanish.game.board.filter(v => v === "X").length, 3);

  // O plays the cell X just vacated; O's oldest mark (3) vanishes and 0-4-8 wins.
  const rewardA = waitFor(a, "reward");
  const rewardB = waitFor(b, "reward");
  const won = waitFor(a, "state", s => Boolean(s.game.result));
  assert.equal(await sendMove(b, host.code, 1, 0), true);
  const final = await won;
  assert.equal(final.game.result.winner, "O");
  assert.deepEqual(final.game.result.line, [0, 4, 8]);
  assert.equal(final.game.board[3], "");
  const [ra, rb] = await Promise.all([rewardA, rewardB]);
  assert.equal(rb.won, true);
  assert.equal(rb.delta, 30);
  assert.equal(ra.won, false);
  assert.equal(rb.profile.name, "Rex");

  const base = await start();
  const response = await fetch(base + "/leaderboard");
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("cache-control"), "no-store");
  const data = await response.json();
  assert.ok(Array.isArray(data.players));
  assert.ok(data.players.length <= 25);
  assert.ok(data.players.some(p => p.name === "Rex" && p.wins >= 1));
  assert.ok(data.players.every(p => !("id" in p)));

  // hello returns the stored profile for Home.
  const profile = waitFor(b, "profile");
  b.emit("hello", { token: tokenB, name: "Rex", avatar: 5 });
  const stored = await profile;
  assert.equal(stored.avatar, 5);
  assert.ok(stored.trophies >= 30);
});

test("Quick emotes relay to the rival and are rate limited", async t => {
  const [a, b] = await pair(t);
  const assignedA = waitFor(a, "assigned");
  a.emit("create", { profile: { name: "A" } });
  const host = await assignedA;

  assert.equal(await sendEmote(a, 0), false, "no emotes before a rival joins");

  const joined = waitFor(b, "assigned");
  b.emit("join", { code: host.code, profile: { name: "B" } });
  await joined;

  const received = [];
  b.on("emote", data => received.push(data));

  assert.equal(await sendEmote(a, 0), true);
  assert.equal(await sendEmote(a, 1), false, "too soon after the last emote");
  assert.equal(await sendEmote(a, 9), false, "unknown emote");
  assert.equal(await sendEmote(a, "🔥"), false, "only indexes are accepted");
  await sleep(850);
  assert.equal(await sendEmote(a, 4), true);
  await sleep(100);

  assert.deepEqual(received, [{ symbol: "X", index: 0 }, { symbol: "X", index: 4 }]);
});

test("Assets are cache-busted, versioned and served with the right headers", async () => {
  const base = await start();
  const page = await fetch(base + "/");
  assert.equal(page.status, 200);
  assert.equal(page.headers.get("cache-control"), "no-cache");
  const html = await page.text();

  const css = html.match(/href="\/style\.css\?v=([a-f0-9]{12})"/);
  assert.ok(css, "style.css is versioned in index.html");
  for (const name of ["engine", "speed", "ranks", "fx", "sound", "speed-ui", "game"]) {
    assert.match(html, new RegExp('src="/' + name + '\\.js\\?v=[a-f0-9]{12}"'), name + ".js is versioned");
  }
  assert.ok(!html.includes("__BUILD__"));

  const versioned = await fetch(base + "/style.css?v=" + css[1]);
  assert.equal(versioned.status, 200);
  assert.match(versioned.headers.get("cache-control"), /immutable/);

  const plain = await fetch(base + "/style.css");
  assert.equal(plain.status, 200);
  assert.equal(plain.headers.get("cache-control"), "no-cache");

  const stale = await fetch(base + "/style.css?v=000000000000");
  assert.equal(stale.headers.get("cache-control"), "no-cache", "an old hash is never cached forever");

  const etag = plain.headers.get("etag");
  assert.equal((await fetch(base + "/style.css", { headers: { "If-None-Match": etag } })).status, 304);

  const sw = await fetch(base + "/sw.js");
  assert.equal(sw.status, 200);
  assert.equal(sw.headers.get("cache-control"), "no-cache");
  const worker = await sw.text();
  assert.ok(!worker.includes("__BUILD__") && !worker.includes("__PRECACHE__"));
  assert.ok(worker.includes("/style.css?v=" + css[1]));
  for (const path of ["/socket.io", "/health", "/stats", "/leaderboard"]) {
    assert.ok(worker.includes('"' + path + '"'), "service worker bypasses " + path);
  }
  assert.equal((await fetch(base + "/nope.js")).status, 404);
});

// ------------------------------------------------------------
// Telegram authentication
// ------------------------------------------------------------
// Independent signers written straight from Telegram's documentation, so the
// server's verifier is never checked against itself.
const BOT_TOKEN = "123456789:AAFakeTestTokenForXoArena_0123456789";
const BOT_NAME = "XoArenaTestBot";
const nowSeconds = () => Math.floor(Date.now() / 1000);

function signInitData(fields, token = BOT_TOKEN) {
  const params = new URLSearchParams(fields);
  const check = [...params.keys()].sort().map(k => k + "=" + params.get(k)).join("\n");
  const secret = crypto.createHmac("sha256", "WebAppData").update(token).digest();
  params.set("hash", crypto.createHmac("sha256", secret).update(check).digest("hex"));
  return params.toString();
}

function signWidget(user, token = BOT_TOKEN) {
  const check = Object.keys(user).sort().map(k => k + "=" + user[k]).join("\n");
  const secret = crypto.createHash("sha256").update(token).digest();
  return { ...user, hash: crypto.createHmac("sha256", secret).update(check).digest("hex") };
}

function miniAppData(id, extra = {}) {
  return signInitData({
    query_id: "AAHdF6IQAAAAAN0XohDhrOrc",
    user: JSON.stringify({ id, first_name: "Tele" + id, username: "tele_" + id, language_code: "en" }),
    auth_date: String(nowSeconds()),
    ...extra
  }, extra.__token || BOT_TOKEN);
}

test("Telegram Mini App initData: valid HMAC accepted, tampering rejected", () => {
  const data = miniAppData(4242, { start_param: "room_abcdef12" });
  const ok = Telegram.verifyWebApp(data, BOT_TOKEN);
  assert.equal(ok.ok, true);
  assert.deepEqual(ok.user, { id: "4242", firstName: "Tele4242", lastName: null, username: "tele_4242", photoUrl: null });
  assert.equal(ok.startParam, "room_ABCDEF12", "room deep link read from verified initData");

  // Change the user after signing: the HMAC no longer matches.
  const tampered = new URLSearchParams(data);
  tampered.set("user", JSON.stringify({ id: 1, first_name: "Admin" }));
  assert.equal(Telegram.verifyWebApp(tampered.toString(), BOT_TOKEN).reason, "bad_hash");

  const badHash = new URLSearchParams(data);
  badHash.set("hash", "0".repeat(64));
  assert.equal(Telegram.verifyWebApp(badHash.toString(), BOT_TOKEN).reason, "bad_hash");

  const noHash = new URLSearchParams(data);
  noHash.delete("hash");
  assert.equal(Telegram.verifyWebApp(noHash.toString(), BOT_TOKEN).ok, false);

  assert.equal(Telegram.verifyWebApp(data, "999:another-bot").reason, "bad_hash", "other bot's token");
  assert.equal(Telegram.verifyWebApp(data + "&auth_date=1", BOT_TOKEN).reason, "duplicate_field");
  assert.equal(Telegram.verifyWebApp(data, "").reason, "disabled");
  assert.equal(Telegram.verifyWebApp("x".repeat(5000), BOT_TOKEN).ok, false);

  const junkParam = Telegram.verifyWebApp(miniAppData(5, { start_param: "room_../../x" }), BOT_TOKEN);
  assert.equal(junkParam.ok, true);
  assert.equal(junkParam.startParam, null, "unknown launch parameters are ignored");
});

test("Telegram Mini App initData: stale and future auth_date rejected", () => {
  const old = miniAppData(7, { auth_date: String(nowSeconds() - 24 * 3600 - 5) });
  assert.equal(Telegram.verifyWebApp(old, BOT_TOKEN).reason, "expired");
  const almost = miniAppData(7, { auth_date: String(nowSeconds() - 24 * 3600 + 60) });
  assert.equal(Telegram.verifyWebApp(almost, BOT_TOKEN).ok, true);
  const future = miniAppData(7, { auth_date: String(nowSeconds() + 3600) });
  assert.equal(Telegram.verifyWebApp(future, BOT_TOKEN).reason, "auth_date_in_future");
});

test("Telegram Login Widget: valid HMAC accepted, tampered and expired rejected", () => {
  const user = signWidget({ id: 9001, first_name: "Wid", username: "wid_get", photo_url: "https://t.me/i/userpic/320/x.jpg", auth_date: nowSeconds() });
  const ok = Telegram.verifyWidget(user, BOT_TOKEN);
  assert.equal(ok.ok, true);
  assert.equal(ok.user.id, "9001");

  assert.equal(Telegram.verifyWidget({ ...user, id: 1 }, BOT_TOKEN).reason, "bad_hash");
  assert.equal(Telegram.verifyWidget({ ...user, hash: "f".repeat(64) }, BOT_TOKEN).reason, "bad_hash");
  assert.equal(Telegram.verifyWidget(user, "999:another-bot").reason, "bad_hash");
  assert.equal(Telegram.verifyWidget({ ...user, extra: { nested: true } }, BOT_TOKEN).ok, false);

  // The Mini App key and the widget key differ: one flow's data never passes the other.
  const webAppStyle = signInitData({ id: "9001", first_name: "Wid", auth_date: String(nowSeconds()) });
  assert.equal(Telegram.verifyWidget(Object.fromEntries(new URLSearchParams(webAppStyle)), BOT_TOKEN).reason, "bad_hash");

  const expired = signWidget({ id: 9001, first_name: "Wid", auth_date: nowSeconds() - 2 * 24 * 3600 });
  assert.equal(Telegram.verifyWidget(expired, BOT_TOKEN).reason, "expired");
});

test("Telegram sessions are signed, expire, and are bound to the bot token", () => {
  const token = Telegram.signSession({ id: "777", firstName: "Sev", username: "sev" }, BOT_TOKEN);
  assert.deepEqual(Telegram.verifySession(token, BOT_TOKEN), { id: "777", firstName: "Sev", username: "sev" });

  const [body, mac] = token.split(".");
  const forged = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(body, "base64url")), tid: "1" })).toString("base64url");
  assert.equal(Telegram.verifySession(forged + "." + mac, BOT_TOKEN), null, "edited payload");
  const last = mac.slice(-1);
  const respelled = mac.slice(0, -1) + (last === "A" ? "B" : last === "B" ? "A" : last === "Q" ? "R" : "Q");
  assert.equal(Telegram.verifySession(body + "." + respelled, BOT_TOKEN), null, "non-canonical signature text");
  assert.equal(Telegram.verifySession(token, "999:another-bot"), null, "rotated bot token revokes sessions");
  assert.equal(Telegram.verifySession(token, ""), null);
  assert.equal(Telegram.verifySession("garbage", BOT_TOKEN), null);
  const expired = Telegram.signSession({ id: "777" }, BOT_TOKEN, { now: Date.now() - 200 * 86400 * 1000 });
  assert.equal(Telegram.verifySession(expired, BOT_TOKEN), null);
  assert.equal(Telegram.readCookie("a=1; xo_session=abc%2E; b=2", "xo_session"), "abc.");
});

test("Telegram linking binds or merges guest progress and never steals another account's", () => {
  const guest = id => ({ id, name: "G", avatar: 0 });
  const g1 = "1a".repeat(32);
  const g2 = "2b".repeat(32);
  const opponent = "3c".repeat(32);
  Database.record("link-1", finishedGame("X"), { X: guest(g1), O: guest(opponent) });
  Database.record("link-2", finishedGame("X"), { X: guest(g2), O: guest(opponent) });

  const bound = Database.linkTelegram("5001", g1, { name: "Tg", avatar: 1 });
  assert.equal(bound.guest, "bound");
  assert.equal(bound.id, g1, "first guest row becomes the account");
  assert.equal(bound.player.trophies, 30);
  assert.equal(bound.player.verified, true);
  assert.equal(Database.guestUsable(g1), false, "bound guest token no longer earns");

  const merged = Database.linkTelegram("5001", g2, { name: "Tg", avatar: 1 });
  assert.equal(merged.guest, "merged");
  assert.equal(merged.player.trophies, 60);
  assert.equal(merged.player.wins, 2);
  assert.equal(Database.getPlayer(g2), null, "merged guest row is consumed");

  const again = Database.linkTelegram("5001", g2, { name: "Tg", avatar: 1 });
  assert.equal(again.player.trophies, 60, "merging twice adds nothing");

  const thief = Database.linkTelegram("5002", g1, { name: "Thief", avatar: 2 });
  assert.equal(thief.guest, "skipped");
  assert.equal(thief.player.trophies, 0, "another Telegram account cannot claim bound trophies");
  assert.equal(Database.getPlayer(g1).trophies, 60);

  assert.throws(() => Database.linkTelegram("not-a-number", null, { name: "x", avatar: 0 }));
});

async function withTelegram(fn) {
  const before = [process.env.TELEGRAM_BOT_TOKEN, process.env.TELEGRAM_BOT_USERNAME];
  process.env.TELEGRAM_BOT_TOKEN = BOT_TOKEN;
  process.env.TELEGRAM_BOT_USERNAME = BOT_NAME;
  try {
    return await fn();
  } finally {
    if (before[0] === undefined) delete process.env.TELEGRAM_BOT_TOKEN; else process.env.TELEGRAM_BOT_TOKEN = before[0];
    if (before[1] === undefined) delete process.env.TELEGRAM_BOT_USERNAME; else process.env.TELEGRAM_BOT_USERNAME = before[1];
  }
}

function postJson(base, path, body, headers = {}) {
  return fetch(base + path, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...headers },
    body: JSON.stringify(body)
  });
}

test("Auth endpoints stay off without credentials and never leak the token", async () => {
  const base = await start();
  delete process.env.TELEGRAM_BOT_TOKEN;
  delete process.env.TELEGRAM_BOT_USERNAME;
  assert.deepEqual(await (await fetch(base + "/auth/config")).json(), { telegramEnabled: false, botUsername: null });
  assert.equal((await postJson(base, "/auth/telegram/webapp", { initData: miniAppData(1) })).status, 404);

  await withTelegram(async () => {
    const response = await fetch(base + "/auth/config");
    const text = await response.text();
    assert.deepEqual(JSON.parse(text), { telegramEnabled: true, botUsername: BOT_NAME });
    assert.ok(!text.includes(BOT_TOKEN) && !text.includes("AAFake"), "bot token never exposed");
    assert.equal(response.headers.get("cache-control"), "no-store");

    const formPost = await fetch(base + "/auth/telegram/webapp", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: "initData=" + encodeURIComponent(miniAppData(1))
    });
    assert.equal(formPost.status, 415, "only JSON bodies (no simple cross-site form posts)");

    const tampered = new URLSearchParams(miniAppData(1));
    tampered.set("user", JSON.stringify({ id: 2, first_name: "Eve" }));
    const bad = await postJson(base, "/auth/telegram/webapp", { initData: tampered.toString() });
    assert.equal(bad.status, 401);
    assert.equal(bad.headers.get("set-cookie"), null);

    const stale = await postJson(base, "/auth/telegram/webapp", { initData: miniAppData(1, { auth_date: String(nowSeconds() - 90000) }) });
    assert.equal(stale.status, 401);
    assert.equal((await stale.json()).error, "expired");

    const widgetBad = await postJson(base, "/auth/telegram/widget", { user: { ...signWidget({ id: 3, first_name: "W", auth_date: nowSeconds() }), id: 4 } });
    assert.equal(widgetBad.status, 401);

    const proxied = await postJson(base, "/auth/telegram/webapp", { initData: miniAppData(31) }, { "X-Forwarded-Proto": "https" });
    assert.equal(proxied.status, 200);
    assert.match(proxied.headers.get("set-cookie"), /HttpOnly; Max-Age=\d+; SameSite=None; Secure/);
  });
});

async function socketWithCookie(base, cookie) {
  const socket = connect(base, { autoConnect: false, reconnection: false, extraHeaders: cookie ? { cookie } : {} });
  const connected = waitFor(socket, "connect");
  socket.connect();
  await connected;
  return socket;
}

async function playWin(winner, loser, winnerProfile, loserProfile) {
  const assigned = waitFor(winner, "assigned");
  winner.emit("create", { profile: winnerProfile });
  const { code } = await assigned;
  const ready = waitFor(winner, "state", s => s.ready);
  loser.emit("join", { code, profile: loserProfile });
  const state = await ready;
  await sleep(state.graceMs + 60);
  for (const [player, index] of [[winner, 0], [loser, 3], [winner, 1], [loser, 4]]) {
    assert.equal(await sendMove(player, code, 1, index), true);
  }
  const reward = waitFor(winner, "reward");
  assert.equal(await sendMove(winner, code, 1, 2), true);
  const result = await reward;
  const closed = waitFor(loser, "closed");
  winner.emit("leave");
  await closed;
  return result;
}

test("Same Telegram account keeps its trophies across devices", async t => {
  const base = await start();
  await withTelegram(async () => {
    const tid = 880088;
    const guestA = "a1".repeat(24);
    const guestB = "b2".repeat(24);
    const rival = "c3".repeat(24);
    const sockets = [];
    t.after(() => sockets.forEach(s => s.disconnect()));
    const open = async cookie => { const s = await socketWithCookie(base, cookie); sockets.push(s); return s; };

    // Device A plays as a guest and wins, then signs in inside Telegram.
    const deviceA = await open();
    const rivalSocket = await open();
    const first = await playWin(deviceA, rivalSocket,
      { token: guestA, name: "Dev A", avatar: 1 }, { token: rival, name: "Rival", avatar: 2 });
    assert.equal(first.profile.trophies, 30);

    const loginA = await postJson(base, "/auth/telegram/webapp", { initData: miniAppData(tid), guestToken: guestA, name: "" });
    assert.equal(loginA.status, 200);
    const dataA = await loginA.json();
    assert.equal(dataA.guest, "bound");
    assert.equal(dataA.profile.trophies, 30);
    assert.equal(dataA.profile.name, "Tele" + tid, "Telegram first name fills an unset nickname");
    assert.equal(dataA.telegram.id, String(tid));
    assert.match(loginA.headers.get("set-cookie"), /^xo_session=[^;]+; Path=\/; HttpOnly; Max-Age=\d+; SameSite=Lax$/);

    // Device B: another guest with its own win signs in with the Login Widget.
    const deviceB = await open();
    await playWin(deviceB, rivalSocket, { token: guestB, name: "Dev B", avatar: 3 }, { token: rival, name: "Rival", avatar: 2 });
    const loginB = await postJson(base, "/auth/telegram/widget", {
      user: signWidget({ id: tid, first_name: "Tele" + tid, auth_date: nowSeconds() }),
      guestToken: guestB
    });
    const dataB = await loginB.json();
    assert.equal(dataB.guest, "merged");
    assert.equal(dataB.profile.trophies, 60);

    // Device C: a brand-new browser (fresh guest token) with only the session cookie.
    const cookie = loginB.headers.get("set-cookie").split(";")[0];
    assert.equal((await (await fetch(base + "/auth/me", { headers: { cookie } })).json()).telegram.id, String(tid));
    const deviceC = await open(cookie);
    const profile = waitFor(deviceC, "profile");
    deviceC.emit("hello", { token: "d4".repeat(24), name: "Phone C", avatar: 4 });
    const seen = await profile;
    assert.equal(seen.trophies, 60);
    assert.equal(seen.telegram.id, String(tid));
    assert.equal(seen.verified, true);

    // Winning on device C lands on the same account.
    const third = await playWin(deviceC, rivalSocket, { token: "d4".repeat(24), name: "Phone C", avatar: 4 }, { token: rival, name: "Rival", avatar: 2 });
    assert.ok(third.profile.trophies > 60);

    // Device D proves the session with the signed token instead of a cookie.
    const deviceD = await open();
    const viaToken = waitFor(deviceD, "profile");
    deviceD.emit("hello", { token: "e5".repeat(24), name: "Tab D", avatar: 5, session: dataA.session });
    assert.equal((await viaToken).trophies, third.profile.trophies);

    // A forged session is ignored: that socket stays a plain guest.
    const flipped = dataA.session.replace(/\.(.{5})(.)/, (all, head, c) => "." + head + (c === "A" ? "B" : "A"));
    const deviceE = await open("xo_session=" + flipped);
    const guestProfile = waitFor(deviceE, "profile", p => p && p.trophies > 0).then(() => "leaked", () => "guest");
    deviceE.emit("hello", { token: "f6".repeat(24), name: "Forger", avatar: 6 });
    assert.equal(await guestProfile, "guest");

    // Another Telegram account presenting device A's old guest token gets nothing.
    const thief = await (await postJson(base, "/auth/telegram/webapp", { initData: miniAppData(990099), guestToken: guestA })).json();
    assert.equal(thief.guest, "skipped");
    assert.equal(thief.profile.trophies, 0);

    const board = await (await fetch(base + "/leaderboard")).json();
    const entry = board.players.find(p => p.trophies === third.profile.trophies && p.verified);
    assert.ok(entry, "verified account appears on the leaderboard");
    assert.ok(!JSON.stringify(board).includes(String(tid)), "Telegram ids are never exposed");
  });
});

// ------------------------------------------------------------
// Telegram bot webhook (/start, /play) and startup registration
// ------------------------------------------------------------
const TelegramBot = require("./telegram-bot.js");

// Intercepts Bot API calls; everything else (the local test server) passes through.
function stubBotApi(t, respond = () => ({ ok: true, result: true })) {
  const calls = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    if (String(url).startsWith("https://api.telegram.org/")) {
      const method = String(url).split("/").pop();
      const body = JSON.parse(init.body);
      calls.push({ url: String(url), method, body });
      const reply = respond(method, body);
      return new Response(JSON.stringify(reply), { status: reply.ok ? 200 : 400, headers: { "Content-Type": "application/json" } });
    }
    return realFetch(url, init);
  };
  t.after(() => { globalThis.fetch = realFetch; });
  return calls;
}

let nextUpdateId = 1000;
function privateUpdate(text, { chatId = 555001, fromId = chatId, type = "private", isBot = false } = {}) {
  return {
    update_id: nextUpdateId++,
    message: {
      message_id: 1,
      date: nowSeconds(),
      text,
      chat: { id: chatId, type },
      from: { id: fromId, is_bot: isBot, first_name: "Ann" }
    }
  };
}

function postWebhook(base, update, secret) {
  const headers = { "Content-Type": "application/json" };
  if (secret !== undefined) headers["X-Telegram-Bot-Api-Secret-Token"] = secret;
  return fetch(base + "/telegram/webhook", { method: "POST", headers, body: JSON.stringify(update) });
}

test("Bot commands parse strictly and the welcome never echoes user text", () => {
  assert.deepEqual(TelegramBot.parseCommand("/start", BOT_NAME), { command: "start", room: null });
  assert.deepEqual(TelegramBot.parseCommand("/play", BOT_NAME), { command: "play", room: null });
  assert.deepEqual(TelegramBot.parseCommand("/start room_abcdef12", BOT_NAME), { command: "start", room: "ABCDEF12" });
  assert.deepEqual(TelegramBot.parseCommand("/start@" + BOT_NAME.toLowerCase(), BOT_NAME), { command: "start", room: null });
  assert.equal(TelegramBot.parseCommand("/start@SomeOtherBot", BOT_NAME), null, "commands for other bots are ignored");
  assert.deepEqual(TelegramBot.parseCommand("/start room_../evil", BOT_NAME), { command: "start", room: null });
  assert.equal(TelegramBot.parseCommand("/stats", BOT_NAME), null);
  assert.equal(TelegramBot.parseCommand("hello /start", BOT_NAME), null);
  assert.equal(TelegramBot.parseCommand("/start a b", BOT_NAME), null);

  const reply = TelegramBot.welcome(42, "https://game.example", "ABCDEF12");
  assert.equal(reply.chat_id, 42);
  assert.equal(reply.parse_mode, undefined, "plain text: no markup to inject into");
  assert.deepEqual(reply.reply_markup.inline_keyboard, [[{ text: "🎮 Play XO Arena", web_app: { url: "https://game.example/?room=ABCDEF12" } }]]);
  assert.match(reply.text, /Speed Clash/);
  assert.match(reply.text, /Infinity Mode/);

  assert.equal(TelegramBot.publicUrl(undefined), "https://game.novelxplin.in");
  assert.equal(TelegramBot.publicUrl("https://play.example.test/"), "https://play.example.test");
  assert.equal(TelegramBot.publicUrl("http://insecure.example"), "https://game.novelxplin.in", "web_app buttons require https");
  assert.equal(TelegramBot.publicUrl("not a url"), "https://game.novelxplin.in");

  const secret = TelegramBot.webhookSecret(BOT_TOKEN);
  assert.match(secret, /^[A-Za-z0-9_-]{1,256}$/, "valid setWebhook secret_token");
  assert.equal(secret, TelegramBot.webhookSecret(BOT_TOKEN), "deterministic across restarts");
  assert.notEqual(secret, TelegramBot.webhookSecret("999:another-bot"));
  assert.ok(!secret.includes(BOT_TOKEN));
});

test("Webhook rejects forged updates and answers /start in private chats only", async t => {
  const base = await start();
  delete process.env.TELEGRAM_BOT_TOKEN;
  delete process.env.TELEGRAM_BOT_USERNAME;
  assert.equal((await postWebhook(base, privateUpdate("/start"), "x")).status, 404, "off without credentials");

  await withTelegram(async () => {
    TelegramBot._reset();
    const calls = stubBotApi(t);
    const secret = TelegramBot.webhookSecret(BOT_TOKEN);
    const settle = () => sleep(30);

    assert.equal((await postWebhook(base, privateUpdate("/start"))).status, 403, "missing header");
    assert.equal((await postWebhook(base, privateUpdate("/start"), "wrong")).status, 403, "wrong secret");
    assert.equal((await postWebhook(base, privateUpdate("/start"), secret.slice(0, -1) + "0")).status, 403, "near miss");
    assert.equal((await postWebhook(base, privateUpdate("/start"), BOT_TOKEN)).status, 403, "the raw bot token is not the secret");
    await settle();
    assert.equal(calls.length, 0, "forged updates send nothing");

    const ok = await postWebhook(base, privateUpdate("/start room_abcdef12", { chatId: 600001 }), secret);
    assert.equal(ok.status, 200);
    await settle();
    assert.equal(calls.length, 1);
    assert.equal(calls[0].method, "sendMessage");
    assert.equal(calls[0].body.chat_id, 600001);
    assert.equal(calls[0].body.reply_markup.inline_keyboard[0][0].web_app.url, "https://game.novelxplin.in/?room=ABCDEF12");

    await postWebhook(base, privateUpdate("/play", { chatId: 600002 }), secret);
    await settle();
    assert.equal(calls.length, 2);
    assert.equal(calls[1].body.reply_markup.inline_keyboard[0][0].web_app.url, "https://game.novelxplin.in");

    // Ignored: groups, channels-as-sender, other bots, non-text, other commands, replays.
    const ignored = [
      privateUpdate("/start", { chatId: -100123, fromId: 600003, type: "supergroup" }),
      privateUpdate("/start", { chatId: -100124, fromId: 600004, type: "group" }),
      privateUpdate("/start", { chatId: 600005, fromId: 600006 }),
      privateUpdate("/start", { chatId: 600007, isBot: true }),
      privateUpdate("/stats", { chatId: 600008 }),
      { update_id: nextUpdateId++, message: { chat: { id: 600009, type: "private" }, from: { id: 600009 }, sticker: {} } },
      { update_id: nextUpdateId++, edited_message: { text: "/start", chat: { id: 600010, type: "private" }, from: { id: 600010 } } }
    ];
    for (const update of ignored) assert.equal((await postWebhook(base, update, secret)).status, 200);
    const replay = privateUpdate("/start", { chatId: 600011 });
    await postWebhook(base, replay, secret);
    await postWebhook(base, replay, secret);
    await settle();
    assert.deepEqual(calls.slice(2).map(c => c.body.chat_id), [600011], "only the first delivery of an update is answered");

    // A verified but malformed body is acknowledged so Telegram stops retrying.
    const junk = await fetch(base + "/telegram/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Telegram-Bot-Api-Secret-Token": secret },
      body: "{not json"
    });
    assert.equal(junk.status, 200);
    assert.ok(calls.every(c => c.url === "https://api.telegram.org/bot" + BOT_TOKEN + "/sendMessage"));
  });
});

test("Startup registration sets the webhook and menu button and never logs the token", async t => {
  const calls = stubBotApi(t);
  const logs = [];
  const log = { log: (...a) => logs.push(a.join(" ")), error: (...a) => logs.push(a.join(" ")) };
  assert.deepEqual(await TelegramBot.register({ token: BOT_TOKEN, base: "https://game.example", log }), [true, true]);
  const hook = calls.find(c => c.method === "setWebhook").body;
  assert.deepEqual(hook, {
    url: "https://game.example/telegram/webhook",
    secret_token: TelegramBot.webhookSecret(BOT_TOKEN),
    allowed_updates: ["message"],
    max_connections: 20
  });
  assert.deepEqual(calls.find(c => c.method === "setChatMenuButton").body, {
    menu_button: { type: "web_app", text: "Play", web_app: { url: "https://game.example" } }
  });

  // Telegram errors are logged without crashing and without the token, even
  // if an error description were to quote it.
  globalThis.fetch = async () => new Response(JSON.stringify({ ok: false, description: "Unauthorized " + BOT_TOKEN }), { status: 401 });
  assert.deepEqual(await TelegramBot.register({ token: BOT_TOKEN, base: "https://game.example", log }), [false, false]);
  globalThis.fetch = async () => { throw new TypeError("fetch failed: https://api.telegram.org/bot" + BOT_TOKEN + "/setWebhook"); };
  assert.deepEqual(await TelegramBot.register({ token: BOT_TOKEN, base: "https://game.example", log }), [false, false]);
  const all = logs.join("\n");
  assert.match(all, /webhook registration failed/);
  assert.ok(!all.includes(BOT_TOKEN) && !all.includes("AAFake"), "token never reaches a log line");
});

// ------------------------------------------------------------
// Telegram profile photos
// ------------------------------------------------------------
test("Telegram photo URLs are restricted to Telegram's https hosts", () => {
  const ok = [
    "https://t.me/i/userpic/320/abc.jpg",
    "https://cdn4.cdn-telegram.org/file/abc.jpg",
    "https://web.telegram.org/a/x.jpg",
    "https://x.telesco.pe/file/a.jpg"
  ];
  for (const url of ok) assert.equal(Telegram.cleanPhotoUrl(url), url);
  const bad = [
    "http://t.me/i/userpic/320/abc.jpg",
    "https://t.me.evil.example/a.jpg",
    "https://evilt.me/a.jpg",
    "https://telegram.org.evil.example/a.jpg",
    "https://telegram.org/a.jpg",
    "https://user:pass@t.me/a.jpg",
    "https://t.me:8443/a.jpg",
    "javascript:alert(1)",
    "data:image/png;base64,AAAA",
    "https://t.me/" + "a".repeat(520),
    42,
    null
  ];
  for (const url of bad) assert.equal(Telegram.cleanPhotoUrl(url), null, String(url).slice(0, 60));
});

test("Telegram photo shows in profile, seats and leaderboard, and can be switched off", async t => {
  const base = await start();
  await withTelegram(async () => {
    const photo = "https://t.me/i/userpic/320/photo-test.jpg";
    const tid = 770077;
    const initData = signInitData({
      user: JSON.stringify({ id: tid, first_name: "Pic", photo_url: photo }),
      auth_date: String(nowSeconds())
    });
    const login = await (await postJson(base, "/auth/telegram/webapp", { initData })).json();
    assert.equal(login.profile.photoUrl, photo);
    assert.equal(login.profile.telegramPhotoUrl, photo);
    assert.equal(login.profile.usePhoto, true, "photo is the default");

    // A photo on a foreign host is never stored, even inside a validly signed payload.
    const foreign = signInitData({
      user: JSON.stringify({ id: 770078, first_name: "Foreign", photo_url: "https://evil.example/track.png" }),
      auth_date: String(nowSeconds())
    });
    assert.equal((await (await postJson(base, "/auth/telegram/webapp", { initData: foreign })).json()).profile.photoUrl, null);

    // Login Widget photo is taken from the verified payload too.
    const widget = await (await postJson(base, "/auth/telegram/widget", {
      user: signWidget({ id: 770079, first_name: "Wid", photo_url: "https://t.me/i/userpic/320/w.jpg", auth_date: nowSeconds() })
    })).json();
    assert.equal(widget.profile.photoUrl, "https://t.me/i/userpic/320/w.jpg");

    // The client cannot hand the server a photo URL.
    const sockets = [];
    t.after(() => sockets.forEach(s => s.disconnect()));
    const open = async cookie => { const s = await socketWithCookie(base, cookie); sockets.push(s); return s; };
    const sneaky = await open();
    const sneakyProfile = waitFor(sneaky, "profile");
    sneaky.emit("hello", { token: "ab".repeat(24), name: "Sneak", avatar: 1, photoUrl: "https://t.me/i/userpic/320/fake.jpg" });
    const sneakySeen = await sneakyProfile;
    assert.ok(!sneakySeen || sneakySeen.photoUrl === null, "a brand-new guest has no stored profile, and never a photo");

    // In a room, the rival sees the photo on the seat.
    const host = await open();
    const rival = await open();
    const hostHello = waitFor(host, "profile");
    host.emit("hello", { token: "9a".repeat(24), name: "Pic", avatar: 2, session: login.session });
    assert.equal((await hostHello).photoUrl, photo);
    const assigned = waitFor(host, "assigned");
    host.emit("create", { profile: { token: "9a".repeat(24), name: "Pic", avatar: 2, session: login.session } });
    const { code } = await assigned;
    const seen = waitFor(rival, "state", s => s.ready && s.players?.X);
    rival.emit("join", { code, profile: { token: "8b".repeat(24), name: "Rival", avatar: 3, photoUrl: "https://t.me/i/userpic/320/fake.jpg" } });
    const state = await seen;
    assert.equal(state.players.X.photoUrl, photo);
    assert.equal(state.players.O.photoUrl, null, "a client-supplied photo URL never reaches a seat");
    assert.equal(state.players.X.telegramPhotoUrl, undefined, "owner-only fields stay private");

    // Switching to a built-in avatar hides the photo for everyone but keeps it for the owner.
    const updated = waitFor(rival, "state", s => s.players?.X && s.players.X.photoUrl === null);
    const ownView = waitFor(host, "profile");
    host.emit("hello", { token: "9a".repeat(24), name: "Pic", avatar: 5, session: login.session, usePhoto: false });
    const own = await ownView;
    assert.equal(own.photoUrl, null);
    assert.equal(own.telegramPhotoUrl, photo, "the owner can still switch back");
    assert.equal(own.usePhoto, false);
    assert.equal((await updated).players.X.avatar, 5);

    const back = waitFor(host, "profile");
    host.emit("hello", { token: "9a".repeat(24), name: "Pic", avatar: 5, session: login.session, usePhoto: true });
    assert.equal((await back).photoUrl, photo);

    // Re-signing in keeps the player's choice (it does not force the photo back on).
    const offAgain = waitFor(host, "profile");
    host.emit("hello", { token: "9a".repeat(24), name: "Pic", avatar: 5, session: login.session, usePhoto: false });
    await offAgain;
    const relog = await (await postJson(base, "/auth/telegram/webapp", { initData })).json();
    assert.equal(relog.profile.photoUrl, null);
    assert.equal(relog.profile.usePhoto, false);

    // Leaderboard entries carry the active photo only.
    const onBoard = Database.linkTelegram("770080", null, { name: "Boardy", avatar: 1, photoUrl: "https://t.me/i/userpic/320/b.jpg" });
    Database.record("photo-board", finishedGame("X"), {
      X: { id: onBoard.id, name: "Boardy", avatar: 1 },
      O: { id: "7d".repeat(32), name: "Loser", avatar: 2 }
    });
    const board = Database.leaderboard(25);
    const entry = board.find(p => p.name === "Boardy");
    assert.equal(entry.photoUrl, "https://t.me/i/userpic/320/b.jpg");
    assert.equal(entry.telegramPhotoUrl, undefined);
    assert.ok(board.filter(p => !p.verified).every(p => p.photoUrl === null), "guests never have photos");
    const http = await (await fetch(base + "/leaderboard")).json();
    assert.ok(http.players.every(p => !("telegramPhotoUrl" in p) && !("usePhoto" in p)));
  });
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

COPY server.js database.js telegram-auth.js telegram-bot.js backup.js tests.js ./
COPY public ./public

RUN node --check server.js \
    && node --check database.js \
    && node --check telegram-auth.js \
    && node --check telegram-bot.js \
    && node --check backup.js \
    && node --check public/engine.js \
    && node --check public/speed.js \
    && node --check public/ranks.js \
    && node --check public/fx.js \
    && node --check public/sound.js \
    && node --check public/telegram.js \
    && node --check public/sw.js \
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
      # Optional Telegram sign-in / Mini App. Empty = guest-only (default).
      TELEGRAM_BOT_TOKEN: ${TELEGRAM_BOT_TOKEN:-}
      TELEGRAM_BOT_USERNAME: ${TELEGRAM_BOT_USERNAME:-}
      # Public https address of the game (webhook + Play buttons).
      PUBLIC_URL: ${PUBLIC_URL:-https://game.novelxplin.in}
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
TELEGRAM_BOT_TOKEN=${TELEGRAM_BOT_TOKEN:-}
TELEGRAM_BOT_USERNAME=${TELEGRAM_BOT_USERNAME:-}
PUBLIC_URL=${PUBLIC_URL:-https://game.novelxplin.in}
ENVFILE
chmod 600 .env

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
echo "Ranks   : http://$BIND_ADDRESS:$PORT/leaderboard"
echo "=============================================="
docker compose ps
success "XO Arena Pro deployment complete!"
