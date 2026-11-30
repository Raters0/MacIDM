// BrowserExtension/chrome/src/shared/media-presentation.js
//
// Pure-data shared module: DOM-free pure functions shared by the Popup and
// the overlay panel. Covers candidateKey, snapshotKey, videoIdOf, YouTube
// inspection stage copy mapping, formatting, and variant size estimation.
//
// The Popup and the overlay keep their own DOM, focus, ARIA, Shadow DOM,
// and open state.
(function installMacIDMMediaPresentation(global) {
  if (global.MacIDMMediaPresentation) return;

  function candidateKey(candidate) {
    if (candidate?.siteAdapter === "youtube") {
      return global.MacIDMYouTubeFormats?.youTubeStateKey?.(candidate.url) ?? candidate.url ?? "";
    }
    return candidate?.url ?? "";
  }

  function snapshotKey(snapshot) {
    return snapshot?.videoId ? `youtube:${snapshot.videoId}` : snapshot?.pageUrl ?? "";
  }

  function videoIdOf(url) {
    return global.MacIDMYouTubeFormats?.videoIdFromPageURL?.(url) ?? "";
  }

  function youTubeStageText(snapshot, t = (k) => k) {
    if (!snapshot || !snapshot.mayComplete) return null;
    switch (snapshot.stage) {
      case "discovered":
      case "pageInspecting":
        return t("youtube.stagePageInspecting");
      case "pageWaitingForStableData":
        return t("youtube.stageWaiting");
      case "pagePartial":
        return t("youtube.stageCollecting");
      case "fallbackInspecting":
        return t("youtube.stageFallback");
      default:
        return null;
    }
  }

  function formatBytes(value) {
    return global.MacIDMMediaUtils?.formatBytes?.(value) ?? null;
  }

  function formatDuration(seconds) {
    return global.MacIDMMediaUtils?.formatDuration?.(seconds) ?? null;
  }

  function estimatedSizeForVariant(variant) {
    if (!variant) return null;
    const directSize = Number.isSafeInteger(variant.estimatedSize) && variant.estimatedSize >= 0
      ? variant.estimatedSize
      : null;
    const estimateFn = global.MacIDMMediaUtils?.estimateVariantSize;
    const estimatedSize = directSize ?? (estimateFn ? estimateFn(variant) : null);
    return Number.isSafeInteger(estimatedSize) && estimatedSize >= 0 ? estimatedSize : null;
  }

  function defaultHasVariantInfo(variant) {
    if (!variant) return false;
    const labelFn = global.MacIDMMediaUtils?.variantDisplayLabel;
    if (typeof labelFn === "function") {
      return (labelFn(variant) ?? "").trim() !== "";
    }
    return Boolean(variant.label || variant.height || variant.resolution || variant.format);
  }

  // Variants are display-ordered from highest quality downward. Only label
  // the main-row estimate as "highest spec" when a meaningful variant itself has
  // an estimate; never show a lower spec's size under a higher-spec label,
  // and return null if no meaningful variant matches.
  function estimateCandidateSize(candidate, youTubeInspections, hasVariantInfoPredicate = defaultHasVariantInfo) {
    if (!candidate) return null;
    const key = candidateKey(candidate);
    const snapshot = youTubeInspections instanceof Map
      ? youTubeInspections.get(key)
      : youTubeInspections?.[key];
    const variants = candidate.siteAdapter === "youtube"
      ? (snapshot?.variants ?? candidate.variants)
      : candidate.variants;
    if (!Array.isArray(variants) || variants.length === 0) return null;
    const predicate = typeof hasVariantInfoPredicate === "function" ? hasVariantInfoPredicate : defaultHasVariantInfo;
    const primaryVariant = variants.find(predicate);
    return primaryVariant ? estimatedSizeForVariant(primaryVariant) : null;
  }

  // ---- Quality list grouping (chrome-extension-spec §5.7 "画质列表按分辨率分组") ----
  //
  // Pure data: callers keep their own DOM, focus and submit wiring. Grouping
  // never adds, drops or rewrites variants; it only reorders within one
  // resolution and derives presentation tags, so the submitted variant and
  // the native message stay exactly what the flat list would have sent.

  const RESOLUTION_TIERS = { 4320: "8K", 2160: "4K", 1440: "2K", 1080: "1080P", 720: "720P", 480: "480P", 360: "360P" };
  const TIER_HEIGHTS = { "8K": 4320, "6K": 3160, "4K": 2160, "2K": 1440 };
  const RESOLUTION_PREFIX = /^\s*(?:\d{3,5}\s*[x×]\s*\d{3,5}|\d{3,4}[pP]|[2468]K)/u;
  const RESOLUTION_TOKEN = /^(?:\d{3,5}[x×]\d{3,5}|\d{3,4}[pP]|[2468]K)$/u;
  // Compatibility order (default "兼容性优先"): earlier plays directly on
  // more Macs from the App's MP4 output. "" is an unknown codec family.
  const COMPATIBILITY_CODEC_ORDER = Object.freeze(["H.264", "H.265", "", "VP9", "AV1"]);
  // Compression efficiency, best first: used to order the codecs this Mac
  // decodes power-efficiently (hardware) in the "按本机硬件解码" mode.
  const EFFICIENCY_CODEC_ORDER = Object.freeze(["AV1", "H.265", "VP9", "H.264"]);
  const QUALITY_ORDER_MODES = Object.freeze(["compatibility", "hardware"]);

  function normalizedHeight(value) {
    const height = Math.round(Number(value) || 0);
    if (height <= 0) return 0;
    // Encoders pad to multiples of 16, so 1088 is really 1080p.
    if (RESOLUTION_TIERS[height]) return height;
    return RESOLUTION_TIERS[height - 8] ? height - 8 : height;
  }

  function heightFromLabel(label) {
    const text = String(label ?? "");
    const pixels = text.match(/(\d{3,5})\s*[x×]\s*(\d{3,5})/u);
    if (pixels) return normalizedHeight(pixels[2]);
    const progressive = text.match(/(\d{3,4})[pP]/u);
    if (progressive) return normalizedHeight(progressive[1]);
    const tier = text.match(/\b([2468]K)\b/u);
    return tier ? TIER_HEIGHTS[tier[1]] ?? 0 : 0;
  }

  /// Resolution identity of one variant: the normalized height from the
  /// structured fields, else from a server label ("1080P60 HDR", "4K").
  /// 0 means unknown; such variants are never grouped with each other.
  function variantResolutionHeight(variant) {
    return normalizedHeight(variant?.height) || heightFromLabel(variant?.label);
  }

  /// Compact resolution for the narrow grid column: the tier of the short
  /// side, so a portrait 720×1280 reads "720P" like the landscape 1280×720
  /// (the exact W×H stays in the row tooltip). Non-tier sizes read "{n}P".
  function resolutionDisplay(variant, height) {
    const width = Number(variant?.width) || 0;
    const rawHeight = Number(variant?.height) || 0;
    const shortSide = width > 0 && rawHeight > 0 ? normalizedHeight(Math.min(width, rawHeight)) : height;
    return RESOLUTION_TIERS[shortSide] ?? `${shortSide}P`;
  }

  function isHDRVariant(variant) {
    if (variant?.hdr === true) return true;
    if (/hdr|pq|hlg/iu.test(String(variant?.dynamicRange ?? ""))) return true;
    if (/HDR/u.test(String(variant?.label ?? ""))) return true;
    const codec = String(variant?.codecs ?? "").trim().toLowerCase();
    return codec.startsWith("dvh1") || codec.startsWith("dvhe");
  }

  function bitrateText(variant) {
    const bandwidth = Number(variant?.bandwidth) || 0;
    if (bandwidth < 1000) return "";
    const mbps = bandwidth / 1_000_000;
    return mbps >= 1 ? `${mbps.toFixed(1)} Mbps` : `${Math.round(bandwidth / 1000)} kbps`;
  }

  function containerText(variant) {
    const raw = String(variant?.fileExtension ?? variant?.container ?? "").trim().toLowerCase();
    return /^[a-z0-9]{2,5}$/u.test(raw) ? raw.toUpperCase() : "";
  }

  /// Small tags describing one variant inside its resolution group, in the
  /// fixed order fps · codec · HDR · container · bitrate · server-label
  /// extras. Container is only shown when the group mixes containers (the
  /// App's output is MP4 regardless, so a lone source container is noise).
  /// Server-label words not covered by a structured tag ("高码率", "杜比视界",
  /// "1080P+") are kept so no information from the old label is lost.
  const LABEL_BITRATE_OR_SIZE = /^(?:约\s*)?~?\d+(?:\.\d+)?\s*(?:[kmg]?bps|[kmg]i?b)$/iu;

  function variantTags(variant, options = {}) {
    if (!variant) return [];
    const tags = [];
    const fps = Math.round(Number(variant.fps) || 0);
    if (fps > 0) tags.push(`${fps}fps`);
    const codec = global.MacIDMMediaUtils?.codecFamily?.(variant.codecs) ?? "";
    if (codec) tags.push(codec);
    if (isHDRVariant(variant)) tags.push("HDR");
    const container = containerText(variant);
    if (container && options.showContainer) tags.push(container);
    const bitrate = bitrateText(variant);
    if (bitrate) tags.push(bitrate);

    const label = String(variant.label ?? "").trim();
    if (label && label !== "自动") {
      const known = new Set(tags.map((tag) => tag.toLowerCase()));
      const prefix = label.match(RESOLUTION_PREFIX)?.[0]?.trim() ?? "";
      let rest = label.slice(prefix.length).trim();
      if (prefix && rest.startsWith("+")) {
        // Bilibili "1080P+" (high bitrate) is its own quality tier.
        tags.push(`${prefix}+`);
        known.add(`${prefix}+`.toLowerCase());
        rest = rest.slice(1).trim();
      }
      for (const part of rest.split(/\s*[·|,/]\s*/u)) {
        if (!part || known.has(part.toLowerCase())) continue;
        // Bitrate and size words in a server label ("514 kbps", "约 1.2 GB")
        // repeat the structured bitrate/size columns, and may differ from
        // them by rounding; never split them into a bogus "514fps" + "kbps".
        if (LABEL_BITRATE_OR_SIZE.test(part)) continue;
        for (const token of part.split(/\s+/u)) {
          if (!token) continue;
          const lower = token.toLowerCase();
          if (known.has(lower) || RESOLUTION_TOKEN.test(token)) continue;
          if (/^\d{2,3}(?:fps)?$/iu.test(token) && parseInt(token, 10) <= 240) {
            // "1080P60": the bare number is a frame rate.
            if (fps <= 0 && !tags.some((tag) => tag.endsWith("fps"))) {
              tags.push(`${parseInt(token, 10)}fps`);
            }
            continue;
          }
          tags.push(token);
          known.add(lower);
        }
      }
    }
    return tags;
  }

  /// Settings value -> known mode; anything unknown is "compatibility".
  function normalizeQualityOrder(value) {
    return QUALITY_ORDER_MODES.includes(value) ? value : "compatibility";
  }

  /// Hardware-aware codec order from a decoding probe result
  /// ({ "AV1": { supported, powerEfficient }, ... }), pure:
  /// 1. power-efficient (hardware) codecs, by compression AV1 > H.265 > VP9 > H.264;
  /// 2. supported but not power-efficient codecs, in compatibility order;
  /// 3. the unknown codec family "";
  /// 4. unsupported or unprobed codecs, in compatibility order.
  /// A missing/invalid probe returns the compatibility order unchanged.
  function hardwareCodecOrder(decoding) {
    if (!decoding || typeof decoding !== "object") return COMPATIBILITY_CODEC_ORDER;
    const info = (codec) => decoding[codec] ?? {};
    const efficient = EFFICIENCY_CODEC_ORDER.filter((codec) => info(codec).supported === true && info(codec).powerEfficient === true);
    const known = COMPATIBILITY_CODEC_ORDER.filter((codec) => codec);
    const supported = known.filter((codec) => info(codec).supported === true && !efficient.includes(codec));
    const unsupported = known.filter((codec) => info(codec).supported !== true);
    return Object.freeze([...efficient, ...supported, "", ...unsupported]);
  }

  // Probe configurations (no network: decodingInfo only asks the local
  // decoder). One representative 1080p30 stream per codec family.
  const DECODING_PROBES = Object.freeze({
    AV1: 'video/mp4; codecs="av01.0.08M.08"',
    "H.265": 'video/mp4; codecs="hvc1.1.6.L120.90"',
    VP9: 'video/webm; codecs="vp09.00.40.08"',
    "H.264": 'video/mp4; codecs="avc1.640028"',
  });

  async function probeOne(mediaCapabilities, contentType) {
    const video = { contentType, width: 1920, height: 1080, bitrate: 5_000_000, framerate: 30 };
    let info;
    try {
      // "file" matches how the downloaded MP4/WebM is played; Chrome
      // versions that reject it still answer for "media-source".
      info = await mediaCapabilities.decodingInfo({ type: "file", video });
    } catch {
      info = await mediaCapabilities.decodingInfo({ type: "media-source", video });
    }
    return { supported: info?.supported === true, powerEfficient: info?.powerEfficient === true };
  }

  /// Asks the local decoder which codec families it supports and decodes
  /// power-efficiently. Resolves to { codec: { supported, powerEfficient } }
  /// or null when mediaCapabilities is unavailable or every probe rejects.
  async function probeHardwareDecoding(mediaCapabilities) {
    if (typeof mediaCapabilities?.decodingInfo !== "function") return null;
    const entries = await Promise.all(Object.entries(DECODING_PROBES).map(async ([codec, contentType]) => {
      try {
        return [codec, await probeOne(mediaCapabilities, contentType)];
      } catch {
        return [codec, null];
      }
    }));
    const usable = entries.filter(([, info]) => info);
    return usable.length > 0 ? Object.fromEntries(usable) : null;
  }

  // Session cache for the rendering context (Popup document or one page's
  // isolated world): the probe runs at most once, lazily.
  let hardwareOrderPromise = null;
  let hardwareOrder = null;

  /// Codec order for a quality-order setting. Never blocks: returns
  /// { order, ready } where `order` can be used right away and `ready` is
  /// null when it is final, or a Promise of the hardware-aware order that a
  /// caller may use to re-sort a still-open, unchanged list. Any probe
  /// failure resolves to the compatibility order.
  function qualityCodecOrder(mode, options = {}) {
    if (normalizeQualityOrder(mode) !== "hardware") return { order: COMPATIBILITY_CODEC_ORDER, ready: null };
    if (hardwareOrder) return { order: hardwareOrder, ready: null };
    if (!hardwareOrderPromise) {
      const mediaCapabilities = "mediaCapabilities" in options
        ? options.mediaCapabilities
        : global.navigator?.mediaCapabilities;
      hardwareOrderPromise = probeHardwareDecoding(mediaCapabilities)
        .catch(() => null)
        .then((decoding) => {
          hardwareOrder = hardwareCodecOrder(decoding);
          return hardwareOrder;
        });
    }
    return { order: COMPATIBILITY_CODEC_ORDER, ready: hardwareOrderPromise };
  }

  function variantRank(variant, codecOrder) {
    const codec = global.MacIDMMediaUtils?.codecFamily?.(variant?.codecs) ?? "";
    let codecRank = codecOrder.indexOf(codec);
    if (codecRank < 0) codecRank = codecOrder.indexOf("");
    if (codecRank < 0) codecRank = codecOrder.length;
    return codecRank * 2 + (isHDRVariant(variant) ? 1 : 0);
  }

  /// Structured cells of one grouped row: codec family, the remaining
  /// compact tags (fps · HDR · container · server-label extras) and the
  /// bitrate text. Same content as variantTags, split into grid columns.
  function variantColumns(variant, options = {}) {
    const codec = global.MacIDMMediaUtils?.codecFamily?.(variant?.codecs) ?? "";
    const bitrate = bitrateText(variant);
    const extras = variantTags(variant, options).filter((tag) => tag !== codec && tag !== bitrate);
    return { codec, extras, bitrate };
  }

  /// Groups a display-ordered variant list by resolution.
  /// Returns { grouped, groups: [{ key, height, resolution, items: [{ variant,
  /// index, tags, codec, extras, bitrate, primary }] }] }.
  /// `options.codecOrder` is the codec preference (default: compatibility
  /// order H.264 > H.265 > unknown > VP9 > AV1; see qualityCodecOrder for
  /// the hardware-aware one). The function stays pure: it reads no settings.
  /// - Groups keep the first-appearance order of the input (highest first).
  /// - Inside a group variants are stably sorted by codec order, SDR before
  ///   HDR as the tie-breaker; full ties keep the input order (higher bitrate
  ///   first). `primary` marks the first row of its group only.
  /// - `grouped` is true only when some resolution has two or more variants;
  ///   it is informational (some resolution offers a choice of codecs).
  /// - `tabular` is true when any variant has a known resolution; callers
  ///   then render the column grid even when every resolution is unique
  ///   (an X/Twitter HLS ladder), and the plain label list otherwise.
  function groupVariantsByResolution(variants, options = {}) {
    const list = Array.isArray(variants) ? variants : [];
    const codecOrder = Array.isArray(options?.codecOrder) ? options.codecOrder : COMPATIBILITY_CODEC_ORDER;
    const byKey = new Map();
    const groups = [];
    list.forEach((variant, index) => {
      const height = variantResolutionHeight(variant);
      const key = height > 0 ? `h${height}` : `i${index}`;
      let group = byKey.get(key);
      if (!group) {
        group = {
          key,
          height,
          resolution: height > 0 ? resolutionDisplay(variant, height) : "",
          entries: [],
        };
        byKey.set(key, group);
        groups.push(group);
      }
      group.entries.push({ variant, index, rank: variantRank(variant, codecOrder) });
    });
    let grouped = false;
    let tabular = false;
    const result = groups.map((group) => {
      if (group.entries.length > 1 && group.height > 0) grouped = true;
      if (group.height > 0) tabular = true;
      const ordered = [...group.entries].sort((a, b) => a.rank - b.rank || a.index - b.index);
      const showContainer = new Set(group.entries.map((entry) => containerText(entry.variant))).size > 1;
      return Object.freeze({
        key: group.key,
        height: group.height,
        resolution: group.resolution,
        items: Object.freeze(ordered.map((entry, position) => {
          const columns = variantColumns(entry.variant, { showContainer });
          return Object.freeze({
            variant: entry.variant,
            index: entry.index,
            tags: Object.freeze(variantTags(entry.variant, { showContainer })),
            codec: columns.codec,
            extras: Object.freeze(columns.extras),
            bitrate: columns.bitrate,
            primary: position === 0,
          });
        })),
      });
    });
    return Object.freeze({ grouped, tabular, groups: Object.freeze(result) });
  }

  /// Middle truncation for long hash-like file names: keeps the head and the
  /// extension-bearing tail ("3f9a2c…e81b.jpg"). Short names pass through.
  function middleTruncate(text, maxLength = 32) {
    const value = String(text ?? "");
    const limit = Math.max(8, Math.floor(Number(maxLength) || 32));
    const chars = Array.from(value);
    if (chars.length <= limit) return value;
    const tailLength = Math.max(4, Math.floor((limit - 1) * 0.4));
    const headLength = limit - 1 - tailLength;
    return `${chars.slice(0, headLength).join("")}…${chars.slice(chars.length - tailLength).join("")}`;
  }

  const api = Object.freeze({
    groupVariantsByResolution,
    COMPATIBILITY_CODEC_ORDER,
    normalizeQualityOrder,
    hardwareCodecOrder,
    probeHardwareDecoding,
    qualityCodecOrder,
    variantResolutionHeight,
    variantTags,
    middleTruncate,
    candidateKey,
    snapshotKey,
    videoIdOf,
    youTubeStageText,
    formatBytes,
    formatDuration,
    estimatedSizeForVariant,
    hasVariantInfo: defaultHasVariantInfo,
    estimateCandidateSize,
  });

  global.MacIDMMediaPresentation = api;

  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : this);
