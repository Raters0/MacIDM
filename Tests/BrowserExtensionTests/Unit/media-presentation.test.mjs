import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";
import vm from "node:vm";

const mediaUtilsSource = fs.readFileSync(
  new URL("../../../BrowserExtension/chrome/src/shared/media-utils.js", import.meta.url),
  "utf8",
);
const youtubeFormatUtilsSource = fs.readFileSync(
  new URL("../../../BrowserExtension/chrome/src/shared/youtube-format-utils.js", import.meta.url),
  "utf8",
);
const mediaPresentationSource = fs.readFileSync(
  new URL("../../../BrowserExtension/chrome/src/shared/media-presentation.js", import.meta.url),
  "utf8",
);

function createEnvironment() {
  const context = vm.createContext({
    URL,
    Number,
    Array,
    String,
    Boolean,
    Object,
    Map,
    Set,
  });
  context.globalThis = context;
  vm.runInContext(mediaUtilsSource, context);
  vm.runInContext(youtubeFormatUtilsSource, context);
  vm.runInContext(mediaPresentationSource, context);
  return context.MacIDMMediaPresentation;
}

test("candidateKey: resolves youtube state keys for youtube candidates and raw url for others", () => {
  const presentation = createEnvironment();

  assert.equal(
    presentation.candidateKey({ url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", siteAdapter: "youtube" }),
    "youtube:dQw4w9WgXcQ",
  );
  assert.equal(
    presentation.candidateKey({ url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s", siteAdapter: "youtube" }),
    "youtube:dQw4w9WgXcQ",
  );
  assert.equal(
    presentation.candidateKey({ url: "https://example.com/video.mp4" }),
    "https://example.com/video.mp4",
  );
  assert.equal(presentation.candidateKey(null), "");
  assert.equal(presentation.candidateKey(undefined), "");
});

test("snapshotKey: prefers videoId prefix and falls back to pageUrl", () => {
  const presentation = createEnvironment();

  assert.equal(presentation.snapshotKey({ videoId: "dQw4w9WgXcQ", pageUrl: "https://example.com" }), "youtube:dQw4w9WgXcQ");
  assert.equal(presentation.snapshotKey({ pageUrl: "https://example.com/item" }), "https://example.com/item");
  assert.equal(presentation.snapshotKey(null), "");
});

test("videoIdOf: extracts video id from supported YouTube page formats", () => {
  const presentation = createEnvironment();

  assert.equal(presentation.videoIdOf("https://www.youtube.com/watch?v=abc12345"), "abc12345");
  assert.equal(presentation.videoIdOf("https://www.youtube.com/shorts/abc12345"), "abc12345");
  assert.equal(presentation.videoIdOf("https://example.com/video"), "");
});

test("youTubeStageText: maps in-flight stages to i18n keys and suppresses terminal stages", () => {
  const presentation = createEnvironment();
  const dummyT = (key) => `[${key}]`;

  assert.equal(
    presentation.youTubeStageText({ mayComplete: true, stage: "discovered" }, dummyT),
    "[youtube.stagePageInspecting]",
  );
  assert.equal(
    presentation.youTubeStageText({ mayComplete: true, stage: "pageInspecting" }, dummyT),
    "[youtube.stagePageInspecting]",
  );
  assert.equal(
    presentation.youTubeStageText({ mayComplete: true, stage: "pageWaitingForStableData" }, dummyT),
    "[youtube.stageWaiting]",
  );
  assert.equal(
    presentation.youTubeStageText({ mayComplete: true, stage: "pagePartial" }, dummyT),
    "[youtube.stageCollecting]",
  );
  assert.equal(
    presentation.youTubeStageText({ mayComplete: true, stage: "fallbackInspecting" }, dummyT),
    "[youtube.stageFallback]",
  );

  // Terminal or mayComplete=false should return null
  assert.equal(presentation.youTubeStageText({ mayComplete: false, stage: "complete" }, dummyT), null);
  assert.equal(presentation.youTubeStageText({ mayComplete: true, stage: "complete" }, dummyT), null);
  assert.equal(presentation.youTubeStageText({ mayComplete: false, stage: "failed" }, dummyT), null);
  assert.equal(presentation.youTubeStageText(null, dummyT), null);
});

test("formatBytes and formatDuration: delegates to media-utils invariants", () => {
  const presentation = createEnvironment();

  assert.equal(presentation.formatBytes(0), "0 B");
  assert.equal(presentation.formatBytes(1024), "1 KB");
  assert.equal(presentation.formatBytes(1048576), "1 MB");
  assert.equal(presentation.formatBytes(-50), null);
  assert.equal(presentation.formatBytes(null), null);

  assert.equal(presentation.formatDuration(0), null);
  assert.equal(presentation.formatDuration(65), "01:05");
  assert.equal(presentation.formatDuration(3665), "1:01:05");
  assert.equal(presentation.formatDuration(-1), null);
  assert.equal(presentation.formatDuration(null), null);
});

test("estimateCandidateSize: returns null when no meaningful variant matches (no fallback to variants[0])", () => {
  const presentation = createEnvironment();

  // Variant with no label, height, resolution or format info
  const emptyVariant = { estimatedSize: 10485760 };
  const candidateWithoutMeaningfulVariants = {
    url: "https://example.com/stream.m3u8",
    variants: [emptyVariant],
  };

  // Predicate returns false for emptyVariant
  const customPredicate = (v) => Boolean(v.label || v.height);

  assert.equal(
    presentation.estimateCandidateSize(candidateWithoutMeaningfulVariants, null, customPredicate),
    null,
    "Must return null when no variant matches predicate; must NOT fall back to variants[0]",
  );
});

test("estimateCandidateSize: respects custom predicates from Popup and Overlay", () => {
  const presentation = createEnvironment();

  const candidate = {
    url: "https://example.com/video.mp4",
    variants: [
      { label: "自动画质", estimatedSize: 5000000 },
      { label: "1080P 高清", height: 1080, estimatedSize: 15000000 },
      { label: "720P", height: 720, estimatedSize: 8000000 },
    ],
  };

  // Popup predicate filtering out the auto-quality label
  const popupPredicate = (v) => v.label !== "自动画质" && Boolean(v.height);
  assert.equal(
    presentation.estimateCandidateSize(candidate, null, popupPredicate),
    15000000,
    "Should pick the first meaningful non-auto variant",
  );

  // Overlay predicate
  const overlayPredicate = (v) => Boolean(v.height && v.height >= 720);
  assert.equal(
    presentation.estimateCandidateSize(candidate, null, overlayPredicate),
    15000000,
  );
});

test("estimateCandidateSize: prioritizes YouTube inspection snapshots", () => {
  const presentation = createEnvironment();

  const ytCandidate = {
    url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
    siteAdapter: "youtube",
    variants: [{ label: "360p", height: 360, estimatedSize: 2000000 }],
  };

  const inspections = new Map();
  inspections.set("youtube:dQw4w9WgXcQ", {
    videoId: "dQw4w9WgXcQ",
    pageUrl: ytCandidate.url,
    variants: [
      { label: "1080p", height: 1080, estimatedSize: 12000000 },
      { label: "720p", height: 720, estimatedSize: 6000000 },
    ],
  });

  assert.equal(
    presentation.estimateCandidateSize(ytCandidate, inspections),
    12000000,
    "Should use snapshot variants when available",
  );
});

test("Counterfactual wiring test: calling key helpers without media-presentation fails fast", () => {
  const context = vm.createContext({
    URL,
    Number,
    Array,
    String,
    Boolean,
    Object,
    Map,
    Set,
  });
  context.globalThis = context;
  // Intentionally omit mediaPresentationSource
  vm.runInContext(mediaUtilsSource, context);
  vm.runInContext(youtubeFormatUtilsSource, context);

  // Define thin helper matching popup/overlay direct delegation
  vm.runInContext(`
    function testCandidateKey(candidate) {
      return globalThis.MacIDMMediaPresentation.candidateKey(candidate);
    }
  `, context);

  assert.throws(
    () => {
      context.testCandidateKey({ url: "https://example.com" });
    },
    /TypeError|Cannot read properties of undefined|undefined is not an object/,
    "Direct delegation must fail fast if media-presentation.js is not loaded",
  );
});

// ---- 画质列表按分辨率分组（chrome-extension-spec §5.7） ----

// vm-realm arrays are not reference-equal to this realm's; compare as plain data.
const plain = (value) => JSON.parse(JSON.stringify(value));
const v = (fields) => ({ url: `https://cdn.example/${Math.random()}`, ...fields });

test("groupVariantsByResolution: unique resolutions are one row per group (grouped=false, tabular=true) in input order", () => {
  const presentation = createEnvironment();
  const variants = [v({ height: 1080, width: 1920 }), v({ height: 720, width: 1280 }), v({ height: 480, width: 854 })];
  const result = presentation.groupVariantsByResolution(variants);
  assert.equal(result.grouped, false);
  assert.equal(result.tabular, true, "known resolutions still render as the column grid");
  assert.deepEqual(plain(result.groups.map((group) => group.items[0].index)), [0, 1, 2]);
  assert.ok(result.groups.every((group) => group.items.every((item) => !("recommended" in item))), "no recommendation flag in the API");
});

test("groupVariantsByResolution: an X/Twitter portrait HLS ladder reads as short-side tiers with the video codec", () => {
  const presentation = createEnvironment();
  const codecs = "mp4a.40.2,avc1.640020";
  const variants = [
    v({ width: 720, height: 1280, codecs, bandwidth: 2_400_000 }),
    v({ width: 480, height: 852, codecs, bandwidth: 1_000_000 }),
    v({ width: 320, height: 568, codecs, bandwidth: 702_000 }),
  ];
  const result = presentation.groupVariantsByResolution(variants);
  assert.equal(result.tabular, true);
  assert.deepEqual(plain(result.groups.map((group) => group.resolution)), ["720P", "480P", "320P"]);
  assert.deepEqual(plain(result.groups.map((group) => group.items[0].codec)), ["H.264", "H.264", "H.264"]);
  assert.deepEqual(plain(result.groups.map((group) => group.items[0].extras)), [[], [], []]);
});

test("groupVariantsByResolution: no known resolution keeps the plain label list (tabular=false)", () => {
  const presentation = createEnvironment();
  const result = presentation.groupVariantsByResolution([v({ label: "原画" }), v({ label: "流畅" })]);
  assert.equal(result.tabular, false);
});

test("groupVariantsByResolution: nine 1080P/720P variants collapse into two groups in compatibility order", () => {
  const presentation = createEnvironment();
  const variants = [
    v({ height: 1080, width: 1920, codecs: "av01.0.08M.08", fps: 60, bandwidth: 5_000_000 }),
    v({ height: 1080, width: 1920, codecs: "vp09.00.40.08", fps: 60, bandwidth: 4_500_000 }),
    v({ height: 1088, width: 1920, codecs: "avc1.640028", fps: 60, bandwidth: 4_000_000 }),
    v({ height: 1080, width: 1920, codecs: "avc1.640028", fps: 30, bandwidth: 3_000_000 }),
    v({ height: 1080, width: 1920, codecs: "hvc1.2.4.L120", fps: 30, bandwidth: 2_800_000, hdr: true }),
    v({ height: 720, width: 1280, codecs: "vp09.00.31.08", fps: 30, bandwidth: 2_000_000 }),
    v({ height: 720, width: 1280, codecs: "avc1.4d401f", fps: 30, bandwidth: 1_500_000 }),
    v({ height: 720, width: 1280, codecs: "av01.0.05M.08", fps: 30, bandwidth: 1_200_000 }),
    v({ height: 720, width: 1280, codecs: "avc1.4d401f", fps: 30, bandwidth: 1_000_000 }),
  ];
  const result = presentation.groupVariantsByResolution(variants);
  assert.equal(result.grouped, true);
  assert.deepEqual(plain(result.groups.map((group) => group.resolution)), ["1080P", "720P"]);
  // Stable sort H.264 > H.265 > unknown > VP9 > AV1 (SDR before HDR); equal
  // ranks keep the input order (higher bitrate first).
  assert.deepEqual(plain(result.groups[0].items.map((item) => item.index)), [2, 3, 4, 1, 0]);
  assert.deepEqual(plain(result.groups[1].items.map((item) => item.index)), [6, 8, 5, 7]);
  assert.deepEqual(plain(result.groups[0].items.map((item) => item.primary)), [true, false, false, false, false]);
  assert.ok(!("recommended" in result.groups[0].items[0]));
  // Grid columns: codec chip, compact extras, bitrate.
  const first = result.groups[0].items[0];
  assert.equal(first.codec, "H.264");
  assert.deepEqual(plain([...first.extras]), ["60fps"]);
  assert.equal(first.bitrate, "4.0 Mbps");
  const hdr = result.groups[0].items.find((item) => item.index === 4);
  assert.deepEqual(plain([hdr.codec, [...hdr.extras], hdr.bitrate]), ["H.265", ["30fps", "HDR"], "2.8 Mbps"]);
  // Every input variant appears exactly once (no drops, no duplicates).
  const indexes = result.groups.flatMap((group) => group.items.map((item) => item.index)).sort((a, b) => a - b);
  assert.deepEqual(plain(indexes), [0, 1, 2, 3, 4, 5, 6, 7, 8]);
  assert.deepEqual(plain([...result.groups[0].items[0].tags]), ["60fps", "H.264", "4.0 Mbps"]);
  assert.deepEqual(plain([...result.groups[0].items.find((item) => item.index === 4).tags]), ["30fps", "H.265", "HDR", "2.8 Mbps"]);
});

test("groupVariantsByResolution: SDR is recommended over HDR of the same codec", () => {
  const presentation = createEnvironment();
  const result = presentation.groupVariantsByResolution([
    v({ height: 2160, label: "4K HDR", codecs: "hev1.2.4" }),
    v({ height: 2160, label: "4K", codecs: "hev1.1.6" }),
  ]);
  assert.deepEqual(plain(result.groups[0].items.map((item) => item.index)), [1, 0]);
  assert.equal(result.groups[0].resolution, "4K");
});

test("groupVariantsByResolution: server labels group by parsed height and keep extra words as tags", () => {
  const presentation = createEnvironment();
  const result = presentation.groupVariantsByResolution([
    v({ label: "1080P60 HDR" }),
    v({ label: "1080P+" }),
    v({ label: "1080P 高码率" }),
    v({ label: "未知规格" }),
    v({ label: "另一个" }),
  ]);
  assert.equal(result.grouped, true);
  assert.equal(result.groups.length, 3, "unknown-resolution variants never merge with each other");
  const [hd] = result.groups;
  assert.equal(hd.resolution, "1080P");
  const tagsOf = (index) => [...hd.items.find((item) => item.index === index).tags];
  assert.deepEqual(plain(tagsOf(0)), ["HDR", "60fps"]);
  assert.deepEqual(plain(tagsOf(1)), ["1080P+"]);
  assert.deepEqual(plain(tagsOf(2)), ["高码率"]);
  assert.equal(result.groups[1].resolution, "");
  assert.equal(result.groups[1].items[0].primary, true);
});

test("variantTags: container is shown only when the group mixes containers", () => {
  const presentation = createEnvironment();
  const mixed = presentation.groupVariantsByResolution([
    v({ height: 720, codecs: "avc1.4d401f", fileExtension: "mp4" }),
    v({ height: 720, codecs: "vp09.00.31.08", fileExtension: "webm" }),
  ]);
  assert.deepEqual(plain(mixed.groups[0].items.map((item) => [...item.tags])), [["H.264", "MP4"], ["VP9", "WEBM"]]);
  const same = presentation.groupVariantsByResolution([
    v({ height: 720, codecs: "avc1.4d401f", fileExtension: "mp4", fps: 30 }),
    v({ height: 720, codecs: "avc1.4d401f", fileExtension: "mp4", fps: 60 }),
  ]);
  assert.deepEqual(plain(same.groups[0].items.map((item) => [...item.tags])), [["30fps", "H.264"], ["60fps", "H.264"]]);
  // A full slot-grammar label adds nothing beyond the structured tags.
  assert.deepEqual(
    [...presentation.variantTags({ height: 1080, width: 1920, fps: 30, codecs: "avc1.64", bandwidth: 4_000_000, label: "1080P · 30fps · H.264 · 4.0 Mbps" })],
    ["30fps", "H.264", "4.0 Mbps"],
  );
});

test("variantTags: label bitrate/size words never split into bogus fps or unit tags", () => {
  const presentation = createEnvironment();
  // The server label rounds the bitrate differently (514 vs 515 kbps); it
  // must not turn into "514fps" + "kbps".
  assert.deepEqual(
    [...presentation.variantTags({ height: 720, codecs: "hvc1.1.6.L93.90", bandwidth: 515_000, label: "720P · H.265 · 514 kbps" })],
    ["H.265", "515 kbps"],
  );
  assert.deepEqual(
    [...presentation.variantTags({ height: 1080, codecs: "avc1.64", label: "1080P · 约 1.2 GB · 2.4Mbps" })],
    ["H.264"],
  );
  // A real frame-rate number still becomes a tag.
  assert.deepEqual([...presentation.variantTags({ height: 1080, codecs: "avc1.64", label: "1080P 60" })], ["H.264", "60fps"]);
});

// ---- 画质排序设置（兼容性优先 / 按本机硬件解码） ----

const SAME_1080 = () => [
  v({ height: 1080, codecs: "av01.0.08M.08", bandwidth: 3_000_000 }),
  v({ height: 1080, codecs: "vp09.00.40.08", bandwidth: 3_500_000 }),
  v({ height: 1080, codecs: "hvc1.1.6.L120.90", bandwidth: 3_200_000, hdr: true }),
  v({ height: 1080, codecs: "hvc1.1.6.L120.90", bandwidth: 3_100_000 }),
  v({ height: 1080, codecs: "avc1.640028", bandwidth: 4_000_000 }),
  v({ height: 1080, codecs: "avc1.640028", bandwidth: 3_900_000 }),
];
const orderOf = (result) => plain(result.groups[0].items.map((item) => item.index));

test("normalizeQualityOrder: only known modes survive; everything else is compatibility", () => {
  const presentation = createEnvironment();
  assert.equal(presentation.normalizeQualityOrder("hardware"), "hardware");
  assert.equal(presentation.normalizeQualityOrder("compatibility"), "compatibility");
  for (const value of [undefined, null, "", "HARDWARE", 1, {}]) {
    assert.equal(presentation.normalizeQualityOrder(value), "compatibility");
  }
});

test("hardwareCodecOrder: efficient codecs by compression, then supported in compatibility order, unsupported last", () => {
  const presentation = createEnvironment();
  const decoding = {
    AV1: { supported: true, powerEfficient: false },
    "H.265": { supported: true, powerEfficient: true },
    VP9: { supported: true, powerEfficient: true },
    "H.264": { supported: true, powerEfficient: true },
  };
  assert.deepEqual(plain(presentation.hardwareCodecOrder(decoding)), ["H.265", "VP9", "H.264", "AV1", ""]);
  // Apple silicon with AV1 hardware decode (M3+): AV1 leads.
  const m3 = { ...decoding, AV1: { supported: true, powerEfficient: true } };
  assert.deepEqual(plain(presentation.hardwareCodecOrder(m3)), ["AV1", "H.265", "VP9", "H.264", ""]);
  // Unsupported codecs go after the unknown family, in compatibility order.
  const old = { "H.264": { supported: true, powerEfficient: true }, "H.265": { supported: false }, AV1: { supported: false } };
  assert.deepEqual(plain(presentation.hardwareCodecOrder(old)), ["H.264", "", "H.265", "VP9", "AV1"]);
  // No probe data: compatibility order unchanged.
  assert.deepEqual(plain(presentation.hardwareCodecOrder(null)), ["H.264", "H.265", "", "VP9", "AV1"]);
});

test("groupVariantsByResolution: codecOrder reorders a group; SDR before HDR and input order break ties", () => {
  const presentation = createEnvironment();
  assert.deepEqual(orderOf(presentation.groupVariantsByResolution(SAME_1080())), [4, 5, 3, 2, 1, 0], "default = compatibility");
  const hardware = presentation.hardwareCodecOrder({
    AV1: { supported: true, powerEfficient: true },
    "H.265": { supported: true, powerEfficient: true },
    VP9: { supported: true, powerEfficient: false },
    "H.264": { supported: true, powerEfficient: true },
  });
  const result = presentation.groupVariantsByResolution(SAME_1080(), { codecOrder: hardware });
  assert.deepEqual(orderOf(result), [0, 3, 2, 4, 5, 1]);
  assert.equal(result.groups[0].items[0].primary, true);
  // Pure: the same call with the same input gives the same answer, and the
  // input array is not reordered.
  const input = SAME_1080();
  const snapshot = input.map((variant) => variant.url);
  presentation.groupVariantsByResolution(input, { codecOrder: hardware });
  assert.deepEqual(input.map((variant) => variant.url), snapshot);
});

test("qualityCodecOrder: compatibility mode is final and never probes", () => {
  const presentation = createEnvironment();
  let calls = 0;
  const mediaCapabilities = { decodingInfo: async () => { calls += 1; return { supported: true, powerEfficient: true }; } };
  const result = presentation.qualityCodecOrder("compatibility", { mediaCapabilities });
  assert.equal(result.ready, null);
  assert.deepEqual(plain(result.order), ["H.264", "H.265", "", "VP9", "AV1"]);
  assert.equal(calls, 0);
});

test("qualityCodecOrder: hardware mode renders compatibility first, probes once, then caches", async () => {
  const presentation = createEnvironment();
  const requests = [];
  const efficient = new Set(["av01", "hvc1", "avc1"]);
  const mediaCapabilities = {
    async decodingInfo(config) {
      requests.push(config);
      const family = config.video.contentType.match(/codecs="([a-z0-9]{4})/u)[1];
      return { supported: true, powerEfficient: efficient.has(family) };
    },
  };
  const first = presentation.qualityCodecOrder("hardware", { mediaCapabilities });
  assert.deepEqual(plain(first.order), ["H.264", "H.265", "", "VP9", "AV1"], "never blocks: compatibility order first");
  assert.ok(first.ready, "a pending probe is exposed");
  const second = presentation.qualityCodecOrder("hardware", { mediaCapabilities });
  assert.equal(second.ready, first.ready, "one probe per context");
  assert.deepEqual(plain(await first.ready), ["AV1", "H.265", "H.264", "VP9", ""]);
  assert.equal(requests.length, 4, "one decodingInfo call per codec family");
  assert.ok(requests.every((config) => config.type === "file" && config.video.width === 1920 && config.video.height === 1080));
  assert.deepEqual(
    plain(requests.map((config) => config.video.contentType)).sort(),
    [
      'video/mp4; codecs="av01.0.08M.08"',
      'video/mp4; codecs="avc1.640028"',
      'video/mp4; codecs="hvc1.1.6.L120.90"',
      'video/webm; codecs="vp09.00.40.08"',
    ],
  );
  const cached = presentation.qualityCodecOrder("hardware", { mediaCapabilities });
  assert.equal(cached.ready, null, "resolved order is cached for the session");
  assert.deepEqual(plain(cached.order), ["AV1", "H.265", "H.264", "VP9", ""]);
  assert.equal(requests.length, 4);
});

test("qualityCodecOrder: falls back to media-source when the file type is rejected", async () => {
  const presentation = createEnvironment();
  const types = [];
  const mediaCapabilities = {
    async decodingInfo(config) {
      types.push(config.type);
      if (config.type === "file") throw new TypeError("unsupported type");
      return { supported: true, powerEfficient: config.video.contentType.includes("hvc1") };
    },
  };
  const { ready } = presentation.qualityCodecOrder("hardware", { mediaCapabilities });
  assert.deepEqual(plain(await ready), ["H.265", "H.264", "VP9", "AV1", ""]);
  assert.ok(types.includes("media-source"));
});

test("qualityCodecOrder: unavailable or rejecting mediaCapabilities keeps the compatibility order", async () => {
  const compatibility = ["H.264", "H.265", "", "VP9", "AV1"];
  const unavailable = createEnvironment().qualityCodecOrder("hardware", { mediaCapabilities: undefined });
  assert.deepEqual(plain(await unavailable.ready), compatibility);
  const rejecting = createEnvironment().qualityCodecOrder("hardware", {
    mediaCapabilities: { decodingInfo: () => Promise.reject(new Error("boom")) },
  });
  assert.deepEqual(plain(await rejecting.ready), compatibility);
  const throwing = createEnvironment().qualityCodecOrder("hardware", {
    mediaCapabilities: { decodingInfo() { throw new Error("sync boom"); } },
  });
  assert.deepEqual(plain(await throwing.ready), compatibility);
});

test("middleTruncate: keeps head and extension tail of long hash names", () => {
  const presentation = createEnvironment();
  assert.equal(presentation.middleTruncate("cover.jpg"), "cover.jpg");
  const long = "3f9a2c7d1e5b8a0c4d6e2f1a9b7c5d3e1f0a2b4c.jpg";
  const short = presentation.middleTruncate(long, 24);
  assert.equal(Array.from(short).length, 24);
  assert.ok(short.startsWith("3f9a2c7d"));
  assert.ok(short.endsWith(".jpg"));
  assert.ok(short.includes("…"));
});
