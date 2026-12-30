const shader = /* wgsl */ `
struct Frame {
    viewport: vec2f,
    srgb: u32,
};

@group(0) @binding(0) var<uniform> frame: Frame;
@group(0) @binding(1) var source_texture: texture_2d<f32>;
@group(0) @binding(2) var source_sampler: sampler;

struct VertexIn {
    @location(0) bounds: vec4f,
    @location(1) clip: vec4f,
    @location(2) color: vec4f,
    @location(3) border: vec4f,
    @location(4) shape: vec2f,
    @location(5) uv: vec4f,
    @location(6) image: u32,
    @builtin(vertex_index) vertex: u32,
};

struct VertexOut {
    @builtin(position) position: vec4f,
    @location(0) point: vec2f,
    @location(1) @interpolate(flat) rect: vec4f,
    @location(2) @interpolate(flat) mask: vec4f,
    @location(3) @interpolate(flat) fill: vec4f,
    @location(4) @interpolate(flat) edge: vec4f,
    @location(5) @interpolate(flat) style: vec2f,
    @location(6) texcoord: vec2f,
    @location(7) @interpolate(flat) glyph: u32,
    @location(8) @interpolate(flat) image: u32,
};

@vertex fn vs_main(input: VertexIn) -> VertexOut {
    let unit = vec2f(f32(input.vertex & 1u), f32(input.vertex >> 1u));
    let point = input.bounds.xy + unit * input.bounds.zw;
    var out: VertexOut;
    out.position = vec4f(point.x * 2.0 / frame.viewport.x - 1.0,
                         1.0 - point.y * 2.0 / frame.viewport.y, 0.0, 1.0);
    out.point = point;
    out.rect = input.bounds;
    out.mask = input.clip;
    out.fill = input.color;
    out.edge = input.border;
    out.style = input.shape;
    out.texcoord = mix(input.uv.xy, input.uv.zw, unit);
    out.glyph = select(0u, 1u, any(input.uv != vec4f(0.0)));
    out.image = input.image;
    return out;
}

fn premultiply(color: vec4f) -> vec4f {
    var rgb = color.rgb;
    if (frame.srgb != 0u) {
        rgb = select(rgb / 12.92, pow((rgb + 0.055) / 1.055, vec3f(2.4)), rgb > vec3f(0.04045));
    }
    return vec4f(rgb * color.a, color.a);
}

@fragment fn fs_main(input: VertexOut) -> @location(0) vec4f {
    let half_size = input.rect.zw * 0.5;
    let radius = clamp(input.style.x, 0.0, min(half_size.x, half_size.y));
    let d = abs(input.point - input.rect.xy - half_size) - half_size + radius;
    let dist = length(max(d, vec2f(0.0))) + min(max(d.x, d.y), 0.0) - radius;
    let aa = max(fwidth(dist), 0.0001);
    if (any(input.point < input.mask.xy) || any(input.point >= input.mask.xy + input.mask.zw)) { discard; }
    var outer = clamp(0.5 - dist / aa, 0.0, 1.0);
    var inner = clamp(0.5 - (dist + max(0.0, input.style.y)) / aa, 0.0, 1.0);
    if (radius == 0.0 && input.style.y <= 0.0) { outer = 1.0; inner = 1.0; }
    var base = input.fill;
    if (input.glyph != 0u) {
        let ink = textureSampleLevel(source_texture, source_sampler, input.texcoord, 0.0).r;
        var coverage = ink;
        if (frame.srgb != 0u) {
            let luma = dot(input.fill.rgb, vec3f(0.2126, 0.7152, 0.0722));
            let weight = mix(0.62, 1.6, luma);
            coverage = ink / (ink + (1.0 - ink) * weight);
        }
        base.a *= coverage;
    }
    return premultiply(base) * inner + premultiply(input.edge) * (outer - inner);
}

@fragment fn fs_image(input: VertexOut) -> @location(0) vec4f {
    let half_size = input.rect.zw * 0.5;
    let radius = clamp(input.style.x, 0.0, min(half_size.x, half_size.y));
    let d = abs(input.point - input.rect.xy - half_size) - half_size + radius;
    let dist = length(max(d, vec2f(0.0))) + min(max(d.x, d.y), 0.0) - radius;
    let aa = max(fwidth(dist), 0.0001);
    // Derivatives must execute before discard; guard zero point delta.
    let dpx = vec2f(dpdx(input.point.x), dpdy(input.point.y));
    let dtc = vec2f(dpdx(input.texcoord.x), dpdy(input.texcoord.y));
    let per_unit = vec2f(
        select(0.0, dtc.x / dpx.x, dpx.x != 0.0),
        select(0.0, dtc.y / dpx.y, dpx.y != 0.0),
    );
    if (any(input.point < input.mask.xy) || any(input.point >= input.mask.xy + input.mask.zw)) { discard; }
    var outer = clamp(0.5 - dist / aa, 0.0, 1.0);
    var inner = clamp(0.5 - (dist + max(0.0, input.style.y)) / aa, 0.0, 1.0);
    if (radius == 0.0 && input.style.y <= 0.0) { outer = 1.0; inner = 1.0; }
    var sample_color: vec4f;
    if (input.style.y < 0.0) {
        let half_texel = 0.5 / vec2f(textureDimensions(source_texture, 0));
        let step_uv = (-input.style.y) * per_unit * 0.5;
        var rgb_sum = vec3f(0.0);
        var a_sum = 0.0;
        for (var y = -2; y <= 2; y++) {
            let wy = 3.0 - f32(abs(y));
            for (var x = -2; x <= 2; x++) {
                let w = wy * (3.0 - f32(abs(x)));
                let uv = clamp(input.texcoord + vec2f(f32(x), f32(y)) * step_uv,
                               half_texel, vec2f(1.0) - half_texel);
                let t = textureSampleLevel(source_texture, source_sampler, uv, 0.0);
                let aw = t.a * w;
                rgb_sum += t.rgb * aw;
                a_sum += aw;
            }
        }
        var rgb = vec3f(0.0);
        if (a_sum > 0.0) {
            rgb = rgb_sum / a_sum;
        }
        sample_color = vec4f(rgb, a_sum / 81.0);
    } else {
        sample_color = textureSampleLevel(source_texture, source_sampler, input.texcoord, 0.0);
    }
    let base = input.fill * sample_color;
    return premultiply(base) * inner + premultiply(input.edge) * (outer - inner);
}
`;

const QUAD_STRIDE = 92;
const IMAGE_OFFSET = 88;

export async function createRenderer(device, format) {
    if (!device?.createBuffer || !device?.createTexture || !device?.queue) {
        throw new TypeError("createRenderer requires a live GPUDevice");
    }

    const module = device.createShaderModule({ code: shader });
    const vertex = {
        module,
        entryPoint: "vs_main",
        buffers: [{
            arrayStride: QUAD_STRIDE,
            stepMode: "instance",
            attributes: [
                { shaderLocation: 0, offset: 0, format: "float32x4" },
                { shaderLocation: 1, offset: 16, format: "float32x4" },
                { shaderLocation: 2, offset: 32, format: "float32x4" },
                { shaderLocation: 3, offset: 48, format: "float32x4" },
                { shaderLocation: 4, offset: 64, format: "float32x2" },
                { shaderLocation: 5, offset: 72, format: "float32x4" },
                { shaderLocation: 6, offset: IMAGE_OFFSET, format: "uint32" },
            ],
        }],
    };
    const targets = [{
        format,
        blend: {
            color: { operation: "add", srcFactor: "one", dstFactor: "one-minus-src-alpha" },
            alpha: { operation: "add", srcFactor: "one", dstFactor: "one-minus-src-alpha" },
        },
    }];
    const [pipeline, imagePipeline] = await Promise.all([
        device.createRenderPipelineAsync({
            layout: "auto",
            vertex,
            fragment: { module, entryPoint: "fs_main", targets },
            primitive: { topology: "triangle-strip" },
        }),
        device.createRenderPipelineAsync({
            layout: "auto",
            vertex,
            fragment: { module, entryPoint: "fs_image", targets },
            primitive: { topology: "triangle-strip" },
        }),
    ]);
    const sampler = device.createSampler({ magFilter: "linear", minFilter: "linear", addressModeU: "clamp-to-edge", addressModeV: "clamp-to-edge" });
    let atlasTexture;
    let atlasView;
    let imageViews = [];
    let frameUniform;
    const groups = [];
    let atlasWidth = 0;
    let atlasHeight = 0;
    let atlasUsed = false;
    let destroyed = false;

    function updateAtlas(pixels, width, height) {
        if (destroyed) throw new Error("renderer is destroyed");
        if (!(pixels instanceof Uint8Array) || !Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 || pixels.byteLength !== width * height) {
            throw new TypeError("atlas must be a tightly packed R8 Uint8Array");
        }
        // The atlas is immutable once bound to a draw. The next update after
        // a draw allocates a replacement even at the same dimensions and
        // drops the old texture without destroying it so unsubmitted
        // commands keep their generation alive like old viewports.
        // Repeated updates before any draw reuse the allocated texture.
        if (!atlasTexture || atlasUsed || width !== atlasWidth || height !== atlasHeight) {
            const prev = atlasTexture;
            const drop = prev && !atlasUsed;
            atlasTexture = device.createTexture({
                size: { width, height, depthOrArrayLayers: 1 },
                format: "r8unorm",
                usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
            });
            atlasView = atlasTexture.createView();
            groups[0] = undefined;
            atlasWidth = width;
            atlasHeight = height;
            atlasUsed = false;
            if (drop) prev.destroy();
        }
        device.queue.writeTexture(
            { texture: atlasTexture }, pixels,
            { offset: 0, bytesPerRow: width, rowsPerImage: height },
            { width, height, depthOrArrayLayers: 1 },
        );
    }

    // Borrowed one-based GPUTextureViews. Caller keeps views and textures alive
    // through the last submitted draw and destroys them separately.
    function setImages(views) {
        if (destroyed) throw new Error("renderer is destroyed");
        if (!Array.isArray(views)) {
            throw new TypeError("setImages requires an array of GPUTextureView");
        }
        if (views.length >= 0xffffffff) {
            throw new RangeError("too many image views");
        }
        for (let i = 0; i < views.length; i++) {
            const view = views[i];
            if (!view || typeof view !== "object") {
                throw new TypeError(`image view at index ${i} must be a GPUTextureView`);
            }
        }
        imageViews = views.slice();
        groups.length = 0;
    }

    const frame = new ArrayBuffer(16);
    const viewport = new Float32Array(frame, 0, 2);
    new Uint32Array(frame)[2] = format.endsWith("-srgb") ? 1 : 0;

    function bindings(image) {
        if (image === 0) atlasUsed = true;
        return groups[image] ??= device.createBindGroup({
            layout: (image ? imagePipeline : pipeline).getBindGroupLayout(0),
            entries: [
                { binding: 0, resource: { buffer: frameUniform } },
                { binding: 1, resource: image ? imageViews[image - 1] : atlasView },
                { binding: 2, resource: sampler },
            ],
        });
    }

    function record(pass, buffer, count, width, height, quadBytes) {
        if (destroyed) throw new Error("renderer is destroyed");
        if (!atlasView) throw new Error("updateAtlas must be called before record");
        if (!pass || !buffer || !Number.isInteger(count) || count < 0 || !Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
            throw new TypeError("record requires pass, GPUBuffer, nonnegative count, and positive viewport");
        }
        let imageView;
        if (quadBytes !== undefined) {
            if (!(quadBytes instanceof Uint8Array) || quadBytes.byteLength !== count * QUAD_STRIDE) {
                throw new TypeError("quadBytes must be a Uint8Array of count 92-byte quads");
            }
            imageView = new DataView(quadBytes.buffer, quadBytes.byteOffset, quadBytes.byteLength);
            for (let i = 0; i < count; i++) {
                const image = imageView.getUint32(i * QUAD_STRIDE + IMAGE_OFFSET, true);
                if (image > imageViews.length) {
                    throw new RangeError(`quad ${i} references unbound image ${image}`);
                }
            }
        }
        if (count === 0) return;
        // Pending command buffers retain their old viewport. Reuse immutable
        // bindings until the logical size changes, even across submissions.
        if (!frameUniform || viewport[0] !== Math.fround(width) || viewport[1] !== Math.fround(height)) {
            viewport[0] = width;
            viewport[1] = height;
            frameUniform = device.createBuffer({
                size: 16,
                usage: GPUBufferUsage.UNIFORM,
                mappedAtCreation: true,
            });
            new Uint8Array(frameUniform.getMappedRange()).set(new Uint8Array(frame));
            frameUniform.unmap();
            groups.length = 0;
        }
        pass.setVertexBuffer(0, buffer);
        if (!imageView) {
            pass.setPipeline(pipeline);
            pass.setBindGroup(0, bindings(0));
            pass.draw(4, count, 0, 0);
            return;
        }
        let boundPipeline;
        for (let first = 0; first < count; ) {
            const image = imageView.getUint32(first * QUAD_STRIDE + IMAGE_OFFSET, true);
            let end = first + 1;
            while (end < count && imageView.getUint32(end * QUAD_STRIDE + IMAGE_OFFSET, true) === image) {
                end++;
            }
            const nextPipeline = image === 0 ? pipeline : imagePipeline;
            if (boundPipeline !== nextPipeline) {
                pass.setPipeline(nextPipeline);
                boundPipeline = nextPipeline;
            }
            pass.setBindGroup(0, bindings(image));
            pass.draw(4, end - first, 0, first);
            first = end;
        }
    }

    function destroy() {
        if (destroyed) return;
        destroyed = true;
        groups.length = imageViews.length = 0;
        frameUniform?.destroy();
        atlasTexture?.destroy();
    }

    return { updateAtlas, setImages, record, destroy };
}
