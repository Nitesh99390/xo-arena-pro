(() => {
  "use strict";

  // Layered arcade SFX synthesised with Web Audio: no files to download.
  // Every sound and every vibration goes through `enabled`, so Mute is absolute.
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch {} }
  };

  let enabled = store.get("xo-sound") !== "off";
  let audio = null;
  let master = null;
  let noise = null;

  function unlock() {
    if (!enabled) return;
    try {
      const Context = window.AudioContext || window.webkitAudioContext;
      if (!Context) return;
      if (!audio) {
        audio = new Context({ latencyHint: "interactive" });
        master = audio.createDynamicsCompressor();
        master.threshold.value = -16;
        master.knee.value = 10;
        master.ratio.value = 5;
        master.attack.value = 0.002;
        master.release.value = 0.12;
        const out = audio.createGain();
        out.gain.value = 0.9;
        master.connect(out);
        out.connect(audio.destination);

        // One short white-noise buffer, reused for every transient.
        const length = Math.floor(audio.sampleRate * 0.25);
        noise = audio.createBuffer(1, length, audio.sampleRate);
        const data = noise.getChannelData(0);
        for (let i = 0; i < length; i++) data[i] = Math.random() * 2 - 1;
      }
      if (audio.state === "suspended") audio.resume().catch(() => {});
    } catch {}
  }

  function live() {
    return enabled && audio && audio.state === "running";
  }

  function tone({ freq, to = null, type = "sine", at = 0, dur = 0.16, vol = 0.16, attack = 0.005, filter = null }) {
    if (!live()) return;
    try {
      const t = audio.currentTime + at;
      const osc = audio.createOscillator();
      const gain = audio.createGain();
      osc.type = type;
      osc.frequency.setValueAtTime(freq, t);
      if (to) osc.frequency.exponentialRampToValueAtTime(to, t + dur * 0.8);
      gain.gain.setValueAtTime(0.0001, t);
      gain.gain.exponentialRampToValueAtTime(vol, t + attack);
      gain.gain.exponentialRampToValueAtTime(0.0001, t + dur);
      let node = osc;
      if (filter) {
        const lp = audio.createBiquadFilter();
        lp.type = "lowpass";
        lp.frequency.value = filter;
        osc.connect(lp);
        node = lp;
      }
      node.connect(gain);
      gain.connect(master);
      osc.start(t);
      osc.stop(t + dur + 0.03);
    } catch {}
  }

  function hiss({ at = 0, dur = 0.05, vol = 0.08, freq = 3000, q = 0.8, type = "bandpass" }) {
    if (!live() || !noise) return;
    try {
      const t = audio.currentTime + at;
      const src = audio.createBufferSource();
      src.buffer = noise;
      const band = audio.createBiquadFilter();
      band.type = type;
      band.frequency.value = freq;
      band.Q.value = q;
      const gain = audio.createGain();
      gain.gain.setValueAtTime(vol, t);
      gain.gain.exponentialRampToValueAtTime(0.0001, t + dur);
      src.connect(band);
      band.connect(gain);
      gain.connect(master);
      src.start(t);
      src.stop(t + dur + 0.02);
    } catch {}
  }

  const sfx = {
    // Crisp tactile pop: noise click + a fast pitch-drop body.
    tap() {
      hiss({ dur: 0.025, vol: 0.09, freq: 4200, q: 1.2 });
      tone({ freq: 420, to: 180, type: "sine", dur: 0.07, vol: 0.12, attack: 0.002 });
    },
    // X: bright glassy bell (fundamental + inharmonic partial + shimmer).
    x() {
      sfx.tap();
      tone({ freq: 988, to: 1318, type: "triangle", dur: 0.16, vol: 0.12 });
      tone({ freq: 2637, type: "sine", at: 0.01, dur: 0.12, vol: 0.035 });
      tone({ freq: 3950, type: "sine", at: 0.02, dur: 0.07, vol: 0.015 });
    },
    // O: rounder, lower chime with a soft sub.
    o() {
      sfx.tap();
      tone({ freq: 587, to: 784, type: "triangle", dur: 0.2, vol: 0.13 });
      tone({ freq: 1175, type: "sine", at: 0.015, dur: 0.14, vol: 0.04 });
      tone({ freq: 196, type: "sine", dur: 0.12, vol: 0.06, filter: 600 });
    },
    // Oldest Infinity mark disappearing: a soft reverse swish.
    vanish() {
      hiss({ dur: 0.18, vol: 0.05, freq: 1800, q: 0.6 });
      tone({ freq: 660, to: 330, type: "sine", dur: 0.18, vol: 0.05 });
    },
    ui() {
      tone({ freq: 740, type: "sine", dur: 0.06, vol: 0.06 });
      hiss({ dur: 0.015, vol: 0.03, freq: 5000 });
    },
    // Final-5-seconds heartbeat: lub-dub thump, tighter and brighter at the end.
    heartbeat(second) {
      const urgent = second <= 2;
      tone({ freq: 70, to: 48, type: "sine", dur: 0.14, vol: urgent ? 0.34 : 0.26, attack: 0.004, filter: 260 });
      tone({ freq: 62, to: 44, type: "sine", at: 0.16, dur: 0.12, vol: urgent ? 0.24 : 0.17, attack: 0.004, filter: 240 });
      tone({ freq: urgent ? 1320 : 1040, type: "square", dur: 0.035, vol: 0.022, attack: 0.002, filter: 4000 });
    },
    // Victory fanfare: rising arpeggio landing on a sustained major chord.
    win() {
      [523, 659, 784, 1047].forEach((f, i) => {
        tone({ freq: f, type: "triangle", at: i * 0.075, dur: 0.22, vol: 0.11 });
        tone({ freq: f * 2, type: "sine", at: i * 0.075 + 0.01, dur: 0.14, vol: 0.025 });
      });
      [523, 659, 784, 1047, 1319].forEach(f => {
        tone({ freq: f, type: "sawtooth", at: 0.32, dur: 0.85, vol: 0.035, attack: 0.02, filter: 2600 });
        tone({ freq: f, type: "triangle", at: 0.32, dur: 0.9, vol: 0.05, attack: 0.01 });
      });
      tone({ freq: 131, type: "sine", at: 0.32, dur: 0.8, vol: 0.12, filter: 400 });
      hiss({ at: 0.32, dur: 0.4, vol: 0.05, freq: 7000, q: 0.5 });
    },
    // Speed win: whoosh riser into the fanfare chord.
    speed() {
      hiss({ dur: 0.32, vol: 0.06, freq: 2400, q: 0.4 });
      tone({ freq: 300, to: 2200, type: "sawtooth", dur: 0.28, vol: 0.04, filter: 3000 });
      [784, 1047, 1568].forEach((f, i) => tone({ freq: f, type: "triangle", at: 0.22 + i * 0.07, dur: 0.5, vol: 0.1 }));
    },
    // Soft defeat: low descending minor tones through a dark filter.
    lose() {
      [392, 311, 262].forEach((f, i) =>
        tone({ freq: f, to: f * 0.94, type: "triangle", at: i * 0.16, dur: 0.34, vol: 0.09, filter: 1400 }));
      tone({ freq: 98, type: "sine", at: 0.32, dur: 0.6, vol: 0.08, filter: 300 });
    },
    emote() {
      tone({ freq: 880, to: 1760, type: "sine", dur: 0.12, vol: 0.06 });
    },
    whoosh() {
      hiss({ dur: 0.35, vol: 0.07, freq: 1200, q: 0.5 });
      tone({ freq: 90, to: 60, type: "sine", at: 0.3, dur: 0.3, vol: 0.25, filter: 300 });
      hiss({ at: 0.3, dur: 0.12, vol: 0.12, freq: 900, q: 0.7 });
    }
  };

  // Safe haptics: feature-checked, swallowed errors, off when muted.
  // Inside Telegram the native HapticFeedback API is used instead.
  function hapticKind(pattern) {
    if (pattern === HAPTIC.win) return "success";
    if (pattern === HAPTIC.lose) return "error";
    if (pattern === HAPTIC.warn) return "warning";
    if (typeof pattern === "number") return pattern <= 6 ? "select" : "light";
    return "medium";
  }

  function haptic(pattern) {
    if (!enabled) return;
    if (window.TG && window.TG.haptic(hapticKind(pattern))) return;
    try {
      if (typeof navigator.vibrate === "function") navigator.vibrate(pattern);
    } catch {}
  }

  const HAPTIC = {
    tap: 10,
    warn: [30, 60, 30],
    tick: 6,
    win: [20, 50, 20, 50, 60],
    lose: [70, 50, 70],
    emote: 8
  };

  function setEnabled(value) {
    enabled = Boolean(value);
    store.set("xo-sound", enabled ? "on" : "off");
    if (enabled) unlock();
    else {
      try { navigator.vibrate?.(0); } catch {}
    }
  }

  window.Sound = {
    unlock,
    sfx,
    haptic,
    HAPTIC,
    setEnabled,
    get enabled() { return enabled; }
  };
})();
