import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import test from "node:test";

import {
  CONTENT_BOOTSTRAP_FILES,
  LOCALE_FILES,
  PAGE_UI_FILES,
  SITE_CONTENT_SCRIPT_FILES,
} from "../../../BrowserExtension/chrome/src/background/content-script-files.js";

const expectedExtensionID = "obaipbnfoifafgcpekkfkapjifjgbjag";

test("manifest public key produces the fixed development extension ID", async () => {
  const manifestURL = new URL("../../../BrowserExtension/chrome/manifest.json", import.meta.url);
  const manifest = JSON.parse(await readFile(manifestURL, "utf8"));
  const digest = createHash("sha256").update(Buffer.from(manifest.key, "base64")).digest();
  const extensionID = [...digest.subarray(0, 16)]
    .flatMap((byte) => [byte >> 4, byte & 0x0f])
    .map((nibble) => String.fromCharCode("a".charCodeAt(0) + nibble))
    .join("");

  assert.equal(extensionID, expectedExtensionID);
  assert.deepEqual(manifest.optional_permissions, ["cookies"]);
  assert.deepEqual(manifest.host_permissions, ["http://*/*", "https://*/*"]);
  // The static ISOLATED bootstrap only discovers media; the overlay bundle and
  // one locale catalog are injected on demand (chrome-extension-spec §4/§5.5).
  const groups = manifest.content_scripts;
  const isolated = groups.filter((group) => !group.world);
  const generic = isolated.find((group) => group.matches.includes("https://*/*"));
  assert.ok(generic);
  assert.deepEqual(generic.matches, ["http://*/*", "https://*/*"]);
  assert.deepEqual(generic.js, [...CONTENT_BOOTSTRAP_FILES]);
  assert.equal(generic.run_at, "document_idle");
  assert.equal(generic.all_frames, true);
  const staticFiles = groups.flatMap((group) => group.js);
  for (const file of [...PAGE_UI_FILES, ...Object.values(LOCALE_FILES)]) {
    assert.ok(!staticFiles.includes(file), `${file} must not load statically`);
  }
  // Site caches load only on their own hosts, ahead of content-script.js.
  const siteGroups = isolated.filter((group) => group !== generic);
  assert.deepEqual(siteGroups.flatMap((group) => group.js).sort(), [...SITE_CONTENT_SCRIPT_FILES].sort());
  for (const group of siteGroups) {
    assert.ok(groups.indexOf(group) < groups.indexOf(generic), "site caches precede the bootstrap");
    assert.equal(group.run_at, "document_idle");
    assert.equal(group.all_frames, true);
    assert.ok(group.matches.every((pattern) => /^https?:\/\/\*\.[a-z-]+\.com\/\*$/u.test(pattern)));
  }
  const hostsFor = (file) => siteGroups.find((group) => group.js.includes(file)).matches;
  assert.deepEqual(hostsFor("src/shared/douyin-detail-cache.js"), ["http://*.douyin.com/*", "https://*.douyin.com/*"]);
  assert.deepEqual(hostsFor("src/shared/tiktok-detail-cache.js"), ["http://*.tiktok.com/*", "https://*.tiktok.com/*"]);
  assert.deepEqual(hostsFor("src/shared/youtube-preview-identity.js"), [
    "http://*.youtube.com/*",
    "https://*.youtube.com/*",
    "http://*.youtube-nocookie.com/*",
    "https://*.youtube-nocookie.com/*",
  ]);
  // Nothing the old single group shipped was dropped: every file is static,
  // site-scoped or on demand.
  for (const file of [
    "src/shared/media-presentation.js", "src/shared/category.js", "src/shared/panel-ui.js",
    "src/shared/slim-scrollbar.js", "src/shared/title-candidates.js", "src/content/overlay.js",
    "src/shared/locale-zh-cn.js", "src/shared/locale-en.js",
  ]) {
    assert.ok(staticFiles.includes(file) || PAGE_UI_FILES.includes(file) || Object.values(LOCALE_FILES).includes(file), file);
  }
  const main = groups.find((group) => group.world === "MAIN" && group.run_at === "document_start");
  assert.deepEqual(main.matches, ["http://*/*", "https://*/*"]);
  assert.deepEqual(main.js, [
    "src/content/media-source-observer.js",
    "src/content/fetch-interceptor.js",
  ]);
  assert.equal(main.all_frames, true);
  assert.ok(manifest.permissions.includes("scripting"), "on-demand injection needs chrome.scripting");
  assert.equal("optional_host_permissions" in manifest, false);
  assert.equal(manifest.permissions.includes("webRequestBlocking"), false);
});

test("HLS preview ships its pinned library and license", async () => {
  const root = new URL('../../../BrowserExtension/chrome/lib/', import.meta.url);
  const data = await readFile(new URL('hls.light.min.js', root));
  const [hash,version] = (await readFile(new URL('hls.light.min.js.integrity',root),'utf8')).trim().split('\n');
  assert.equal(createHash('sha256').update(data).digest('hex'),hash);
  assert.equal(version,'1.5.13');
  assert.match(await readFile(new URL('hls.LICENSE',root),'utf8'),/Copyright/);
  const {createContext,runInContext} = await import('node:vm');
  const context=createContext({});context.self=context;
  runInContext(data.toString(),context);
  assert.equal(typeof context.Hls,'function');
});
