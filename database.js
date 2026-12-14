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
