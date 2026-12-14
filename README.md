# XO Arena Pro — Neon Speed Clash

Unified multiplayer Tic Tac Toe with 15-second turn clock, speed average tie-breaker,
Minimax AI, Pass & Play, Lottie animations, confetti, Web Audio SFX, SQLite stats,
and automated daily verified backups.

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
