class_name HeroSpawnLayout
extends RefCounted
## Точки спавна героев по слотам игроков (1–4) в общем мире Crossroads.
## Используются и серверной симуляцией движения, и визуальным слоем мира.


const SPAWN_CELLS: Array[Vector2i] = [
	Vector2i(-2, 0),
	Vector2i(2, 0),
	Vector2i(0, -2),
	Vector2i(0, 2),
]


static func spawn_position(slot: int) -> Vector3:
	var safe_slot: int = clampi(slot, 1, SPAWN_CELLS.size())
	return GridMetrics.cell_center(SPAWN_CELLS[safe_slot - 1])


## Начальный поворот: герой смотрит в центр арены.
static func spawn_yaw(slot: int) -> float:
	var position: Vector3 = spawn_position(slot)
	var facing: Vector3 = Vector3(-position.x, 0.0, -position.z)
	if facing.length_squared() <= 0.000001:
		return 0.0
	facing = facing.normalized()
	return atan2(-facing.x, -facing.z)


static func initial_state(slot: int) -> HeroMotionState:
	var state: HeroMotionState = HeroMotionState.new()
	state.position = spawn_position(slot)
	state.yaw = spawn_yaw(slot)
	return state
