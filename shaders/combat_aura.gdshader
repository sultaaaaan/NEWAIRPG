shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Аура боя (M1.5+): полупрозрачная зона на земле — объединение манхэттенских кругов радиуса
// aura_radius вокруг каждого бойца в строю (источники sources — клетки бойцов).
// Рисуется на плоскости-подложке над землёй: заливка клеток ауры, пульсирующая внешняя кромка
// и сетка клеток внутри ауры. Вне ауры фрагменты отбрасываются (discard).

const int MAX_SOURCES = 24;

uniform float cell_size = 1.524;
uniform int aura_radius = 8;
uniform int source_count = 0;
// xy — координаты клетки-источника (бойца) в сетке арены; z — зарезервировано.
uniform vec3 sources[MAX_SOURCES];
uniform vec3 fill_color : source_color = vec3(0.98, 0.4, 0.26);
uniform vec3 edge_color : source_color = vec3(1.0, 0.72, 0.4);
uniform float fill_alpha = 0.16;
uniform float inner_alpha = 0.1;
uniform float cell_line_alpha = 0.09;
uniform float edge_alpha = 0.62;
uniform float line_width = 0.055;
uniform float pulse_speed = 2.6;
uniform float pulse_depth = 0.28;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Минимальное манхэттенское расстояние (в клетках) от клетки до любого источника.
int nearest_source(vec2 cell) {
	int best = 100000;
	for (int i = 0; i < MAX_SOURCES; i++) {
		if (i >= source_count) {
			break;
		}
		vec2 src = sources[i].xy;
		int d = int(abs(cell.x - src.x) + abs(cell.y - src.y) + 0.5);
		if (d < best) {
			best = d;
		}
	}
	return best;
}

void fragment() {
	vec2 cell_f = world_position.xz / cell_size;
	vec2 cell = floor(cell_f + 0.5);
	// Внутриклеточные координаты 0..1 (0.5 — центр клетки).
	vec2 local = fract(cell_f + 0.5);
	if (source_count <= 0) {
		discard;
	}
	int best = nearest_source(cell);
	if (best > aura_radius) {
		discard;
	}
	// Глубина клетки внутри ауры: 0 — на внешней кромке, aura_radius — в центре круга.
	int depth = aura_radius - best;
	float radius_f = float(max(aura_radius, 1));
	float falloff = clamp(float(best) / radius_f, 0.0, 1.0);

	// Сетка клеток внутри ауры: тонкая рамка по краю каждой клетки.
	vec2 q = abs(local - 0.5);
	float edge_dist = 0.5 - max(q.x, q.y);
	float cell_line = smoothstep(line_width, 0.0, edge_dist);

	float pulse = 0.72 + pulse_depth * sin(TIME * pulse_speed - float(best) * 0.55);

	vec3 color = mix(edge_color, fill_color, smoothstep(0.0, 0.6, falloff));
	float alpha = mix(inner_alpha, fill_alpha, falloff);
	// Заливка клеток ауры + мягкое свечение у источников.
	alpha += 0.05 * (1.0 - smoothstep(0.0, 3.0, float(best)));
	// Тонкая сетка клеток.
	if (cell_line > 0.0) {
		color = mix(color, edge_color, 0.55);
		alpha += cell_line_alpha * cell_line;
	}
	// Внешняя кромка ауры (клетки на границе радиуса) — ярче и пульсирует.
	if (depth == 0) {
		float rim = 1.0 - smoothstep(0.0, 0.32, edge_dist);
		color = mix(color, edge_color, 0.5 + 0.5 * rim);
		alpha = max(alpha, edge_alpha * pulse * (0.45 + 0.55 * rim));
	} else if (depth == 1) {
		alpha += 0.06 * pulse;
	}

	ALBEDO = color * alpha;
	ALPHA = 1.0;
}
