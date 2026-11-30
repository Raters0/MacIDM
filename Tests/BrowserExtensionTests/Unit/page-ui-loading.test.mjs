import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

import {
  CONTENT_BOOTSTRAP_FILES,
  LOCALE_FILES,
  PAGE_UI_FILES,
} from "../../../BrowserExtension/chrome/src/background/content-script-files.js";
import {
  createPageUIInjector,
  PAGE_UI_REQUEST_TYPE,
} from "../../../BrowserExtension/chrome/src/background/page-ui-injector.js";

// On-demand page UI (chrome-extension-spec §4/§5.5): the static bootstrap only
// discovers media; the overlay bundle and exactly one locale catalog are
// injected into a document once it has a candidate to show.

const chromeRoot = new URL("../../../BrowserExtension/chrome/", import.meta.url);
const read = (path) => readFile(new URL(path, chromeRoot), "utf8");
const sources = {
  i18n: await read("src/shared/i18n.js"),
  zh: await read(LOCALE_FILES["zh-CN"]),
  en: await read(LOCALE_FILES.en),
  loader: await read("src/content/page-ui-loader.js"),
  mediaUtils: await read("src/shared/media-utils.js"),
  contentScript: await read("src/content/content-script.js"),
};
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const SENDER = Object.freeze({
  id: "macidm-extension",
  tab: { id: 7 },
  frameId: 3,
  documentId: "DOC-1",
  url: "https://example.test/watch",
});

// ---- service worker injector ----

test("injector: the overlay bundle and one locale go into the requesting document only", async () => {
  const calls = [];
  const injector = createPageUIInjector({
    executeScript: async (options) => { calls.push(options); },
    runtimeId: "macidm-extension",
  });
  const result = await injector.handleRequest({ type: PAGE_UI_REQUEST_TYPE, ui: true, locale: "en" }, SENDER);
  assert.deepEqual(result, { ok: true });
  assert.equal(calls.length, 1);
  assert.deepEqual(calls[0].target, { tabId: 7, documentIds: ["DOC-1"] });
  assert.deepEqual(calls[0].files, [LOCALE_FILES.en, ...PAGE_UI_FILES]);
  assert.ok(!calls[0].files.includes(LOCALE_FILES["zh-CN"]), "only the active catalog is injected");
  assert.equal(calls[0].files.at(-1), "src/content/overlay.js", "overlay loads after its dependencies");
});

test("injector: concurrent requests from one document share a single injection", async () => {
  let release;
  const calls = [];
  const injector = createPageUIInjector({
    executeScript: (options) => {
      calls.push(options);
      return new Promise((resolve) => { release = resolve; });
    },
    runtimeId: "macidm-extension",
  });
  const message = { type: PAGE_UI_REQUEST_TYPE, ui: true, locale: "zh-CN" };
  const first = injector.handleRequest(message, SENDER);
  const second = injector.handleRequest(message, SENDER);
  await delay(0);
  assert.equal(calls.length, 1);
  release();
  assert.deepEqual(await first, { ok: true });
  assert.deepEqual(await second, { ok: true });
  // A later locale-only request (language switch) is a separate injection.
  const third = injector.handleRequest({ type: PAGE_UI_REQUEST_TYPE, ui: false, locale: "en" }, SENDER);
  await delay(0);
  release();
  assert.deepEqual(await third, { ok: true });
  assert.deepEqual(calls[1].files, [LOCALE_FILES.en]);
});

test("injector: refuses foreign senders, non-page frames and unknown locales", async () => {
  const calls = [];
  const injector = createPageUIInjector({
    executeScript: async (options) => { calls.push(options); },
    runtimeId: "macidm-extension",
  });
  const ask = (message, sender) => injector.handleRequest({ type: PAGE_UI_REQUEST_TYPE, ...message }, sender);
  assert.equal((await ask({ ui: true }, { ...SENDER, id: "other" })).ok, false);
  assert.equal((await ask({ ui: true }, { ...SENDER, tab: undefined })).ok, false);
  assert.equal((await ask({ ui: true }, { ...SENDER, url: "chrome://settings" })).ok, false);
  assert.equal((await ask({ ui: true, locale: "fr" }, SENDER)).ok, false);
  assert.equal((await ask({ ui: true, locale: "__proto__" }, SENDER)).ok, false);
  assert.equal((await ask({ ui: true, locale: "../../evil.js" }, SENDER)).ok, false);
  assert.equal(calls.length, 0);
  // Without a documentId the frame id still scopes the injection.
  await ask({ ui: true, locale: null }, { ...SENDER, documentId: undefined });
  assert.deepEqual(calls[0].target, { tabId: 7, frameIds: [3] });
  assert.deepEqual(calls[0].files, [...PAGE_UI_FILES]);
});

test("injector: a failed injection reports failure instead of throwing", async () => {
  const injector = createPageUIInjector({
    executeScript: async () => { throw new Error("Frame with ID 3 was removed."); },
    runtimeId: "macidm-extension",
  });
  assert.deepEqual(
    await injector.handleRequest({ type: PAGE_UI_REQUEST_TYPE, ui: true, locale: "en" }, SENDER),
    { ok: false, reason: "inject" },
  );
});

test("bootstrap list carries no UI or locale file", () => {
  for (const file of [...PAGE_UI_FILES, ...Object.values(LOCALE_FILES)]) {
    assert.ok(!CONTENT_BOOTSTRAP_FILES.includes(file), `${file} must be on demand`);
  }
  assert.ok(CONTENT_BOOTSTRAP_FILES.indexOf("src/shared/i18n.js") < CONTENT_BOOTSTRAP_FILES.indexOf("src/content/page-ui-loader.js"));
  assert.ok(CONTENT_BOOTSTRAP_FILES.indexOf("src/content/page-ui-loader.js") < CONTENT_BOOTSTRAP_FILES.indexOf("src/content/content-script.js"));
});

// ---- content-side harness ----

function createPage({ language = "en", respond, alive = true, pageURL = "https://example.test/watch" } = {}) {
  const sent = [];
  const synced = [];
  const pageListeners = new Map();
  let messageListener = null;
  const context = {
    location: { href: pageURL, hostname: new URL(pageURL).hostname },
    URL,
    URLSearchParams,
    navigator: { language: "zh-CN", languages: ["zh-CN"] },
    document: {
      title: "fixture title",
      querySelector: () => null,
      querySelectorAll: () => [],
      documentElement: {},
      addEventListener() {},
    },
    performance: { getEntriesByType: () => [] },
    MutationObserver: class { observe() {} disconnect() {} },
    setTimeout: (fn, ms) => setTimeout(fn, ms),
    clearTimeout: (handle) => clearTimeout(handle),
    setInterval: () => 0,
    clearInterval() {},
    addEventListener(type, fn) {
      if (!pageListeners.has(type)) pageListeners.set(type, []);
      pageListeners.get(type).push(fn);
    },
    postMessage() {},
  };
  const injectLocale = (locale) => {
    if (locale) vm.runInContext(locale === "en" ? sources.en : sources.zh, context);
  };
  const installOverlay = () => {
    context.MacIDMOverlay = { syncCandidates: (snapshot) => synced.push(snapshot) };
  };
  context.chrome = {
    runtime: {
      id: alive ? "macidm-extension" : undefined,
      onMessage: { addListener: (listener) => { messageListener = listener; } },
      sendMessage(message) {
        sent.push(message);
        if (message?.type !== PAGE_UI_REQUEST_TYPE) return Promise.resolve(undefined);
        return (respond ?? (async (request) => {
          await delay(5);
          injectLocale(request.locale);
          if (request.ui) installOverlay();
          return { ok: true };
        }))(message, { injectLocale, installOverlay });
      },
    },
    storage: {
      local: {
        get: async () => ({ settings: { language } }),
        set: async (entries) => { language = entries?.settings?.language ?? language; },
      },
      onChanged: { addListener() {} },
    },
  };
  context.window = context;
  vm.createContext(context);
  return {
    context,
    sent,
    synced,
    injections: () => sent.filter((message) => message?.type === PAGE_UI_REQUEST_TYPE),
    updates: () => sent.filter((message) => message?.type === "media.candidatesUpdated"),
    dispatchPage(type, event) {
      for (const fn of pageListeners.get(type) ?? []) fn(event);
    },
    loadBootstrap() {
      vm.runInContext(sources.i18n, context);
      vm.runInContext(sources.loader, context);
      vm.runInContext(sources.mediaUtils, context);
      vm.runInContext(sources.contentScript, context);
    },
    ask(message) {
      return new Promise((resolve) => {
        messageListener(message, {}, resolve);
      });
    },
  };
}

test("loader: concurrent ensure() calls send one request naming only the resolved locale", async () => {
  const page = createPage({ language: "en" });
  vm.runInContext(sources.i18n, page.context);
  vm.runInContext(sources.loader, page.context);
  const loader = page.context.MacIDMPageUILoader;
  const [first, second] = await Promise.all([loader.ensure(), loader.ensure()]);
  assert.equal(first, true);
  assert.equal(second, true);
  assert.equal(page.injections().length, 1);
  assert.deepEqual({ ...page.injections()[0] }, { type: PAGE_UI_REQUEST_TYPE, ui: true, locale: "en" });
  assert.equal(loader.state(), "ready");
  assert.equal(page.context.MacIDMI18n.hasLocale("en"), true);
  assert.equal(page.context.MacIDMI18n.hasLocale("zh-CN"), false, "the inactive catalog is never loaded");
  assert.equal(page.context.MacIDMI18n.t("media.msePlayer"), "MSE player (waiting for the stream URL)");
  // Once ready, further calls do not ask again.
  assert.equal(await loader.ensure(), true);
  assert.equal(page.injections().length, 1);
});

test("loader: the system language selects the zh-CN catalog alone", async () => {
  const page = createPage({ language: "system" });
  vm.runInContext(sources.i18n, page.context);
  vm.runInContext(sources.loader, page.context);
  await page.context.MacIDMPageUILoader.ensure();
  assert.equal(page.injections()[0].locale, "zh-CN");
  assert.equal(page.context.MacIDMI18n.hasLocale("en"), false);
});

test("loader: failures retry within a bounded budget; an orphaned context never asks", async () => {
  const page = createPage({ respond: async () => ({ ok: false }) });
  vm.runInContext(sources.i18n, page.context);
  vm.runInContext(sources.loader, page.context);
  const loader = page.context.MacIDMPageUILoader;
  assert.equal(await loader.ensure(), false);
  assert.equal(loader.state(), "idle");
  await loader.ensure();
  await loader.ensure();
  assert.equal(loader.state(), "unavailable");
  assert.equal(await loader.ensure(), false);
  assert.equal(page.injections().length, 3);

  const orphan = createPage({ alive: false });
  vm.runInContext(sources.i18n, orphan.context);
  vm.runInContext(sources.loader, orphan.context);
  assert.equal(await orphan.context.MacIDMPageUILoader.ensure(), false);
  assert.equal(orphan.context.MacIDMPageUILoader.state(), "unavailable");
  assert.equal(orphan.injections().length, 0);
});

test("loader: a request frozen by bfcache is discarded and retried after restore", async () => {
  let calls = 0;
  const page = createPage({
    respond: (request, helpers) => {
      calls += 1;
      // The first request never answers (port closed while frozen).
      if (calls === 1) return new Promise(() => {});
      helpers.injectLocale(request.locale);
      if (request.ui) helpers.installOverlay();
      return Promise.resolve({ ok: true });
    },
  });
  vm.runInContext(sources.i18n, page.context);
  vm.runInContext(sources.loader, page.context);
  const loader = page.context.MacIDMPageUILoader;
  loader.ensure();
  await delay(10);
  assert.equal(loader.state(), "loading");
  page.dispatchPage("pageshow", { persisted: true });
  assert.equal(loader.state(), "idle");
  assert.equal(await loader.ensure(), true);
  assert.equal(page.injections().length, 2);
});

test("loader: a language switch after the UI is up loads the new catalog without raw keys", async () => {
  const page = createPage({ language: "zh-CN" });
  vm.runInContext(sources.i18n, page.context);
  vm.runInContext(sources.loader, page.context);
  const { MacIDMI18n: i18n, MacIDMPageUILoader: loader } = page.context;
  await loader.ensure();
  const observed = [];
  i18n.onChange((language) => observed.push([language, i18n.t("media.msePlayer")]));
  await i18n.setLanguage("en").catch(() => {});
  // Until the English catalog arrives the Chinese copy stays in effect.
  assert.equal(i18n.currentLanguage(), "zh-CN");
  assert.equal(i18n.t("media.msePlayer"), "MSE 播放器（等待流地址）");
  await delay(30);
  assert.equal(i18n.currentLanguage(), "en");
  assert.deepEqual(observed, [["en", "MSE player (waiting for the stream URL)"]]);
  const requests = page.injections();
  assert.equal(requests.length, 2);
  assert.deepEqual({ ...requests[1] }, { type: PAGE_UI_REQUEST_TYPE, ui: false, locale: "en" });
});

test("content script: a frame without candidates never requests the page UI", async () => {
  const page = createPage();
  page.loadBootstrap();
  await delay(400);
  assert.equal(page.injections().length, 0);
  assert.equal(page.context.MacIDMOverlay, undefined);
  const reply = await page.ask({ type: "macidm.getMediaCandidates" });
  assert.equal(reply.candidates.length, 0);
  assert.equal(page.injections().length, 0);
});

test("content script: the first candidate injects the UI once and publishes localized rows", async () => {
  const page = createPage({ language: "en" });
  page.loadBootstrap();
  await delay(200);
  const reply = await page.ask({
    type: "macidm.addMediaCandidate",
    candidate: { url: "mse:https://example.test/watch", mime: "video/mp4" },
  });
  // The reply waited for the catalog instead of carrying a raw key.
  const mse = reply.candidates.find((candidate) => candidate.displayURL === "mse:");
  assert.ok(mse, "the MSE row is published");
  assert.equal(mse.displayName, "MSE player (waiting for the stream URL)");
  await page.ask({
    type: "macidm.addMediaCandidate",
    candidate: { url: "https://cdn.example.test/movie.mp4", mime: "video/mp4" },
  });
  await delay(400);
  assert.equal(page.injections().length, 1, "UI injection is requested once per document");
  assert.equal(page.injections()[0].locale, "en");
  const updates = page.updates();
  assert.ok(updates.length > 0);
  for (const update of updates) {
    assert.ok(!JSON.stringify(update).includes("media.msePlayer"), "no publication carries a raw message key");
  }
  assert.ok(page.synced.length > 0, "the injected overlay receives the snapshot");
  assert.equal(page.synced.at(-1).candidates.length, updates.at(-1).candidates.length);
});

test("content script: an unanswered injection still publishes after the bounded wait", async () => {
  const page = createPage({ respond: () => new Promise(() => {}) });
  page.loadBootstrap();
  await delay(150);
  page.ask({
    type: "macidm.addMediaCandidate",
    candidate: { url: "https://cdn.example.test/movie.mp4", mime: "video/mp4" },
  });
  await delay(600);
  const nonEmpty = () => page.updates().filter((update) => update.candidates.length > 0);
  assert.equal(nonEmpty().length, 0, "held while the UI loads");
  await delay(1_400);
  assert.ok(nonEmpty().length > 0, "published once the bound elapsed");
  assert.equal(page.injections().length, 1);
});
