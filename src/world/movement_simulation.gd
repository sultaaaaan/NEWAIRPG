class_name MovementSimulation
extends RefCounted
## Серверная симуляция движения героев в исследовании (M1.2).
## Хранит состояние только для player-участников; GM и наблюдатели героев не имеют.
## Клиентский ввод — направление в мировых координатах XZ, не более единичной длины;
## скорость, ускорение, границы и поворот применяются только здесь.


var _tick: int = 0
var _heroes: Dictionary = {}  # int peer_id -> { "state": HeroMotionState, "input": Vector3, "last_seq": int }


func configure(participants: Array) -> void:
	_heroes.clear()
	_tick = 0
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		if str(participant.get("role", "")) != SessionService.ROLE_PLAYER:
			continue
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id <= 0:
			continue
		var slot: int = int(participant.get("slot", 1))
		_heroes[peer_id] = {
			"state": HeroSpawnLayout.initial_state(slot),
			"input": Vector3.ZERO,
			"last_seq": 0,
		}


func has_hero(peer_id: int) -> bool:
	return _heroes.has(peer_id)


func remove_hero(peer_id: int) -> bool:
	return _heroes.erase(peer_id)


func get_hero_state(peer_id: int) -> HeroMotionState:
	if not _heroes.has(peer_id):
		return null
	var hero: Dictionary = _heroes[peer_id]
	return hero["state"] as HeroMotionState


func get_ack_seq(peer_id: int) -> int:
	if not _heroes.has(peer_id):
		return 0
	var hero: Dictionary = _heroes[peer_id]
	return int(hero["last_seq"])


## Поставить героя в точку (вход в бой / возврат из боя): скорость обнуляется, последний ввод сбрасывается.
func place_hero(peer_id: int, position: Vector3, yaw: float) -> void:
	if not _heroes.has(peer_id):
		return
	var hero: Dictionary = _heroes[peer_id]
	var state: HeroMotionState = hero["state"] as HeroMotionState
	state.position = Vector3(position.x, 0.0, position.z)
	state.velocity = Vector3.ZERO
	state.yaw = yaw
	hero["input"] = Vector3.ZERO


## Сбросить накопленный ввод всех героев (после боя), не трогая last_seq/ack.
func reset_inputs() -> void:
	for hero_variant: Variant in _heroes.values():
		var hero: Dictionary = hero_variant
		hero["input"] = Vector3.ZERO


## Принять ввод игрока. Более старые sequence игнорируются; направление ограничивается единичной длиной.
func set_input(peer_id: int, input_seq: int, direction: Vector2) -> bool:
	if not _heroes.has(peer_id):
		return false
	if is_nan(direction.x) or is_nan(direction.y) or is_inf(direction.x) or is_inf(direction.y):
		return false
	var hero: Dictionary = _heroes[peer_id]
	if input_seq <= int(hero["last_seq"]):
		return false
	var flat_direction: Vector3 = Vector3(direction.x, 0.0, direction.y)
	if flat_direction.length_squared() > 1.0:
		flat_direction = flat_direction.normalized()
	if flat_direction.length_squared() <= HeroMotion.STOP_EPSILON_SQ:
		flat_direction = Vector3.ZERO
	hero["input"] = flat_direction
	hero["last_seq"] = input_seq
	return true


func step(delta: float) -> void:
	_tick += 1
	for hero_variant: Variant in _heroes.values():
		var hero: Dictionary = hero_variant
		var state: HeroMotionState = hero["state"] as HeroMotionState
		var input_direction: Vector3 = hero["input"] as Vector3
		HeroMotion.step(state, input_direction, delta)


## --- M1.7: сохранение/восстановление позиций героев ---

## JSON-совместимое состояние: позиция и поворот каждого героя (скорость/ввод не сохраняются).
func export_state() -> Dictionary:
	var heroes_out: Array = []
	for peer_key: Variant in _heroes.keys():
		var peer_id: int = int(peer_key)
		var hero: Dictionary = _heroes[peer_id] as Dictionary
		var state: HeroMotionState = hero["state"] as HeroMotionState
		heroes_out.append({
			"peer_id": peer_id,
			"position": [state.position.x, state.position.y, state.position.z],
			"yaw": state.yaw,
		})
	return {"heroes": heroes_out}


## Восстановить позиции для текущих игроков: сохранённые — на месте из сейва,
## остальные — на стартовой точке своего слота. Ввод/скорость/ack сбрасываются:
## клиент после загрузки продолжает слать ввод с текущим seq, и он должен приниматься.
func import_state(data: Dictionary, participants: Array) -> void:
	_heroes.clear()
	_tick = 0
	var saved_by_peer: Dictionary = {}
	var raw_heroes: Variant = data.get("heroes", [])
	if raw_heroes is Array:
		for entry_variant: Variant in raw_heroes as Array:
			if not (entry_variant is Dictionary):
				continue
			var entry: Dictionary = entry_variant as Dictionary
			saved_by_peer[int(entry.get("peer_id", 0))] = entry
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant as Dictionary
		if str(participant.get("role", "")) != SessionService.ROLE_PLAYER:
			continue
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id <= 0:
			continue
		var slot: int = int(participant.get("slot", 1))
		var state: HeroMotionState = HeroSpawnLayout.initial_state(slot)
		if saved_by_peer.has(peer_id):
			var entry: Dictionary = saved_by_peer[peer_id] as Dictionary
			var pos_value: Variant = entry.get("position", null)
			if pos_value is Array and (pos_value as Array).size() >= 3:
				var arr: Array = pos_value as Array
				state.position = Vector3(float(arr[0]), 0.0, float(arr[2]))
				state.position.x = clampf(state.position.x, -HeroMotion.BOUNDS_HALF_EXTENT, HeroMotion.BOUNDS_HALF_EXTENT)
				state.position.z = clampf(state.position.z, -HeroMotion.BOUNDS_HALF_EXTENT, HeroMotion.BOUNDS_HALF_EXTENT)
			state.yaw = float(entry.get("yaw", state.yaw))
		_heroes[peer_id] = {
			"state": state,
			"input": Vector3.ZERO,
			"last_seq": 0,
		}


func build_snapshot() -> Dictionary:
	var heroes_out: Dictionary = {}
	for peer_key: Variant in _heroes.keys():
		var peer_id: int = int(peer_key)
		var hero: Dictionary = _heroes[peer_id]
		var state: HeroMotionState = hero["state"] as HeroMotionState
		heroes_out[peer_id] = {
			"p": state.position,
			"v": state.velocity,
			"yaw": state.yaw,
			"ack": int(hero["last_seq"]),
		}
	return {
		"tick": _tick,
		"heroes": heroes_out,
	}
