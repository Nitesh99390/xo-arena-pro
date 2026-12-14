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
