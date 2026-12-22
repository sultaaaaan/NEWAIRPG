class_name CombatGrid
extends RefCounted
## Чистая геометрия боевой сетки 5 футов.
## Решение M1.4: 4-связность (без диагоналей), дистанция — манхэттенская.
## Диагональный шаг стоит 2 клетки (две ортогональные). Одна клетка = 5 футов = 1,524 м.
## blocked — словарь { Vector2i: true } из препятствий и занятых клеток.

const NEIGHBORS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]


static func distance(a: Vector2i, b: Vector2i) -> int:
	return GridMetrics.manhattan_distance(a, b)


static func make_blocked(extra_cells: Array[Vector2i] = []) -> Dictionary:
	var blocked: Dictionary = {}
	for cell: Vector2i in ArenaLayout.blocked_cells():
		blocked[cell] = true
	for cell: Vector2i in extra_cells:
		blocked[cell] = true
	return blocked


static func is_free(cell: Vector2i, blocked: Dictionary) -> bool:
	return ArenaLayout.is_walkable(cell) and not blocked.has(cell)


## Кратчайший путь по 4-связной сетке (BFS). Возвращает клетки без стартовой; пустой массив — пути нет.
static func shortest_path(start: Vector2i, goal: Vector2i, blocked: Dictionary) -> Array[Vector2i]:
	var empty: Array[Vector2i] = []
	if start == goal:
		return empty
	if not is_free(goal, blocked):
		return empty
	var came_from: Dictionary = {start: start}
	var queue: Array[Vector2i] = [start]
	var head: int = 0
	var found: bool = false
	while head < queue.size():
		var current: Vector2i = queue[head]
		head += 1
		if current == goal:
			found = true
			break
		for offset: Vector2i in NEIGHBORS:
			var next: Vector2i = current + offset
			if came_from.has(next) or not is_free(next, blocked):
				continue
			came_from[next] = current
			queue.append(next)
	if not found:
		return empty
	var path: Array[Vector2i] = []
	var step: Vector2i = goal
	while step != start:
		path.push_front(step)
		step = came_from[step] as Vector2i
	return path


## Все клетки, достижимые из start не более чем за max_steps шагов. { Vector2i: steps }.
static func reachable_cells(start: Vector2i, max_steps: int, blocked: Dictionary) -> Dictionary:
	var steps_by_cell: Dictionary = {}
	if max_steps < 0:
		return steps_by_cell
	steps_by_cell[start] = 0
	var queue: Array[Vector2i] = [start]
	var head: int = 0
	while head < queue.size():
		var current: Vector2i = queue[head]
		head += 1
		var steps: int = int(steps_by_cell[current])
		if steps >= max_steps:
			continue
		for offset: Vector2i in NEIGHBORS:
			var next: Vector2i = current + offset
			if steps_by_cell.has(next) or not is_free(next, blocked):
				continue
			steps_by_cell[next] = steps + 1
			queue.append(next)
	return steps_by_cell


## Ближайшая свободная клетка к desired (по манхэттену; при равенстве — детерминированный порядок обхода).
static func nearest_free_cell(desired: Vector2i, blocked: Dictionary) -> Vector2i:
	if is_free(desired, blocked):
		return desired
	var best: Vector2i = desired
	var best_distance: int = 1 << 30
	for x: int in range(-ArenaLayout.HALF_EXTENT, ArenaLayout.HALF_EXTENT + 1):
		for y: int in range(-ArenaLayout.HALF_EXTENT, ArenaLayout.HALF_EXTENT + 1):
			var cell: Vector2i = Vector2i(x, y)
			if not is_free(cell, blocked):
				continue
			var dist: int = GridMetrics.manhattan_distance(desired, cell)
			if dist < best_distance:
				best_distance = dist
				best = cell
	return best


## Клетки, с которых можно атаковать цель в радиусе reach (для ИИ: куда идти).
static func cells_within_reach(center: Vector2i, reach: int, blocked: Dictionary) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for x: int in range(center.x - reach, center.x + reach + 1):
		for y: int in range(center.y - reach, center.y + reach + 1):
			var cell: Vector2i = Vector2i(x, y)
			if is_free(cell, blocked) and GridMetrics.manhattan_distance(cell, center) <= reach:
				result.append(cell)
	return result
