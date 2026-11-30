import { DEFAULT_SETTINGS } from "../shared/constants.js";
import { filenameFromDownload, normalizeSettings, siteHost } from "../shared/validation.js";

/// True only for HTTP methods that carry a request body, which a GET replay
/// would lose (form data, signed payload, CSRF token). HEAD/OPTIONS/GET are
/// bodyless and safely replayable, so they must NOT be treated as non-replayable
/// — otherwise a player's HEAD probe of a media URL would suppress takeover of
/// the real GET download of that same URL.
export function isBodyCarryingMethod(method) {
  const upper = String(method || "").toUpperCase();
  return upper === "POST" || upper === "PUT" || upper === "PATCH" || upper === "DELETE";
}

export function normalizeModifierURL(value) {
  try {
    const url = new URL(String(value || ""));
    if (url.protocol !== "http:" && url.protocol !== "https:") return null;
    url.hash = "";
    return url.href;
  } catch {
    return null;
  }
}

export class TakeoverModifierLedger {
  constructor(clock = () => Date.now()) {
    this.clock = clock;
    this.clicks = new Map();
    this.downloadIDs = new Map();
  }

  recordSkip(tabId, value, referrer) {
    const url = normalizeModifierURL(value);
    if (!Number.isInteger(tabId) || tabId < 0 || !url) return false;
    this.prune();
    this.clicks.set(`${tabId}\n${url}`, { at: this.clock(), referrer: normalizeModifierURL(referrer) });
    return true;
  }

  shouldSkip(item) {
    this.prune();
    const downloadID = item?.id;
    if (Number.isInteger(downloadID) && this.downloadIDs.has(downloadID)) return true;
    const tabId = item?.tabId;
    const url = normalizeModifierURL(item?.url || item?.finalUrl);
    if (!url) return false;
    const hasTab = Number.isInteger(tabId) && tabId >= 0;
    let key = hasTab ? `${tabId}\n${url}` : null;
    if (hasTab && !this.clicks.has(key)) return false;
    if (!hasTab) {
      const referrer = normalizeModifierURL(item?.referrer);
      const matching = [...this.clicks].filter(([candidate, click]) =>
        candidate.endsWith(`\n${url}`) && (!referrer || click.referrer === referrer ||
          (click.referrer && `${new URL(click.referrer).origin}/` === referrer)),
      );
      if (matching.length === 1) key = matching[0][0];
    }
    if (!key || !this.clicks.has(key)) return false;
    const startedAt = Date.parse(item?.startTime);
    if (startedAt < this.clicks.get(key).at - 500) return false;
    this.clicks.delete(key);
    if (Number.isInteger(downloadID) && downloadID >= 0) {
      this.downloadIDs.set(downloadID, this.clock());
    }
    return true;
  }

  clearTab(tabId) {
    const prefix = `${tabId}\n`;
    for (const key of this.clicks.keys()) {
      if (key.startsWith(prefix)) this.clicks.delete(key);
    }
  }

  prune() {
    const now = this.clock();
    for (const [key, click] of this.clicks) {
      if (now - click.at > 15_000) this.clicks.delete(key);
    }
    for (const [id, timestamp] of this.downloadIDs) {
      if (now - timestamp > 60 * 60 * 1000) this.downloadIDs.delete(id);
    }
  }
}

export function shouldTakeover(item, storedSettings, explicit = false) {
  const settings = normalizeSettings(storedSettings, DEFAULT_SETTINGS);
  if (!settings.takeoverEnabled && !explicit) return { takeOver: false, reason: "disabled" };
  if (explicit) return { takeOver: true, reason: "explicit" };

  const host = siteHost(item.finalUrl || item.url);
  if (settings.blockedSites.includes(host)) return { takeOver: false, reason: "site-blocked" };

  // When takeoverAllDownloads is enabled (default), take over every download
  // that isn't on the blocked list, regardless of file type or site. This
  // makes MacIDM behave like IDM — always intercept when the extension is on.
  if (settings.takeoverAllDownloads) {
    return { takeOver: true, reason: "takeover-all" };
  }

  const siteAllowed = settings.allowedSites.includes(host);
  const filename = filenameFromDownload(item);
  const extension = filename.includes(".") ? filename.split(".").pop().toLowerCase() : "";
  if (!siteAllowed && !settings.extensions.includes(extension)) {
    return { takeOver: false, reason: "file-type" };
  }

  const size = Number.isSafeInteger(item.totalBytes) && item.totalBytes >= 0 ? item.totalBytes : null;
  if (size === null || size === 0) {
    return settings.takeoverUnknownSize
      ? { takeOver: true, reason: "unknown-size-enabled" }
      : { takeOver: false, reason: "unknown-size" };
  }
  if (size < settings.minimumBytes) return { takeOver: false, reason: "below-threshold" };
  return { takeOver: true, reason: siteAllowed ? "site-allowed" : "matched" };
}
