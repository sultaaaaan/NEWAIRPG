shader_type canvas_item;
// Красная виньетка по краям экрана при попадании по герою игрока (M1.5+).
// intensity управляется из WorldScene (0 — не видна, 1 — яркая вспышка), затухает твином.

uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform vec4 tint : source_color = vec4(0.86, 0.08, 0.06, 1.0);
uniform float inner_radius = 0.3;
uniform float outer_radius = 0.82;

void fragment() {
	vec2 p = UV - vec2(0.5);
	p.x *= 1.2;
	float d = length(p) * 1.25;
	float edge = smoothstep(inner_radius, outer_radius, d);
	COLOR = vec4(tint.rgb, edge * intensity);
}
