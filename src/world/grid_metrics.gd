class_name GridMetrics
extends RefCounted
## Единицы сетки боя и мировых дистанций.
## Решение проекта: 1 клетка = 5 футов (1,524 м); базовая скорость 40 футов = 8 клеток.
## Мировые единицы Godot — метры; сетка боя центрируется в начале координат (0, 0).


const FEET_TO_METERS: float = 0.3048
const CELL_FEET: float = 5.0
const CELL_METERS: float = CELL_FEET * FEET_TO_METERS
const BASE_SPEED_FEET: int = 40
const BASE_SPEED_CELLS: int = 8
const BASE_SPEED_METERS: float = float(BASE_SPEED_FEET) * FEET_TO_METERS


static func feet_to_meters(feet: float) -> float:
	return feet * FEET_TO_METERS


static func meters_to_feet(meters: float) -> float:
	return meters / FEET_TO_METERS


static func feet_to_cells(feet: float) -> int:
	return roundi(feet / CELL_FEET)


static func cells_to_feet(cells: int) -> float:
	return float(cells) * CELL_FEET


static func cell_center(cell: Vector2i) -> Vector3:
	return Vector3(float(cell.x) * CELL_METERS, 0.0, float(cell.y) * CELL_METERS)


static func world_to_cell(world_point: Vector3) -> Vector2i:
	return Vector2i(roundi(world_point.x / CELL_METERS), roundi(world_point.z / CELL_METERS))


static func manhattan_distance(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)
