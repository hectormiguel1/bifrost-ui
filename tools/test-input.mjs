// Adapter regression for docs/input.js. Node runs it with a fake canvas and a fake wasm export table,
// so it needs neither a browser nor gallery.wasm. It needs Node 20.19 or later, which loads
// docs/input.js as a module. Run from any directory: node tools/test-input.mjs
import assert from "node:assert/strict";
import { bindInput } from "../docs/input.js";

// web_event takes kind, x, y, dx, dy, key, modifiers, codepoint, button. The numbers follow the Kind and
// Key orders in docs/input.js. Ctrl is modifier 2 and Meta is 8.
const KEY_DOWN = 4;
const KEY_UP = 5;
const TEXT = 6;
const KEY = { A: 13, C: 14, V: 15, X: 16 };
const CTRL = 2;
const META = 8;
const keyDown = (key, modifiers) => [KEY_DOWN, 0, 0, 0, 0, key, modifiers, 0, 0];
const keyUp = (key, modifiers) => [KEY_UP, 0, 0, 0, 0, key, modifiers, 0, 0];
const text = (ch) => [TEXT, 0, 0, 0, 0, 0, 0, ch.codePointAt(0), 0];

class DomEvent extends Event {
  constructor(type, props) {
    super(type, { cancelable: true });
    Object.assign(this, props);
  }
}

// The canvas surface docs/input.js uses. Pointer capture and focus changes do nothing.
class Canvas extends EventTarget {
  style = {};
  getBoundingClientRect() { return { left: 0, top: 0, width: 1440, height: 900 }; }
  hasAttribute() { return false; }
  hasPointerCapture() { return false; }
  focus() {}
  blur() {}
}

// One wasm page. The copy buffer starts at byte 0 and a paste is staged at PASTE_AT. Sizes of limit
// bytes or more get no room, as sizes over WEB_PASTE_MAX do in the real export.
const PAGE_BYTES = 65536;
const PASTE_AT = 4096;
function fakeWasm() {
  const memory = new ArrayBuffer(PAGE_BYTES);
  const copied = new TextEncoder().encode("copié");
  new Uint8Array(memory).set(copied);
  const wasm = {
    events: [],
    memory: { buffer: memory },
    limit: Infinity,
    web_event: (...args) => wasm.events.push(args),
    web_paste_ptr: (size) => (size > 0 && size < wasm.limit && PASTE_AT + size <= PAGE_BYTES ? PASTE_AT : 0),
    web_copy_ptr: () => 0,
    web_copy_len: () => copied.length,
    web_focused: () => 0,
  };
  return wasm;
}

// The system clipboard. plain is what a paste delivers and writes is what copy and cut store.
const clipboard = {
  plain: "",
  writes: [],
  getData(type) {
    assert.equal(type, "text/plain");
    return this.plain;
  },
  setData: (type, value) => clipboard.writes.push([type, value]),
};

const canvas = new Canvas();
const wasm = fakeWasm();
let frames = 0;
const unbind = bindInput(canvas, wasm, () => { frames += 1; });
const dispatch = (type, props) => {
  const event = new DomEvent(type, props);
  canvas.dispatchEvent(event);
  return event;
};
const paste = () => dispatch("paste", { clipboardData: clipboard });

// A paste with no text, and one too large for wasm, stay prevented and send nothing.
for (const [plain, limit] of [["", Infinity], ["x".repeat(300), 300]]) {
  clipboard.plain = plain;
  wasm.limit = limit;
  assert.equal(paste().defaultPrevented, true, "the default paste must stay prevented");
}
assert.deepEqual(wasm.events, [], "a refused paste sent events");
const pasteRoom = new Uint8Array(wasm.memory.buffer, PASTE_AT);
assert.equal(pasteRoom.some((byte) => byte !== 0), false, "a refused paste wrote to wasm memory");

// One paste writes its UTF-8 with a tab, a CRLF and an LF, then sends one Ctrl+V for all of it. The widget
// reads it through clipboard.get, so line breaks stay and the whole paste is one undo step at any length.
const pasted = `${"x".repeat(200)}\r\n\tindented é 😀\nlast`;
clipboard.plain = pasted;
wasm.limit = Infinity;
frames = 0;
paste();
const bytes = new TextEncoder().encode(pasted);
const staged = new Uint8Array(wasm.memory.buffer, PASTE_AT, bytes.length);
assert.equal(new TextDecoder().decode(staged), pasted, "paste did not reach wasm as UTF-8");
assert.deepEqual(wasm.events, [keyDown(KEY.V, CTRL)], "a paste must send one Ctrl+V and nothing else");
assert.equal(frames, 1, "a paste must schedule one frame");

// Ctrl and Cmd with C, X and V keep their default and send no Key_Down. Each copy, cut and paste then
// reaches the widget from its clipboard event alone.
for (const [key, code, name, modifiers] of [
  ["c", "KeyC", KEY.C, CTRL], ["x", "KeyX", KEY.X, CTRL], ["v", "KeyV", KEY.V, CTRL], ["v", "KeyV", KEY.V, META],
]) {
  wasm.events.length = 0;
  const chord = `${modifiers === META ? "Cmd" : "Ctrl"}+${key.toUpperCase()}`;
  const held = { ctrlKey: modifiers === CTRL, metaKey: modifiers === META };
  const down = dispatch("keydown", { key, code, ...held });
  dispatch("keyup", { key, code, ...held });
  assert.equal(down.defaultPrevented, false, `${chord} keydown was prevented`);
  assert.deepEqual(wasm.events, [keyUp(name, modifiers)], `${chord} keydown sent more than its release`);
}

// Typing still sends Key_Down and Text. A keydown during an IME composition sends nothing, and the
// committed text arrives as Text.
wasm.events.length = 0;
dispatch("keydown", { key: "a", code: "KeyA" });
dispatch("keyup", { key: "a", code: "KeyA" });
dispatch("keydown", { key: "Process", code: "KeyA", isComposing: true });
dispatch("compositionend", { data: "中文" });
assert.deepEqual(
  wasm.events,
  [keyDown(KEY.A, 0), text("a"), keyUp(KEY.A, 0), text("中"), text("文")],
  "typing or IME changed",
);

// Copy and cut send one Key_Down from their event and still store what the widget copied.
for (const [type, name] of [["copy", KEY.C], ["cut", KEY.X]]) {
  wasm.events.length = 0;
  clipboard.writes.length = 0;
  const event = dispatch(type, { clipboardData: clipboard });
  assert.deepEqual(wasm.events, [keyDown(name, CTRL)], `${type} did not send one chord`);
  assert.deepEqual(clipboard.writes, [["text/plain", "copié"]], `${type} did not store the copied text`);
  assert.equal(event.defaultPrevented, true, `${type} default was not prevented`);
}

unbind();
wasm.events.length = 0;
paste();
assert.deepEqual(wasm.events, [], "unbind left the paste listener bound");
console.log("Input adapter passed: paste as one Ctrl+V, chord keydowns, typing, IME, copy, cut, unbind");
