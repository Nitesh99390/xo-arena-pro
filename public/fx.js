(() => {
  "use strict";

  // One canvas, one requestAnimationFrame loop that exists only while
  // particles are alive: zero idle repaints. Sparks and confetti share it.
  const canvas = document.getElementById("confetti");
  const ctx = canvas ? canvas.getContext("2d") : null;
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  const MAX_PARTICLES = 260;
  const sparks = [];
  const confetti = [];
  let frame = 0;
  let last = 0;
  let width = 0;
  let height = 0;
  let ratio = 1;
  let dirty = false;

  function resize() {
    if (!ctx) return;
    // Budget phones: cap the backing store at 2x.
    ratio = Math.min(window.devicePixelRatio || 1, 2);
    width = innerWidth;
    height = innerHeight;
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
  }

  window.addEventListener("resize", () => {
    if (frame) resize();
    else width = 0; // resize lazily on the next burst
  }, { passive: true });

  function ensureCanvas() {
    if (!width || width !== innerWidth || height !== innerHeight) resize();
  }

  function startLoop() {
    if (frame) return;
    last = performance.now();
    frame = requestAnimationFrame(tick);
  }

  function clear() {
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, canvas.width, canvas.height);
  }

  function tick(now) {
    const dt = Math.min((now - last) / 1000, 1 / 30);
    last = now;
    clear();

    // Sparks: short additive streaks.
    if (sparks.length) {
      ctx.globalCompositeOperation = "lighter";
      ctx.lineCap = "round";
      for (let i = sparks.length - 1; i >= 0; i--) {
        const p = sparks[i];
        p.life -= dt;
        if (p.life <= 0) {
          sparks[i] = sparks[sparks.length - 1];
          sparks.pop();
          continue;
        }
        p.vx *= 0.9;
        p.vy = p.vy * 0.9 + 260 * dt;
        p.x += p.vx * dt;
        p.y += p.vy * dt;
        const k = p.life / p.max;
        ctx.globalAlpha = k;
        ctx.strokeStyle = p.color;
        ctx.lineWidth = p.size * ratio * (0.5 + k * 0.5);
        ctx.beginPath();
        ctx.moveTo(p.x * ratio, p.y * ratio);
        ctx.lineTo((p.x - p.vx * 0.035) * ratio, (p.y - p.vy * 0.035) * ratio);
        ctx.stroke();
      }
      ctx.globalCompositeOperation = "source-over";
    }

    // Confetti: tumbling paper strips.
    for (let i = confetti.length - 1; i >= 0; i--) {
      const p = confetti[i];
      p.life -= dt;
      if (p.life <= 0 || p.y > height + 40) {
        confetti[i] = confetti[confetti.length - 1];
        confetti.pop();
        continue;
      }
      p.vx *= 0.985;
      p.vy = p.vy * 0.985 + 900 * dt;
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.a += p.spin * dt;
      p.flip += 9 * dt;
      const c = Math.cos(p.a) * ratio;
      const s = Math.sin(p.a) * ratio;
      const sy = Math.cos(p.flip);
      ctx.globalAlpha = Math.min(1, p.life * 2.2);
      ctx.setTransform(c, s, -s * sy, c * sy, p.x * ratio, p.y * ratio);
      ctx.fillStyle = p.color;
      ctx.fillRect(-p.w / 2, -p.h / 2, p.w, p.h);
    }
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalAlpha = 1;

    if (sparks.length || confetti.length) {
      dirty = true;
      frame = requestAnimationFrame(tick);
    } else {
      // Final clear, then the loop stops completely.
      clear();
      dirty = false;
      frame = 0;
    }
  }

  // Micro-spark burst at a viewport point (a tapped cell, a placed mark).
  function spark(x, y, colors, count = 14) {
    if (!ctx || reducedMotion) return;
    ensureCanvas();
    const room = MAX_PARTICLES - sparks.length - confetti.length;
    const n = Math.min(count, Math.max(0, room));
    for (let i = 0; i < n; i++) {
      const angle = Math.random() * Math.PI * 2;
      const speed = 220 + Math.random() * 420;
      const life = 0.22 + Math.random() * 0.22;
      sparks.push({
        x, y,
        vx: Math.cos(angle) * speed,
        vy: Math.sin(angle) * speed - 60,
        life, max: life,
        size: 1.6 + Math.random() * 2.2,
        color: colors[i % colors.length]
      });
    }
    startLoop();
  }

  function sparkAt(element, colors, count) {
    if (!element) return;
    const box = element.getBoundingClientRect();
    spark(box.left + box.width / 2, box.top + box.height / 2, colors, count);
  }

  function celebrate(element, colors) {
    if (!ctx || reducedMotion) return;
    ensureCanvas();
    const box = element ? element.getBoundingClientRect() : { left: 0, top: 0, width: width, height: height };
    const ox = box.left + box.width / 2;
    const oy = box.top + box.height * 0.45;
    const room = MAX_PARTICLES - sparks.length - confetti.length;
    const n = Math.min(90, Math.max(0, room));
    for (let i = 0; i < n; i++) {
      const angle = -Math.PI / 2 + (Math.random() - 0.5) * 2.2;
      const speed = 380 + Math.random() * 520;
      confetti.push({
        x: ox, y: oy,
        vx: Math.cos(angle) * speed,
        vy: Math.sin(angle) * speed,
        w: 6 + Math.random() * 6,
        h: 3 + Math.random() * 4,
        a: Math.random() * 6.28,
        spin: (Math.random() - 0.5) * 14,
        flip: Math.random() * 6.28,
        life: 2.1 + Math.random() * 0.4,
        color: colors[i % colors.length]
      });
    }
    startLoop();
  }

  function stop() {
    sparks.length = 0;
    confetti.length = 0;
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    if (ctx && dirty) clear();
    dirty = false;
  }

  window.FX = { spark, sparkAt, celebrate, stop, isRunning: () => frame !== 0 };
})();
