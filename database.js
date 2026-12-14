"use strict";

const { DatabaseSync } = require("node:sqlite");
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
         best_avg_ms, speed_total_ms, speed_moves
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
    tier: Ranks.tier(row.trophies).id
  };
}

function getPlayer(id) {
  return publicPlayer(selectPlayer.get(id));
}

// Keep a returning player's name/avatar fresh. Never creates rows:
// players are created only when they finish an online match.
function touchPlayer(id, name, avatar) {
  renamePlayer.run(name, avatar, Date.now(), id, name, avatar);
  return getPlayer(id);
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

module.exports = { save, record, getPlayer, touchPlayer, leaderboard, stats, health, close };
