class_name HeroMotion
extends RefCounted
## Единая модель движения вне боя: 8-way направление, короткий разгон/торможение, быстрый доворот.
## Используется и серверной симуляцией (MovementSimulation), и предсказанием локального героя.
## Мировые единицы — метры; границы арены — 8 клеток от центра (12,192 м).


const MOVE_SPEED: float = 6.0
const ACCELERATION: float = 80.0
const DECELERATION: float = 100.0
const TURN_SPEED_DEGREES: float = 1080.0
const BOUNDS_HALF_EXTENT: float = 12.192
const FIXED_STEP: float = 1.0 / 60.0
const STOP_EPSILON_SQ: float = 0.000001


static func step(state: HeroMotionState, desired_direction: Vector3, delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	var direction: Vector3 = Vector3(desired_direction.x, 0.0, desired_direction.z)
	if direction.length_squared() > 1.0:
		direction = direction.normalized()
	if direction.length_squared() <= STOP_EPSILON_SQ:
		direction = Vector3.ZERO

	var target_velocity: Vector3 = direction * MOVE_SPEED
	var rate: float = ACCELERATION if direction.length_squared() > 0.0 else DECELERATION
	state.velocity = state.velocity.move_toward(target_velocity, rate * safe_delta)
	if state.velocity.length_squared() < STOP_EPSILON_SQ:
		state.velocity = Vector3.ZERO

	if state.velocity.length_squared() > 0.0:
		var next_position: Vector3 = state.position + state.velocity * safe_delta
		next_position.x = clampf(next_position.x, -BOUNDS_HALF_EXTENT, BOUNDS_HALF_EXTENT)
		next_position.z = clampf(next_position.z, -BOUNDS_HALF_EXTENT, BOUNDS_HALF_EXTENT)
		next_position.y = 0.0
		state.position = next_position

	if direction.length_squared() > 0.0:
		var target_yaw: float = atan2(-direction.x, -direction.z)
		var max_turn: float = deg_to_rad(TURN_SPEED_DEGREES) * safe_delta
		state.yaw = rotate_toward(state.yaw, target_yaw, max_turn)


## Сверка предсказания с сервером: взять авторитетное состояние для ack_seq и переиграть
## локальные вводы с seq > ack_seq. Если подтверждённый тик не найден в истории —
## принимаем состояние сервера и очищаем историю.
## Возвращает { "state": HeroMotionState, "history": Array[Dictionary], "found": bool }.
static func reconcile_prediction(
	server_state: HeroMotionState, ack_seq: int, history: Array[Dictionary]
) -> Dictionary:
	var result_state: HeroMotionState = server_state.copy()
	var empty_history: Array[Dictionary] = []
	var found_index: int = -1
	if ack_seq > 0:
		for index: int in range(history.size()):
			if int(history[index].get("seq", 0)) == ack_seq:
				found_index = index
				break
	if found_index < 0:
		return {"state": result_state, "history": empty_history, "found": false}

	var remaining: Array[Dictionary] = []
	for index: int in range(found_index + 1, history.size()):
		var entry: Dictionary = history[index]
		var direction_value: Variant = entry.get("direction", Vector3.ZERO)
		var direction: Vector3 = direction_value if direction_value is Vector3 else Vector3.ZERO
		step(result_state, direction, FIXED_STEP)
		remaining.append(entry)
	return {"state": result_state, "history": remaining, "found": true}
