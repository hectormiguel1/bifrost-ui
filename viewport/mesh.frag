#version 450
layout(set = 0, binding = 0) uniform sampler2D albedo;
layout(push_constant) uniform Push {
	mat4 view_projection;
	vec4 eye;
	uint flip_v;
	uint look;
	uint alpha_mode;
	float alpha_cutoff;
	uint alpha_inclusive;
	float specular[3]; // linear highlight strength (Portrait only)
	float shininess; // Blinn-Phong exponent; 0 disables the highlight
} pc;
layout(location = 0) in vec3 in_normal;
layout(location = 1) in vec2 in_uv;
layout(location = 2) in vec4 in_color;
layout(location = 3) in vec3 in_world;
layout(location = 4) flat in vec3 in_key;
layout(location = 5) flat in vec3 in_fill;
layout(location = 6) flat in vec3 in_up;
layout(location = 0) out vec4 out_color;

// Normalizes x, or returns fallback when x is zero (or nearly so).
vec3 safe_norm(vec3 x, vec3 fallback) {
	float l2 = dot(x, x);
	return l2 > 1e-24 ? normalize(x) : fallback;
}

void main() {
	// Coverage is texture alpha only; vertex alpha never affects test, blend or the output alpha.
	// Test discards alpha outside the kept side of cutoff (inclusive: keep >=, else keep >). Blend does the same
	// only for a positive cutoff, else it discards nothing. The comparison uses the raw sampled texture alpha.
	vec4 tex = texture(albedo, in_uv);
	bool cut = pc.alpha_mode == 1u || (pc.alpha_mode == 2u && pc.alpha_cutoff > 0.0);
	bool keep = pc.alpha_inclusive != 0u ? tex.a >= pc.alpha_cutoff : tex.a > pc.alpha_cutoff;
	if (cut && !keep) discard;
	vec4 texel = tex * in_color;
	float out_alpha = pc.alpha_mode == 2u ? tex.a : 1.0;
	if (pc.look == 0u) {
		// Fixed direction lambert; ambient floor keeps back faces visible. A zero normal gives the ambient floor alone.
		float lambert = max(dot(safe_norm(in_normal, vec3(0.0)), normalize(vec3(0.3, 0.8, 0.5))), 0.0);
		float light = 0.25 + 0.75 * lambert;
		out_color = vec4(texel.rgb * light, out_alpha);
		return;
	}
	// Portrait: all light is linear. The sRGB colour target encodes the result once, on write.
	// The view direction is per fragment (rim and missing normals); the light frame is per view.
	vec3 v = pc.eye.w > 0.5 ? safe_norm(pc.eye.xyz - in_world, vec3(0.0, 0.0, 1.0)) : safe_norm(pc.eye.xyz, vec3(0.0, 0.0, 1.0));
	// Orientation applies to the supplied normal before the fallback, so both windings of a zero normal agree.
	vec3 n = safe_norm(gl_FrontFacing ? in_normal : -in_normal, v);
	float sky = dot(n, in_up) * 0.5 + 0.5;
	float ambient = mix(0.08, 0.20, sky);
	// Ambient 0.20 + key 0.65 + fill 0.15 is at most 1.0, so a fully lit white texel stays in range.
	float total = ambient + 0.65 * max(dot(n, in_key), 0.0) + 0.15 * max(dot(n, in_fill), 0.0);
	float grazing = 1.0 - max(dot(n, v), 0.0);
	float rim = 0.25 * grazing * grazing * grazing;
	vec3 color = texel.rgb * total + vec3(rim);
	// Key-light Blinn-Phong lobe, gated to the lit front side so there is no rim outline. Albedo-tinted to keep
	// material hue and scaled by remaining headroom so it never clips to white.
	if (pc.shininess > 0.0 && (pc.specular[0] > 0.0 || pc.specular[1] > 0.0 || pc.specular[2] > 0.0)) {
		float ndotl = dot(n, in_key);
		float ndotv = dot(n, v);
		if (ndotl > 0.0 && ndotv > 0.0) {
			vec3 h = safe_norm(in_key + v, in_key);
			float lobe = pow(max(dot(n, h), 0.0), pc.shininess);
			vec3 strength = min(vec3(pc.specular[0], pc.specular[1], pc.specular[2]), vec3(1.0)) * (0.5 * lobe);
			color += max(vec3(1.0) - color, vec3(0.0)) * (texel.rgb * strength);
		}
	}
	out_color = vec4(color, out_alpha);
}
