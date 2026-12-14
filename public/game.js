(() => {
  "use strict";

  const $ = id => document.getElementById(id);
  const CYAN = "#49f9ea";
  const PINK = "#ff70b6";

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const socket = typeof window.io === "function" ? window.io() : null;

  const cells = [];
  const animations = new Map();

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

  let soundEnabled = true;
  let audio = null;
  let celebrationFrame = 0;
  let version = 0;
  let moveRequest = 0;

  // Decorative starfield
  if (!reducedMotion) {
    const fragment = document.createDocumentFragment();
    for (let i = 0; i < 32; i++) {
      const star = document.createElement("i");
      star.className = "star";
      star.style.left = Math.random() * 100 + "%";
      star.style.top = Math.random() * 100 + "%";
      star.style.animationDelay = -Math.random() * 5 + "s";
      star.style.animationDuration = 2 + Math.random() * 4 + "s";
      fragment.appendChild(star);
    }
    $("stars").appendChild(fragment);
  }

  // Sound engine
  function unlockAudio() {
    if (!soundEnabled) return;
    try {
      const Context = window.AudioContext || window.webkitAudioContext;
      if (!Context) return;
      if (!audio) audio = new Context();
      if (audio.state === "suspended") audio.resume().catch(() => {});
    } catch {}
  }

  function tone(frequency, duration = .14, delay = 0) {
    if (!soundEnabled || !audio) return;
    try {
      const oscillator = audio.createOscillator();
      const gain = audio.createGain();
      const start = audio.currentTime + delay;
      oscillator.type = "sine";
      oscillator.frequency.setValueAtTime(frequency, start);
      gain.gain.setValueAtTime(.0001, start);
      gain.gain.exponentialRampToValueAtTime(.08, start + .015);
      gain.gain.exponentialRampToValueAtTime(.0001, start + duration);
      oscillator.connect(gain);
      gain.connect(audio.destination);
      oscillator.start(start);
      oscillator.stop(start + duration + .02);
    } catch {}
  }

  function playMoveSound(symbol) {
    if (symbol === "X") {
      tone(520);
      tone(780, .12, .05);
    } else {
      tone(390);
      tone(590, .12, .05);
    }
  }

  function playVictorySound() {
    [523, 659, 784, 1047].forEach((note, idx) => tone(note, .32, idx * .105));
  }

  $("sound").onclick = () => {
    soundEnabled = !soundEnabled;
    $("soundWaves").toggleAttribute("hidden", !soundEnabled);
    $("mutedIcon").toggleAttribute("hidden", soundEnabled);
    $("sound").setAttribute("aria-pressed", String(soundEnabled));
    if (soundEnabled) {
      unlockAudio();
      tone(680);
    }
  };

  // Lottie mark animation data
  const fixed = value => ({ a: 0, k: value });

  function animated(frames) {
    return {
      a: 1,
      k: frames.map((frame, idx) => {
        const key = { t: frame[0], s: frame[1] };
        if (idx < frames.length - 1) {
          key.e = frames[idx + 1][1];
          key.i = { x: [.35], y: [1] };
          key.o = { x: [.25], y: [0] };
        }
        return key;
      })
    };
  }

  function lottieMark(symbol) {
    const color = symbol === "X"
      ? [73 / 255, 249 / 255, 234 / 255, 1]
      : [1, 112 / 255, 182 / 255, 1];

    function path(start, end) {
      return {
        ty: "sh",
        ks: fixed({ i: [[0, 0], [0, 0]], o: [[0, 0], [0, 0]], v: [start, end], c: false })
      };
    }

    function group(shape, start, end) {
      return {
        ty: "gr",
        it: [
          shape,
          { ty: "st", c: fixed([...color]), o: fixed(100), w: fixed(10), lc: 2, lj: 2, ml: 4 },
          { ty: "tm", s: fixed(0), e: animated([[start, [0]], [end, [100]]]), o: fixed(0), m: 1 },
          { ty: "tr", p: fixed([0, 0]), a: fixed([0, 0]), s: fixed([100, 100]), r: fixed(0), o: fixed(100), sk: fixed(0), sa: fixed(0) }
        ]
      };
    }

    const shapes = symbol === "X"
      ? [group(path([24, 24], [76, 76]), 0, 11), group(path([76, 24], [24, 76]), 6, 17)]
      : [group({ ty: "el", p: fixed([50, 50]), s: fixed([58, 58]), d: 1 }, 0, 19)];

    return {
      v: "5.12.2", fr: 60, ip: 0, op: 28, w: 100, h: 100, ddd: 0, assets: [],
      layers: [{
        ddd: 0, ind: 1, ty: 4, nm: symbol, sr: 1,
        ks: {
          o: fixed(100),
          r: animated([[0, [-8]], [16, [3]], [26, [0]]]),
          p: fixed([50, 50, 0]),
          a: fixed([50, 50, 0]),
          s: animated([[0, [68, 68, 100]], [16, [109, 109, 100]], [26, [100, 100, 100]]])
        },
        ao: 0, shapes, ip: 0, op: 28, st: 0, bm: 0
      }],
      markers: []
    };
  }

  function svgMark(element, symbol) {
    const shape = symbol === "X"
      ? '<path d="M24 24L76 76M76 24L24 76"/>'
      : '<circle cx="50" cy="50" r="29"/>';
    element.innerHTML =
      '<svg viewBox="0 0 100 100" fill="none" stroke="' +
      (symbol === "X" ? CYAN : PINK) +
      '" stroke-linecap="round" stroke-width="10">' + shape + '</svg>';

    if (!reducedMotion && element.animate) {
      element.animate(
        [{ transform: "scale(.5)", opacity: 0 }, { transform: "scale(1.1)", opacity: 1 }, { transform: "scale(1)", opacity: 1 }],
        { duration: 300, easing: "ease-out" }
      );
    }
  }

  function clearMark(index) {
    const animation = animations.get(index);
    if (animation) {
      try { animation.destroy(); } catch {}
      animations.delete(index);
    }
    const cell = cells[index];
    cell.replaceChildren();
    cell.className = "cell";
    cell.dataset.mark = "";
  }

  function drawMark(index, symbol) {
    const cell = cells[index];
    clearMark(index);
    cell.dataset.mark = symbol;
    cell.classList.add(symbol);

    const mark = document.createElement("div");
    mark.className = "mark";
    mark.setAttribute("aria-hidden", "true");
    cell.appendChild(mark);

    if (!window.lottie || reducedMotion) {
      svgMark(mark, symbol);
      return;
    }

    try {
      const animation = lottie.loadAnimation({
        container: mark,
        renderer: "svg",
        loop: false,
        autoplay: true,
        animationData: lottieMark(symbol),
        rendererSettings: { preserveAspectRatio: "xMidYMid meet" }
      });
      animations.set(index, animation);
      animation.addEventListener("data_failed", () => {
        if (mark.isConnected) svgMark(mark, symbol);
      });
    } catch {
      svgMark(mark, symbol);
    }
  }

  // Board cells
  for (let i = 0; i < 9; i++) {
    const cell = document.createElement("button");
    cell.className = "cell";
    cell.dataset.mark = "";
    cell.setAttribute("aria-label", "Cell " + (i + 1) + ", empty");
    cell.onclick = () => play(i);
    cells.push(cell);
    $("board").appendChild(cell);
  }

  // Confetti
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
    if (ctx) ctx.clearRect(0, 0, innerWidth, innerHeight);
  }

  function celebrate() {
    if (!ctx || reducedMotion) return;
    stopConfetti();

    const colors = [CYAN, PINK, "#b28cff", "#ffda70", "#ffffff"];
    const particles = Array.from({ length: 110 }, () => ({
      x: innerWidth / 2,
      y: innerHeight * .45,
      vx: (Math.random() - .5) * 720,
      vy: -(Math.random() * 560 + 160),
      size: 4 + Math.random() * 7,
      angle: Math.random() * Math.PI,
      spin: (Math.random() - .5) * 12,
      color: colors[Math.floor(Math.random() * colors.length)]
    }));

    const started = performance.now();
    let last = started;

    function frame(now) {
      const delta = Math.min((now - last) / 1000, .04);
      last = now;
      const elapsed = (now - started) / 1000;
      ctx.clearRect(0, 0, innerWidth, innerHeight);

      for (const p of particles) {
        p.x += p.vx * delta;
        p.y += p.vy * delta;
        p.vy += 790 * delta;
        p.angle += p.spin * delta;
        ctx.save();
        ctx.translate(p.x, p.y);
        ctx.rotate(p.angle);
        ctx.globalAlpha = Math.max(0, Math.min(1, (2.6 - elapsed) * 2));
        ctx.fillStyle = p.color;
        ctx.fillRect(-p.size / 2, -p.size / 3, p.size, p.size * .65);
        ctx.restore();
      }

      if (elapsed < 2.6) {
        celebrationFrame = requestAnimationFrame(frame);
      } else {
        stopConfetti();
      }
    }

    celebrationFrame = requestAnimationFrame(frame);
  }

  resizeCanvas();

  // Winning line
  function drawWinningLine() {
    const result = game.result;
    const line = $("winLine");

    if (!result?.line || mode === "home") {
      line.classList.remove("show");
      line.removeAttribute("stroke");
      return;
    }

    const rect = $("board").getBoundingClientRect();
    if (!rect.width) return;

    const color = result.winner === "X" ? CYAN : PINK;
    document.documentElement.style.setProperty("--winning-color", color);
    document.documentElement.style.setProperty("--winning-glow", color + "55");

    function center(index) {
      const box = cells[index].getBoundingClientRect();
      return {
        x: (box.left - rect.left + box.width / 2) / rect.width * 100,
        y: (box.top - rect.top + box.height / 2) / rect.height * 100
      };
    }

    const start = center(result.line[0]);
    const end = center(result.line[2]);
    line.setAttribute("x1", start.x);
    line.setAttribute("y1", start.y);
    line.setAttribute("x2", end.x);
    line.setAttribute("y2", end.y);
    line.setAttribute("stroke", color);
    line.style.color = color;
    line.classList.add("show");
  }

  window.addEventListener("resize", () => {
    resizeCanvas();
    drawWinningLine();
  });

  // UI helpers
  function message(text = "") {
    $("message").textContent = text;
  }

  function updateNetwork() {
    const connected = Boolean(socket?.connected);
    $("networkDot").classList.toggle("connected", connected);
    $("networkText").textContent = connected ? "Online" : "Offline";
    $("quick").disabled = !connected || joining;
    $("create").disabled = !connected || joining;
    $("joinToggle").disabled = !connected || joining;
    $("joinForm").querySelector("button").disabled = !connected || joining;
    $("ai").disabled = joining;
    $("local").disabled = joining;
  }

  function cancelPending() {
    version++;
    moveRequest++;
    clearTimeout(aiTimer);
    aiThinking = false;
    pendingMove = false;
    stopConfetti();
  }

  function statusText() {
    if (mode === "online" && !ready) {
      return quickRoom ? "Finding an opponent..." : "Waiting for your friend...";
    }

    if (game.result) {
      const { winner, reason } = game.result;
      const tag = reason === "speed" ? " on speed! ⚡" : reason === "timeout" ? " (timeout) ⏱" : "!";
      if (mode === "local") {
        return (winner === "X" ? "Player 1 wins" : "Player 2 wins") + tag;
      }
      if (mode === "ai") {
        return (winner === "X" ? "You win" : "Computer wins") + tag;
      }
      return (winner === mySymbol ? "You win" : "Opponent wins") + tag;
    }

    if (mode === "ai") {
      return aiThinking || game.turn === "O" ? "Computer is thinking..." : "Your turn";
    }
    if (mode === "local") {
      return game.turn === "X" ? "Player 1's turn" : "Player 2's turn";
    }
    if (pendingMove) return "Sending move...";
    return game.turn === mySymbol ? "Your turn" : "Opponent's turn";
  }

  function canPlay(index) {
    if (mode === "home" || game.result || game.board[index] || aiThinking || pendingMove) {
      return false;
    }
    if (mode === "ai") return game.turn === "X";
    if (mode === "online") {
      return Boolean(socket?.connected && ready && mySymbol === game.turn);
    }
    return true;
  }

  function render() {
    if (mode === "home") return;

    $("scoreX").textContent = game.scores.X;
    $("scoreO").textContent = game.scores.O;
    $("scoreD").textContent = game.round;

    SpeedUI.render(game, mode, mySymbol, ready);

    $("round").textContent = "ROUND " + String(game.round).padStart(2, "0");
    $("status").textContent = statusText();

    $("labelX").textContent =
      mode === "local" ? "PLAYER 1 · X" :
      mode === "online" && mySymbol === "O" ? "RIVAL · X" : "YOU · X";

    $("labelO").textContent =
      mode === "local" ? "PLAYER 2 · O" :
      mode === "ai" ? "CPU · O" :
      mySymbol === "O" ? "YOU · O" : "RIVAL · O";

    $("cardX").classList.toggle("active", !game.result && game.turn === "X");
    $("cardO").classList.toggle("active", !game.result && game.turn === "O");

    const color = game.turn === "X" ? CYAN : PINK;
    $("turnDot").style.color = color;
    $("turnDot").style.background = color;

    cells.forEach((cell, index) => {
      const value = game.board[index];
      if (cell.dataset.mark !== value) {
        if (value) drawMark(index, value);
        else clearMark(index);
      }
      cell.disabled = !canPlay(index);
      cell.classList.toggle("winner", Boolean(game.result?.line?.includes(index)));
      cell.setAttribute("aria-label", "Cell " + (index + 1) + ", " + (value || "empty"));
    });

    drawWinningLine();
    $("reset").hidden = mode === "online";

    if (mode === "online") {
      const requested = rematch.includes(mySymbol);
      $("restart").disabled = !game.result || requested;
      $("restart").textContent =
        !ready ? "Waiting for player" :
        !game.result ? "Match in progress" :
        requested ? "Waiting for rematch..." : "Play Again";
    } else {
      $("restart").disabled = false;
      $("restart").textContent = game.result ? "Next Round" : "Restart Round";
    }
  }

  function gameFinished() {
    if (!game.result) return;
    const winner = game.result.winner;
    const won =
      mode === "local" ||
      (mode === "ai" && winner === "X") ||
      (mode === "online" && winner === mySymbol);

    if (won) {
      playVictorySound();
      celebrate();
    } else {
      tone(420, .25);
      tone(330, .25, .12);
      tone(260, .25, .24);
    }
  }

  // Local & AI modes
  function startLocal(type) {
    if (joining || mode !== "home") return;
    unlockAudio();
    cancelPending();

    mode = type;
    game = XO.createGame();
    Speed.start(game, performance.now());

    mySymbol = null;
    roomCode = null;
    ready = true;

    $("home").hidden = true;
    $("match").hidden = false;
    $("roomPanel").hidden = true;
    $("invite").hidden = true;
    $("levels").hidden = type !== "ai";
    $("modeTitle").textContent = type === "ai" ? "Computer Match" : "Pass & Play";

    message();
    render();
  }

  function restartLocal(resetScores = false) {
    if (mode !== "ai" && mode !== "local") return;
    cancelPending();

    if (resetScores) {
      game = XO.createGame();
    } else if (game.result) {
      XO.nextRound(game, mode === "local");
    } else {
      game.board = Array(9).fill("");
      game.result = null;
      game.turn = mode === "local" && game.round % 2 === 0 ? "O" : "X";
    }

    Speed.start(game, performance.now());
    message();
    render();
    tone(500);
  }

  function scheduleComputer() {
    if (mode !== "ai" || game.turn !== "O" || game.result) return;
    aiThinking = true;
    render();

    const currentVersion = version;
    const delay =
      difficulty === "easy" ? 2200 + Math.random() * 1600 :
      difficulty === "medium" ? 1300 + Math.random() * 1100 :
      750 + Math.random() * 650;

    aiTimer = setTimeout(() => {
      if (currentVersion !== version || mode !== "ai" || game.result || game.turn !== "O") return;
      const index = XO.computerMove(game.board, difficulty);
      aiThinking = false;
      if (index === null) return;

      const aiDecision = Speed.move(XO, game, "O", index, performance.now());
      if (aiDecision.accepted) {
        playMoveSound("O");
        render();
        if (game.result) gameFinished();
      } else if (aiDecision.changed) {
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

    playMoveSound(symbol);
    render();

    if (game.result) {
      gameFinished();
      return;
    }

    if (mode === "ai") scheduleComputer();
  }

  $("ai").onclick = () => startLocal("ai");
  $("local").onclick = () => startLocal("local");

  document.querySelectorAll("[data-level]").forEach(button => {
    button.onclick = () => {
      if (mode !== "ai") return;
      unlockAudio();
      difficulty = button.dataset.level;
      document.querySelectorAll("[data-level]").forEach(item => {
        item.classList.toggle("selected", item === button);
      });
      restartLocal(true);
    };
  });

  $("restart").onclick = () => {
    unlockAudio();
    if (mode === "online") {
      if (socket?.connected && game.result && !rematch.includes(mySymbol)) {
        socket.emit("rematch", { code: roomCode, round: game.round });
      }
      return;
    }
    restartLocal(false);
  };

  $("reset").onclick = () => {
    unlockAudio();
    restartLocal(true);
  };

  // Multiplayer
  function finishJoining() {
    joining = false;
    clearTimeout(joinTimer);
    updateNetwork();
  }

  function requestRoom(event, code) {
    if (mode !== "home" || joining) return;
    if (!socket?.connected) {
      message("Game server is offline.");
      return;
    }

    unlockAudio();
    joining = true;
    updateNetwork();
    message("Connecting to the arena...");
    socket.emit(event, code);

    clearTimeout(joinTimer);
    joinTimer = setTimeout(() => {
      if (!joining) return;
      finishJoining();
      message("Connection timed out. Try again.");
      socket.disconnect();
      socket.connect();
    }, 10000);
  }

  function sendMove(index) {
    if (!socket?.connected || !roomCode) return;
    pendingMove = true;
    const request = ++moveRequest;
    const currentVersion = version;
    render();

    socket.timeout(5000).emit(
      "move",
      { code: roomCode, round: game.round, index },
      (error, response) => {
        if (request !== moveRequest || currentVersion !== version || mode !== "online") return;
        pendingMove = false;
        if (error || !response?.ok) {
          message(error ? "Network delay. Synchronizing..." : "Move rejected. Board refreshed.");
          if (socket.connected) socket.emit("sync");
        }
        render();
      }
    );
  }

  function returnHome(text = "") {
    cancelPending();
    finishJoining();
    mode = "home";
    SpeedUI.stop();
    game = XO.createGame();
    mySymbol = null;
    roomCode = null;
    quickRoom = false;
    ready = false;
    rematch = [];

    cells.forEach((_, idx) => clearMark(idx));
    $("winLine").classList.remove("show");
    $("winLine").removeAttribute("stroke");
    $("match").hidden = true;
    $("home").hidden = false;
    $("joinForm").hidden = true;
    message(text);
    updateNetwork();
  }

  $("back").onclick = () => {
    if (mode === "online" && socket?.connected) socket.emit("leave");
    returnHome();
  };

  $("quick").onclick = () => requestRoom("quick");
  $("create").onclick = () => requestRoom("create");

  $("joinToggle").onclick = () => {
    $("joinForm").hidden = !$("joinForm").hidden;
    if (!$("joinForm").hidden) $("roomInput").focus();
  };

  $("joinForm").onsubmit = event => {
    event.preventDefault();
    const code = $("roomInput").value.trim().toUpperCase();
    if (!/^[A-F0-9]{8}$/.test(code)) {
      message("Enter a valid 8-character room code.");
      return;
    }
    requestRoom("join", code);
  };

  if (socket) {
    socket.on("connect", () => updateNetwork());
    socket.on("connect_error", () => { finishJoining(); updateNetwork(); });
    socket.on("disconnect", () => {
      finishJoining();
      if (mode === "online") returnHome("Connection lost. Match ended.");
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

      $("home").hidden = true;
      $("match").hidden = false;
      $("levels").hidden = true;
      $("invite").hidden = quickRoom;
      $("roomPanel").hidden = quickRoom;
      $("roomCode").textContent = roomCode;
      $("modeTitle").textContent = quickRoom ? "Online Arena" : "Private Match";
      message("You are " + mySymbol);
      render();
    });

    socket.on("state", state => {
      if (mode !== "online" || state.code !== roomCode) return;
      const old = game;
      const newRound = state.game.round !== old.round;

      if (newRound) {
        cancelPending();
        cells.forEach((_, idx) => clearMark(idx));
      }

      game = state.game;
      SpeedUI.sync(state.remainingMs);
      ready = state.ready;
      rematch = state.rematch;
      pendingMove = false;

      const freshResult = Boolean(game.result) && (!old.result || newRound);

      if (!newRound) {
        const placed = game.board.findIndex((val, idx) => val && !old.board[idx]);
        if (placed >= 0) playMoveSound(game.board[placed]);
      }

      if (rematch.includes(mySymbol)) {
        message("Waiting for opponent's confirmation.");
      } else if (rematch.length) {
        message("Opponent wants a rematch!");
      } else {
        message("You are " + mySymbol);
      }

      render();
      if (freshResult) gameFinished();
    });

    socket.on("closed", data => {
      if (mode === "online" && data.code === roomCode) {
        returnHome(data.reason);
      }
    });
  }

  // Invite link
  $("invite").onclick = async () => {
    if (!roomCode || quickRoom) return;
    const url = new URL("/", location.origin);
    url.searchParams.set("room", roomCode);

    try {
      if (navigator.share) {
        await navigator.share({
          title: "XO Arena Pro",
          text: "Join my Speed Clash Tic Tac Toe match!",
          url: url.toString()
        });
      } else if (navigator.clipboard) {
        await navigator.clipboard.writeText(url.toString());
        message("Invitation link copied!");
      } else {
        message("Room code: " + roomCode);
      }
    } catch (error) {
      if (error.name !== "AbortError") {
        message("Share room code: " + roomCode);
      }
    }
  };

  const invite = new URLSearchParams(location.search).get("room");
  if (invite && /^[A-F0-9]{8}$/i.test(invite)) {
    $("joinForm").hidden = false;
    $("roomInput").value = invite.toUpperCase();
    message("Room invitation received. Tap JOIN.");
    history.replaceState({}, "", location.pathname);
  }

  // Keyboard 1-9 support
  document.addEventListener("keydown", event => {
    if (
      event.repeat || event.ctrlKey || event.altKey || event.metaKey ||
      event.target instanceof HTMLInputElement
    ) return;
    if (mode === "home") return;
    if (/^[1-9]$/.test(event.key)) play(Number(event.key) - 1);
  });

  // Local timeout checker
  setInterval(() => {
    if ((mode !== "ai" && mode !== "local") || game.result || !game.speed?.active) return;
    if (Speed.timeout(game, performance.now())) {
      clearTimeout(aiTimer);
      aiThinking = false;
      render();
      gameFinished();
    }
  }, 100);

  // Resync online timer when returning from background tab
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible" && mode === "online" && socket?.connected) {
      socket.emit("sync");
    }
  });

  updateNetwork();
})();
