(() => {
  "use strict";

  const $ = id => document.getElementById(id);

  const els = {
    clock: $("speedClock"),
    bar: $("speedProgress"),
    shell: $("boardShell"),
    avgX: $("avgX"),
    avgO: $("avgO")
  };

  let current = null;
  let frame = null;
  let onlineDeadline = 0;
  let lastText = "";
  let lastOffset = -1;
  let lastSecond = 99;
  let warnState = false;

  function format(ms) {
    if (ms === null || !Number.isFinite(ms)) return "--";
    return (ms / 1000).toFixed(2) + "s";
  }

  // `grace` is the VS-intro delay before the server clock starts.
  function sync(remaining, grace = 0) {
    onlineDeadline = performance.now() + Math.max(0, Number(remaining) || 0) + Math.max(0, Number(grace) || 0);
  }

  function setWarn(on) {
    if (on === warnState) return;
    warnState = on;
    els.shell.classList.toggle("warn", on);
    els.clock.classList.toggle("warn", on);
  }

  function setText(text) {
    if (text !== lastText) {
      lastText = text;
      els.clock.textContent = text;
    }
  }

  function setRing(fraction) {
    // Quantise to 1/600 of the ring: invisible steps, far fewer style writes.
    const offset = Math.round((1 - fraction) * 600) / 600;
    if (offset !== lastOffset) {
      lastOffset = offset;
      els.bar.style.strokeDashoffset = offset;
    }
  }

  function stopLoop() {
    if (frame !== null) cancelAnimationFrame(frame);
    frame = null;
  }

  function idle(text, fraction) {
    stopLoop();
    setWarn(false);
    setText(text);
    setRing(fraction);
    lastSecond = 99;
  }

  function stop() {
    current = null;
    idle("15.0", 1);
    els.shell.classList.remove("idle");
  }

  function loop(now) {
    frame = null;
    if (!current) return;
    const { game, mode, ready } = current;
    if (!ready || !game.speed?.active || game.result) return;

    const left = Math.min(Speed.LIMIT, mode === "online"
      ? Math.max(0, onlineDeadline - now)
      : Speed.remaining(game, now));

    setRing(Math.max(0, Math.min(1, left / Speed.LIMIT)));
    setText((Math.ceil(left / 100) / 10).toFixed(1));

    const warn = left <= 5000;
    setWarn(warn);
    const second = Math.ceil(left / 1000);
    if (warn && second !== lastSecond && second > 0) {
      els.clock.classList.remove("tick");
      void els.clock.offsetWidth;
      els.clock.classList.add("tick");
      if (typeof SpeedUI.onWarn === "function") SpeedUI.onWarn(second, current);
    }
    lastSecond = second;

    frame = requestAnimationFrame(loop);
  }

  function render(game, mode, mySymbol, ready) {
    current = { game, mode, mySymbol, ready };
    const speed = game.speed;

    els.avgX.textContent = format(Speed.average(speed?.X || []));
    els.avgO.textContent = format(Speed.average(speed?.O || []));

    const waiting = !ready || !speed?.active;
    els.shell.classList.toggle("idle", Boolean(waiting && !game.result));

    if (game.result) {
      idle("0.0", 0);
      els.shell.classList.add("idle");
      fillResult(game, mode, mySymbol);
      return;
    }
    if (waiting) {
      idle("15.0", 1);
      return;
    }
    if (frame === null) {
      lastSecond = 99;
      frame = requestAnimationFrame(loop);
    }
  }

  // ---------- Result sheet content ----------
  const ICONS = {
    trophy:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/>' +
      '<path d="M38 26h44v14c0 18-9 30-22 30S38 58 38 40z" fill="#8a4a00" transform="translate(0 4)"/>' +
      '<path d="M38 26h44v14c0 18-9 30-22 30S38 58 38 40z" fill="url(#gv)"/>' +
      '<path d="M38 32H26c0 14 7 20 15 21M82 32h12c0 14-7 20-15 21" stroke="url(#gv)" stroke-width="6" fill="none" stroke-linecap="round"/>' +
      '<rect x="54" y="68" width="12" height="14" fill="#e08a1e"/>' +
      '<rect x="40" y="82" width="40" height="12" rx="4" fill="#8a4a00" transform="translate(0 3)"/>' +
      '<rect x="40" y="82" width="40" height="12" rx="4" fill="url(#gv)"/>' +
      '<path d="M46 32v10c0 8 3 14 8 18" stroke="#fff" stroke-opacity=".8" stroke-width="4" stroke-linecap="round" fill="none"/>',
    bolt:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/><use href="#sbolt" x="14" y="12" width="92" height="92"/>',
    clock:
      '<circle cx="60" cy="60" r="58" fill="url(#glowv)"/>' +
      '<circle cx="60" cy="66" r="34" fill="#8a4a00"/>' +
      '<circle cx="60" cy="62" r="34" fill="url(#gv)"/>' +
      '<circle cx="60" cy="62" r="25" fill="#2a1a00"/>' +
      '<path d="M60 62V45M60 62l11 8" stroke="#ffe27a" stroke-width="5" stroke-linecap="round"/>' +
      '<rect x="52" y="18" width="16" height="10" rx="3" fill="url(#gv)"/>' +
      '<path d="M40 44a26 26 0 0 1 14-10" stroke="#fff" stroke-opacity=".8" stroke-width="4" stroke-linecap="round" fill="none"/>',
    lose:
      '<circle cx="60" cy="60" r="58" fill="url(#glowo)"/><use href="#so" x="18" y="18" width="84" height="84"/>',
    loseX:
      '<circle cx="60" cy="60" r="58" fill="url(#glowx)"/><use href="#sx" x="18" y="18" width="84" height="84"/>'
  };

  function fillResult(game, mode, mySymbol) {
    const result = game.result;
    const speed = game.speed;
    const x = Speed.average(speed?.X || []);
    const o = Speed.average(speed?.O || []);

    const won =
      mode === "local" ||
      (mode === "ai" && result.winner === "X") ||
      (mode === "online" && result.winner === mySymbol);

    let icon = result.reason === "speed" ? "bolt" : result.reason === "timeout" ? "clock" : "trophy";
    if (!won) icon = result.winner === "O" ? "lose" : "loseX";
    $("victoryIcon").innerHTML = ICONS[icon];

    const names = typeof SpeedUI.names === "function"
      ? SpeedUI.names()
      : { X: "Player 1", O: "Player 2" };

    $("victoryTitle").textContent =
      mode === "local" ? names[result.winner] + " wins" :
      won ? "You win" : names[result.winner] + " wins";

    const reasons = { classic: game.infinity ? "Infinity line" : "Three in a row", speed: "Won on speed", timeout: "Won on time" };
    $("victoryReason").textContent = reasons[result.reason] || "Match over";

    let detail = "";
    if (result.reason === "speed" && x !== null && o !== null) {
      const diff = Math.abs(x - o);
      detail = diff > 0
        ? "Board full with no line. " + names[result.winner] + " was " + format(diff) + " faster per move."
        : "Equal averages, so the single fastest move decided it.";
    } else if (result.reason === "timeout") {
      detail = names[result.loser] + " ran out of the 15 seconds.";
    } else if (result.reason === "classic") {
      detail = names[result.winner] + " lined up three " + result.winner + "s.";
    }
    $("timeComparison").textContent = detail;

    // Average-speed race bars: shorter time = longer bar.
    const best = Math.min(x ?? Infinity, o ?? Infinity);
    const bar = v => (v === null || !Number.isFinite(best)) ? 0 : Math.max(.08, Math.min(1, best / v));
    $("raceX").style.transform = "scaleX(0)";
    $("raceO").style.transform = "scaleX(0)";
    $("raceXv").textContent = format(x);
    $("raceOv").textContent = format(o);
    $("raceXv").parentElement.classList.toggle("faster", x !== null && o !== null && x < o);
    $("raceOv").parentElement.classList.toggle("faster", x !== null && o !== null && o < x);
    SpeedUI._bars = [bar(x), bar(o)];
    document.querySelector(".race").hidden = x === null && o === null;

    const history = $("moveHistory");
    history.replaceChildren();
    for (const item of speed?.history || []) {
      const chip = document.createElement("span");
      chip.className = item.player === "X" ? "hx" : "ho";
      chip.textContent = item.player + " " + format(item.ms);
      history.appendChild(chip);
    }
  }

  function playBars() {
    const [bx, bo] = SpeedUI._bars || [0, 0];
    $("raceX").style.transform = "scaleX(" + bx + ")";
    $("raceO").style.transform = "scaleX(" + bo + ")";
  }

  async function loadStats() {
    try {
      if (document.hidden || location.protocol === "file:") return;
      const response = await fetch("/stats", { cache: "no-store" });
      if (!response.ok) return;
      const data = await response.json();
      if (!Number.isFinite(Number(data.matches))) return;
      $("activeUsers").textContent = Number(data.connected).toLocaleString();
      $("totalMatches").textContent = Number(data.matches).toLocaleString();
      $("totalSpeed").textContent = Number(data.speedWins).toLocaleString();
      $("platformStats").hidden = false;
    } catch {}
  }

  window.SpeedUI = { render, stop, sync, playBars, onWarn: null, names: null, _bars: null };
  loadStats();
  setInterval(loadStats, 60000);
})();
