#version 450
layout(location = 0) in vec3 in_position;
layout(location = 1) in vec4 in_normal;
layout(location = 2) in vec2 in_uv;
layout(location = 3) in vec4 in_color;
layout(push_constant) uniform Push {
	mat4 view_projection;
	vec4 eye; // w = 1: eye position (perspective); w = 0: direction toward the viewer (orthographic)
	uint flip_v;
	uint look; // 0 Basic, 1 Portrait
	uint alpha_mode; // 0 Opaque, 1 Test, 2 Blend
	float alpha_cutoff;
	uint alpha_inclusive; // 1: keep alpha >= cutoff; 0: keep alpha > cutoff
	float specular[3]; // linear highlight strength (Portrait only)
	float shininess; // Blinn-Phong exponent; 0 disables the highlight
} pc;
layout(location = 0) out vec3 out_normal;
layout(location = 1) out vec2 out_uv;
layout(location = 2) out vec4 out_color;
layout(location = 3) out vec3 out_world;
// Portrait light frame, fixed for the whole view: the key, fill and up directions, from the view centre rather
// than from each fragment. Constant across the view, so flat interpolation is exact.
layout(location = 4) flat out vec3 out_key;
layout(location = 5) flat out vec3 out_fill;
layout(location = 6) flat out vec3 out_up;
vec3 safe_norm(vec3 x, vec3 fallback) {
	float l2 = dot(x, x);
	return l2 > 1e-24 ? normalize(x) : fallback;
}

void main() {
	gl_Position = pc.view_projection * vec4(in_position, 1.0);
	out_normal = in_normal.xyz;
	out_uv = pc.flip_v != 0u ? vec2(in_uv.x, 1.0 - in_uv.y) : in_uv;
	out_color = in_color;
	out_world = in_position;
	// Toward the viewer at the view centre. Perspective: minus row 3 of the matrix (the camera z axis); orthographic:
	// the eye direction from the host, which the same row-3 rule cannot give.
	vec3 row3 = vec3(pc.view_projection[0][3], pc.view_projection[1][3], pc.view_projection[2][3]);
	vec3 toward = pc.eye.w > 0.5 ? -row3 : pc.eye.xyz;
	vec3 vc = safe_norm(toward, vec3(0.0, 0.0, 1.0));
	// Up is world Y projected onto the view plane; falls back to Z only for an exactly vertical view.
	vec3 up = safe_norm(vec3(0.0, 1.0, 0.0) - vc * vc.y, safe_norm(vec3(0.0, 0.0, 1.0) - vc * vc.z, vec3(0.0, 1.0, 0.0)));
	vec3 right = safe_norm(cross(up, vc), vec3(1.0, 0.0, 0.0));
	out_key = safe_norm(vc + 0.6 * right + 0.5 * up, vc);
	out_fill = safe_norm(vc - 0.8 * right + 0.2 * up, vc);
	out_up = up;
}
