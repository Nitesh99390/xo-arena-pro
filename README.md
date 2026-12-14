# XO Arena Pro — Neon Speed Clash

Studio-style arcade Tic Tac Toe for phones: 15-second Speed Clash (faster player wins
a full board), Infinity Mode (only your last 3 marks stay), online quick play and
private rooms, Minimax AI, Pass & Play, VS Clash intro, quick emotes, nickname +
avatar profiles, trophy ranks (Bronze → Neon Master) with win streaks, a global
leaderboard, 4 arena themes, layered Web Audio SFX + haptics, an installable PWA,
SQLite stats and automated daily verified backups.

Static assets are served as `/file?v=<content hash>` (cached forever); `index.html`
and `sw.js` always revalidate, so phones never mix stale CSS with new JS.

## Quick Start (Oracle VPS / Linux with Docker)

```bash
cp .env.example .env
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e npm_config_cache=/tmp/npm-cache -v "$PWD:/work" -w /work node:24-alpine npm install --package-lock-only --ignore-scripts --no-audit --no-fund
docker compose up -d --build
```

Or run the one-shot installer:

```bash
chmod +x xo-arena-pro.sh
PORT=8090 bash xo-arena-pro.sh
```

## Endpoints
- Game: `http://127.0.0.1:8090`
- Stats: `http://127.0.0.1:8090/stats`
- Health: `http://127.0.0.1:8090/health`
- Leaderboard (top 25): `http://127.0.0.1:8090/leaderboard`

## Development
- Tests (Node 24+ for `node:sqlite`): `DB_PATH=:memory: npm test`
- After changing any file, regenerate the one-shot installer:
  `node tools/sync-installer.js` (`--check` fails if it is stale).
