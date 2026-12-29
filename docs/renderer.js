// Gallery renderer. Prefers WebGPU (experimental) using the shared Bifröst WGSL renderer from ./webgpu.mjs,
// and falls back to WebGL2. WebGL2 mirrors vendor/bifrost/gpu/shaders/quad.vert and quad.frag.
// Colors are sRGB and are blended as stored (the non-sRGB-target path of the shader).
// Expected wasm contract: web_quads() and web_pixels() return byte offsets into wasm.memory.buffer;
// web_quads() holds web_quads count * 92 bytes of scene.Quad records; web_pixels() holds w*h R8 bytes.

const WIDTH = 1440;
const HEIGHT = 900;
const QUAD_STRIDE = 92; // scene.Quad: bounds, clip, color, border_color (4 x vec4), radius+border_width, uv, image

const VERT_SRC = `#version 300 es
layout(location=0) in vec4 bounds;
layout(location=1) in vec4 clip;
layout(location=2) in vec4 color;
layout(location=3) in vec4 border;
layout(location=4) in vec2 shape;
layout(location=5) in vec4 uv;
uniform vec2 viewport;
out vec2 point;
flat out vec4 rect;
flat out vec4 mask;
flat out vec4 fill;
flat out vec4 edge;
flat out vec2 style;
out vec2 texcoord;
flat out int glyph;
void main() {
    vec2 unit = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
    point = bounds.xy + unit * bounds.zw;
    rect = bounds;
    mask = clip;
    fill = color;
    edge = border;
    style = shape;
    glyph = any(notEqual(uv, vec4(0.0))) ? 1 : 0;
    texcoord = mix(uv.xy, uv.zw, unit);
    // Top-left origin: logical y grows downward, clip y grows upward.
    gl_Position = vec4(point.x * 2.0 / viewport.x - 1.0, 1.0 - point.y * 2.0 / viewport.y, 0.0, 1.0);
}`;

const FRAG_SRC = `#version 300 es
precision highp float;
precision highp int;
in vec2 point;
flat in vec4 rect;
flat in vec4 mask;
flat in vec4 fill;
flat in vec4 edge;
flat in vec2 style;
in vec2 texcoord;
flat in int glyph;
uniform sampler2D atlas;
out vec4 result;
vec4 premultiply(vec4 c) { return vec4(c.rgb * c.a, c.a); }
void main() {
    vec2 half_size = rect.zw * 0.5;
    float radius = clamp(style.x, 0.0, min(half_size.x, half_size.y));
    vec2 d = abs(point - rect.xy - half_size) - half_size + radius;
    float dist = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - radius;
    float aa = max(fwidth(dist), 0.0001);
    if (any(lessThan(point, mask.xy)) || any(greaterThanEqual(point, mask.xy + mask.zw))) discard;
    float outer = clamp(0.5 - dist / aa, 0.0, 1.0);
    float inner = clamp(0.5 - (dist + max(0.0, style.y)) / aa, 0.0, 1.0);
    if (radius == 0.0 && style.y <= 0.0) { outer = 1.0; inner = 1.0; }
    vec4 base = fill;
    // Glyph coverage: grayscale R8 atlas, bilinear like the Odin sampler.
    if (glyph != 0) base.a *= textureLod(atlas, texcoord, 0.0).r;
    result = premultiply(base) * inner + premultiply(edge) * (outer - inner);
}`;

// Shared validation and wasm-memory reads, used by both backends.

function assertArgs(canvas, wasm) {
    if (!canvas || typeof canvas.getContext !== "function") {
        throw new TypeError("createRenderer: canvas must be a <canvas> element");
    }
    assertWasm(wasm);
}

function assertWasm(wasm) {
    if (!wasm || !(wasm.memory instanceof WebAssembly.Memory)) {
        throw new TypeError("createRenderer: wasm.memory must be a WebAssembly.Memory export");
    }
    for (const name of ["web_quads", "web_pixels", "web_atlas_width", "web_atlas_height", "web_generation"]) {
        if (typeof wasm[name] !== "function") throw new TypeError(`createRenderer: wasm.${name}() export is missing`);
    }
}

function checkRange(wasm, ptr, len, what) {
    const size = wasm.memory.buffer.byteLength;
    if (!Number.isInteger(ptr) || ptr < 0 || !Number.isInteger(len) || len < 0 || ptr + len > size) {
        throw new RangeError(`createRenderer: ${what} at byte ${ptr} (+${len}) lies outside wasm memory (${size} bytes)`);
    }
}

function readAtlas(wasm) {
    const w = wasm.web_atlas_width();
    const h = wasm.web_atlas_height();
    if (!Number.isInteger(w) || !Number.isInteger(h) || w < 0 || h < 0) {
        throw new RangeError(`createRenderer: atlas size ${w}x${h} is invalid`);
    }
    const ptr = wasm.web_pixels();
    checkRange(wasm, ptr, w * h, "atlas pixels");
    return { w, h, ptr };
}

// Validates the quad records for this frame and returns their location in wasm memory.
function readQuads(wasm, count) {
    if (!Number.isInteger(count) || count < 0) {
        throw new RangeError(`draw: count must be a non-negative integer, got ${count}`);
    }
    const ptr = wasm.web_quads();
    const len = count * QUAD_STRIDE;
    checkRange(wasm, ptr, len, "quad buffer");

    // Reject quads this renderer does not implement, before touching any GPU state.
    const view = new DataView(wasm.memory.buffer, ptr, len);
    for (let i = 0; i < count; i++) {
        const o = i * QUAD_STRIDE;
        const image = view.getUint32(o + 88, true);
        if (image !== 0) {
            throw new Error(`draw: quad ${i} samples image ${image}; the gallery renderer supports no image textures`);
        }
        const borderWidth = view.getFloat32(o + 68, true);
        if (borderWidth < 0) {
            throw new Error(`draw: quad ${i} is a backdrop-blur quad (border_width ${borderWidth}); blur is not implemented`);
        }
    }
    return { ptr, len };
}

// WebGPU path. Uses the shared Bifröst WGSL renderer unmodified; quads and atlas are uploaded
// straight from wasm memory. Nothing here touches the canvas, so the caller may create the
// canvas context only after this resolves.
export async function createWebGPUDriver(device, format, wasm) {
    if (!device?.createBuffer || !device?.createCommandEncoder || !device?.queue) {
        throw new TypeError("createWebGPUDriver: device must be a live GPUDevice");
    }
    if (typeof format !== "string" || format === "") {
        throw new TypeError("createWebGPUDriver: format must be a GPUTextureFormat string");
    }
    assertWasm(wasm);

    const { createRenderer: createBifrostRenderer } = await import("./webgpu.mjs");
    const bifrost = await createBifrostRenderer(device, format);

    let quads = null;
    let quadCapacity = 0;
    let generation = null;
    let destroyed = false;

    // Grows geometrically so steady-state frames reuse one buffer.
    function quadBuffer(len) {
        if (quads && quadCapacity >= len) return quads;
        let capacity = Math.max(quadCapacity * 2, QUAD_STRIDE * 64);
        while (capacity < len) capacity *= 2;
        const next = device.createBuffer({ size: capacity, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
        quads?.destroy();
        quads = next;
        quadCapacity = capacity;
        return quads;
    }

    function syncAtlas() {
        const gen = wasm.web_generation();
        if (gen === generation) return;
        const { w, h, ptr } = readAtlas(wasm);
        if (w > 0 && h > 0) {
            bifrost.updateAtlas(new Uint8Array(wasm.memory.buffer, ptr, w * h), w, h);
        } else {
            bifrost.updateAtlas(new Uint8Array(1), 1, 1);
        }
        generation = gen;
    }

    function draw(view, count) {
        if (destroyed) throw new Error("draw: renderer is destroyed");
        if (!view) throw new TypeError("draw: a color texture view is required");
        const { ptr, len } = readQuads(wasm, count);
        syncAtlas();

        if (count > 0) {
            // Queue writes are ordered before the submit below, and after the previous frame's submit.
            device.queue.writeBuffer(quadBuffer(len), 0, new Uint8Array(wasm.memory.buffer, ptr, len));
        }
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginRenderPass({
            colorAttachments: [{ view, loadOp: "clear", storeOp: "store", clearValue: { r: 0, g: 0, b: 0, a: 0 } }],
        });
        if (count > 0) bifrost.record(pass, quads, count, WIDTH, HEIGHT);
        pass.end();
        device.queue.submit([encoder.finish()]);
    }

    function destroy() {
        if (destroyed) return;
        destroyed = true;
        bifrost.destroy();
        quads?.destroy();
        quads = null;
        quadCapacity = 0;
    }

    return { draw, destroy };
}

// Tries WebGPU. Resolves to a draw function, or null when WebGPU is unavailable at any step
// before the canvas is bound. Everything created on the way is released on failure.
async function openWebGPU(canvas, wasm) {
    const gpu = globalThis.navigator?.gpu;
    if (!gpu) return null;

    let device = null;
    let driver = null;
    let format = null;
    try {
        const adapter = await gpu.requestAdapter();
        if (!adapter) throw new Error("no GPU adapter");
        device = await adapter.requestDevice();
        format = gpu.getPreferredCanvasFormat();
        driver = await createWebGPUDriver(device, format, wasm);
    } catch (error) {
        driver?.destroy();
        device?.destroy();
        console.warn(`createRenderer: WebGPU unavailable, using WebGL2 (${error?.message ?? error})`);
        return null;
    }

    // Only now is the canvas bound to a WebGPU context.
    const context = canvas.getContext("webgpu");
    if (!context) {
        driver.destroy();
        device.destroy();
        console.warn("createRenderer: canvas.getContext('webgpu') returned null, using WebGL2");
        return null;
    }
    try {
        context.configure({ device, format, alphaMode: "premultiplied" });
    } catch (error) {
        // The canvas is already bound to WebGPU, so WebGL2 cannot take over this canvas.
        driver.destroy();
        context.unconfigure();
        device.destroy();
        throw error;
    }

    let destroyed = false;
    const draw = function draw(count) {
        if (destroyed) throw new Error("draw: renderer is destroyed");
        driver.draw(context.getCurrentTexture().createView(), count);
    };
    draw.backend = "WebGPU";
    draw.destroy = function destroy() {
        if (destroyed) return;
        destroyed = true;
        driver.destroy();
        context.unconfigure();
        device.destroy();
    };
    return draw;
}

// Resolves to draw(count), with draw.backend ("WebGPU" or "WebGL2") and draw.destroy().
export async function createRenderer(canvas, wasm) {
    assertArgs(canvas, wasm);
    canvas.width = WIDTH;
    canvas.height = HEIGHT;
    const webgpu = await openWebGPU(canvas, wasm);
    return webgpu ?? createWebGLRenderer(canvas, wasm);
}

// WebGL2 path.
export function createWebGLRenderer(canvas, wasm) {
    assertArgs(canvas, wasm);
    canvas.width = WIDTH;
    canvas.height = HEIGHT;
    const gl = canvas.getContext("webgl2", { antialias: false, alpha: true, premultipliedAlpha: true, depth: false, stencil: false });
    if (!gl) throw new Error("createRenderer: WebGL2 unavailable (getContext('webgl2') returned null; the canvas may already have another context)");

    const compile = (type, src, label) => {
        const shader = gl.createShader(type);
        gl.shaderSource(shader, src);
        gl.compileShader(shader);
        if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
            const log = gl.getShaderInfoLog(shader);
            gl.deleteShader(shader);
            throw new Error(`createRenderer: ${label} shader failed to compile: ${log}`);
        }
        return shader;
    };
    const program = gl.createProgram();
    const shaders = [];
    try {
        for (const [type, src, label] of [[gl.VERTEX_SHADER, VERT_SRC, "vertex"], [gl.FRAGMENT_SHADER, FRAG_SRC, "fragment"]]) {
            const shader = compile(type, src, label);
            shaders.push(shader);
            gl.attachShader(program, shader);
        }
        gl.linkProgram(program);
        if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
            throw new Error(`createRenderer: program failed to link: ${gl.getProgramInfoLog(program)}`);
        }
    } catch (error) {
        for (const shader of shaders) gl.deleteShader(shader);
        gl.deleteProgram(program);
        throw error;
    }
    // Linked programs keep their shaders alive internally; the handles are no longer needed.
    for (const shader of shaders) gl.deleteShader(shader);

    gl.useProgram(program);
    const viewportLoc = gl.getUniformLocation(program, "viewport");
    gl.uniform1i(gl.getUniformLocation(program, "atlas"), 0);

    // One instance per quad; each attribute reads a slice of the wasm-memory record in place.
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    const instances = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, instances);
    const fields = [[0, 4, 0], [1, 4, 16], [2, 4, 32], [3, 4, 48], [4, 2, 64], [5, 4, 72]];
    for (const [loc, size, offset] of fields) {
        gl.enableVertexAttribArray(loc);
        gl.vertexAttribPointer(loc, size, gl.FLOAT, false, QUAD_STRIDE, offset);
        gl.vertexAttribDivisor(loc, 1);
    }

    const atlas = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, atlas);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);

    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); // premultiplied over
    gl.viewport(0, 0, WIDTH, HEIGHT);

    let generation = null;
    const uploadAtlas = () => {
        const { w, h, ptr } = readAtlas(wasm);
        gl.bindTexture(gl.TEXTURE_2D, atlas);
        if (w > 0 && h > 0) {
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, w, h, 0, gl.RED, gl.UNSIGNED_BYTE, new Uint8Array(wasm.memory.buffer, ptr, w * h));
        } else {
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, 1, 1, 0, gl.RED, gl.UNSIGNED_BYTE, new Uint8Array(1));
        }
    };

    let destroyed = false;
    const draw = function draw(count) {
        if (destroyed) throw new Error("draw: renderer is destroyed");
        const { ptr, len } = readQuads(wasm, count);

        const gen = wasm.web_generation();
        if (gen !== generation) {
            uploadAtlas();
            generation = gen;
        }

        gl.clearColor(0, 0, 0, 0);
        gl.clear(gl.COLOR_BUFFER_BIT);
        if (count === 0) return;

        gl.useProgram(program);
        gl.uniform2f(viewportLoc, WIDTH, HEIGHT);
        gl.bindVertexArray(vao);
        gl.bindBuffer(gl.ARRAY_BUFFER, instances);
        gl.bufferData(gl.ARRAY_BUFFER, new Uint8Array(wasm.memory.buffer, ptr, len), gl.DYNAMIC_DRAW);
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, atlas);
        gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
    };

    draw.backend = "WebGL2";
    draw.destroy = function destroy() {
        if (destroyed) return;
        destroyed = true;
        gl.deleteTexture(atlas);
        gl.deleteBuffer(instances);
        gl.deleteVertexArray(vao);
        gl.deleteProgram(program);
        gl.getExtension("WEBGL_lose_context")?.loseContext();
    };
    return draw;
}
