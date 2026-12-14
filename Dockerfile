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
