#!/usr/bin/env node
"use strict";

// Keeps xo-arena-pro.sh byte-for-byte in sync with the repository files.
// Every quoted heredoc (`cat > FILE <<'TAG'` or `base64 -d > FILE <<'TAG'`)
// is rewritten from the real file. Files the installer does not embed yet
// are inserted after public/game.js. Run: node tools/sync-installer.js
// With --check it exits 1 instead of writing when the script is stale.

const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const target = path.join(root, "xo-arena-pro.sh");
const check = process.argv.includes("--check");

// Files the installer must contain, in addition to whatever it already embeds.
const REQUIRED = [
  "public/engine.js", "public/speed.js", "public/ranks.js", "public/fx.js",
  "public/sound.js", "public/telegram.js", "public/speed-ui.js", "public/game.js", "public/sw.js",
  "public/index.html", "public/style.css", "public/manifest.webmanifest",
  "public/icon.svg", "public/icon-192.png", "public/icon-512.png",
  "package.json", "database.js", "telegram-auth.js", "telegram-bot.js", "backup.js", "server.js", "tests.js",
  "Dockerfile", "compose.yaml", ".dockerignore"
];

const BINARY = new Set([".png"]);

function body(file) {
  const bytes = fs.readFileSync(path.join(root, file));
  if (BINARY.has(path.extname(file))) {
    return bytes.toString("base64").replace(/.{1,76}/g, "$&\n");
  }
  const text = bytes.toString("utf8");
  return text.endsWith("\n") ? text : text + "\n";
}

function tagFor(file) {
  return path.basename(file).replace(/[^a-z0-9]/gi, "_").toUpperCase();
}

const lines = fs.readFileSync(target, "utf8").split("\n");
const out = [];
const seen = new Set();
const header = /^(cat|base64 -d) > (\S+) <<'([A-Z0-9_]+)'$/;

for (let i = 0; i < lines.length; i++) {
  const match = lines[i].match(header);
  if (!match) {
    out.push(lines[i]);
    continue;
  }
  const [, , file, tag] = match;
  let end = i + 1;
  while (end < lines.length && lines[end] !== tag) end++;
  if (end >= lines.length) throw new Error("Unterminated heredoc for " + file);

  out.push(lines[i]);
  if (fs.existsSync(path.join(root, file))) {
    const content = body(file);
    if (content.split("\n").includes(tag)) throw new Error(tag + " appears inside " + file);
    out.push(...content.replace(/\n$/, "").split("\n"));
    seen.add(file);
  } else {
    out.push(...lines.slice(i + 1, end));
  }
  out.push(tag);
  i = end;
}

// Insert any required file the installer does not embed yet.
const missing = REQUIRED.filter(file => !seen.has(file));
if (missing.length) {
  const anchor = out.indexOf("GAME");
  if (anchor < 0) throw new Error("Cannot find the public/game.js heredoc end");
  const block = [];
  for (const file of missing) {
    const tag = tagFor(file);
    const content = body(file);
    if (content.split("\n").includes(tag)) throw new Error(tag + " appears inside " + file);
    block.push("", (BINARY.has(path.extname(file)) ? "base64 -d" : "cat") + " > " + file + " <<'" + tag + "'");
    block.push(...content.replace(/\n$/, "").split("\n"), tag);
  }
  out.splice(anchor + 1, 0, ...block);
}

const next = out.join("\n");
const current = fs.readFileSync(target, "utf8");
if (check) {
  if (next !== current) {
    console.error("xo-arena-pro.sh is out of sync. Run: node tools/sync-installer.js");
    process.exit(1);
  }
  console.log("xo-arena-pro.sh is in sync.");
} else {
  fs.writeFileSync(target, next);
  console.log("xo-arena-pro.sh synced" + (missing.length ? " (added " + missing.join(", ") + ")" : "") + ".");
}
