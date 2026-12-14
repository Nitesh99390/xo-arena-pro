(function(root, factory) {
  const engine = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = engine;
  } else {
    root.Speed = engine;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, () => {
  "use strict";

  const LIMIT = 15000;

  function create() {
    return {
      X: [],
      O: [],
      history: [],
      started: null,
      active: false
    };
  }

  // `grace` delays the first clock (e.g. while the VS intro plays).
  function start(game, now, grace = 0) {
    game.speed = create();
    game.speed.started = now + Math.max(0, grace);
    game.speed.active = true;
    return game;
  }

  function average(values) {
    if (!values.length) return null;
    return values.reduce((total, value) => total + value, 0) / values.length;
  }

  function elapsed(game, now) {
    if (!game.speed || !game.speed.active || game.speed.started === null) {
      return 0;
    }
    return Math.max(0, now - game.speed.started);
  }

  function remaining(game, now) {
    return Math.max(0, LIMIT - elapsed(game, now));
  }

  // Milliseconds until the clock starts running (intro grace), else 0.
  function pending(game, now) {
    if (!game.speed?.active || game.speed.started === null) return 0;
    return Math.max(0, game.speed.started - now);
  }

  function compare(speed) {
    const x = speed.X;
    const o = speed.O;

    if (!x.length || !o.length) {
      throw new Error("Cannot compare incomplete timing data");
    }

    // Cross multiplication avoids floating-point average rounding errors.
    const sumX = x.reduce((a, b) => a + b, 0);
    const sumO = o.reduce((a, b) => a + b, 0);
    const left = sumX * o.length;
    const right = sumO * x.length;

    if (left !== right) {
      return {
        winner: left < right ? "X" : "O",
        method: "average"
      };
    }

    // Exact average tie: compare fastest individual moves.
    const fastX = [...x].sort((a, b) => a - b);
    const fastO = [...o].sort((a, b) => a - b);
    const count = Math.min(fastX.length, fastO.length);

    for (let i = 0; i < count; i++) {
      if (fastX[i] !== fastO[i]) {
        return {
          winner: fastX[i] < fastO[i] ? "X" : "O",
          method: "fastest-move"
        };
      }
    }

    // Final deterministic tie-breaker: earliest fastest move.
    const firstFast = speed.history.find(item => item.ms === fastX[0]);
    return {
      winner: firstFast ? firstFast.player : "X",
      method: "first-fastest"
    };
  }

  function timeout(game, now) {
    if (game.result || !game.speed?.active || elapsed(game, now) < LIMIT) {
      return false;
    }

    const winner = game.turn === "X" ? "O" : "X";
    game.result = {
      winner,
      reason: "timeout",
      line: null,
      loser: game.turn
    };
    game.scores[winner]++;
    game.speed.active = false;
    return true;
  }

  function move(XO, game, player, index, now) {
    if (
      !game.speed?.active ||
      game.result ||
      player !== game.turn ||
      !Number.isInteger(index) ||
      index < 0 ||
      index > 8 ||
      game.board[index]
    ) {
      return { accepted: false, changed: false };
    }

    // No moves while the intro grace is still running.
    if (pending(game, now) > 0) {
      return { accepted: false, changed: false };
    }

    if (timeout(game, now)) {
      return { accepted: false, changed: true };
    }

    const ms = Math.max(0, Math.round(elapsed(game, now)));

    if (!XO.move(game, player, index)) {
      return { accepted: false, changed: false };
    }

    game.speed[player].push(ms);
    game.speed.history.push({ player, index, ms });

    if (game.result) {
      game.speed.active = false;
      if (game.result.winner === "D") {
        const decision = compare(game.speed);
        game.scores.D--;
        game.scores[decision.winner]++;
        game.result = {
          winner: decision.winner,
          reason: "speed",
          method: decision.method,
          line: null
        };
      } else {
        game.result.reason = "classic";
      }
    } else {
      game.speed.started = now;
    }

    return { accepted: true, changed: true };
  }

  return {
    LIMIT,
    create,
    start,
    move,
    timeout,
    average,
    elapsed,
    remaining,
    pending,
    compare
  };
});
