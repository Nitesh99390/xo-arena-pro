(() => {
  "use strict";

  const $ = id => document.getElementById(id);

  let current = null;
  let frame = null;
  let onlineDeadline = 0;
  let lastPaint = 0;

  function format(ms) {
    if (ms === null || !Number.isFinite(ms)) return "--";
    return (ms / 1000).toFixed(3) + "s";
  }

  function sync(remaining) {
    onlineDeadline = performance.now() + Math.max(0, Number(remaining) || 0);
  }

  function resetClockStyle() {
    $("speedProgress").classList.remove("danger");
    $("speedClock").classList.remove("danger");
  }

  function stop() {
    cancelAnimationFrame(frame);
    frame = null;
    current = null;
    resetClockStyle();
    $("speedResult").hidden = true;
  }

  function clock(now) {
    if (!current) return;
    const { game, mode, ready } = current;

    if (!ready || !game.speed?.active || game.result) {
      frame = null;
      return;
    }

    if (now - lastPaint >= 33) {
      lastPaint = now;
      const left = mode === "online"
        ? Math.max(0, onlineDeadline - now)
        : Speed.remaining(game, now);

      $("speedClock").textContent = (left / 1000).toFixed(2) + "s";
      const percent = Math.max(0, Math.min(1, left / Speed.LIMIT));
      $("speedProgress").style.transform = "scaleX(" + percent + ")";
      $("speedProgress").classList.toggle("danger", left <= 5000);
      $("speedClock").classList.toggle("danger", left <= 5000);
    }

    frame = requestAnimationFrame(clock);
  }

  function render(game, mode, mySymbol, ready) {
    current = { game, mode, mySymbol, ready };
    const speed = game.speed;
    const result = game.result;

    const x = Speed.average(speed?.X || []);
    const o = Speed.average(speed?.O || []);

    $("avgX").textContent = format(x);
    $("avgO").textContent = format(o);
    $("speedResult").hidden = !result;

    if (!result) {
      if (!ready || !speed?.active) {
        resetClockStyle();
        $("speedClock").textContent = "WAIT";
        $("speedProgress").style.transform = "scaleX(1)";
      } else {
        if (frame === null) {
          lastPaint = 0;
          frame = requestAnimationFrame(clock);
        }
      }
      return;
    }

    cancelAnimationFrame(frame);
    frame = null;
    resetClockStyle();

    $("speedClock").textContent = "FINISHED";
    $("speedProgress").style.transform = "scaleX(0)";

    const won =
      mode === "local" ||
      (mode === "ai" && result.winner === "X") ||
      (mode === "online" && result.winner === mySymbol);

    $("victoryIcon").textContent =
      result.reason === "speed" ? "⚡" :
      result.reason === "timeout" ? "⏱" : "🏆";

    $("victoryTitle").textContent =
      mode === "local" ? result.winner + " WINS" :
      won ? "YOU WIN!" : "OPPONENT WINS";

    const reasons = {
      classic: "CLASSIC VICTORY",
      speed: "SPEED VICTORY",
      timeout: "TIMEOUT VICTORY"
    };

    $("victoryReason").textContent = reasons[result.reason] || "MATCH COMPLETE";

    let detail = "";
    if (result.reason === "speed" && x !== null && o !== null) {
      const difference = Math.abs(x - o);
      detail = difference > 0
        ? result.winner + " was " + format(difference) + " faster per move."
        : "Equal average. Fastest-move tie-break applied.";
    } else if (result.reason === "timeout") {
      detail = result.loser + " exceeded the 15 second limit.";
    } else if (result.reason === "classic") {
      detail = "Three in a row. Brilliant play!";
    }

    $("timeComparison").textContent = detail;

    const history = $("moveHistory");
    history.replaceChildren();
    for (const item of speed?.history || []) {
      const chip = document.createElement("span");
      chip.className = item.player === "X" ? "history-x" : "history-o";
      chip.textContent = item.player + " " + format(item.ms);
      history.appendChild(chip);
    }
  }

  async function loadStats() {
    try {
      if (document.hidden) return;
      const response = await fetch("/stats", { cache: "no-store" });
      if (!response.ok) return;
      const data = await response.json();
      $("activeUsers").textContent = Number(data.connected).toLocaleString();
      $("totalMatches").textContent = Number(data.matches).toLocaleString();
      $("totalSpeed").textContent = Number(data.speedWins).toLocaleString();
    } catch {}
  }

  window.SpeedUI = { render, stop, sync };
  loadStats();
  setInterval(loadStats, 60000);
})();
