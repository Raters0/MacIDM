import assert from "node:assert/strict";
import test from "node:test";

const listeners = new Map();
globalThis.document = { addEventListener: (type, handler) => listeners.set(type, handler) };
await import("../../../BrowserExtension/chrome/src/content/takeover-modifiers.js");

const { actionForEvent } = globalThis.MacIDMTakeoverModifiers;

function modifiers(overrides = {}) {
  return { altKey: false, metaKey: false, ctrlKey: false, shiftKey: false, ...overrides };
}

test("a synthetic click cannot submit a URL to the App", () => {
  let prevented = false;
  listeners.get("click")({
    ...modifiers({ shiftKey: true, metaKey: true }),
    button: 0,
    isTrusted: false,
    preventDefault() { prevented = true; },
  });
  assert.equal(prevented, false);
});

test("Option alone skips only the current click", () => {
  assert.equal(actionForEvent(modifiers({ altKey: true })), "skip");
  assert.equal(actionForEvent(modifiers({ altKey: true, shiftKey: true })), null);
  assert.equal(actionForEvent(modifiers({ altKey: true, metaKey: true })), null);
});

test("Shift Command forces confirmation without intercepting ordinary browser shortcuts", () => {
  assert.equal(actionForEvent(modifiers({ shiftKey: true, metaKey: true })), "force");
  assert.equal(actionForEvent(modifiers({ shiftKey: true })), null);
  assert.equal(actionForEvent(modifiers({ metaKey: true })), null);
  assert.equal(actionForEvent(modifiers({ shiftKey: true, ctrlKey: true })), null);
  assert.equal(actionForEvent(modifiers({ shiftKey: true, metaKey: true, altKey: true })), null);
});
