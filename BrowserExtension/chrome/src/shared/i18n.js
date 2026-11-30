// MacIDM extension i18n core. Loaded as a classic script (content scripts,
// popup, download-all pages) and also imported as a module by the service
// worker — it has no `export` statements, so it executes identically in both
// modes and installs `globalThis.MacIDMI18n`.
//
// Load-order invariant: this file must load before locale catalogs
// (locale-zh-cn.js / locale-en.js), which must load before any consumer.
// The page <script> order and the service-worker import order enforce this.
// Tests must import i18n-access.js before importing modules that translate.
//
// Content scripts are the exception (chrome-extension-spec §4): the static
// bootstrap loads only this core, and the page-UI loader injects just the
// active catalog once a frame has media candidates. A context may therefore
// hold a subset of the catalogs: a supported language without a registered
// catalog is "pending" — the loader hook is asked for it and the current
// language stays in effect until registerLocale delivers it, so a language
// switch never flashes raw keys.
//
// Adding a language: create `locale-<id>.js`, register it below in
// SUPPORTED_LANGUAGES, and wire it into LOCALE_FILES in
// background/content-script-files.js + popup.html + download-all.html +
// i18n-access.js. No other call sites change:
// system-language matching derives from the registered ids, and the
// parity test picks up the new catalog automatically.
(function installMacIDMI18n(global) {
  if (global.MacIDMI18n) return;

  // Single registration point for every supported language. Labels are
  // intentionally not translated — each language is shown in its own name.
  const SUPPORTED_LANGUAGES = Object.freeze([
    Object.freeze({ id: "zh-CN", label: "简体中文" }),
    Object.freeze({ id: "en", label: "English" }),
  ]);
  const DEFAULT_LANGUAGE = "zh-CN";
  const SYSTEM = "system";
  // Mirrors STORAGE_SETTINGS_KEY in constants.js; classic scripts cannot
  // import ES modules, so the key is duplicated deliberately here.
  const STORAGE_SETTINGS_KEY = "settings";

  const locales = new Map();
  const listeners = new Set();
  let languageChoice = SYSTEM; // persisted user choice ("system" or locale id)
  let currentLanguage = DEFAULT_LANGUAGE;
  // Language the persisted choice resolves to; differs from currentLanguage
  // only while its catalog is still being loaded (content scripts).
  let desiredLanguage = DEFAULT_LANGUAGE;
  let localeLoader = null;
  let initPromise = null;

  // Locales that registered before the core was installed (defensive; load
  // order normally prevents this).
  for (const [id, messages] of global.MacIDMPendingLocales ?? []) {
    locales.set(id, messages);
  }
  delete global.MacIDMPendingLocales;

  function registerLocale(id, messages) {
    if (!id || !messages || typeof messages !== "object") return;
    locales.set(id, Object.freeze({ ...messages }));
    // A catalog requested by applyChoice (or the first catalog of the current
    // language) arrived: switch to it and let consumers re-render.
    if (id === desiredLanguage && id !== currentLanguage) {
      currentLanguage = id;
      notify();
    } else if (id === currentLanguage) {
      notify();
    }
  }

  function isSupported(id) {
    return SUPPORTED_LANGUAGES.some((entry) => entry.id === id);
  }

  function requestLocale(id) {
    if (typeof localeLoader !== "function") return;
    try {
      localeLoader(id);
    } catch {
      // A failing loader leaves the current language in effect.
    }
  }

  // Data-driven from SUPPORTED_LANGUAGES so a newly registered language
  // participates without editing this function. Exact tag match wins;
  // otherwise the primary subtag prefix matches ("zh-Hant" -> "zh-CN",
  // "en-GB" -> "en").
  function matchSupported(tag) {
    const normalized = String(tag ?? "").toLowerCase().replace("_", "-");
    if (!normalized) return null;
    for (const { id } of SUPPORTED_LANGUAGES) {
      if (normalized === id.toLowerCase()) return id;
    }
    for (const { id } of SUPPORTED_LANGUAGES) {
      const prefix = id.toLowerCase().split("-")[0];
      if (normalized === prefix || normalized.startsWith(prefix + "-")) return id;
    }
    return null;
  }

  function browserLanguage() {
    const candidates = [
      global.navigator?.language,
      ...(Array.isArray(global.navigator?.languages) ? global.navigator.languages : []),
    ];
    for (const candidate of candidates) {
      const matched = matchSupported(candidate);
      if (matched) return matched;
    }
    return null;
  }

  function resolveLanguage() {
    if (languageChoice !== SYSTEM && isSupported(languageChoice)) return languageChoice;
    return browserLanguage() ?? DEFAULT_LANGUAGE;
  }

  // Synchronous lookup: current language → default language → key. The
  // zh-CN catalog is the source of truth, so a missing translation still
  // shows readable copy instead of a raw key.
  function t(key, params) {
    // A "<key>.one" entry, when present, is the singular form for count 1
    // ("1 resource", not "1 resources").
    const lookup = (name) =>
      locales.get(currentLanguage)?.[name] ?? locales.get(DEFAULT_LANGUAGE)?.[name];
    const template = (params?.count === 1 ? lookup(`${key}.one`) : undefined) ?? lookup(key);
    if (template == null) return key;
    if (!params) return template;
    return template.replace(/\{(\w+)\}/gu, (token, name) =>
      name in params ? String(params[name]) : token,
    );
  }

  function notify() {
    for (const listener of [...listeners]) {
      try {
        listener(currentLanguage);
      } catch {
        // A failing listener must not break other subscribers.
      }
    }
  }

  function applyChoice(choice) {
    const next = choice === SYSTEM || isSupported(choice) ? choice : SYSTEM;
    languageChoice = next;
    const resolved = resolveLanguage();
    desiredLanguage = resolved;
    if (!locales.has(resolved)) {
      requestLocale(resolved);
      // Keep a usable catalog until the requested one registers.
      if (locales.has(currentLanguage)) return;
    }
    if (resolved !== currentLanguage) {
      currentLanguage = resolved;
      notify();
    }
  }

  function storageAvailable() {
    try {
      return typeof chrome !== "undefined" && !!chrome.storage?.local;
    } catch {
      return false;
    }
  }

  async function init() {
    if (!storageAvailable()) {
      applyChoice(languageChoice);
      return;
    }
    try {
      const stored = await chrome.storage.local.get(STORAGE_SETTINGS_KEY);
      const choice = stored?.[STORAGE_SETTINGS_KEY]?.language;
      applyChoice(typeof choice === "string" ? choice : SYSTEM);
    } catch {
      applyChoice(SYSTEM);
    }
    try {
      chrome.storage.onChanged?.addListener((changes, area) => {
        if (area !== "local") return;
        const next = changes?.[STORAGE_SETTINGS_KEY]?.newValue?.language;
        if (typeof next !== "string") return;
        applyChoice(next);
      });
    } catch {
      // Extension context invalidated; nothing to observe.
    }
  }

  // Content scripts share one i18n instance between the bootstrap and the
  // injected overlay: initialize (storage read + change listener) only once.
  function initOnce() {
    initPromise ??= init();
    return initPromise;
  }

  // choice: "system" or a supported locale id. Persists to storage.local
  // (shared settings object) and applies immediately in this context; other
  // contexts pick the change up via the storage.onChanged listener.
  async function setLanguage(choice) {
    if (choice !== SYSTEM && !isSupported(choice)) {
      throw new Error(`Unsupported language: ${choice}`);
    }
    if (storageAvailable()) {
      const stored = await chrome.storage.local.get(STORAGE_SETTINGS_KEY);
      const settings = { ...(stored?.[STORAGE_SETTINGS_KEY] ?? {}) };
      settings.language = choice;
      await chrome.storage.local.set({ [STORAGE_SETTINGS_KEY]: settings });
    }
    applyChoice(choice);
  }

  function onChange(listener) {
    listeners.add(listener);
    return () => listeners.delete(listener);
  }

  global.MacIDMI18n = Object.freeze({
    registerLocale,
    t,
    init,
    initOnce,
    setLanguage,
    onChange,
    currentLanguage: () => currentLanguage,
    languageChoice: () => languageChoice,
    // Supported language whose catalog this context still lacks, or null.
    missingLocale: () => (locales.has(desiredLanguage) ? null : desiredLanguage),
    hasLocale: (id) => locales.has(id),
    // Hook called with a language id whose catalog must be loaded.
    setLocaleLoader: (loader) => {
      localeLoader = typeof loader === "function" ? loader : null;
    },
    supportedLanguages: () => SUPPORTED_LANGUAGES.map((entry) => ({ ...entry })),
    // Copy of a registered catalog; used by the locale parity test.
    messagesFor: (id) => ({ ...(locales.get(id) ?? {}) }),
    SYSTEM_CHOICE: SYSTEM,
  });
})(globalThis);
