(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const { sfx, haptic, HAPTIC } = Sound;
  const INTRO_MS = 1300;

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const socket = typeof window.io === "function" ? window.io() : null;

  const cells = [];

  let game = XO.createGame();
  let mode = "home";
  let difficulty = "medium";
  let mySymbol = null;
  let roomCode = null;
  let quickRoom = false;
  let ready = false;
  let rematch = [];

  let seats = { X: null, O: null };
  let introTimer = null;
  let introUntil = 0;
  let lastReward = null;

  let aiTimer = null;
  let aiThinking = false;
  let pendingMove = false;
  let joining = false;
  let joinTimer = null;
  let sheetTimer = null;

  const store = {
    get(k) { try { return localStorage.getItem(k); } catch { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch {} }
  };
  let infinityPref = store.get("xo-mode") === "infinity";
  let version = 0;
  let moveRequest = 0;

  // ------------------------------------------------------------
  // Touch feedback: react on pointerdown, not on click
  // ------------------------------------------------------------
  const PRESSABLE = ".btn, .icon-btn, .chip-btn, .cell, .profile-bar, .swatch, .emotes button, .avatar-grid button";
  let pressed = null;

  function release() {
    if (pressed) pressed.classList.remove("is-pressed");
    pressed = null;
  }

  document.addEventListener("pointerdown", event => {
    const target = event.target.closest(PRESSABLE);
    if (!target || target.disabled) return;
    release();
    pressed = target;
    target.classList.add("is-pressed");
    Sound.unlock();
  }, { passive: true });
  ["pointerup", "pointercancel", "pointerleave"].forEach(type =>
    document.addEventListener(type, release, { passive: true })
  );
  document.addEventListener("contextmenu", event => {
    if (event.target.closest(PRESSABLE)) event.preventDefault();
  });

  // ------------------------------------------------------------
  // Sound toggle (audio + haptics live in sound.js)
  // ------------------------------------------------------------
  function setSoundButton() {
    const on = Sound.enabled;
    $("soundWaves").toggleAttribute("hidden", !on);
    $("mutedIcon").toggleAttribute("hidden", on);
    $("sound").setAttribute("aria-pressed", String(on));
    $("sound").setAttribute("aria-label", on ? "Sound on" : "Sound off");
  }

  $("sound").onclick = () => {
    Sound.setEnabled(!Sound.enabled);
    setSoundButton();
    if (Sound.enabled) {
      sfx.ui();
      haptic(8);
    }
  };
  setSoundButton();

  // ------------------------------------------------------------
  // Themes: CSS variables only, so switching never shifts layout
  // ------------------------------------------------------------
  const THEMES = ["ice", "gold", "crimson", "emerald"];
  let palette = { X: [], O: [], volt: "#ffcf3d" };

  function readPalette() {
    const css = getComputedStyle(document.documentElement);
    const v = name => css.getPropertyValue(name).trim();
    palette = {
      X: [v("--ice"), v("--x-1"), v("--x-2"), v("--x-3")],
      O: [v("--rose"), v("--o-1"), v("--o-2"), v("--o-3")],
      volt: v("--volt"),
      ink: v("--ink")
    };
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta && palette.ink) meta.setAttribute("content", palette.ink);
  }

  function applyTheme(id, save = true) {
    if (!THEMES.includes(id)) id = "ice";
    document.documentElement.dataset.theme = id;
    if (save) store.set("xo-theme", id);
    document.querySelectorAll("[data-theme-pick]").forEach(button =>
      button.setAttribute("aria-checked", String(button.dataset.themePick === id)));
    readPalette();
    TG.setColors(palette.ink);
  }

  document.querySelectorAll("[data-theme-pick]").forEach(button => {
    button.onclick = () => {
      if (document.documentElement.dataset.theme === button.dataset.themePick) return;
      applyTheme(button.dataset.themePick);
      sfx.ui();
      haptic(6);
      FX.sparkAt(button, [palette.X[0], palette.O[0], palette.volt], 10);
    };
  });
  applyTheme(store.get("xo-theme") || "ice", false);

  // ------------------------------------------------------------
  // Mode toggle: Speed Clash (default) or Infinity
  // ------------------------------------------------------------
  const BLURBS = {
    speed: "Tic tac toe on a 15-second clock. No line at the end? The faster player wins.",
    infinity: "Only your last 3 marks stay on the board. Your oldest fades out as you place a 4th. No draws, ever."
  };
  const modeButtons = [...document.querySelectorAll("[data-mode]")];
  function setModePref(infinity, save = true) {
    infinityPref = infinity;
    if (save) store.set("xo-mode", infinity ? "infinity" : "speed");
    modeButtons.forEach(button => {
      const on = (button.dataset.mode === "infinity") === infinity;
      button.classList.toggle("selected", on);
      button.setAttribute("aria-checked", String(on));
    });
    document.querySelector(".mode-toggle").style.setProperty("--m", infinity ? 1 : 0);
    $("modeBlurb").textContent = BLURBS[infinity ? "infinity" : "speed"];
  }
  modeButtons.forEach(button => {
    button.onclick = () => {
      const infinity = button.dataset.mode === "infinity";
      if (infinity === infinityPref) return;
      setModePref(infinity);
      sfx.ui();
      haptic(6);
    };
  });
  setModePref(infinityPref, false);

  // ------------------------------------------------------------
  // Player profile (nickname, avatar, secret token) + ranked stats
  // ------------------------------------------------------------
  function randomToken() {
    const bytes = new Uint8Array(24);
    (window.crypto || window.msCrypto).getRandomValues(bytes);
    return Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
  }

  const NICKS = ["Blaze", "Nova", "Pixel", "Volt", "Comet", "Ace", "Rogue", "Echo", "Jinx", "Turbo"];
  let profile = (() => {
    let saved = null;
    try { saved = JSON.parse(store.get("xo-profile") || "null"); } catch {}
    const savedName = Ranks.cleanName(saved?.name);
    const generated = new RegExp("^(" + NICKS.join("|") + ")\\d{2}$");
    const value = {
      name: savedName || NICKS[Math.floor(Math.random() * NICKS.length)] + Math.floor(10 + Math.random() * 90),
      avatar: Ranks.cleanAvatar(saved?.avatar ?? Math.floor(Math.random() * Ranks.AVATARS.length)),
      token: typeof saved?.token === "string" && /^[a-f0-9]{48}$/.test(saved.token) ? saved.token : randomToken(),
      // Whether the player picked this name (a Telegram first name never overrides it).
      custom: typeof saved?.custom === "boolean" ? saved.custom : Boolean(savedName && !generated.test(savedName)),
      // Set only once the player picks: Telegram photo (true) or emoji (false).
      usePhoto: typeof saved?.usePhoto === "boolean" ? saved.usePhoto : undefined
    };
    store.set("xo-profile", JSON.stringify(value));
    return value;
  })();

  let stats = (() => {
    try { return JSON.parse(store.get("xo-stats") || "null"); } catch { return null; }
  })() || { trophies: 0, wins: 0, losses: 0, streak: 0, bestStreak: 0 };

  function profilePayload() {
    const payload = { token: profile.token, name: profile.name, avatar: profile.avatar };
    if (typeof profile.usePhoto === "boolean") payload.usePhoto = profile.usePhoto;
    if (TG.session) payload.session = TG.session;
    return payload;
  }

  // Telegram photo of this player (server-validated) and whether they show it.
  let tgPhoto = { url: null, use: true };
  const myPhoto = () => (tgPhoto.use ? tgPhoto.url : null);
  const failedPhotos = new Set();

  // The built-in emoji avatar is always rendered; a photo, when there is one,
  // is laid over it and removes itself if it fails, so a missing, private or
  // blocked photo falls back to the emoji with no broken-image icon. Only
  // touches the DOM when something changed (it runs on every render).
  function setAvatar(el, avatar, photoUrl) {
    let key;
    let emoji;
    if (avatar === "ai") { key = "ai"; emoji = "🤖"; }
    else if (avatar === null || avatar === undefined) { key = "6"; emoji = "❔"; }
    else { const index = Ranks.cleanAvatar(avatar); key = String(index); emoji = Ranks.AVATARS[index]; }
    if (el.dataset.avatar !== key) el.dataset.avatar = key;

    let text = el.firstChild && el.firstChild.nodeType === 3 ? el.firstChild : null;
    if (!text) { el.textContent = ""; text = document.createTextNode(""); el.appendChild(text); }
    if (text.data !== emoji) text.data = emoji;

    const url = typeof photoUrl === "string" && /^https:\/\//.test(photoUrl) && !failedPhotos.has(photoUrl) ? photoUrl : null;
    let img = el.querySelector("img");
    if (!url) {
      if (img) img.remove();
      return;
    }
    if (img && img.dataset.src === url) return;
    if (!img) {
      img = document.createElement("img");
      img.alt = "";
      img.className = "avatar-photo";
      img.decoding = "async";
      img.loading = "lazy";
      img.draggable = false;
      img.referrerPolicy = "no-referrer";
      img.setAttribute("referrerpolicy", "no-referrer");
      el.appendChild(img);
    }
    img.classList.remove("is-loaded");
    img.onload = () => img.classList.add("is-loaded");
    img.onerror = () => { failedPhotos.add(url); img.remove(); };
    img.dataset.src = url;
    img.src = url;
  }

  function setRank(el, tierId) {
    const tier = Ranks.TIERS.find(t => t.id === tierId) || Ranks.TIERS[0];
    el.dataset.tier = tier.id;
    const label = el.querySelector("span");
    if (label) label.textContent = tier.name;
  }

  function updateHome() {
    const tier = Ranks.tier(stats.trophies);
    setAvatar($("homeAvatar"), profile.avatar, myPhoto());
    $("homeName").textContent = profile.name;
    setRank($("homeRank"), tier.id);
    $("homeProgress").parentElement.dataset.tier = tier.id;
    $("homeProgress").style.setProperty("--p", tier.progress.toFixed(3));
    $("homeTrophies").textContent = Number(stats.trophies || 0).toLocaleString();
    $("homeStreak").hidden = !(stats.streak > 0);
    $("homeStreak").classList.toggle("hot", stats.streak >= 3);
    $("homeStreakValue").textContent = stats.streak || 0;
  }

  function setStats(next) {
    if (!next) return;
    const before = Ranks.tier(stats.trophies).index;
    stats = {
      trophies: next.trophies || 0,
      wins: next.wins || 0,
      losses: next.losses || 0,
      streak: next.streak || 0,
      bestStreak: next.bestStreak || 0
    };
    store.set("xo-stats", JSON.stringify(stats));
    // Owner-only fields: present on our own profile, never on other players'.
    if ("telegramPhotoUrl" in next) {
      tgPhoto = { url: next.telegramPhotoUrl || null, use: next.usePhoto !== false };
    }
    updateHome();
    return Ranks.tier(stats.trophies).index > before;
  }
  updateHome();

  // ------------------------------------------------------------
  // Screens and toast
  // ------------------------------------------------------------
  function showScreen(id) {
    const next = $(id);
    const prev = document.querySelector(".screen.is-active");
    if (prev === next) return;
    if (prev) {
      prev.classList.remove("is-active");
      prev.classList.add("is-leaving");
      setTimeout(() => {
        if (!prev.classList.contains("is-active")) prev.hidden = true;
        prev.classList.remove("is-leaving");
      }, reducedMotion ? 0 : 300);
    }
    next.hidden = false;
    void next.offsetWidth;
    next.classList.add("is-active");
  }

  let toastTimer = null;
  function message(text = "", hold = 2600) {
    const toast = $("message");
    clearTimeout(toastTimer);
    if (!text) {
      toast.classList.remove("show");
      return;
    }
    toast.textContent = text;
    toast.classList.add("show");
    toastTimer = setTimeout(() => toast.classList.remove("show"), hold);
  }

  // ------------------------------------------------------------
  // Marks: inline SVG drawn with stroke animation
  // ------------------------------------------------------------
  const MARKS = {
    X:
      '<svg viewBox="0 0 100 100" fill="none" stroke-linecap="round">' +
      '<circle class="glow" cx="50" cy="50" r="50" fill="url(#glowx)" stroke="none"/>' +
      '<path class="after xs" d="M27 31L73 77M73 31L27 77" stroke-width="17"/>' +
      '<path class="draw" pathLength="1" d="M27 27L73 73" stroke="url(#gx)" stroke-width="17"/>' +
      '<path class="draw d2" pathLength="1" d="M73 27L27 73" stroke="url(#gx)" stroke-width="17"/>' +
      '<path class="after" d="M29 24L45 40M71 24L58 37" stroke="#fff" stroke-opacity=".7" stroke-width="3.2"/>' +
      "</svg>",
    O:
      '<svg viewBox="0 0 100 100" fill="none" stroke-linecap="round">' +
      '<circle class="glow" cx="50" cy="50" r="50" fill="url(#glowo)" stroke="none"/>' +
      '<circle class="after os" cx="50" cy="54" r="25" stroke-width="16"/>' +
      '<circle class="draw" pathLength="1" cx="50" cy="50" r="25" stroke="url(#go)" stroke-width="16" transform="rotate(-120 50 50)"/>' +
      '<path class="after" d="M30 37A25 25 0 0 1 55 25.5" stroke="#fff" stroke-opacity=".75" stroke-width="3.2"/>' +
      "</svg>"
  };

  function clearMark(index) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.className = "cell";
    cell.style.removeProperty("--wi");
    cell.dataset.mark = "";
  }

  // Infinity: the oldest mark shrinks away instead of blinking out.
  function vanishMark(index) {
    const cell = cells[index];
    const mark = cell.querySelector(".mark");
    cell.dataset.mark = "";
    cell.className = "cell";
    if (!mark || reducedMotion) {
      cell.replaceChildren();
      return;
    }
    mark.classList.add("vanish");
    sfx.vanish();
    setTimeout(() => { if (mark.parentNode) mark.remove(); }, 300);
  }

  function drawMark(index, symbol) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.dataset.mark = symbol;
    const mark = document.createElement("span");
    mark.className = "mark";
    mark.setAttribute("aria-hidden", "true");
    mark.innerHTML = MARKS[symbol];
    cell.appendChild(mark);
  }

  for (let i = 0; i < 9; i++) {
    const cell = document.createElement("button");
    cell.className = "cell";
    cell.dataset.mark = "";
    cell.setAttribute("role", "gridcell");
    cell.setAttribute("aria-label", "Square " + (i + 1) + ", empty");
    cell.addEventListener("click", () => play(i));
    cells.push(cell);
    $("board").appendChild(cell);
  }

  window.addEventListener("resize", () => drawWinningLine(), { passive: true });

  // ------------------------------------------------------------
  // Winning line, measured from the real cell positions
  // ------------------------------------------------------------
  function drawWinningLine() {
    const result = game.result;
    const lines = [$("winLine"), $("winLineGlow")];
    if (!result?.line || mode === "home") {
      lines.forEach(l => l.classList.remove("show"));
      return;
    }
    const rect = $("board").getBoundingClientRect();
    if (!rect.width) return;
    const center = index => {
      const b = cells[index].getBoundingClientRect();
      return {
        x: (b.left - rect.left + b.width / 2) / rect.width * 100,
        y: (b.top - rect.top + b.height / 2) / rect.height * 100
      };
    };
    const a = center(result.line[0]);
    const b = center(result.line[2]);
    const dx = b.x - a.x, dy = b.y - a.y;
    const len = Math.hypot(dx, dy) || 1;
    const ext = 9;
    for (const l of lines) {
      l.setAttribute("x1", a.x - dx / len * ext);
      l.setAttribute("y1", a.y - dy / len * ext);
      l.setAttribute("x2", b.x + dx / len * ext);
      l.setAttribute("y2", b.y + dy / len * ext);
      l.classList.add("show");
    }
  }

  // ------------------------------------------------------------
  // Network and lobby state
  // ------------------------------------------------------------
  function updateNetwork() {
    const connected = Boolean(socket?.connected);
    $("networkDot").classList.toggle("connected", connected);
    $("networkText").textContent = connected ? "Online" : socket ? "Offline" : "Offline mode";
    // Without a server at all (static preview), keep the buttons tappable so they can explain why.
    const blocked = (socket && !connected) || joining;
    for (const id of ["quick", "create", "joinToggle"]) $(id).disabled = blocked;
    $("joinForm").querySelector("button").disabled = blocked;
    $("ai").disabled = joining;
    $("local").disabled = joining;
  }

  function cancelPending() {
    version++;
    moveRequest++;
    clearTimeout(aiTimer);
    clearTimeout(sheetTimer);
    aiThinking = false;
    pendingMove = false;
    FX.stop();
  }

  // ------------------------------------------------------------
  // Result sheet
  // ------------------------------------------------------------
  const sheet = $("speedResult");
  const scrim = $("sheetScrim");
  let sheetOpen = false;

  function openSheet() {
    if (!game.result || mode === "home") return;
    sheetOpen = true;
    sheet.hidden = false;
    scrim.hidden = false;
    sheet.style.transform = "";
    void sheet.offsetWidth;
    sheet.classList.add("open");
    scrim.classList.add("open");
    setTimeout(() => SpeedUI.playBars(), 60);
    updateSheetButtons();
    renderReward();
  }

  // Trophy change for online matches (arrives from the server).
  function renderReward() {
    const chip = $("rewardChip");
    if (mode !== "online" || !lastReward || !game.result || lastReward.round !== game.round || lastReward.code !== roomCode) {
      chip.hidden = true;
      return;
    }
    const { delta, profile: p } = lastReward;
    const parts = [delta === 0 && !lastReward.won ? "No trophies lost" : (delta >= 0 ? "+" : "−") + Math.abs(delta) + " 🏆"];
    if (p.streak > 1) parts.push("🔥 " + p.streak + " streak");
    parts.push(Ranks.tier(p.trophies).name);
    chip.textContent = parts.join("  ·  ");
    chip.classList.toggle("loss", delta < 0 || !lastReward.won);
    chip.hidden = false;
  }

  function closeSheet(instant = false) {
    if (!sheetOpen && sheet.hidden) return;
    sheetOpen = false;
    sheet.classList.remove("open");
    scrim.classList.remove("open");
    sheet.style.transform = "";
    const hide = () => { if (!sheetOpen) { sheet.hidden = true; scrim.hidden = true; } };
    if (instant || reducedMotion) hide();
    else setTimeout(hide, 460);
  }

  scrim.addEventListener("click", () => closeSheet());

  // Drag the sheet down to peek at the board
  let dragY = null;
  sheet.addEventListener("pointerdown", event => {
    if (event.target.closest("button")) return;
    dragY = event.clientY;
    sheet.classList.add("dragging");
    sheet.setPointerCapture?.(event.pointerId);
  });
  sheet.addEventListener("pointermove", event => {
    if (dragY === null) return;
    const dy = Math.max(0, event.clientY - dragY);
    sheet.style.transform = "translate3d(0," + dy + "px,0)";
  });
  const endDrag = event => {
    if (dragY === null) return;
    const dy = event.clientY - dragY;
    dragY = null;
    sheet.classList.remove("dragging");
    if (dy > 70) closeSheet();
    else sheet.style.transform = "";
  };
  sheet.addEventListener("pointerup", endDrag);
  sheet.addEventListener("pointercancel", endDrag);

  function updateSheetButtons() {
    const next = $("sheetNext");
    if (mode === "online") {
      const requested = rematch.includes(mySymbol);
      const rivalWants = rematch.length && !requested;
      next.disabled = requested;
      next.textContent = requested ? "Waiting for rival" : rivalWants ? "Accept rematch" : "Rematch";
    } else {
      next.disabled = false;
      next.textContent = "Next round";
    }
  }

  // ------------------------------------------------------------
  // Rendering
  // ------------------------------------------------------------
  function names() {
    if (mode === "local") return { X: "Player 1", O: "Player 2" };
    if (mode === "ai") return { X: "You", O: "Computer" };
    const rival = symbol => seats[symbol]?.name || "Rival";
    return { X: mySymbol === "X" ? "You" : rival("X"), O: mySymbol === "O" ? "You" : rival("O") };
  }
  SpeedUI.names = names;

  const AI_TIER = { easy: "bronze", medium: "gold", hard: "neon" };

  // Who sits behind each plate: name, avatar and rank tier.
  function players() {
    const me = { name: profile.name, avatar: profile.avatar, photoUrl: myPhoto(), tier: Ranks.tier(stats.trophies).id };
    if (mode === "ai") return { X: me, O: { name: "Computer", avatar: "ai", tier: AI_TIER[difficulty] } };
    if (mode === "local") {
      return {
        X: { name: "Player 1", avatar: profile.avatar, photoUrl: myPhoto(), tier: null },
        O: { name: "Player 2", avatar: (profile.avatar + 4) % Ranks.AVATARS.length, tier: null }
      };
    }
    const seat = symbol => {
      const value = seats[symbol];
      if (!value) return { name: "Waiting…", avatar: null, tier: null };
      return { name: value.name, avatar: value.avatar, photoUrl: value.photoUrl || null, tier: value.tier };
    };
    return { X: seat("X"), O: seat("O") };
  }

  function statusText() {
    if (mode === "online" && !ready) {
      return quickRoom ? "Looking for a player…" : "Waiting for your friend to join…";
    }
    const n = names();
    if (game.result) {
      const { winner, reason } = game.result;
      const how = reason === "speed" ? " on speed" : reason === "timeout" ? " on time" : "";
      return (n[winner] === "You" ? "You win" : n[winner] + " wins") + how;
    }
    if (mode === "ai") return aiThinking || game.turn === "O" ? "Computer is thinking…" : "Your turn";
    if (mode === "local") return n[game.turn] + ", your turn";
    if (pendingMove) return "Sending your move…";
    return game.turn === mySymbol ? "Your turn" : n[game.turn] + "'s turn";
  }

  function canPlay(index) {
    if (mode === "home" || game.result || game.board[index] || aiThinking || pendingMove) return false;
    if (performance.now() < introUntil) return false;
    if (mode === "ai") return game.turn === "X";
    if (mode === "online") return Boolean(socket?.connected && ready && mySymbol === game.turn);
    return true;
  }

  const lastScores = { X: 0, O: 0 };

  function setScore(symbol) {
    const el = $("score" + symbol);
    const value = game.scores[symbol];
    if (String(value) !== el.textContent) {
      el.textContent = value;
      if (value > lastScores[symbol]) {
        el.classList.remove("bump");
        void el.offsetWidth;
        el.classList.add("bump");
      }
    }
    lastScores[symbol] = value;
  }

  function render() {
    if (mode === "home") return;

    setScore("X");
    setScore("O");
    $("scoreD").textContent = game.round;
    $("round").textContent = "Round " + game.round + (game.infinity ? " · ∞ Infinity" : " · ⚡ Speed Clash");

    SpeedUI.render(game, mode, mySymbol, ready);

    $("status").textContent = statusText();

    const who = players();
    for (const symbol of ["X", "O"]) {
      const label = $("label" + symbol);
      if (label.textContent !== who[symbol].name) label.textContent = who[symbol].name;
      setAvatar($("avatar" + symbol), who[symbol].avatar, who[symbol].photoUrl);
      const dot = $("tier" + symbol);
      dot.hidden = !who[symbol].tier;
      if (who[symbol].tier) dot.dataset.tier = who[symbol].tier;
    }
    $("emotes").hidden = !(mode === "online" && ready);

    const live = !game.result && (mode !== "online" || ready);
    $("cardX").classList.toggle("active", live && game.turn === "X");
    $("cardO").classList.toggle("active", live && game.turn === "O");
    $("cardX").classList.toggle("idle", live && game.turn !== "X");
    $("cardO").classList.toggle("idle", live && game.turn !== "O");

    $("match").style.setProperty("--turn", game.turn === "X" ? "var(--ice)" : "var(--rose)");
    $("boardShell").dataset.turn = game.turn;

    const winLine = game.result?.line || null;
    const winColor = game.result?.winner === "O" ? "var(--rose)" : game.result?.reason === "speed" ? "var(--volt)" : "var(--ice)";
    $("boardShell").style.setProperty("--wc", winColor);

    // Infinity: warn which mark disappears when the player to move places a 4th.
    const fade = live ? XO.fading(game) : -1;

    cells.forEach((cell, index) => {
      const value = game.board[index];
      if (cell.dataset.mark !== value) {
        if (value) drawMark(index, value);
        else if (game.infinity && cell.dataset.mark) vanishMark(index);
        else clearMark(index);
      }
      cell.disabled = !canPlay(index);
      const inLine = Boolean(winLine?.includes(index));
      if (inLine) cell.style.setProperty("--wi", winLine.indexOf(index));
      cell.classList.toggle("win", inLine);
      cell.classList.toggle("dim", Boolean(winLine) && !inLine);
      cell.classList.toggle("fading", index === fade);
      cell.setAttribute("aria-label", "Square " + (index + 1) + ", " + (value ? value + (index === fade ? ", fading" : "") : "empty"));
    });

    drawWinningLine();
    $("reset").hidden = mode === "online";

    const restart = $("restart");
    if (mode === "online") {
      const requested = rematch.includes(mySymbol);
      restart.disabled = !ready || !game.result || requested;
      restart.textContent =
        !ready ? "Waiting for a player" :
        !game.result ? "Match in progress" :
        requested ? "Waiting for rival" :
        rematch.length ? "Accept rematch" : "Rematch";
    } else {
      restart.disabled = false;
      restart.textContent = game.result ? "Next round" : "Restart round";
    }
    if (sheetOpen) updateSheetButtons();
  }

  function gameFinished() {
    if (!game.result) return;
    const { winner, reason } = game.result;
    const won =
      mode === "local" ||
      (mode === "ai" && winner === "X") ||
      (mode === "online" && winner === mySymbol);

    if (reason === "speed") {
      cells.forEach((cell, i) => {
        cell.style.setProperty("--wi", i);
        cell.classList.remove("speedflash");
        void cell.offsetWidth;
        cell.classList.add("speedflash");
      });
    }

    if (won) {
      reason === "speed" ? sfx.speed() : sfx.win();
      haptic(HAPTIC.win);
      const colors = [...palette[winner], palette.volt, "#ffffff"];
      setTimeout(() => FX.celebrate($("boardShell"), colors), reason === "classic" ? 380 : 120);
    } else {
      sfx.lose();
      haptic(HAPTIC.lose);
    }

    clearTimeout(sheetTimer);
    sheetTimer = setTimeout(openSheet, reason === "classic" ? 1100 : 750);
  }

  // ------------------------------------------------------------
  // Computer and pass-and-play
  // ------------------------------------------------------------
  function enterMatch(title) {
    $("modeTitle").textContent = title;
    lastScores.X = 0;
    lastScores.O = 0;
    $("scoreX").textContent = "0";
    $("scoreO").textContent = "0";
    closeSheet(true);
    showScreen("match");
    TG.backButton(true, () => $("back").onclick());
  }

  // ------------------------------------------------------------
  // VS Clash intro (~1.2s), shown when an online or AI match begins
  // ------------------------------------------------------------
  function showIntro(who, infinity) {
    const overlay = $("vsIntro");
    clearTimeout(introTimer);
    for (const symbol of ["X", "O"]) {
      setAvatar($("vsAvatar" + symbol), who[symbol].avatar, who[symbol].photoUrl);
      $("vsName" + symbol).textContent = who[symbol].name;
      const badge = $("vsRank" + symbol);
      badge.hidden = !who[symbol].tier;
      if (who[symbol].tier) setRank(badge, who[symbol].tier);
    }
    $("vsMode").textContent = infinity ? "∞ Infinity Mode" : "⚡ Speed Clash · 15s";
    introUntil = performance.now() + (reducedMotion ? 400 : INTRO_MS - 60);
    overlay.hidden = false;
    overlay.classList.remove("play");
    void overlay.offsetWidth;
    overlay.classList.add("play");
    sfx.whoosh();
    haptic([12, 60, 24]);
    introTimer = setTimeout(hideIntro, reducedMotion ? 400 : INTRO_MS);
  }

  function hideIntro() {
    clearTimeout(introTimer);
    introUntil = 0;
    $("vsIntro").hidden = true;
    $("vsIntro").classList.remove("play");
    if (mode !== "home") render();
  }

  function startLocal(type) {
    if (joining || mode !== "home") return;
    cancelPending();
    mode = type;
    game = XO.createGame({ infinity: infinityPref });
    // The computer match opens with the VS intro; the clock waits for it.
    Speed.start(game, performance.now(), type === "ai" ? INTRO_MS : 0);
    mySymbol = null;
    roomCode = null;
    seats = { X: null, O: null };
    ready = true;

    $("roomPanel").hidden = true;
    $("invite").hidden = true;
    $("levels").hidden = type !== "ai";
    enterMatch(type === "ai" ? "Vs computer" : "Pass and play");
    message();
    if (type === "ai") showIntro(players(), game.infinity);
    render();
  }

  function restartLocal(resetScores = false) {
    if (mode !== "ai" && mode !== "local") return;
    cancelPending();
    closeSheet();

    if (resetScores) {
      game = XO.createGame({ infinity: game.infinity });
      lastScores.X = 0;
      lastScores.O = 0;
    } else if (game.result) {
      XO.nextRound(game, mode === "local");
    } else {
      game.board = Array(9).fill("");
      game.result = null;
      game.turn = mode === "local" && game.round % 2 === 0 ? "O" : "X";
      if (game.infinity) game.queue = { X: [], O: [] };
    }
    cells.forEach((_, i) => clearMark(i));
    Speed.start(game, performance.now());
    message();
    render();
    sfx.ui();
  }

  function scheduleComputer() {
    if (mode !== "ai" || game.turn !== "O" || game.result) return;
    aiThinking = true;
    $("cardO").classList.add("thinking");
    render();

    const currentVersion = version;
    const delay =
      difficulty === "easy" ? 2200 + Math.random() * 1600 :
      difficulty === "medium" ? 1300 + Math.random() * 1100 :
      750 + Math.random() * 650;

    aiTimer = setTimeout(() => {
      $("cardO").classList.remove("thinking");
      if (currentVersion !== version || mode !== "ai" || game.result || game.turn !== "O") return;
      const index = XO.computerMove(game.board, difficulty, game.infinity ? { queues: game.queue } : {});
      aiThinking = false;
      if (index === null) return;

      const decision = Speed.move(XO, game, "O", index, performance.now());
      if (decision.accepted) {
        sfx.o();
        render();
        FX.sparkAt(cells[index], palette.O, 12);
        if (game.result) gameFinished();
      } else if (decision.changed) {
        render();
        gameFinished();
      }
    }, delay);
  }

  function play(index) {
    if (!canPlay(index)) return;
    Sound.unlock();

    if (mode === "online") {
      // Instant feedback while the server confirms.
      sfx.tap();
      FX.sparkAt(cells[index], palette[mySymbol], 10);
      sendMove(index);
      return;
    }

    const symbol = game.turn;
    const decision = Speed.move(XO, game, symbol, index, performance.now());
    if (!decision.accepted) {
      if (decision.changed) {
        render();
        gameFinished();
      }
      return;
    }

    sfx[symbol === "X" ? "x" : "o"]();
    haptic(HAPTIC.tap);
    render();
    FX.sparkAt(cells[index], palette[symbol], 16);

    if (game.result) {
      gameFinished();
      return;
    }
    if (mode === "ai") scheduleComputer();
  }

  $("ai").onclick = () => { sfx.ui(); startLocal("ai"); };
  $("local").onclick = () => { sfx.ui(); startLocal("local"); };

  const levelButtons = [...document.querySelectorAll("[data-level]")];
  function selectLevel(button) {
    difficulty = button.dataset.level;
    levelButtons.forEach((item, i) => {
      const on = item === button;
      item.classList.toggle("selected", on);
      item.setAttribute("aria-checked", String(on));
      if (on) $("levels").style.setProperty("--lv", i);
    });
  }
  selectLevel(levelButtons[1]);
  levelButtons.forEach(button => {
    button.onclick = () => {
      if (mode !== "ai" || button.dataset.level === difficulty) return;
      selectLevel(button);
      haptic(6);
      restartLocal(true);
    };
  });

  function nextOrRematch() {
    if (mode === "online") {
      if (socket?.connected && game.result && !rematch.includes(mySymbol)) {
        socket.emit("rematch", { code: roomCode, round: game.round });
        haptic(8);
        sfx.ui();
      }
      return;
    }
    restartLocal(false);
  }

  $("restart").onclick = nextOrRematch;
  $("sheetNext").onclick = nextOrRematch;
  $("sheetHome").onclick = () => $("back").onclick();
  $("reset").onclick = () => restartLocal(true);

  // ------------------------------------------------------------
  // Online play
  // ------------------------------------------------------------
  function finishJoining() {
    joining = false;
    clearTimeout(joinTimer);
    updateNetwork();
  }

  function requestRoom(event, payload) {
    if (mode !== "home" || joining) return;
    if (!socket?.connected) {
      message(socket ? "Not connected to the game server yet. Try again in a moment." : "Online play works when the game runs on your server. Try the computer here.", 3200);
      return;
    }
    joining = true;
    updateNetwork();
    message("Connecting…", 10000);
    socket.emit(event, payload);

    clearTimeout(joinTimer);
    joinTimer = setTimeout(() => {
      if (!joining) return;
      finishJoining();
      message("Couldn't connect in time. Try again.");
      socket.disconnect();
      socket.connect();
    }, 10000);
  }

  function sendMove(index) {
    if (!socket?.connected || !roomCode) return;
    pendingMove = true;
    const request = ++moveRequest;
    const currentVersion = version;
    haptic(HAPTIC.tap);
    render();

    socket.timeout(5000).emit(
      "move",
      { code: roomCode, round: game.round, index },
      (error, response) => {
        if (request !== moveRequest || currentVersion !== version || mode !== "online") return;
        pendingMove = false;
        if (error || !response?.ok) {
          message(error ? "Slow connection. Syncing the board…" : "That move didn't count. Board refreshed.");
          if (socket.connected) socket.emit("sync");
        }
        render();
      }
    );
  }

  function returnHome(text = "") {
    cancelPending();
    finishJoining();
    closeSheet(true);
    mode = "home";
    SpeedUI.stop();
    game = XO.createGame();
    mySymbol = null;
    roomCode = null;
    quickRoom = false;
    ready = false;
    rematch = [];
    seats = { X: null, O: null };
    lastReward = null;
    hideIntro();
    $("emoteLayer").replaceChildren();
    $("emotes").hidden = true;

    cells.forEach((_, i) => clearMark(i));
    $("winLine").classList.remove("show");
    $("winLineGlow").classList.remove("show");
    $("cardO").classList.remove("thinking");
    showScreen("home");
    TG.backButton(false);
    $("joinForm").hidden = true;
    $("joinToggle").setAttribute("aria-expanded", "false");
    message(text);
    updateNetwork();
  }

  $("back").onclick = () => {
    if (mode === "online" && socket?.connected) socket.emit("leave");
    sfx.ui();
    returnHome();
  };

  $("quick").onclick = () => { sfx.ui(); requestRoom("quick", { infinity: infinityPref, profile: profilePayload() }); };
  $("create").onclick = () => { sfx.ui(); requestRoom("create", { infinity: infinityPref, profile: profilePayload() }); };

  $("joinToggle").onclick = () => {
    const form = $("joinForm");
    form.hidden = !form.hidden;
    $("joinToggle").setAttribute("aria-expanded", String(!form.hidden));
    if (!form.hidden) $("roomInput").focus();
  };

  $("roomInput").addEventListener("input", event => {
    const clean = event.target.value.toUpperCase().replace(/[^A-F0-9]/g, "").slice(0, 8);
    if (clean !== event.target.value) event.target.value = clean;
  });

  $("joinForm").onsubmit = event => {
    event.preventDefault();
    const code = $("roomInput").value.trim().toUpperCase();
    if (!/^[A-F0-9]{8}$/.test(code)) {
      message("Room codes are 8 letters and numbers (A–F, 0–9).");
      return;
    }
    $("roomInput").blur();
    requestRoom("join", { code, profile: profilePayload() });
  };

  if (socket) {
    socket.on("connect", () => {
      updateNetwork();
      socket.emit("hello", profilePayload());
    });
    socket.on("profile", data => { if (data) setStats(data); });
    socket.on("reward", data => {
      if (mode !== "online" || !data?.profile) return;
      lastReward = { ...data, code: roomCode };
      const promoted = setStats(data.profile);
      if (promoted) setTimeout(() => message("Promoted to " + Ranks.tier(data.profile.trophies).name + "!", 3200), 1400);
      if (sheetOpen) renderReward();
    });
    socket.on("emote", data => {
      if (mode !== "online" || !data || !Number.isInteger(data.index)) return;
      floatEmote(data.index, data.symbol);
      sfx.emote();
      haptic(HAPTIC.emote);
    });
    socket.on("connect_error", () => { finishJoining(); updateNetwork(); });
    socket.on("disconnect", () => {
      finishJoining();
      if (mode === "online") returnHome("Connection lost. The match ended.");
      updateNetwork();
    });
    socket.on("notice", text => { finishJoining(); message(String(text)); });

    socket.on("assigned", data => {
      if (!joining || mode !== "home") {
        socket.emit("leave");
        return;
      }
      finishJoining();
      cancelPending();
      mode = "online";
      mySymbol = data.symbol;
      roomCode = data.code;
      quickRoom = data.quick;
      ready = false;
      rematch = [];
      game = XO.createGame({ infinity: Boolean(data.infinity) });
      seats = { X: null, O: null };
      lastReward = null;

      $("levels").hidden = true;
      $("invite").hidden = quickRoom;
      $("roomPanel").hidden = quickRoom;
      $("roomCode").textContent = roomCode;
      enterMatch(quickRoom ? "Online match" : "Private room");
      message("You play " + mySymbol + (data.infinity ? " · Infinity Mode" : ""));
      render();
    });

    socket.on("state", state => {
      if (mode !== "online" || state.code !== roomCode) return;
      const old = game;
      const newRound = state.game.round !== old.round;

      if (newRound) {
        cancelPending();
        closeSheet();
        cells.forEach((_, i) => clearMark(i));
      }

      const wasReady = ready;
      game = state.game;
      SpeedUI.sync(state.remainingMs, state.graceMs);
      ready = state.ready;
      rematch = state.rematch;
      if (state.players) seats = state.players;
      pendingMove = false;

      if (ready && !wasReady) {
        $("roomPanel").hidden = true;
        message();
        if (state.graceMs > 0) showIntro(players(), game.infinity);
      }

      const freshResult = Boolean(game.result) && (!old.result || newRound);

      let placed = -1;
      if (!newRound) {
        placed = game.board.findIndex((v, i) => v && !old.board[i]);
        if (placed >= 0) sfx[game.board[placed] === "X" ? "x" : "o"]();
      }

      if (game.result && rematch.length && !rematch.includes(mySymbol)) {
        message("Your rival wants a rematch.");
      }

      render();
      if (placed >= 0) FX.sparkAt(cells[placed], palette[game.board[placed]], game.board[placed] === mySymbol ? 8 : 14);
      if (freshResult) gameFinished();
    });

    socket.on("closed", data => {
      if (mode === "online" && data.code === roomCode) returnHome(data.reason);
    });
  }

  // Invite link and copy code
  $("invite").onclick = async () => {
    if (!roomCode || quickRoom) return;
    // Inside Telegram: a t.me/<bot>?startapp=room_<CODE> link via the native share sheet.
    const link = TG.inviteLink(roomCode);
    const text = "Play me in XO Arena. Room " + roomCode;
    if (TG.isMiniApp && TG.share(link, text)) return;
    try {
      if (navigator.share) {
        await navigator.share({ title: "XO Arena", text, url: link });
      } else if (navigator.clipboard) {
        await navigator.clipboard.writeText(link);
        message("Invite link copied");
      } else {
        message("Room code: " + roomCode);
      }
    } catch (error) {
      if (error.name !== "AbortError") message("Room code: " + roomCode);
    }
  };

  $("copyCode").onclick = async () => {
    if (!roomCode) return;
    try {
      await navigator.clipboard.writeText(roomCode);
      message("Room code copied");
      haptic(8);
    } catch {
      message("Room code: " + roomCode);
    }
  };

  const invite = new URLSearchParams(location.search).get("room");
  if (invite && /^[A-F0-9]{8}$/i.test(invite)) {
    $("joinForm").hidden = false;
    $("joinToggle").setAttribute("aria-expanded", "true");
    $("roomInput").value = invite.toUpperCase();
    message("You've been invited. Tap Join.", 4000);
    history.replaceState({}, "", location.pathname);
  }

  // Keys 1–9 still work with a keyboard
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && openModalEl) { closeModal(); return; }
    if (event.repeat || event.ctrlKey || event.altKey || event.metaKey || event.target instanceof HTMLInputElement) return;
    if (mode === "home") return;
    if (/^[1-9]$/.test(event.key)) play(Number(event.key) - 1);
    if (event.key === "Escape" && sheetOpen) closeSheet();
  });

  // Heartbeat for the last five seconds of a human turn
  SpeedUI.onWarn = (second) => {
    const humanTurn =
      mode === "local" ||
      (mode === "ai" && game.turn === "X") ||
      (mode === "online" && game.turn === mySymbol);
    if (!humanTurn) return;
    sfx.heartbeat(second);
    if (second === 5) haptic(HAPTIC.warn);
    else if (second <= 3) haptic(HAPTIC.tick);
  };

  // Local timeout check
  setInterval(() => {
    if ((mode !== "ai" && mode !== "local") || game.result || !game.speed?.active) return;
    if (Speed.timeout(game, performance.now())) {
      clearTimeout(aiTimer);
      aiThinking = false;
      $("cardO").classList.remove("thinking");
      render();
      gameFinished();
    }
  }, 100);

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible" && mode === "online" && socket?.connected) socket.emit("sync");
  });

  // ------------------------------------------------------------
  // Quick emotes (online only; the server rate-limits too)
  // ------------------------------------------------------------
  const EMOTE_GAP = 850;
  const sentEmotes = [];

  function floatEmote(index, symbol) {
    const layer = $("emoteLayer");
    while (layer.childElementCount >= 6) layer.firstElementChild.remove();
    const el = document.createElement("span");
    el.className = "emote-float from-" + (symbol === "O" ? "o" : "x");
    el.textContent = Ranks.EMOTES[index] || "";
    el.style.setProperty("--dx", Math.round((Math.random() - .5) * 60) + "px");
    el.addEventListener("animationend", () => el.remove(), { once: true });
    layer.appendChild(el);
  }

  Ranks.EMOTES.forEach((emoji, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = emoji;
    button.setAttribute("aria-label", "Send " + emoji);
    button.onclick = () => {
      if (mode !== "online" || !ready || !socket?.connected) return;
      const now = Date.now();
      while (sentEmotes.length && now - sentEmotes[0] > 10000) sentEmotes.shift();
      if ($("emotes").classList.contains("cooling") || sentEmotes.length >= 5) return;
      sentEmotes.push(now);
      floatEmote(index, mySymbol);
      sfx.emote();
      haptic(HAPTIC.emote);
      socket.emit("emote", index, () => {});
      $("emotes").classList.add("cooling");
      setTimeout(() => $("emotes").classList.remove("cooling"), EMOTE_GAP);
    };
    $("emotes").appendChild(button);
  });

  // ------------------------------------------------------------
  // Modals: profile editor and leaderboard
  // ------------------------------------------------------------
  let openModalEl = null;
  let modalReturn = null;

  function openModal(el) {
    if (openModalEl) closeModal(true);
    openModalEl = el;
    modalReturn = document.activeElement;
    $("modalScrim").hidden = false;
    el.hidden = false;
    void el.offsetWidth;
    el.classList.add("open");
    $("modalScrim").classList.add("open");
    sfx.ui();
  }

  function closeModal(instant = false) {
    const el = openModalEl;
    if (!el) return;
    openModalEl = null;
    el.classList.remove("open");
    $("modalScrim").classList.remove("open");
    const hide = () => {
      if (openModalEl === el) return;
      el.hidden = true;
      if (!openModalEl) $("modalScrim").hidden = true;
    };
    if (instant || reducedMotion) hide();
    else setTimeout(hide, 260);
    modalReturn?.focus?.({ preventScroll: true });
  }

  $("modalScrim").addEventListener("click", () => closeModal());
  document.querySelectorAll("[data-close]").forEach(button => { button.onclick = () => closeModal(); });

  // Profile editor
  let draftAvatar = profile.avatar;
  const PHOTO = "photo";
  const photoButton = document.createElement("button");
  photoButton.type = "button";
  photoButton.className = "photo-choice";
  photoButton.setAttribute("role", "radio");
  photoButton.setAttribute("aria-label", "Telegram photo");
  photoButton.hidden = true;
  const photoFace = document.createElement("span");
  photoFace.className = "avatar";
  const photoLabel = document.createElement("small");
  photoLabel.textContent = "Telegram";
  photoButton.append(photoFace, photoLabel);
  photoButton.onclick = () => {
    draftAvatar = PHOTO;
    markAvatar();
    sfx.ui();
    haptic(6);
  };
  $("avatarGrid").appendChild(photoButton);

  function markAvatar() {
    photoButton.setAttribute("aria-checked", String(draftAvatar === PHOTO));
    avatarButtons.forEach((b, i) => b.setAttribute("aria-checked", String(i === draftAvatar)));
  }

  const avatarButtons = Ranks.AVATARS.map((emoji, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.setAttribute("role", "radio");
    button.setAttribute("aria-label", "Avatar " + (index + 1));
    const face = document.createElement("span");
    face.className = "avatar";
    setAvatar(face, index);
    button.appendChild(face);
    button.onclick = () => {
      draftAvatar = index;
      markAvatar();
      sfx.ui();
      haptic(6);
    };
    $("avatarGrid").appendChild(button);
    return button;
  });

  function fillProfile() {
    const tier = Ranks.tier(stats.trophies);
    $("nameInput").value = profile.name;
    photoButton.hidden = !tgPhoto.url;
    if (tgPhoto.url) setAvatar(photoFace, profile.avatar, tgPhoto.url);
    draftAvatar = tgPhoto.url && tgPhoto.use ? PHOTO : profile.avatar;
    markAvatar();
    setRank($("profileRank"), tier.id);
    $("profileProgress").parentElement.dataset.tier = tier.id;
    $("profileProgress").style.setProperty("--p", tier.progress.toFixed(3));
    $("profileNext").textContent = tier.next === null
      ? "Top tier reached. Stay on top of the leaderboard!"
      : (tier.next - stats.trophies) + " trophies to " + Ranks.TIERS[tier.index + 1].name;
    $("pTrophies").textContent = stats.trophies;
    $("pWins").textContent = stats.wins;
    $("pStreak").textContent = stats.streak;
    $("pBest").textContent = stats.bestStreak;
  }

  $("profileBar").onclick = () => {
    fillProfile();
    refreshTelegram();
    openModal($("profileModal"));
    if (!$("tgSignin").hidden) TG.mountWidget($("tgWidget"), signInWithWidget);
  };

  $("profileSave").onclick = () => {
    const name = Ranks.cleanName($("nameInput").value);
    if (!name) {
      message("Pick a nickname first.");
      $("nameInput").focus();
      return;
    }
    const usePhoto = draftAvatar === PHOTO;
    profile = { ...profile, name, avatar: usePhoto ? profile.avatar : draftAvatar, custom: true };
    if (tgPhoto.url) {
      profile.usePhoto = usePhoto;
      tgPhoto = { ...tgPhoto, use: usePhoto };
    }
    store.set("xo-profile", JSON.stringify(profile));
    updateHome();
    if (socket?.connected) socket.emit("hello", profilePayload());
    closeModal();
    haptic(8);
    message("Profile saved");
  };

  $("nameInput").addEventListener("keydown", event => {
    if (event.key === "Enter") $("profileSave").click();
  });

  // Leaderboard
  function boardRow(player) {
    const li = document.createElement("li");
    const pos = document.createElement("span");
    pos.className = "pos";
    pos.textContent = player.rank;
    const face = document.createElement("span");
    face.className = "avatar";
    setAvatar(face, player.avatar, player.photoUrl);
    const who = document.createElement("span");
    who.className = "who";
    const name = document.createElement("strong");
    name.textContent = player.name;
    const meta = document.createElement("small");
    const avg = player.bestAvgMs ? " · best avg " + (player.bestAvgMs / 1000).toFixed(2) + "s" : "";
    meta.textContent = player.wins + " W · " + player.losses + " L" + (player.streak > 1 ? " · 🔥" + player.streak : "") + avg;
    who.append(name, meta);
    const score = document.createElement("span");
    score.className = "score";
    const trophies = document.createElement("span");
    trophies.className = "trophies";
    trophies.innerHTML = '<svg aria-hidden="true"><use href="#strophy"/></svg>';
    const b = document.createElement("b");
    b.textContent = Number(player.trophies).toLocaleString();
    trophies.appendChild(b);
    const badge = document.createElement("span");
    badge.className = "rank-badge";
    badge.innerHTML = '<svg aria-hidden="true"><use href="#sshield"/></svg><span></span>';
    setRank(badge, player.tier);
    score.append(trophies, badge);
    li.append(pos, face, who, score);
    return li;
  }

  async function loadLeaderboard() {
    const list = $("boardList");
    $("boardEmpty").hidden = true;
    if (!list.childElementCount) {
      list.replaceChildren(...Array.from({ length: 5 }, () => {
        const li = document.createElement("li");
        li.className = "skeleton";
        return li;
      }));
    }
    try {
      if (location.protocol === "file:") throw new Error("offline");
      const response = await fetch("/leaderboard", { cache: "no-store" });
      if (!response.ok) throw new Error("unavailable");
      const data = await response.json();
      const rows = Array.isArray(data.players) ? data.players.slice(0, 25) : [];
      list.replaceChildren(...rows.map(boardRow));
      $("boardEmpty").textContent = "No ranked matches yet. Win online to be first!";
      $("boardEmpty").hidden = rows.length > 0;
    } catch {
      list.replaceChildren();
      $("boardEmpty").textContent = "Leaderboard needs a connection. Try again soon.";
      $("boardEmpty").hidden = false;
    }
  }

  $("leaderboardBtn").onclick = () => {
    openModal($("leaderboardModal"));
    loadLeaderboard();
  };

  // ------------------------------------------------------------
  // PWA: service worker + Install button
  // ------------------------------------------------------------
  let installPrompt = null;
  const standalone = window.matchMedia("(display-mode: standalone)").matches || navigator.standalone === true;

  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    if (standalone) return;
    installPrompt = event;
    $("install").hidden = false;
  });
  window.addEventListener("appinstalled", () => {
    installPrompt = null;
    $("install").hidden = true;
    message("Installed! Find XO Arena on your home screen.");
  });
  $("install").onclick = async () => {
    if (!installPrompt) return;
    const prompt = installPrompt;
    installPrompt = null;
    $("install").hidden = true;
    try {
      await prompt.prompt();
      await prompt.userChoice;
    } catch {}
  };

  if ("serviceWorker" in navigator && (location.protocol === "https:" || location.hostname === "localhost" || location.hostname === "127.0.0.1")) {
    window.addEventListener("load", () => {
      navigator.serviceWorker.register("/sw.js", { scope: "/" }).catch(() => {});
    });
  }

  // ------------------------------------------------------------
  // Telegram: Mini App auto sign-in, browser Login Widget, deep links
  // ------------------------------------------------------------
  let pendingRoom = null;

  // Proof that this device owns its guest progress, so the server can fold
  // it into the Telegram account. A chosen nickname travels too.
  function guestProof() {
    return { guestToken: profile.token, name: profile.custom ? profile.name : "", avatar: profile.avatar };
  }

  function refreshTelegram() {
    const account = TG.account;
    const canSignIn = TG.config.telegramEnabled && !TG.isMiniApp && !account;
    $("homeVerified").hidden = !account;
    $("tgCard").hidden = !account && !canSignIn;
    $("tgVerified").hidden = !account;
    $("tgWho").textContent = account ? (account.username ? "@" + account.username : account.firstName) : "";
    $("tgLogout").hidden = TG.isMiniApp;
    $("tgSignin").hidden = !canSignIn;
  }
  TG.onChange(refreshTelegram);

  function signedIn(data) {
    // The server bound or merged this guest: start a fresh guest identity.
    if (data.guest === "bound" || data.guest === "merged") profile.token = randomToken();
    const first = Ranks.cleanName(data.telegram?.firstName || "");
    if (!profile.custom && first) profile.name = first;
    store.set("xo-profile", JSON.stringify(profile));
    if (data.profile) setStats(data.profile);
    updateHome();
    refreshTelegram();
    if (socket?.connected) socket.emit("hello", profilePayload());
    if (data.guest === "merged") message("Guest progress added to your Telegram account");
  }

  function signInWithWidget(user) {
    TG.authWidget(user, guestProof())
      .then(data => {
        signedIn(data);
        fillProfile();
        message("Signed in with Telegram");
        haptic(HAPTIC.win);
      })
      .catch(() => message("Telegram sign-in failed. Please try again."));
  }

  $("tgLogout").onclick = async () => {
    await TG.logout();
    stats = { trophies: 0, wins: 0, losses: 0, streak: 0, bestStreak: 0 };
    store.set("xo-stats", JSON.stringify(stats));
    tgPhoto = { url: null, use: true };
    delete profile.usePhoto;
    store.set("xo-profile", JSON.stringify(profile));
    updateHome();
    fillProfile();
    // Reconnect so the server forgets the Telegram session on this socket.
    if (socket && mode === "home") {
      socket.disconnect();
      socket.connect();
    }
    message("Signed out of Telegram");
  };

  function joinPendingRoom() {
    if (!pendingRoom || mode !== "home" || joining) return;
    if (!socket?.connected) {
      socket?.once("connect", () => setTimeout(joinPendingRoom, 50));
      return;
    }
    const code = pendingRoom;
    pendingRoom = null;
    requestRoom("join", { code, profile: profilePayload() });
  }

  async function initTelegram() {
    const [, sdk] = await Promise.all([TG.loadConfig(), TG.whenSdk()]);
    if (sdk && TG.boot()) {
      TG.setColors(palette.ink);
      try {
        const data = await TG.authWebApp(guestProof());
        signedIn(data);
        // start_param comes back from the server, read from verified initData.
        // The bot's /start room_<CODE> button opens /?room=<CODE>: inside
        // Telegram the player already tapped "Play", so join straight away.
        const fromLink = invite && /^[A-F0-9]{8}$/i.test(invite) ? invite.toUpperCase() : null;
        const room = data.startParam ? data.startParam.slice(5) : fromLink;
        if (room) {
          pendingRoom = room;
          joinPendingRoom();
        }
      } catch {
        message("Telegram sign-in failed. Playing as a guest.");
      }
    } else {
      await TG.loadMe();
    }
    refreshTelegram();
  }
  initTelegram();

  updateNetwork();
})();
