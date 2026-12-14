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

  function createGame() {
    return {
      board: Array(9).fill(""),
      turn: "X",
      round: 1,
      result: null,
      scores: { X: 0, O: 0, D: 0 }
    };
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

  function computerMove(original, difficulty = "hard") {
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
    createGame,
    winner,
    move,
    nextRound,
    computerMove,
    available
  };
});
