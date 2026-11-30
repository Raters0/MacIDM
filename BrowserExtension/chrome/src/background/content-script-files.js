// Content-script file lists shared by the cold JIT injection
// (ensureContentScript) and the on-demand page UI injection
// (chrome-extension-spec §4/§5.5). The manifest's static groups must list the
// same bootstrap files in the same order; manifest.test.mjs locks both.

// Always-on ISOLATED-world bootstrap: discovery, candidate store, takeover
// modifiers, the i18n core (no catalog) and the page-UI loader.
export const CONTENT_BOOTSTRAP_FILES = Object.freeze([
  "src/content/takeover-modifiers.js",
  "src/shared/media-utils.js",
  "src/shared/youtube-format-utils.js",
  "src/shared/media-metadata-probe.js",
  "src/shared/sniff-governance.js",
  "src/shared/i18n.js",
  "src/content/page-ui-loader.js",
  "src/content/discovery.js",
  "src/content/content-script.js",
  "src/content/media-element-scope.js",
]);

// Site evidence caches. The manifest scopes each to its own hosts (every
// consumer already gates on the frame's own hostname); the cold JIT path
// injects them everywhere because they are inert on other hosts.
export const SITE_CONTENT_SCRIPT_FILES = Object.freeze([
  "src/shared/youtube-preview-identity.js",
  "src/shared/youtube-player-metadata.js",
  "src/shared/douyin-detail-cache.js",
  "src/shared/tiktok-detail-cache.js",
]);

// Injected into one document the first time it has a candidate to show.
export const PAGE_UI_FILES = Object.freeze([
  "src/shared/category.js",
  "src/shared/media-presentation.js",
  "src/shared/panel-ui.js",
  "src/shared/slim-scrollbar.js",
  "src/shared/title-candidates.js",
  "src/content/overlay.js",
]);

// Exactly one catalog is injected: the language the frame resolved.
export const LOCALE_FILES = Object.freeze({
  "zh-CN": "src/shared/locale-zh-cn.js",
  en: "src/shared/locale-en.js",
});
