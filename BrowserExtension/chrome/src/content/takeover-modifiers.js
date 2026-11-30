(() => {
  function actionForEvent(event) {
    if (event.shiftKey && event.metaKey && !event.altKey && !event.ctrlKey) return "force";
    if (event.altKey && !event.metaKey && !event.ctrlKey && !event.shiftKey) return "skip";
    return null;
  }

  globalThis.MacIDMTakeoverModifiers = { actionForEvent };
  if (globalThis.__macidmTakeoverModifiersInstalled) return;
  globalThis.__macidmTakeoverModifiersInstalled = true;
  document.addEventListener("click", (event) => {
    if (!event.isTrusted || event.defaultPrevented || event.button !== 0) return;
    const action = actionForEvent(event);
    if (!action) return;
    const anchor = event.composedPath().find((node) => node instanceof HTMLAnchorElement && node.hasAttribute("href"));
    if (!anchor) return;

    let url;
    try {
      url = new URL(anchor.href, document.baseURI);
    } catch {
      return;
    }
    if (url.protocol !== "http:" && url.protocol !== "https:") return;
    url.hash = "";

    if (action === "force") {
      event.preventDefault();
      event.stopImmediatePropagation();
    }
    chrome.runtime.sendMessage({
      type: "takeover.modifierClick",
      action,
      url: url.href,
    }).catch(() => {});
  }, true);
})();
