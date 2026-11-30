// On-demand page UI loader (chrome-extension-spec §4, §5.5).
//
// The static content-script bootstrap only discovers media. The floating
// overlay, its presentation helpers and the active locale catalog are
// injected by the service worker into this exact document the first time the
// frame has a media candidate to show, so frames that never show MacIDM UI
// (most iframes, pages without media) never parse them.
//
// Guards:
// - once per document: one request is in flight at a time and every caller
//   shares it; after success the overlay's own install guard and the
//   service worker's per-document de-duplication keep re-execution inert;
// - races: each attempt carries a generation; a bfcache restore or a
//   superseded attempt invalidates late completions instead of applying them;
// - bounded retries: a refused or failed injection returns to "idle" and may
//   be retried by the next candidate publication, at most MAX_ATTEMPTS times
//   per document; an invalidated extension context (orphaned script after an
//   extension reload) is terminal and never retried.
(function installPageUILoader(global) {
  if (global.MacIDMPageUILoader) return;

  const REQUEST_TYPE = "macidm.injectPageUI";
  const MAX_ATTEMPTS = 3;

  let state = "idle"; // idle | loading | ready | unavailable
  let generation = 0;
  let attempts = 0;
  let inflight = null;
  let initPromise = null;
  const settledListeners = new Set();

  function i18n() {
    return global.MacIDMI18n;
  }

  function overlayInstalled() {
    return Boolean(global.MacIDMOverlay);
  }

  function missingLocale() {
    try {
      return i18n()?.missingLocale?.() ?? null;
    } catch {
      return null;
    }
  }

  function contextAlive() {
    try {
      return Boolean(global.chrome?.runtime?.id);
    } catch {
      return false;
    }
  }

  function isSettled() {
    return state === "ready" || state === "unavailable";
  }

  function notifySettled() {
    for (const listener of [...settledListeners]) {
      try {
        listener(state);
      } catch {
        // A failing subscriber must not block the others.
      }
    }
  }

  function initializeI18n() {
    const core = i18n();
    const initialize = core?.initOnce ?? core?.init;
    initPromise ??= Promise.resolve()
      .then(() => initialize?.())
      .catch(() => {});
    return initPromise;
  }

  async function attempt(token) {
    await initializeI18n();
    if (token !== generation) return;
    const ui = !overlayInstalled();
    const locale = missingLocale();
    if (ui || locale) {
      const response = await global.chrome.runtime.sendMessage({ type: REQUEST_TYPE, ui, locale });
      if (response?.ok !== true) throw new Error("page UI injection refused");
    }
    if (token !== generation) return;
    if (!overlayInstalled()) {
      // Injection reported success but the overlay did not install (for
      // example an orphaned guard from a previous extension instance).
      state = "unavailable";
      return;
    }
    // The language may have changed while the request was in flight; the
    // next ensure() requests the new catalog.
    state = missingLocale() ? "idle" : "ready";
    // The retry budget covers consecutive failures, not later language
    // switches that load another catalog.
    if (state === "ready") attempts = 0;
  }

  function ensure() {
    if (state === "unavailable") return Promise.resolve(false);
    if (state === "ready" && overlayInstalled() && !missingLocale()) return Promise.resolve(true);
    if (inflight) return inflight;
    if (!contextAlive() || attempts >= MAX_ATTEMPTS) {
      state = "unavailable";
      notifySettled();
      return Promise.resolve(false);
    }
    attempts += 1;
    generation += 1;
    const token = generation;
    state = "loading";
    const current = attempt(token)
      .catch(() => {
        if (token !== generation) return;
        state = !contextAlive() || attempts >= MAX_ATTEMPTS ? "unavailable" : "idle";
      })
      .then(() => {
        if (token !== generation) return false;
        inflight = null;
        notifySettled();
        return state === "ready";
      });
    inflight = current;
    return current;
  }

  // A language switch after the UI is up needs the new catalog; before any
  // candidate exists nothing is loaded and ensure() picks it up later.
  try {
    i18n()?.setLocaleLoader?.(() => {
      if (state === "ready" || state === "loading") {
        if (state === "ready") state = "idle";
        Promise.resolve().then(ensure);
      }
    });
  } catch {
    // i18n unavailable: the UI renders raw keys, as before.
  }

  // bfcache: a request in flight when the page was frozen never answers.
  // Invalidate it and allow a fresh attempt budget after restore.
  global.addEventListener?.("pageshow", (event) => {
    if (!event?.persisted) return;
    attempts = 0;
    if (state === "loading") {
      generation += 1;
      inflight = null;
      state = "idle";
      notifySettled();
    } else if (state === "unavailable" && contextAlive() && !overlayInstalled()) {
      state = "idle";
    }
  });

  global.MacIDMPageUILoader = Object.freeze({
    ensure,
    isSettled,
    state: () => state,
    onSettled(listener) {
      settledListeners.add(listener);
      return () => settledListeners.delete(listener);
    },
  });
})(globalThis);
