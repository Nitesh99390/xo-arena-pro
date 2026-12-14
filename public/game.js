(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const ICE = "#3df5e4";
  const ROSE = "#ff5aa5";
  const VOLT = "#ffcf3d";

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
  let soundEnabled = store.get("xo-sound") !== "off";
  let celebrationFrame = 0;
  let version = 0;
  let moveRequest = 0;

  // ------------------------------------------------------------
  // Touch feedback: react on pointerdown, not on click
  // ------------------------------------------------------------
  const PRESSABLE = ".btn, .icon-btn, .chip-btn, .cell";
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
    unlockAudio();
  }, { passive: true });
  ["pointerup", "pointercancel", "pointerleave"].forEach(type =>
    document.addEventListener(type, release, { passive: true })
  );
  document.addEventListener("contextmenu", event => {
    if (event.target.closest(PRESSABLE)) event.preventDefault();
  });

  function haptic(pattern) {
    if (!soundEnabled) return;
    try { navigator.vibrate?.(pattern); } catch {}
  }

  // ------------------------------------------------------------
  // Sound: recorded effects (CC0 studio pack) through Web Audio,
  // with a tiny synth fallback until the files are decoded
  // ------------------------------------------------------------
  const SFX_FILES = {
    x: "sfx/x.mp3", o: "sfx/o.mp3", ui: "sfx/ui.mp3", tick: "sfx/tick.mp3",
    win: "sfx/win.mp3", popper: "sfx/popper.mp3", speed: "sfx/speed.mp3", coin: "sfx/coin.mp3",
    lose: "sfx/lose.mp3", timeout: "sfx/timeout.mp3", boing: "sfx/boing.mp3", whoosh: "sfx/whoosh.mp3"
  };
  const rawSounds = {};   // ArrayBuffers fetched early
  const buffers = {};     // decoded AudioBuffers
  let audio = null;
  let master = null;
  let decoding = false;

  function fileBytes(src) {
    if (src.startsWith("data:")) {
      const bin = atob(src.slice(src.indexOf(",") + 1));
      const out = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
      return Promise.resolve(out.buffer);
    }
    return fetch(src).then(r => (r.ok ? r.arrayBuffer() : Promise.reject(r.status)));
  }

  // Download the clips while the player is still on the home screen
  const soundsReady = Promise.all(
    Object.entries(SFX_FILES).map(([name, src]) =>
      fileBytes(src).then(data => { rawSounds[name] = data; }).catch(() => {})
    )
  );

  function decodeAll() {
    if (decoding || !audio) return;
    decoding = true;
    soundsReady.then(() => {
      for (const [name, data] of Object.entries(rawSounds)) {
        try {
          const done = b => { buffers[name] = b; };
          const p = audio.decodeAudioData(data.slice(0), done, () => {});
          if (p && p.then) p.then(done, () => {});
        } catch {}
      }
    });
  }

  function unlockAudio() {
    if (!soundEnabled) return;
    try {
      const Context = window.AudioContext || window.webkitAudioContext;
      if (!Context) return;
      if (!audio) {
        audio = new Context({ latencyHint: "interactive" });
        master = audio.createDynamicsCompressor();
        master.threshold.value = -12;
        master.ratio.value = 4;
        const out = audio.createGain();
        out.gain.value = .9;
        master.connect(out);
        out.connect(audio.destination);
      }
      if (audio.state === "suspended") audio.resume().catch(() => {});
      decodeAll();
    } catch {}
  }

  function playSound(name, { at = 0, vol = 1, rate = 1 } = {}) {
    if (!soundEnabled || !audio || audio.state !== "running") return false;
    const buffer = buffers[name];
    if (!buffer) return false;
    try {
      const src = audio.createBufferSource();
      src.buffer = buffer;
      src.playbackRate.value = rate * (1 + (Math.random() - .5) * .06);
      const gain = audio.createGain();
      gain.gain.value = vol;
      src.connect(gain);
      gain.connect(master);
      src.start(audio.currentTime + at);
      return true;
    } catch {
      return false;
    }
  }

  function voice({ freq, to = null, type = "sine", at = 0, dur = .16, vol = .16, attack = .006 }) {
    if (!soundEnabled || !audio || audio.state !== "running") return;
    try {
      const t = audio.currentTime + at;
      const osc = audio.createOscillator();
      const gain = audio.createGain();
      osc.type = type;
      osc.frequency.setValueAtTime(freq, t);
      if (to) osc.frequency.exponentialRampToValueAtTime(to, t + dur * .8);
      gain.gain.setValueAtTime(.0001, t);
      gain.gain.exponentialRampToValueAtTime(vol, t + attack);
      gain.gain.exponentialRampToValueAtTime(.0001, t + dur);
      osc.connect(gain);
      gain.connect(master);
      osc.start(t);
      osc.stop(t + dur + .03);
    } catch {}
  }

  const sfx = {
    x() { playSound("x", { vol: .8 }) || voice({ freq: 880, to: 1320, type: "triangle", dur: .12, vol: .14 }); },
    o() { playSound("o", { vol: .8 }) || voice({ freq: 520, to: 780, type: "triangle", dur: .14, vol: .15 }); },
    ui() { playSound("ui", { vol: .55 }) || voice({ freq: 660, type: "sine", dur: .07, vol: .06 }); },
    whoosh() { playSound("whoosh", { vol: .45 }); },
    boing() { playSound("boing", { vol: .5 }); },
    tick(n) { playSound("tick", { vol: n <= 2 ? .9 : .6, rate: n <= 2 ? 1.25 : 1 }) || voice({ freq: n <= 2 ? 1180 : 940, type: "square", dur: .05, vol: .035, attack: .002 }); },
    win() {
      if (!playSound("popper", { vol: .8 })) {
        [523, 659, 784, 1047].forEach((f, i) => voice({ freq: f, type: "triangle", at: i * .085, dur: .3, vol: .13 }));
        return;
      }
      playSound("win", { at: .18, vol: .7 });
    },
    speed() {
      if (!playSound("coin", { vol: .7 })) {
        [784, 1047, 1568].forEach((f, i) => voice({ freq: f, type: "triangle", at: i * .08, dur: .26, vol: .12 }));
        return;
      }
      playSound("speed", { at: .16, vol: .75 });
      playSound("win", { at: .4, vol: .45 });
    },
    lose() {
      playSound("lose", { vol: .85 }) ||
        [392, 330, 262].forEach((f, i) => voice({ freq: f, to: f * .94, type: "triangle", at: i * .13, dur: .28, vol: .12 }));
    },
    timeout() { playSound("timeout", { vol: .8 }); }
  };

  function setSoundButton() {
    $("soundWaves").toggleAttribute("hidden", !soundEnabled);
    $("mutedIcon").toggleAttribute("hidden", soundEnabled);
    $("sound").setAttribute("aria-pressed", String(soundEnabled));
    $("sound").setAttribute("aria-label", soundEnabled ? "Sound on" : "Sound off");
  }

  $("sound").onclick = () => {
    soundEnabled = !soundEnabled;
    store.set("xo-sound", soundEnabled ? "on" : "off");
    setSoundButton();
    if (soundEnabled) {
      unlockAudio();
      sfx.ui();
      haptic(8);
    }
  };
  setSoundButton();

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
  // Marks: rendered 3D pieces that drop onto the board
  // ------------------------------------------------------------
  const ART = { X: "art/x.webp", O: "art/o.webp" };
  // Decode the pieces up front so the first move never waits on an image
  Object.values(ART).forEach(src => {
    const img = new Image();
    img.decoding = "async";
    img.src = src;
    img.decode?.().catch(() => {});
  });

  function clearMark(index) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.className = "cell";
    cell.style.removeProperty("--wi");
    cell.dataset.mark = "";
  }

  function drawMark(index, symbol) {
    const cell = cells[index];
    cell.replaceChildren();
    cell.dataset.mark = symbol;
    const mark = document.createElement("span");
    mark.className = "mark";
    mark.setAttribute("aria-hidden", "true");
    const ring = document.createElement("i");
    ring.className = "splash";
    const img = document.createElement("img");
    img.src = ART[symbol];
    img.alt = "";
    img.draggable = false;
    img.decoding = "async";
    mark.append(ring, img);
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

  // ------------------------------------------------------------
  // Confetti (canvas, only runs for ~2.4s after a win)
  // ------------------------------------------------------------
  const canvas = $("confetti");
  const ctx = canvas.getContext("2d");

  function resizeCanvas() {
    if (!ctx) return;
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    canvas.width = Math.round(innerWidth * ratio);
    canvas.height = Math.round(innerHeight * ratio);
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
  }

  function stopConfetti() {
    cancelAnimationFrame(celebrationFrame);
    celebrationFrame = 0;
    if (ctx) ctx.clearRect(0, 0, innerWidth, innerHeight);
  }

  function celebrate(palette) {
    if (!ctx || reducedMotion) return;
    stopConfetti();
    resizeCanvas();
    const colors = palette || [ICE, ROSE, VOLT, "#ffffff", "#9b87ff"];
    const box = $("boardShell").getBoundingClientRect();
    const ox = box.left + box.width / 2;
    const oy = box.top + box.height * .45;
    const particles = Array.from({ length: 90 }, (_, i) => {
      const angle = -Math.PI / 2 + (Math.random() - .5) * 2.2;
      const speed = 380 + Math.random() * 520;
      return {
        x: ox, y: oy,
        vx: Math.cos(angle) * speed,
        vy: Math.sin(angle) * speed,
        w: 6 + Math.random() * 6,
        h: 3 + Math.random() * 4,
        a: Math.random() * 6.28,
        spin: (Math.random() - .5) * 14,
        flip: Math.random() * 6.28,
        color: colors[i % colors.length]
      };
    });

    const started = performance.now();
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    let last = started;

    function frame(now) {
      const dt = Math.min((now - last) / 1000, .033);
      last = now;
      const t = (now - started) / 1000;
      ctx.clearRect(0, 0, innerWidth, innerHeight);
      ctx.globalAlpha = Math.max(0, Math.min(1, (2.4 - t) * 2.2));
      for (const p of particles) {
        p.vx *= .985;
        p.vy = p.vy * .985 + 900 * dt;
        p.x += p.vx * dt;
        p.y += p.vy * dt;
        p.a += p.spin * dt;
        p.flip += 9 * dt;
        const c = Math.cos(p.a) * dpr, s = Math.sin(p.a) * dpr, sy = Math.cos(p.flip);
        ctx.setTransform(c, s, -s * sy, c * sy, p.x * dpr, p.y * dpr);
        ctx.fillStyle = p.color;
        ctx.fillRect(-p.w / 2, -p.h / 2, p.w, p.h);
      }
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.globalAlpha = 1;
      if (t < 2.4) celebrationFrame = requestAnimationFrame(frame);
      else stopConfetti();
    }
    celebrationFrame = requestAnimationFrame(frame);
  }

  window.addEventListener("resize", () => {
    if (celebrationFrame) resizeCanvas();
    drawWinningLine();
  });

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
    stopConfetti();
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
    sfx.boing();
    setTimeout(() => SpeedUI.playBars(), 60);
    updateSheetButtons();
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
    return { X: mySymbol === "X" ? "You" : "Rival", O: mySymbol === "O" ? "You" : "Rival" };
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
    return game.turn === mySymbol ? "Your turn" : "Rival's turn";
  }

  function canPlay(index) {
    if (mode === "home" || game.result || game.board[index] || aiThinking || pendingMove) return false;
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
    $("round").textContent = "Round " + game.round;

    SpeedUI.render(game, mode, mySymbol, ready);

    $("status").textContent = statusText();

    const n = names();
    $("labelX").textContent = n.X;
    $("labelO").textContent = n.O;

    const live = !game.result && (mode !== "online" || ready);
    $("cardX").classList.toggle("active", live && game.turn === "X");
    $("cardO").classList.toggle("active", live && game.turn === "O");
    $("cardX").classList.toggle("idle", live && game.turn !== "X");
    $("cardO").classList.toggle("idle", live && game.turn !== "O");

    $("match").style.setProperty("--turn", game.turn === "X" ? ICE : ROSE);

    const winLine = game.result?.line || null;
    const winColor = game.result?.winner === "O" ? ROSE : game.result?.reason === "speed" ? VOLT : ICE;
    $("boardShell").style.setProperty("--wc", winColor);

    cells.forEach((cell, index) => {
      const value = game.board[index];
      if (cell.dataset.mark !== value) {
        if (value) drawMark(index, value);
        else clearMark(index);
      }
      cell.disabled = !canPlay(index);
      const inLine = Boolean(winLine?.includes(index));
      if (inLine) cell.style.setProperty("--wi", winLine.indexOf(index));
      cell.classList.toggle("win", inLine);
      cell.classList.toggle("dim", Boolean(winLine) && !inLine);
      cell.setAttribute("aria-label", "Square " + (index + 1) + ", " + (value || "empty"));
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
      haptic([18, 50, 18, 50, 40]);
      setTimeout(() => celebrate(
        winner === "X" ? [ICE, "#e9fffd", VOLT, "#20c9d6"] : [ROSE, "#fff0f8", VOLT, "#f2388f"]
      ), reason === "classic" ? 380 : 120);
    } else {
      if (reason === "timeout") sfx.timeout();
      setTimeout(() => sfx.lose(), reason === "timeout" ? 380 : 0);
      haptic([60, 40, 60]);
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
    sfx.whoosh();
    showScreen("match");
  }

  function startLocal(type) {
    if (joining || mode !== "home") return;
    cancelPending();
    mode = type;
    game = XO.createGame();
    Speed.start(game, performance.now());
    mySymbol = null;
    roomCode = null;
    ready = true;

    $("roomPanel").hidden = true;
    $("invite").hidden = true;
    $("levels").hidden = type !== "ai";
    enterMatch(type === "ai" ? "Vs computer" : "Pass and play");
    message();
    render();
  }

  function restartLocal(resetScores = false) {
    if (mode !== "ai" && mode !== "local") return;
    cancelPending();
    closeSheet();

    if (resetScores) {
      game = XO.createGame();
      lastScores.X = 0;
      lastScores.O = 0;
    } else if (game.result) {
      XO.nextRound(game, mode === "local");
    } else {
      game.board = Array(9).fill("");
      game.result = null;
      game.turn = mode === "local" && game.round % 2 === 0 ? "O" : "X";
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
      const index = XO.computerMove(game.board, difficulty);
      aiThinking = false;
      if (index === null) return;

      const decision = Speed.move(XO, game, "O", index, performance.now());
      if (decision.accepted) {
        sfx.o();
        render();
        if (game.result) gameFinished();
      } else if (decision.changed) {
        render();
        gameFinished();
      }
    }, delay);
  }

  function play(index) {
    if (!canPlay(index)) return;
    unlockAudio();

    if (mode === "online") {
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
    haptic(9);
    render();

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

  function requestRoom(event, code) {
    if (mode !== "home" || joining) return;
    if (!socket?.connected) {
      message(socket ? "Not connected to the game server yet. Try again in a moment." : "Online play works when the game runs on your server. Try the computer here.", 3200);
      return;
    }
    joining = true;
    updateNetwork();
    message("Connecting…", 10000);
    socket.emit(event, code);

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
    haptic(9);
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

    cells.forEach((_, i) => clearMark(i));
    $("winLine").classList.remove("show");
    $("winLineGlow").classList.remove("show");
    $("cardO").classList.remove("thinking");
    showScreen("home");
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

  $("quick").onclick = () => { sfx.ui(); requestRoom("quick"); };
  $("create").onclick = () => { sfx.ui(); requestRoom("create"); };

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
    requestRoom("join", code);
  };

  if (socket) {
    socket.on("connect", () => updateNetwork());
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
      game = XO.createGame();

      $("levels").hidden = true;
      $("invite").hidden = quickRoom;
      $("roomPanel").hidden = quickRoom;
      $("roomCode").textContent = roomCode;
      enterMatch(quickRoom ? "Online match" : "Private room");
      message("You play " + mySymbol);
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
      SpeedUI.sync(state.remainingMs);
      ready = state.ready;
      rematch = state.rematch;
      pendingMove = false;

      if (ready && !wasReady) {
        $("roomPanel").hidden = true;
        message("Player found. You play " + mySymbol);
        haptic([10, 40, 10]);
      }

      const freshResult = Boolean(game.result) && (!old.result || newRound);

      if (!newRound) {
        const placed = game.board.findIndex((v, i) => v && !old.board[i]);
        if (placed >= 0) sfx[game.board[placed] === "X" ? "x" : "o"]();
      }

      if (game.result && rematch.length && !rematch.includes(mySymbol)) {
        message("Your rival wants a rematch.");
      }

      render();
      if (freshResult) gameFinished();
    });

    socket.on("closed", data => {
      if (mode === "online" && data.code === roomCode) returnHome(data.reason);
    });
  }

  // Invite link and copy code
  $("invite").onclick = async () => {
    if (!roomCode || quickRoom) return;
    const url = new URL("/", location.origin);
    url.searchParams.set("room", roomCode);
    try {
      if (navigator.share) {
        await navigator.share({ title: "XO Arena", text: "Play me in XO Arena. Room " + roomCode, url: url.toString() });
      } else if (navigator.clipboard) {
        await navigator.clipboard.writeText(url.toString());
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
    if (event.repeat || event.ctrlKey || event.altKey || event.metaKey || event.target instanceof HTMLInputElement) return;
    if (mode === "home") return;
    if (/^[1-9]$/.test(event.key)) play(Number(event.key) - 1);
    if (event.key === "Escape" && sheetOpen) closeSheet();
  });

  // Countdown ticks for the last five seconds of a human turn
  SpeedUI.onWarn = (second) => {
    const humanTurn =
      mode === "local" ||
      (mode === "ai" && game.turn === "X") ||
      (mode === "online" && game.turn === mySymbol);
    if (!humanTurn) return;
    sfx.tick(second);
    if (second <= 3) haptic(5);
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

  updateNetwork();
})();
