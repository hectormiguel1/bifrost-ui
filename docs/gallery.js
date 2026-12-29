import { createRenderer } from './renderer.js';
import { bindInput } from './input.js';

const canvas = document.getElementById('gallery');
const preview = document.getElementById('preview');
const stage = document.getElementById('stage');
const status = document.getElementById('status');
const fullscreenButton = document.getElementById('fullscreen');

const SETTLE_FRAMES = 2;
const ANIMATION_INTERVAL = 33; // ms, about 30 fps
const ANIMATED_PAGES = new Set([2, 4, 9, 10]); // Controls, Overlays, Charts, Motion

let wasm = null;
let draw = null;
let cleanupInput = null;
let active = false;
let revealed = false;
let stopped = false;
let rendererPending = false;
let settle = 0;
let dirty = false;
let raf = 0;
let animTimer = 0;
let lastStatus = '';

function plainReason(error, fallback) {
    const message = error instanceof Error ? error.message : String(error ?? '');
    if (/runtime is missing/i.test(message)) return 'the gallery runtime did not load';
    if (/could not load gallery\.wasm/i.test(message)) return 'the gallery file could not be loaded';
    if (/initialization failed/i.test(message)) return 'the gallery could not start';
    if (/webgl|webgpu|gpu|shader|program failed|context|device/i.test(message)) {
        return 'graphics are not available in this browser';
    }
    if (/createRenderer|draw:|destroyed/i.test(message)) return 'the renderer could not start';
    return fallback ?? 'something went wrong while starting the live gallery';
}

function updateStatus() {
    if (!wasm || !draw) return;
    const page = wasm.web_page() + 1;
    const theme = wasm.web_light() ? 'Light' : 'Dark';
    const backend = draw.backend ?? 'Renderer';
    const text = `${backend} · Page ${page} · ${theme}`;
    if (text !== lastStatus) {
        lastStatus = text;
        status.textContent = text;
        status.title = '';
    }
}

function showNote(text, error) {
    if (error) console.error('Bifrost UI gallery:', error);
    status.textContent = text;
    status.title = text;
    lastStatus = text;
}

function reveal() {
    revealed = true;
    preview.hidden = true;
    canvas.hidden = false;
    updateStatus();
}

function clearAnimation() {
    if (animTimer) {
        clearTimeout(animTimer);
        animTimer = 0;
    }
}

function cancelScheduled() {
    if (raf) {
        cancelAnimationFrame(raf);
        raf = 0;
    }
    clearAnimation();
    dirty = false;
    settle = 0;
}

function releaseInput() {
    if (!cleanupInput) return;
    const cleanup = cleanupInput;
    cleanupInput = null;
    try {
        cleanup();
    } catch (error) {
        console.error('Bifrost UI gallery input cleanup failed:', error);
    }
}

function releaseDraw() {
    if (!draw) return;
    const renderer = draw;
    draw = null;
    try {
        renderer.destroy?.();
    } catch (error) {
        console.error('Bifrost UI gallery renderer cleanup failed:', error);
    }
}

function releaseWasm() {
    if (!wasm) return;
    const instance = wasm;
    wasm = null;
    try {
        if (typeof instance.web_destroy === 'function') instance.web_destroy();
    } catch (error) {
        console.error('Bifrost UI gallery wasm cleanup failed:', error);
    }
    try {
        if (typeof instance._end === 'function') instance._end();
    } catch (error) {
        console.error('Bifrost UI gallery wasm end failed:', error);
    }
}

// Releases resources in order: input, renderer, wasm cleanup, wasm end. Each reference is
// cleared before use, so repeated calls never double-destroy anything.
function cleanup() {
    releaseInput();
    releaseDraw();
    // While createRenderer is still resolving there is no draw function yet. Keep wasm alive
    // until it settles, so draw.destroy() always runs before wasm cleanup.
    if (rendererPending) return;
    releaseWasm();
}

function fail(error, reason) {
    if (stopped) return;
    stopped = true;
    active = false;
    cancelScheduled();
    cleanup();
    canvas.hidden = true;
    preview.hidden = false;
    const text = `Live gallery unavailable, showing static preview: ${plainReason(error, reason)}`;
    status.textContent = text;
    status.title = text;
    console.error('Bifrost UI gallery:', error);
}

function shutdown() {
    stopped = true;
    active = false;
    cancelScheduled();
    cleanup();
}

function isAnimatedPage() {
    return wasm !== null && ANIMATED_PAGES.has(wasm.web_page());
}

function scheduleFrame() {
    if (active && !stopped && !raf && !document.hidden) {
        raf = requestAnimationFrame(frame);
    }
}

function scheduleAnimation() {
    if (animTimer || !active || stopped || document.hidden || !draw || !isAnimatedPage()) return;
    animTimer = setTimeout(animationTick, ANIMATION_INTERVAL);
}

function syncAnimation() {
    if (active && !stopped && !document.hidden && draw && isAnimatedPage()) {
        scheduleAnimation();
    } else {
        clearAnimation();
    }
}

function paint() {
    if (!active || stopped || !draw || !wasm) return false;
    try {
        draw(wasm.web_frame());
    } catch (error) {
        fail(error, 'the gallery stopped drawing unexpectedly');
        return false;
    }
    return true;
}

function frame() {
    raf = 0;
    if (!active || stopped || document.hidden) return;

    let painted = false;
    if (dirty) {
        dirty = false;
        settle = SETTLE_FRAMES;
        painted = paint();
    } else if (settle > 0) {
        settle -= 1;
        painted = paint();
    }
    if (!painted) {
        syncAnimation();
        return;
    }

    if (!revealed) {
        if (settle === 0) reveal();
    } else {
        updateStatus();
    }

    if (settle > 0) scheduleFrame();
    syncAnimation();
}

function animationTick() {
    animTimer = 0;
    if (!active || stopped || document.hidden || !draw || !isAnimatedPage()) return;

    if (!raf) {
        if (settle > 0) settle -= 1;
        if (paint()) {
            if (!revealed) {
                if (settle === 0) reveal();
            } else {
                updateStatus();
            }
            if (settle > 0) scheduleFrame();
        } else {
            syncAnimation();
            return;
        }
    }
    scheduleAnimation();
}

function invalidate() {
    if (!active || stopped) return;
    dirty = true;
    scheduleFrame();
    syncAnimation();
}

document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
        if (raf) {
            cancelAnimationFrame(raf);
            raf = 0;
        }
        clearAnimation();
        return;
    }
    if (!active || stopped) return;
    if (isAnimatedPage()) dirty = true;
    scheduleFrame();
    syncAnimation();
});

window.addEventListener('pagehide', (event) => {
    if (event.persisted) return;
    shutdown();
});

window.addEventListener('pageshow', (event) => {
    if (!event.persisted || !active || stopped) return;
    if (isAnimatedPage()) dirty = true;
    scheduleFrame();
    syncAnimation();
});

fullscreenButton.addEventListener('click', () => {
    const pending = document.fullscreenElement ? document.exitFullscreen?.() : stage.requestFullscreen?.();
    if (!pending) {
        showNote('Fullscreen is not available in this browser');
        return;
    }
    pending.catch((error) => showNote('Fullscreen could not be opened', error));
});

async function start() {
    try {
        const odin = window.odin;
        if (!odin?.setupDefaultImports || !odin?.WasmMemoryInterface) {
            throw new Error('Odin WASM runtime is missing. Load odin.js before gallery.js.');
        }

        const memory = new odin.WasmMemoryInterface();
        memory.setIntSize(4);
        const imports = odin.setupDefaultImports(memory, null, memory.memory);

        // Same sequence as Odin's runWasm through _start, but the module stays live until cleanup.
        const response = await fetch('./gallery.wasm');
        if (stopped) {
            cleanup();
            return;
        }
        if (response.ok === false) {
            throw new Error(`Could not load gallery.wasm (HTTP ${response.status})`);
        }
        const bytes = await response.arrayBuffer();
        if (stopped) {
            cleanup();
            return;
        }
        const { instance } = await WebAssembly.instantiate(bytes, imports);
        if (stopped) {
            cleanup();
            return;
        }

        wasm = instance.exports;
        memory.setExports(wasm);
        if (wasm.memory) memory.setMemory(wasm.memory);
        if (wasm._start) wasm._start();

        if (wasm.web_init() !== 1) {
            throw new Error('Gallery initialization failed (web_init did not return 1)');
        }

        rendererPending = true;
        let renderer = null;
        try {
            renderer = await createRenderer(canvas, wasm);
        } finally {
            rendererPending = false;
        }
        draw = renderer;
        if (stopped) {
            cleanup();
            return;
        }

        cleanupInput = bindInput(canvas, wasm, invalidate);
        if (stopped) {
            cleanup();
            return;
        }

        active = true;
        dirty = true;
        scheduleFrame();
        syncAnimation();
    } catch (error) {
        if (stopped) {
            cleanup();
        } else {
            fail(error);
        }
    }
}

start();
