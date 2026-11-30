import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

const source = await readFile(
  new URL("../../../BrowserExtension/chrome/src/shared/category.js", import.meta.url),
  "utf8",
);
const context = vm.createContext({ URL });
context.globalThis = context;
vm.runInContext(source, context);
const category = context.MacIDMCategory;

test("extensions map onto the same seven categories as the App", () => {
  const cases = [
    ["backup.zip", "archive"],
    ["release.tar.gz", "archive"],
    ["archive.tgz", "archive"],
    ["paper.pdf", "document"],
    ["notes.md", "document"],
    ["book.epub", "document"],
    ["photo.webp", "image"],
    ["shot.bmp", "image"],
    ["song.flac", "audio"],
    ["voice.opus", "audio"],
    ["movie.mkv", "video"],
    ["clip.flv", "video"],
    ["installer.dmg", "application"],
    ["app.apk", "application"],
    ["tool.msi", "application"],
    ["disk.iso", "application"],
    ["Obsidian-1.14.16.AppImage", "application"],
    ["editor.flatpak", "application"],
    ["tool.snap", "application"],
    ["mystery.bin", "other"],
    ["no-extension", "other"],
  ];
  for (const [filename, expected] of cases) {
    assert.equal(category.categoryFor(filename), expected, filename);
  }
});

test("broadened market formats classify the same way as the App", () => {
  const cases = [
    ["rootfs.tar.zst", "archive"],
    ["image.wim", "archive"],
    ["简历.pages", "document"],
    ["book.azw3", "document"],
    ["scan.djvu", "document"],
    ["config.yaml", "document"],
    ["photo.cr2", "image"],
    ["shot.avif", "image"],
    ["design.psd", "image"],
    ["track.ape", "audio"],
    ["book.m4b", "audio"],
    ["segment.ts", "video"],
    ["cam.m2ts", "video"],
    ["movie.rmvb", "video"],
    ["app.aab", "application"],
    ["signed.ipa", "application"],
    ["modern.msix", "application"],
    ["extension.crx", "application"],
    ["install.sh", "other"],
    ["run.bat", "other"],
  ];
  for (const [filename, expected] of cases) {
    assert.equal(category.categoryFor(filename), expected, filename);
  }
});

test("URL query strings do not hide the extension", () => {
  assert.equal(
    category.categoryFor("https://cdn.example.com/files/setup.exe?token=abc&expires=9"),
    "application",
  );
  assert.equal(
    category.categoryFor("https://cdn.example.com/seg/7f3a9b21", "image/png"),
    "image",
  );
});

test("MIME decides when the extension is unrecognized or missing", () => {
  assert.equal(category.categoryFor("data", "application/zip"), "archive");
  assert.equal(category.categoryFor("stream", "video/mp2t"), "video");
  assert.equal(category.categoryFor("track", "audio/mpeg"), "audio");
  assert.equal(category.categoryFor("blob", "application/octet-stream"), "other");
  assert.equal(category.categoryFor("file", "text/csv; charset=utf-8"), "document");
});

test("streaming candidates are always video regardless of filename or MIME", () => {
  assert.equal(category.categoryForCandidate({ url: "https://x.com/master.m3u8", format: "hls" }), "video");
  assert.equal(category.categoryForCandidate({ url: "https://x.com/a.mpd", format: "dash" }), "video");
  assert.equal(
    category.categoryForCandidate({ url: "https://bilibili.com/video/BV1", siteAdapter: "bilibili" }),
    "video",
  );
});

test("direct candidates classify from filename hint first", () => {
  assert.equal(
    category.categoryForCandidate({ url: "https://x.com/blob", filenameHint: "讲义.pdf", mime: "application/pdf" }),
    "document",
  );
  assert.equal(category.categoryForCandidate(null), "other");
});

test("every category has an icon and a label key", () => {
  for (const name of category.CATEGORIES) {
    const svg = category.categoryIconSVG(name);
    assert.match(svg, /^<svg /, name);
    assert.match(svg, /<\/svg>$/u, name);
    assert.match(svg, /fill="none"/u, name);
    assert.match(svg, /stroke="currentColor"/u, name);
    assert.equal(category.categoryLabelKey(name), `common.category.${name}`);
  }
  // Unknown names fall back to the "other" bucket instead of throwing.
  assert.equal(category.categoryLabelKey("nonsense"), "common.category.other");
  assert.match(category.categoryIconSVG("nonsense"), /<svg /);
});

const readExtensionFile = (path) => readFile(
  new URL(`../../../BrowserExtension/chrome/${path}`, import.meta.url),
  "utf8",
);

function ruleBlock(css, selector) {
  const index = css.indexOf(selector);
  assert.notEqual(index, -1, `缺少选择器 ${selector}`);
  const open = css.indexOf("{", index);
  const close = css.indexOf("}", open);
  return css.slice(open + 1, close);
}

test("popup.css does not override line-stroke SVG fill with currentColor", async () => {
  const popupCss = await readExtensionFile("src/popup/popup.css");
  assert.doesNotMatch(
    ruleBlock(popupCss, ".cat-badge svg"),
    /fill:\s*currentColor/iu,
    "Popup CSS 不得对线框分类 SVG 强行覆盖 fill currentColor",
  );
});

function fakeDocument() {
  return {
    createElement(tag) {
      return {
        tagName: tag.toUpperCase(),
        className: "",
        innerHTML: "",
        attributes: {},
        setAttribute(name, value) { this.attributes[name] = String(value); },
      };
    },
  };
}

test("category badge carries the category for CSS and stays decorative", () => {
  for (const name of category.CATEGORIES) {
    const badge = category.createCategoryBadge(fakeDocument(), name, 12);
    assert.equal(badge.tagName, "SPAN");
    assert.equal(badge.className, "cat-badge");
    assert.equal(badge.attributes["data-cat"], name);
    assert.equal(badge.attributes["aria-hidden"], "true");
    assert.equal(badge.innerHTML, category.categoryIconSVG(name, 12));
  }
  // Unknown or hostile names never reach the attribute: they render as "other".
  for (const bogus of ["nonsense", '" onmouseover="x', undefined]) {
    const badge = category.createCategoryBadge(fakeDocument(), bogus);
    assert.equal(badge.attributes["data-cat"], "other");
  }
  // Classification feeds the badge: a manifest is a video badge.
  const hls = category.categoryForCandidate({ url: "https://cdn.example/master.m3u8", format: "hls" });
  assert.equal(category.createCategoryBadge(fakeDocument(), hls).attributes["data-cat"], "video");
});

test("every category has a color token and a badge color in each surface", async () => {
  const tokens = await readExtensionFile("src/shared/tokens.css");
  const popupCss = await readExtensionFile("src/popup/popup.css");
  const downloadAllCss = await readExtensionFile("src/download-all/download-all.css");
  const overlay = await readExtensionFile("src/content/overlay.js");
  // App palette (AppTheme.categoryColor), light / dark.
  const palette = {
    video: ["#5b6cf0", "#8e99f0"],
    audio: ["#d9487d", "#ee8aae"],
    image: ["#1f9e8f", "#5ccfc0"],
    document: ["#2f86d6", "#74b5f0"],
    archive: ["#c27a12", "#e6b15a"],
    application: ["#8757e0", "#b394f2"],
    other: ["#7a7f8c", "#a3a8b5"],
  };
  assert.deepEqual(Object.keys(palette).sort(), [...category.CATEGORIES].sort());
  for (const [name, [light, dark]] of Object.entries(palette)) {
    const pair = `light-dark(${light}, ${dark})`;
    assert.ok(tokens.includes(`--macidm-cat-${name}: ${pair};`), `tokens.css 缺少 ${name} 分类色`);
    for (const [label, css] of [["popup", popupCss], ["download-all", downloadAllCss]]) {
      assert.match(
        ruleBlock(css, `.cat-badge[data-cat="${name}"]`),
        new RegExp(`--cat:\\s*var\\(--macidm-cat-${name}\\)`, "u"),
        `${label} 缺少 ${name} 徽章色`,
      );
    }
    // Shadow DOM cannot load tokens.css: the overlay mirrors the pair inline.
    assert.ok(
      overlay.includes(`.cat-badge[data-cat="${name}"] { --cat: ${pair}; }`),
      `overlay 缺少 ${name} 徽章色`,
    );
  }
  // 14% category fill under the glyph, everywhere.
  for (const css of [popupCss, downloadAllCss, overlay]) {
    assert.match(ruleBlock(css, ".cat-badge {"), /color-mix\(in srgb, var\(--cat\) 14%, transparent\)/u);
  }
});

test("light-dark() only ever wraps colors in extension styles", async () => {
  // light-dark() accepts two colors; wrapping a whole shadow or length makes
  // Chrome drop the entire declaration (e.g. a FAB with no shadow on white).
  for (const path of [
    "src/shared/tokens.css",
    "src/popup/popup.css",
    "src/download-all/download-all.css",
    "src/authorize/authorize.css",
    "src/content/overlay.js",
  ]) {
    const source = await readExtensionFile(path);
    assert.doesNotMatch(source, /light-dark\(\s*[\d.-]/u, `${path} 中 light-dark() 只能包裹颜色`);
  }
});
