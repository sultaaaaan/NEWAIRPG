class_name ArenaLayout
extends RefCounted
## Планировка арены Crossroads (greybox): границы сетки, препятствия и декор.
## Один источник правды для боевой сетки (CombatGrid/Encounter) и визуала мира (WorldScene):
## клетки, занятые колоннами, стенами, постаментом и ящиками, непроходимы в бою.
## В исследовании (вне боя) движение свободное и сквозь декор.

const HALF_EXTENT: int = 10
## Колонны по углам площади (2×2 м).
const COLUMN_CELLS: Array[Vector2i] = [
	Vector2i(4, -4),
	Vector2i(4, 4),
	Vector2i(-4, -4),
	Vector2i(-4, 4),
]
## Стены по краям (каждая занимает 3 клетки в длину и 1 в толщину).
const WALL_CELLS: Array[Vector2i] = [
	Vector2i(7, -1), Vector2i(7, 0), Vector2i(7, 1),
	Vector2i(-7, -1), Vector2i(-7, 0), Vector2i(-7, 1),
	Vector2i(-1, -7), Vector2i(0, -7), Vector2i(1, -7),
	Vector2i(-1, 7), Vector2i(0, 7), Vector2i(1, 7),
]
## Центральный постамент (1 клетка).
const PEDESTAL_CELLS: Array[Vector2i] = [Vector2i(0, 0)]
## Ящики (1 клетка каждый).
const CRATE_CELLS: Array[Vector2i] = [
	Vector2i(3, 2),
	Vector2i(2, 3),
	Vector2i(-3, -2),
	Vector2i(-2, -3),
]


static func is_in_bounds(cell: Vector2i) -> bool:
	return absi(cell.x) <= HALF_EXTENT and absi(cell.y) <= HALF_EXTENT


static func blocked_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	cells.append_array(COLUMN_CELLS)
	cells.append_array(WALL_CELLS)
	cells.append_array(PEDESTAL_CELLS)
	cells.append_array(CRATE_CELLS)
	return cells


static func is_blocked(cell: Vector2i) -> bool:
	return COLUMN_CELLS.has(cell) or WALL_CELLS.has(cell) or PEDESTAL_CELLS.has(cell) or CRATE_CELLS.has(cell)


## Клетка внутри арены и не занята препятствием.
static func is_walkable(cell: Vector2i) -> bool:
	return is_in_bounds(cell) and not is_blocked(cell)
