(() => {
  "use strict";

  // Telegram Mini App + Login Widget glue. The server verifies every
  // identity; this file only forwards the raw signed data (never
  // initDataUnsafe) and keeps the returned session token in memory.

  const hinted = /tgWebApp/.test(location.hash) || /tgWebApp/.test(location.search);
  let config = { telegramEnabled: false, botUsername: null };
  let account = null;
  let session = null;
  const listeners = new Set();

  function webApp() {
    const app = window.Telegram?.WebApp;
    return app && typeof app.initData === "string" && app.initData ? app : null;
  }

  // telegram-web-app.js loads async; inside Telegram, wait for it briefly.
  function whenSdk(timeout = 4000) {
    if (window.Telegram?.WebApp || !hinted) return Promise.resolve(window.Telegram?.WebApp || null);
    return new Promise(resolve => {
      const script = document.getElementById("tgWebAppSdk");
      const done = () => resolve(window.Telegram?.WebApp || null);
      if (!script) return done();
      script.addEventListener("load", done, { once: true });
      script.addEventListener("error", done, { once: true });
      setTimeout(done, timeout);
    });
  }

  function emit() {
    for (const listener of listeners) {
      try { listener(account); } catch {}
    }
  }

  async function post(path, body) {
    const response = await fetch(path, {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body)
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok || !data.ok) throw new Error(data.error || "auth_failed");
    return data;
  }

  function accept(data) {
    account = data.telegram || null;
    session = data.session || null;
    emit();
    return data;
  }

  async function loadConfig() {
    if (location.protocol === "file:") return config;
    try {
      const response = await fetch("/auth/config", { cache: "no-store", credentials: "same-origin" });
      if (response.ok) config = await response.json();
    } catch {}
    return config;
  }

  // Browser reload with a valid HttpOnly cookie: ask who we are.
  async function loadMe() {
    if (location.protocol === "file:") return null;
    try {
      const response = await fetch("/auth/me", { cache: "no-store", credentials: "same-origin" });
      const data = await response.json();
      if (data.telegram) {
        account = data.telegram;
        emit();
      }
    } catch {}
    return account;
  }

  function authWebApp(guest) {
    const app = webApp();
    if (!app) return Promise.reject(new Error("not_mini_app"));
    return post("/auth/telegram/webapp", { initData: app.initData, ...guest }).then(accept);
  }

  function authWidget(user, guest) {
    return post("/auth/telegram/widget", { user, ...guest }).then(accept);
  }

  async function logout() {
    try { await fetch("/auth/logout", { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json" }, body: "{}" }); } catch {}
    account = null;
    session = null;
    emit();
  }

  // Official Login Widget, injected on demand into `container`.
  function mountWidget(container, onUser) {
    if (!config.telegramEnabled || !config.botUsername || webApp()) return false;
    if (container.querySelector("script, iframe")) return true;
    window.XOTelegramAuth = user => onUser(user);
    const script = document.createElement("script");
    script.async = true;
    script.src = "https://telegram.org/js/telegram-widget.js?22";
    script.setAttribute("data-telegram-login", config.botUsername);
    script.setAttribute("data-size", "large");
    script.setAttribute("data-radius", "14");
    script.setAttribute("data-userpic", "false");
    script.setAttribute("data-onauth", "XOTelegramAuth(user)");
    container.appendChild(script);
    return true;
  }

  // ---------- Mini App chrome ----------
  function supports(version) {
    const app = webApp();
    try { return Boolean(app?.isVersionAtLeast?.(version)); } catch { return false; }
  }

  function setColors(color) {
    const app = webApp();
    if (!app || !/^#[0-9a-f]{6}$/i.test(color || "")) return;
    try {
      if (supports("6.9")) {
        app.setHeaderColor(color);
        app.setBackgroundColor(color);
      }
      if (supports("7.10") && typeof app.setBottomBarColor === "function") app.setBottomBarColor(color);
    } catch {}
  }

  function haptic(kind) {
    const feedback = webApp()?.HapticFeedback;
    if (!feedback || !supports("6.1")) return false;
    try {
      if (kind === "success" || kind === "error" || kind === "warning") feedback.notificationOccurred(kind);
      else if (kind === "select") feedback.selectionChanged();
      else feedback.impactOccurred(kind || "light");
      return true;
    } catch {
      return false;
    }
  }

  function backButton(show, handler) {
    const button = webApp()?.BackButton;
    if (!button || !supports("6.1")) return;
    try {
      button.offClick(backButton.handler || (() => {}));
      if (show) {
        backButton.handler = handler;
        button.onClick(handler);
        button.show();
      } else {
        button.hide();
      }
    } catch {}
  }

  function inviteLink(code) {
    if (webApp() && config.botUsername) {
      return "https://t.me/" + config.botUsername + "?startapp=room_" + code;
    }
    const url = new URL("/", location.origin);
    url.searchParams.set("room", code);
    return url.toString();
  }

  // Inside Telegram, open the native share sheet.
  function share(link, text) {
    const app = webApp();
    if (!app) return false;
    try {
      app.openTelegramLink("https://t.me/share/url?url=" + encodeURIComponent(link) + "&text=" + encodeURIComponent(text));
      return true;
    } catch {
      return false;
    }
  }

  function boot() {
    const app = webApp();
    if (!app) return false;
    try {
      app.ready();
      app.expand();
      if (supports("7.7") && typeof app.disableVerticalSwipes === "function") app.disableVerticalSwipes();
    } catch {}
    document.documentElement.classList.add("tg-mini-app");
    return true;
  }

  window.TG = {
    whenSdk,
    boot,
    loadConfig,
    loadMe,
    authWebApp,
    authWidget,
    logout,
    mountWidget,
    setColors,
    haptic,
    backButton,
    inviteLink,
    share,
    onChange(listener) { listeners.add(listener); },
    get isMiniApp() { return Boolean(webApp()); },
    get config() { return config; },
    get account() { return account; },
    get session() { return session; }
  };
})();
