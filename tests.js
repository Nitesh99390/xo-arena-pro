"use strict";

const test = require("node:test");
const { after } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { io: connect } = require("socket.io-client");

const XO = require("./public/engine.js");
const Speed = require("./public/speed.js");
const Ranks = require("./public/ranks.js");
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
