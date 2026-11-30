// Service-worker side of the on-demand page UI (chrome-extension-spec §4/§5.5).
// A content-script bootstrap asks once per document; this module injects the
// fixed overlay bundle and/or one locale catalog into exactly that document.
// Paths never come from the message: the request only selects among the
// fixed lists in content-script-files.js.
import { LOCALE_FILES, PAGE_UI_FILES } from "./content-script-files.js";

export const PAGE_UI_REQUEST_TYPE = "macidm.injectPageUI";

function isHttpPage(value) {
  try {
    const url = new URL(String(value ?? ""));
    return url.protocol === "http:" || url.protocol === "https:";
  } catch {
    return false;
  }
}

export function createPageUIInjector({ executeScript, runtimeId }) {
  // Concurrent requests for the same document and files share one injection.
  const inflight = new Map();

  function filesFor(message) {
    const locale = message?.locale ?? null;
    if (locale !== null && !(typeof locale === "string" && Object.hasOwn(LOCALE_FILES, locale))) {
      return null;
    }
    return [
      ...(locale ? [LOCALE_FILES[locale]] : []),
      ...(message?.ui === true ? PAGE_UI_FILES : []),
    ];
  }

  function handleRequest(message, sender) {
    const tabId = sender?.tab?.id;
    const frameId = sender?.frameId;
    if (sender?.id !== runtimeId
      || !Number.isInteger(tabId) || tabId < 0
      || !Number.isInteger(frameId) || frameId < 0
      || !isHttpPage(sender?.url)) {
      return Promise.resolve({ ok: false, reason: "sender" });
    }
    const files = filesFor(message);
    if (files === null) return Promise.resolve({ ok: false, reason: "locale" });
    if (files.length === 0) return Promise.resolve({ ok: true });
    // documentIds pins the injection to the requesting document, so a frame
    // that navigated meanwhile never receives the previous page's UI.
    const documentId = typeof sender.documentId === "string" && sender.documentId ? sender.documentId : null;
    const target = documentId ? { tabId, documentIds: [documentId] } : { tabId, frameIds: [frameId] };
    const key = `${tabId}|${documentId ?? `frame:${frameId}`}|${files.join(",")}`;
    let injection = inflight.get(key);
    if (!injection) {
      injection = Promise.resolve()
        .then(() => executeScript({ target, files }))
        .then(() => ({ ok: true }), () => ({ ok: false, reason: "inject" }))
        .finally(() => inflight.delete(key));
      inflight.set(key, injection);
    }
    return injection;
  }

  return { handleRequest };
}
