// Run from the checkout root after tools/web.sh build. The optional WEBGPU_MODULE
// mode uses a Node WebGPU binding to render the same gallery frames offscreen.
import assert from "node:assert/strict";
import fs from "node:fs";
import { bindInput } from "../docs/input.js";
import { createRequire } from "node:module";
import { pathToFileURL } from "node:url";

const root = new URL("../", import.meta.url);
const file = (path) => new URL(path, root);
const require = createRequire(import.meta.url);
globalThis.window = globalThis;
require("../docs/odin.js");

const odin = globalThis.odin;
assert(odin?.setupDefaultImports && odin?.WasmMemoryInterface, "Odin WASM runtime did not load");
const memory = new odin.WasmMemoryInterface();
memory.setIntSize(4);
const imports = odin.setupDefaultImports(memory, null, memory.memory);
const { instance } = await WebAssembly.instantiate(fs.readFileSync(file("docs/gallery.wasm")), imports);
const wasm = instance.exports;
memory.setExports(wasm);
if (wasm.memory) memory.setMemory(wasm.memory);
if (wasm._start) wasm._start();
assert.equal(wasm.web_init(), 1, "web_init failed");

function frame() {
  const count = wasm.web_frame();
  assert(count > 0, "web_frame returned no quads");
  const ptr = wasm.web_quads() >>> 0;
  const bytes = count * 92;
  assert.equal(ptr % 4, 0, "quad data is not 4-byte aligned");
  assert(ptr + bytes <= wasm.memory.buffer.byteLength, "quad data lies outside WASM memory");
  const view = new DataView(wasm.memory.buffer, ptr, bytes);
  for (let i = 0; i < count; i++) {
    assert.equal(view.getUint32(i * 92 + 88, true), 0, `quad ${i} has an unsupported image offset`);
  }
  const atlasWidth = wasm.web_atlas_width();
  const atlasHeight = wasm.web_atlas_height();
  const atlasPtr = wasm.web_pixels() >>> 0;
  assert(atlasWidth > 0 && atlasHeight > 0, "font atlas is empty");
  assert(atlasPtr + atlasWidth * atlasHeight <= wasm.memory.buffer.byteLength, "font atlas lies outside WASM memory");
  return { count, ptr };
}

const click = (x, y) => {
  wasm.web_event(1, x, y, 0, 0, 0, 0, 0, 0); // Down
  wasm.web_event(2, x, y, 0, 0, 0, 0, 0, 0); // Up
  frame();
};
const settle = (frames = 3) => {
  for (let i = 0; i < frames; i++) frame();
};

const ys = [103, 134, 195, 225, 257, 290, 350, 383, 414, 475, 507, 537];
const TREES_PAGE = 0; // PAGES[0] in examples/gallery/main.odin
for (let page = 0; page < ys.length; page++) {
  settle(3);
  click(50, ys[page]);
  assert.equal(wasm.web_page(), page, `sidebar click at y=${ys[page]} selected the wrong page`);
}

// Exercise the browser adapter with the real editor and its 80-entry history.
click(50, ys[7]);
settle(3);
click(348, 197);
const canvas = Object.assign(new EventTarget(), { style: {}, hasAttribute: () => true });
const unbind = bindInput(canvas, wasm, () => {});
const emit = (type, props) => canvas.dispatchEvent(Object.assign(new Event(type, { cancelable: true }), props));
function chord(key) {
  const keys = { key, code: "Key" + key.toUpperCase(), ctrlKey: true };
  emit("keydown", keys);
  emit("keyup", keys);
  frame();
}
function copyAll() {
  chord("a");
  let text;
  emit("copy", { clipboardData: { setData: (_, value) => { text = value; } } });
  return text;
}
const original = copyAll();
assert.match(original, /^package scene/);
assert.notEqual(wasm.web_paste_ptr(65536), 0, "64 KiB paste should fit");
assert.equal(wasm.web_paste_ptr(65537), 0, "oversized paste should be refused");
const pasted = "café\r\n\t" + "0123456789".repeat(12) + "\nend";
chord("v");
emit("paste", { clipboardData: { getData: () => pasted } });
settle(3);
assert.equal(copyAll(), pasted.replace("\r\n", "\n"));
chord("z");
assert.equal(copyAll(), original, "one undo must restore all replaced lines");
unbind();
console.log("Editor paste passed with Unicode, indentation, line breaks and one undo");

const theme = wasm.web_light();
click(32, 872);
assert.equal(wasm.web_light(), theme ? 0 : 1, "theme toggle did not change the theme");
settle(3);
click(50, ys[TREES_PAGE]);
assert.equal(wasm.web_page(), TREES_PAGE, "Trees click selected the wrong page");
settle(3);
const { count, ptr } = frame();
console.log(`Gallery smoke passed: init, ${count} quads at byte ${ptr}, 12 sidebar clicks, theme toggle`);

if (process.env.WEBGPU_MODULE) {
  assert(process.env.WEBGPU_MODULE.startsWith("/"), "WEBGPU_MODULE must be an absolute module path");
  const { create, globals } = await import(pathToFileURL(process.env.WEBGPU_MODULE).href);
  Object.assign(globalThis, globals);
  const gpu = create([]);
  const adapter = await gpu.requestAdapter();
  assert(adapter, "WebGPU adapter required");
  const device = await adapter.requestDevice();
  const format = "rgba8unorm";
  let driver;
  device.pushErrorScope("validation");
  try {
    const { createWebGPUDriver } = await import(file("docs/renderer.js"));
    driver = await createWebGPUDriver(device, format, wasm);
    const width = 1440;
    const height = 900;
    const bytesPerRow = 5888;
    const texture = device.createTexture({
      size: { width, height }, format,
      usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC,
    });
    const readback = device.createBuffer({
      size: bytesPerRow * height,
      usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ,
    });
    try {
      driver.draw(texture.createView(), count);
      const encoder = device.createCommandEncoder();
      encoder.copyTextureToBuffer({ texture }, { buffer: readback, bytesPerRow }, { width, height });
      device.queue.submit([encoder.finish()]);
      await readback.mapAsync(GPUMapMode.READ);
      const padded = new Uint8Array(readback.getMappedRange());
      const pixels = Buffer.alloc(width * height * 4);
      for (let y = 0; y < height; y++) {
        pixels.set(padded.subarray(y * bytesPerRow, y * bytesPerRow + width * 4), y * width * 4);
      }
      const colors = new Set();
      for (let i = 0; i < pixels.length; i += 4) {
        if (pixels[i + 3] !== 0) colors.add(`${pixels[i]},${pixels[i + 1]},${pixels[i + 2]},${pixels[i + 3]}`);
        if (colors.size > 32) break;
      }
      assert(colors.size > 8, `render had too little pixel variety (${colors.size} colors)`);
      if (process.env.WEBGPU_PIXELS) fs.writeFileSync(process.env.WEBGPU_PIXELS, pixels);
      console.log(`WebGPU smoke passed: ${colors.size}+ visible colors${process.env.WEBGPU_PIXELS ? `; pixels saved to ${process.env.WEBGPU_PIXELS}` : ""}`);
    } finally {
      readback.destroy();
      texture.destroy();
    }
  } finally {
    driver?.destroy();
    const validationError = await device.popErrorScope();
    device.destroy();
    gpu.destroy?.();
    assert.equal(validationError, null, `WebGPU validation error: ${validationError?.message ?? validationError}`);
  }
}

wasm.web_destroy();
wasm._end?.();
