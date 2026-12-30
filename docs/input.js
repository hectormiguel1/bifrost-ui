// Browser input for the live Bifrost canvas. Enum orders mirror vendor/bifrost/input/input.odin.
// Pointer coordinates map to 1440x900 logical space by the canvas's current on-screen size.
const enumOf = (names) => Object.fromEntries(names.map((n, i) => [n, i]));

const Kind = enumOf(["Move", "Down", "Up", "Scroll", "Key_Down", "Key_Up", "Text", "Blur", "Leave"]);
const Button = enumOf(["Primary", "Secondary", "Middle"]);
const Key = enumOf([
  "Unknown", "Tab", "Enter", "Space", "Escape", "Left", "Right", "Up", "Down", "Home", "End",
  "Backspace", "Delete", "A", "C", "V", "X", "W", "S", "D", "Q", "E", "F", "Y", "Z", "K", "Page_Up", "Page_Down",
  "B", "G", "H", "I", "J", "L", "M", "N", "O", "P", "R", "T", "U",
  "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
  "D0", "D1", "D2", "D3", "D4", "D5", "D6", "D7", "D8", "D9",
  "Comma", "Period", "Slash", "Semicolon", "Apostrophe", "Minus", "Equal", "Backslash",
  "Bracket_Left", "Bracket_Right", "Grave",
]);

// DOM pointer button 0, 1, 2 is Primary, Middle, Secondary.
const BUTTON = [Button.Primary, Button.Middle, Button.Secondary];

// Bifrost multiplies a scroll delta by 36. DOM deltas are scaled so one unit matches one wheel notch.
// deltaMode: 0 = pixels, 1 = lines, 2 = pages.
const WHEEL_UNIT = { 0: 1 / 36, 1: 1, 2: 25 };

const CODE_NAMES = {
  Tab: "Tab", Enter: "Enter", NumpadEnter: "Enter", Space: "Space", Escape: "Escape",
  ArrowLeft: "Left", ArrowRight: "Right", ArrowUp: "Up", ArrowDown: "Down",
  Home: "Home", End: "End", PageUp: "Page_Up", PageDown: "Page_Down",
  Backspace: "Backspace", Delete: "Delete",
  Comma: "Comma", Period: "Period", Slash: "Slash", Semicolon: "Semicolon", Quote: "Apostrophe",
  Minus: "Minus", Equal: "Equal", Backslash: "Backslash",
  BracketLeft: "Bracket_Left", BracketRight: "Bracket_Right", Backquote: "Grave",
};

// Physical key position (e.code) names the key, as SDL scancodes do. Ctrl and Meta chords use the
// letter the layout produces, as SDL does for shortcuts.
function keyOf(e) {
  let name = CODE_NAMES[e.code];
  if (!name) {
    const m = /^(?:Key([A-Z])|Digit([0-9])|(F\d+))$/.exec(e.code);
    name = m && (m[1] || (m[2] ? "D" + m[2] : m[3]));
  }
  if ((e.ctrlKey || e.metaKey) && /^[a-zA-Z]$/.test(e.key)) name = e.key.toUpperCase();
  return Key[name] ?? Key.Unknown;
}

// Printable text only. Ctrl alone and Meta chords are shortcuts. Ctrl+Alt is AltGr on Windows.
function codepointOf(e) {
  if (e.metaKey || (e.ctrlKey && !e.altKey)) return 0;
  const chars = [...e.key];
  return chars.length === 1 ? chars[0].codePointAt(0) : 0;
}

// Ctrl or Meta chords that the widget handles. Other chords (reload, zoom, new tab, close tab) stay
// with the browser.
const WIDGET_CHORD_KEYS = new Set([Key.A, Key.Z, Key.Y, Key.F, Key.H, Key.Backspace, Key.Delete]);

// Copy, cut and paste send their Key_Down from their clipboard events, so their keydown sends nothing.
// A paste's text arrives with its event, after the keydown.
function isClipboardChord(e) {
  return (e.ctrlKey || e.metaKey) && !e.altKey && ["c", "x", "v"].includes(e.key.toLowerCase());
}

const mods = (e) => (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0);

export function bindInput(canvas, wasm, invalidate) {
  // Physical code to key, so a release reports the key its press reported, as events.odin does.
  const held = new Map();
  const ac = new AbortController();
  const { signal } = ac;

  const send = (kind, x = 0, y = 0, dx = 0, dy = 0, key = 0, modifiers = 0, codepoint = 0, button = 0) => {
    wasm.web_event(kind, x, y, dx, dy, key, modifiers, codepoint, button);
    invalidate();
  };

  const sendText = (text, modifiers = 0) => {
    for (const ch of text) {
      const codepoint = ch.codePointAt(0);
      // Skip control characters, such as CR and LF, so a committed line break does not become stray text.
      if (codepoint >= 32 && codepoint !== 127) send(Kind.Text, 0, 0, 0, 0, 0, modifiers, codepoint);
    }
  };

  const at = (e) => {
    const r = canvas.getBoundingClientRect();
    return [((e.clientX - r.left) * 1440) / r.width, ((e.clientY - r.top) * 900) / r.height];
  };

  const pointer = (kind, e) => {
    const [x, y] = at(e);
    send(kind, x, y, 0, 0, 0, mods(e), 0, BUTTON[e.button] ?? Button.Primary);
  };

  canvas.style.touchAction = "none";
  if (!canvas.hasAttribute("tabindex")) canvas.tabIndex = 0;

  canvas.addEventListener("contextmenu", (e) => e.preventDefault(), { signal });

  canvas.addEventListener(
    "pointerdown",
    (e) => {
      canvas.focus({ preventScroll: true });
      if (e.isTrusted) canvas.setPointerCapture(e.pointerId);
      pointer(Kind.Down, e);
    },
    { signal },
  );

  const releaseCapture = (e) => {
    if (canvas.hasPointerCapture(e.pointerId)) canvas.releasePointerCapture(e.pointerId);
  };

  canvas.addEventListener(
    "pointerup",
    (e) => {
      releaseCapture(e);
      pointer(Kind.Up, e);
    },
    { signal },
  );

  // A cancelled press sends Blur instead of Up, so the widget drops the press without a click.
  canvas.addEventListener(
    "pointercancel",
    (e) => {
      releaseCapture(e);
      send(Kind.Blur);
    },
    { signal },
  );

  canvas.addEventListener("pointermove", (e) => pointer(Kind.Move, e), { signal });
  canvas.addEventListener("pointerleave", (e) => pointer(Kind.Leave, e), { signal });

  // DOM deltaY is positive toward the user. SDL wheel.y is positive away from the user, so negate it.
  canvas.addEventListener(
    "wheel",
    (e) => {
      // Ctrl or Meta with the wheel is browser zoom. Leave that event unhandled.
      if (e.ctrlKey || e.metaKey) return;
      e.preventDefault();
      const [x, y] = at(e);
      const unit = WHEEL_UNIT[e.deltaMode] ?? WHEEL_UNIT[0];
      send(Kind.Scroll, x, y, e.deltaX * unit, -e.deltaY * unit, 0, mods(e));
    },
    { passive: false, signal },
  );

  canvas.addEventListener(
    "blur",
    () => {
      held.clear();
      send(Kind.Blur);
    },
    { signal },
  );

  // IME composition. Keydowns during composition are skipped. The committed text arrives on compositionend.
  canvas.addEventListener(
    "compositionend",
    (e) => {
      sendText(e.data ?? "");
    },
    { signal },
  );

  // Paste stages the UTF-8 text in a wasm buffer and sends one Ctrl+V. The widget reads it through its
  // clipboard, so line breaks and tabs stay and one undo reverts the whole paste. Zero bytes, or a size
  // wasm refuses, sends nothing. The default paste is prevented.
  canvas.addEventListener(
    "paste",
    (e) => {
      e.preventDefault();
      const bytes = new TextEncoder().encode(e.clipboardData?.getData("text/plain") ?? "");
      const ptr = wasm.web_paste_ptr(bytes.length) >>> 0;
      if (!ptr) return;
      new Uint8Array(wasm.memory.buffer, ptr, bytes.length).set(bytes);
      send(Kind.Key_Down, 0, 0, 0, 0, Key.V, mods(e) | 2);
    },
    { signal },
  );

  // Copy and cut are synchronous. The widget writes its selection into the copy buffer during the
  // Key_Down, and the event reads that buffer back into the clipboard. Without clipboardData, nothing is sent.
  const copyOrCut = (e, key) => {
    if (!e.clipboardData) return;
    send(Kind.Key_Down, 0, 0, 0, 0, key, mods(e) | 2);
    const len = wasm.web_copy_len();
    if (len > 0) {
      const bytes = new Uint8Array(wasm.memory.buffer, wasm.web_copy_ptr(), len);
      e.clipboardData.setData("text/plain", new TextDecoder().decode(bytes));
      e.preventDefault();
    }
  };

  canvas.addEventListener("copy", (e) => copyOrCut(e, Key.C), { signal });
  canvas.addEventListener("cut", (e) => copyOrCut(e, Key.X), { signal });

  // Keys reach this listener only while the canvas has focus, so the browser keeps its shortcuts.
  canvas.addEventListener(
    "keydown",
    (e) => {
      // Skip keys that belong to an IME composition, including the keyCode 229 keydown.
      if (e.isComposing || e.keyCode === 229) return;

      const key = keyOf(e);
      held.set(e.code, key);
      // Space and Enter do not repeat as widget presses, as in events.odin. Their text still repeats.
      if (!isClipboardChord(e) && !(e.repeat && (key === Key.Space || key === Key.Enter))) {
        send(Kind.Key_Down, 0, 0, 0, 0, key, mods(e));
      }
      const codepoint = codepointOf(e);
      if (codepoint) send(Kind.Text, 0, 0, 0, 0, 0, mods(e), codepoint);

      // Escape hands focus back to the DOM when no widget has focus.
      if (key === Key.Escape && !wasm.web_focused()) {
        canvas.blur();
        return;
      }

      // Keep widget keys (Tab, arrows, Space, Ctrl+F, Ctrl+H, undo) from scrolling or triggering browser
      // shortcuts. Function keys, Alt chords, and Ctrl or Meta chords outside WIDGET_CHORD_KEYS stay with
      // the browser. Copy, cut and paste keep their browser default so their events still fire.
      const chord = e.ctrlKey || e.metaKey;
      const widgetKey =
        key !== Key.Unknown &&
        !e.altKey &&
        !/^F\d+$/.test(e.code) &&
        (!chord || WIDGET_CHORD_KEYS.has(key));
      if (widgetKey) e.preventDefault();
    },
    { signal },
  );

  canvas.addEventListener(
    "keyup",
    (e) => {
      const key = held.get(e.code) ?? keyOf(e);
      held.delete(e.code);
      send(Kind.Key_Up, 0, 0, 0, 0, key, mods(e));
    },
    { signal },
  );

  return () => ac.abort();
}
