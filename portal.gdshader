shader_type spatial;
render_mode unshaded, cull_disabled;
// The gate sprite is drawn in a three-quarter view; only its oval hole is replaced by a
// rotating vortex, sampled on the sprite's own 128 px grid so it stays pixel art.

uniform sampler2D gate : filter_nearest, source_color;
uniform sampler2D vortex : filter_nearest, source_color, repeat_disable;
uniform vec2 hole_center = vec2(0.527, 0.475);
uniform vec2 hole_axes = vec2(0.164, 0.273);
uniform float hole_tilt = 0.192;
uniform float open = 1.0;  // 0 = locked: the vortex sits dim and grey

void fragment() {
	vec2 uv = (floor(UV * 128.0) + 0.5) / 128.0;
	vec4 g = texture(gate, uv);
	vec2 d = uv - hole_center;
	float c = cos(-hole_tilt);
	float s = sin(-hole_tilt);
	vec2 q = vec2(d.x * c - d.y * s, d.x * s + d.y * c) / hole_axes;
	float r = length(q);
	float ang = -TIME * (0.3 + 1.5 * open) + (1.0 - r) * 1.5 * sin(TIME * 0.7);
	vec2 qr = vec2(q.x * cos(ang) - q.y * sin(ang), q.x * sin(ang) + q.y * cos(ang));
	vec3 v = texture(vortex, 0.5 + qr * 0.46).rgb * (1.1 + 0.25 * sin(TIME * 3.0));
	v = mix(vec3(dot(v, vec3(0.3, 0.59, 0.11))) * 0.35, v, open);
	float inside = step(r, 0.96);
	ALBEDO = mix(g.rgb, v, inside);
	ALPHA = max(g.a, inside);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
