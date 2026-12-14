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

## Telegram sign-in (optional)
Leave these empty for guest-only play. To enable, set in `.env`:

```
TELEGRAM_BOT_TOKEN=123456:ABC...   # from @BotFather, never commit it
TELEGRAM_BOT_USERNAME=YourBot      # without @
```

Then in @BotFather: `/setdomain` → your game domain (Login Widget), and
`/newapp` or Bot Settings → Configure Mini App → your game URL, so
`https://t.me/YourBot?startapp=room_<CODE>` invite links open the game.
Identities are verified server-side (Mini App `initData` HMAC with the
`WebAppData` key, Login Widget HMAC with `SHA256(token)`, both refused after
24h). Sessions are HMAC-signed with a key derived from the bot token, so
rotating the token in BotFather signs everyone out. Guest progress is merged
into the Telegram account only by the device that holds that guest's secret.

**Bot.** With a token set, the server registers its own webhook on startup
(`PUBLIC_URL/telegram/webhook`, default `https://game.novelxplin.in`) and sets
the chat menu button to **Play**. `/start`, `/start room_<CODE>` and `/play` in
a private chat reply with a **🎮 Play XO Arena** Web App button. Every webhook
request must carry the `X-Telegram-Bot-Api-Secret-Token` that the server
derives from the bot token; anything else gets 403. Setup results appear in
`docker compose logs game` (the token is never logged). Groups are ignored:
you can also turn off *Allow Groups* in @BotFather.

**Photos.** The verified Telegram profile photo (only `https` URLs on
`t.me`, `telegram.org`, `cdn-telegram.org` or `telesco.pe` hosts) is shown on
Home, in matches, the VS intro and the leaderboard. Players can switch to a
built-in avatar in Profile and back. A missing, private or failing photo
falls back to the built-in avatar. If you add a Content-Security-Policy, allow
`img-src https://t.me https://*.t.me https://*.telegram.org https://*.cdn-telegram.org https://*.telesco.pe`.

## Development
- Tests (Node 24+ for `node:sqlite`): `DB_PATH=:memory: npm test`
- After changing any file, regenerate the one-shot installer:
  `node tools/sync-installer.js` (`--check` fails if it is stale).
