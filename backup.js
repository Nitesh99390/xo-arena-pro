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
