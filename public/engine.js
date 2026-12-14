(function(root, factory) {
  const engine = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = engine;
  } else {
    root.XO = engine;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, () => {
  "use strict";

  const LINES = [
    [0, 1, 2],
    [3, 4, 5],
    [6, 7, 8],
    [0, 3, 6],
    [1, 4, 7],
    [2, 5, 8],
    [0, 4, 8],
    [2, 4, 6]
  ];

  // Infinity Mode: each player keeps at most this many marks on the board.
  const INFINITY_LIMIT = 3;

  function createGame(options = {}) {
    const game = {
      board: Array(9).fill(""),
      turn: "X",
      round: 1,
      result: null,
      scores: { X: 0, O: 0, D: 0 }
    };
    if (options.infinity) {
      game.infinity = true;
      game.queue = { X: [], O: [] };
    }
    return game;
  }

  // Index of the mark that will vanish when `player` places their next mark,
  // or -1 when nothing will be removed.
  function fading(game, player = game?.turn) {
    if (!game?.infinity || game.result || !game.queue) return -1;
    const queue = game.queue[player];
    return queue && queue.length >= INFINITY_LIMIT ? queue[0] : -1;
  }

  function winner(board) {
    for (const line of LINES) {
      const [a, b, c] = line;
      if (board[a] && board[a] === board[b] && board[a] === board[c]) {
        return { winner: board[a], line: [...line] };
      }
    }
    if (board.every(Boolean)) {
      return { winner: "D", line: null };
    }
    return null;
  }

  function move(game, player, index) {
    if (!game || game.result) return false;
    if (player !== "X" && player !== "O") return false;
    if (player !== game.turn) return false;
    if (!Number.isInteger(index) || index < 0 || index > 8) return false;
    if (game.board[index] !== "") return false;

    if (game.infinity) {
      if (!game.queue) game.queue = { X: [], O: [] };
      const queue = game.queue[player];
      while (queue.length >= INFINITY_LIMIT) {
        game.board[queue.shift()] = "";
      }
      queue.push(index);
    }

    game.board[index] = player;
    const result = winner(game.board);

    if (result) {
      game.result = result;
      game.scores[result.winner]++;
    } else {
      game.turn = player === "X" ? "O" : "X";
    }
    return true;
  }

  function nextRound(game, alternate = true) {
    game.board = Array(9).fill("");
    game.result = null;
    game.round++;
    game.turn = alternate && game.round % 2 === 0 ? "O" : "X";
    if (game.infinity) game.queue = { X: [], O: [] };
  }

  function available(board) {
    const result = [];
    for (let i = 0; i < 9; i++) {
      if (!board[i]) result.push(i);
    }
    return result;
  }

  function random(items) {
    return items[Math.floor(Math.random() * items.length)];
  }

  function minimax(board, maximizing, depth, cache) {
    const result = winner(board);
    if (result) {
      if (result.winner === "O") return 10 - depth;
      if (result.winner === "X") return depth - 10;
      return 0;
    }

    const key = board.map(v => v || "-").join("") + (maximizing ? "O" : "X");
    if (cache.has(key)) return cache.get(key);

    let best = maximizing ? -Infinity : Infinity;
    for (const index of available(board)) {
      board[index] = maximizing ? "O" : "X";
      const score = minimax(board, !maximizing, depth + 1, cache);
      board[index] = "";
      best = maximizing ? Math.max(best, score) : Math.min(best, score);
    }

    cache.set(key, best);
    return best;
  }

  // ---------- Infinity Mode AI ----------
  // The game tree never ends, so search a bounded number of plies and let the
  // queues decide which marks disappear.
  function place(board, queues, player, index) {
    const nextBoard = [...board];
    const nextQueues = { X: [...queues.X], O: [...queues.O] };
    const queue = nextQueues[player];
    while (queue.length >= INFINITY_LIMIT) nextBoard[queue.shift()] = "";
    queue.push(index);
    nextBoard[index] = player;
    return { board: nextBoard, queues: nextQueues };
  }

  function infinitySearch(board, queues, player, depth, cache) {
    const result = winner(board);
    if (result && result.winner !== "D") {
      return result.winner === "O" ? 100 + depth : -100 - depth;
    }
    if (depth === 0) return 0;

    const key = board.map(v => v || "-").join("") + queues.X.join("") + "|" + queues.O.join("") + player + depth;
    if (cache.has(key)) return cache.get(key);

    const maximizing = player === "O";
    let best = maximizing ? -Infinity : Infinity;
    for (const index of available(board)) {
      const next = place(board, queues, player, index);
      const score = infinitySearch(next.board, next.queues, maximizing ? "X" : "O", depth - 1, cache);
      best = maximizing ? Math.max(best, score) : Math.min(best, score);
      if (maximizing ? best > 100 : best < -100) break;
    }
    cache.set(key, best);
    return best;
  }

  function infinityMove(board, queues, difficulty) {
    const free = available(board);
    if (!free.length) return null;
    if (difficulty === "easy") return random(free);

    const wins = player => free.filter(index => {
      const next = place(board, queues, player, index);
      const result = winner(next.board);
      return result && result.winner === player;
    });

    if (difficulty === "medium") {
      const own = wins("O");
      if (own.length) return own[0];
      const block = wins("X");
      if (block.length && Math.random() < 0.85) return block[0];
      if (!board[4] && Math.random() < 0.7) return 4;
      return random(free);
    }

    // Open boards branch widely: search a little shallower to stay well
    // under a frame budget on budget phones.
    const depth = free.length >= 7 ? 3 : 5;
    const cache = new Map();
    let bestScore = -Infinity;
    let choices = [];
    for (const index of free) {
      const next = place(board, queues, "O", index);
      const score = infinitySearch(next.board, next.queues, "X", depth, cache);
      if (score > bestScore) {
        bestScore = score;
        choices = [index];
      } else if (score === bestScore) {
        choices.push(index);
      }
    }
    return random(choices);
  }

  function computerMove(original, difficulty = "hard", options = {}) {
    if (options.queues) {
      if (winner(original)) return null;
      return infinityMove([...original], options.queues, difficulty);
    }
    const board = [...original];
    const free = available(board);
    if (!free.length || winner(board)) return null;

    if (difficulty === "easy") {
      return random(free);
    }

    if (difficulty === "medium") {
      for (const player of ["O", "X"]) {
        for (const index of free) {
          board[index] = player;
          const result = winner(board);
          board[index] = "";
          if (result && result.winner === player) return index;
        }
      }
      if (!board[4] && Math.random() < 0.75) return 4;
      return random(free);
    }

    const cache = new Map();
    let bestScore = -Infinity;
    let choices = [];

    for (const index of free) {
      board[index] = "O";
      const score = minimax(board, false, 0, cache);
      board[index] = "";

      if (score > bestScore) {
        bestScore = score;
        choices = [index];
      } else if (score === bestScore) {
        choices.push(index);
      }
    }
    return random(choices);
  }

  return {
    LINES,
    INFINITY_LIMIT,
    createGame,
    fading,
    winner,
    move,
    nextRound,
    computerMove,
    available
  };
});
