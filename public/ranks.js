(function(root, factory) {
  const ranks = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = ranks;
  } else {
    root.Ranks = ranks;
  }
})(typeof globalThis !== "undefined" ? globalThis : this, () => {
  "use strict";

  // Shared by the server (authoritative trophies) and the client (display).
  const TIERS = [
    { id: "bronze", name: "Bronze", min: 0 },
    { id: "silver", name: "Silver", min: 100 },
    { id: "gold", name: "Gold", min: 300 },
    { id: "diamond", name: "Diamond", min: 600 },
    { id: "neon", name: "Neon Master", min: 1000 }
  ];

  const AVATARS = ["🦊", "🤖", "🐉", "👾", "🐯", "🦉", "🥷", "🦄"];
  const EMOTES = ["🔥", "😂", "👏", "😱", "😎"];

  const WIN_TROPHIES = 30;
  const LOSS_TROPHIES = 12;
  const STREAK_BONUS = 5;
  const STREAK_BONUS_MAX = 20;
  const NAME_MAX = 16;

  function tier(trophies) {
    const value = Math.max(0, Number(trophies) || 0);
    let found = TIERS[0];
    for (const item of TIERS) {
      if (value >= item.min) found = item;
    }
    const index = TIERS.indexOf(found);
    const next = TIERS[index + 1] || null;
    return {
      id: found.id,
      name: found.name,
      index,
      min: found.min,
      next: next ? next.min : null,
      progress: next ? (value - found.min) / (next.min - found.min) : 1
    };
  }

  // Strip control characters, collapse whitespace, cap the length.
  function cleanName(value) {
    if (typeof value !== "string") return "";
    const clean = value
      .normalize("NFC")
      .replace(/[\u0000-\u001f\u007f-\u009f​-‏‪-‮⁦-⁩<>]/g, "")
      .replace(/\s+/g, " ")
      .trim();
    return Array.from(clean).slice(0, NAME_MAX).join("").trim();
  }

  function cleanAvatar(value) {
    const index = Number(value);
    return Number.isInteger(index) && index >= 0 && index < AVATARS.length ? index : 0;
  }

  // Trophy change for one finished online match. `streak` is the streak
  // before this match.
  function reward(won, streak) {
    if (!won) return -LOSS_TROPHIES;
    const bonus = Math.min(STREAK_BONUS_MAX, Math.max(0, streak) * STREAK_BONUS);
    return WIN_TROPHIES + bonus;
  }

  return {
    TIERS,
    AVATARS,
    EMOTES,
    NAME_MAX,
    WIN_TROPHIES,
    LOSS_TROPHIES,
    tier,
    cleanName,
    cleanAvatar,
    reward
  };
});
