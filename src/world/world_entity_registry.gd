class_name WorldEntityRegistry
extends RefCounted
## Серверный реестр лёгких сущностей мира (M1.5 + M1.6): локальные NPC уровня L2 и объекты.
## Владеет их runtime-состоянием и шагом движения (патруль, путь к smart object, ручное ведение Мастера).
## Постоянные записи NPC (включая L1) и расписания ведёт AlifeSimulation; реестр хранит только
## материализованных L2-акторов и объекты. Снапшоты: get_snapshot() — надёжный, build_motion_snapshot() — 20 Гц.

const NPC_PREFIX: String = "npc:"
const PROP_PREFIX: String = "prop:"
## Архетипы стартовых NPC в упрощённом режиме configure() (M1.5-совместимость для юнит-тестов).
const LEGACY_NPC_ORDER: Array[String] = ["npc_guard", "npc_merchant"]

var _npcs: Dictionary = {}  # String id -> WorldNpc
var _props: Dictionary = {}  # String id -> WorldProp
var _order: Array[String] = []
var _next_npc_uid: int = 1
var _next_prop_uid: int = 1
var _possessed_npc_id: String = ""


## Упрощённый старт M1.5: только guard + merchant (в порядке LEGACY_NPC_ORDER).
## Полный A-Life-старт региона — AlifeSimulation.configure() (материализует L2 через materialize_npc).
func configure() -> void:
	clear()
	for data_id: String in LEGACY_NPC_ORDER:
		var data: NpcData = ContentDB.get_npc(data_id)
		if data != null:
			_create_npc(data, data.spawn_cell, true, false)


func clear() -> void:
	_npcs.clear()
	_props.clear()
	_order.clear()
	_next_npc_uid = 1
	_next_prop_uid = 1
	_possessed_npc_id = ""


func get_npcs() -> Array[WorldNpc]:
	var result: Array[WorldNpc] = []
	for entity_id: String in _order:
		if _npcs.has(entity_id):
			result.append(_npcs[entity_id] as WorldNpc)
	return result


func get_props() -> Array[WorldProp]:
	var result: Array[WorldProp] = []
	for entity_id: String in _order:
		if _props.has(entity_id):
			result.append(_props[entity_id] as WorldProp)
	return result


func get_npc(npc_id: String) -> WorldNpc:
	return _npcs.get(npc_id) as WorldNpc


func get_prop(prop_id: String) -> WorldProp:
	return _props.get(prop_id) as WorldProp


func has_entity(entity_id: String) -> bool:
	return _npcs.has(entity_id) or _props.has(entity_id)


func get_possessed_npc_id() -> String:
	return _possessed_npc_id


func get_possessed_npc() -> WorldNpc:
	return get_npc(_possessed_npc_id)


func get_next_npc_uid() -> int:
	return _next_npc_uid


## --- Создание и удаление ---

## Заспавнить объект (PropData из ContentDB) в клетке. Возвращает {ok, error, id}.
func spawn_prop(prop_data_id: String, cell: Vector2i, by_gm: bool = true) -> Dictionary:
	var data: PropData = ContentDB.get_prop(prop_data_id)
	if data == null:
		return {"ok": false, "error": "Объект не найден в контенте: %s" % prop_data_id, "id": ""}
	if not ArenaLayout.is_in_bounds(cell):
		return {"ok": false, "error": "Клетка (%d, %d) за пределами арены" % [cell.x, cell.y], "id": ""}
	var prop: WorldProp = WorldProp.new()
	prop.id = "%s%d" % [PROP_PREFIX, _next_prop_uid]
	_next_prop_uid += 1
	prop.prop_id = data.id
	prop.display_name = data.display_name
	prop.description = data.description
	prop.shape = "cylinder" if data.shape == "cylinder" else "box"
	prop.size = data.size
	prop.color = data.color
	prop.blocking = data.blocking
	prop.position = GridMetrics.cell_center(cell)
	prop.yaw = 0.0
	prop.spawned_by_gm = by_gm
	_props[prop.id] = prop
	_order.append(prop.id)
	return {"ok": true, "error": "", "id": prop.id}


## Заспавнить NPC (NpcData из ContentDB) в клетке. Заспавненный Мастером NPC стоит на месте
## (его A-Life-запись создаёт AlifeSimulation.adopt_gm_npc). Возвращает {ok, error, id}.
func spawn_npc(archetype_id: String, cell: Vector2i, by_gm: bool = true) -> Dictionary:
	var data: NpcData = ContentDB.get_npc(archetype_id)
	if data == null:
		return {"ok": false, "error": "NPC не найден в контенте: %s" % archetype_id, "id": ""}
	if not ArenaLayout.is_in_bounds(cell):
		return {"ok": false, "error": "Клетка (%d, %d) за пределами арены" % [cell.x, cell.y], "id": ""}
	var npc: WorldNpc = _create_npc(data, cell, false, by_gm)
	return {"ok": true, "error": "", "id": npc.id}


## Материализовать NPC из постоянной A-Life-записи (L1 → L2) с тем же id, позицией, HP и патрулём.
## state: {id, position: Vector3, yaw, hp, patrol_index, patrol_direction, faction_id, squad_id,
##         activity, activity_label, smart_object_id, spawned_by_gm}
func materialize_npc(data: NpcData, state: Dictionary, with_patrol: bool = true, by_gm: bool = false) -> WorldNpc:
	if data == null:
		return null
	var explicit_id: String = str(state.get("id", ""))
	if explicit_id.is_empty():
		return null
	if _npcs.has(explicit_id):
		return _npcs[explicit_id] as WorldNpc
	var pos_value: Variant = state.get("position", GridMetrics.cell_center(data.spawn_cell))
	var position: Vector3 = pos_value as Vector3 if pos_value is Vector3 else GridMetrics.cell_center(data.spawn_cell)
	var npc: WorldNpc = _build_npc(data, position, with_patrol, by_gm)
	npc.id = explicit_id
	_register_explicit_npc(npc)
	npc.hp = int(state.get("hp", npc.max_hp))
	npc.yaw = float(state.get("yaw", npc.yaw))
	npc.patrol_index = clampi(int(state.get("patrol_index", 0)), 0, maxi(0, npc.patrol_points.size() - 1))
	npc.patrol_direction = 1 if int(state.get("patrol_direction", 1)) >= 0 else -1
	npc.faction_id = str(state.get("faction_id", data.faction_id))
	npc.squad_id = str(state.get("squad_id", data.squad_id))
	npc.activity = str(state.get("activity", ""))
	npc.activity_label = str(state.get("activity_label", ""))
	npc.smart_object_id = str(state.get("smart_object_id", ""))
	npc.spawned_by_gm = bool(state.get("spawned_by_gm", by_gm))
	return npc


## Удалить NPC или объект. Если удаляется вселённый NPC — владение снимается.
func remove_entity(entity_id: String) -> String:
	if _npcs.has(entity_id):
		if _possessed_npc_id == entity_id:
			release_npc()
		_npcs.erase(entity_id)
		_order.erase(entity_id)
		return ""
	if _props.has(entity_id):
		_props.erase(entity_id)
		_order.erase(entity_id)
		return ""
	return "Сущность не найдена: %s" % entity_id


## --- Вселение (владение Мастером) ---

## Вселиться в NPC. Предыдущий вселённый NPC освобождается. Возвращает "" или текст ошибки.
func possess_npc(npc_id: String) -> String:
	var npc: WorldNpc = get_npc(npc_id)
	if npc == null:
		return "NPC не найден: %s" % npc_id
	if npc.in_combat:
		return "NPC участвует в бою — вселение недоступно"
	if _possessed_npc_id == npc_id:
		return ""
	if not _possessed_npc_id.is_empty():
		release_npc()
	npc.possessed = true
	npc.manual_input = Vector3.ZERO
	npc.velocity = Vector3.ZERO
	npc.clear_path()
	_possessed_npc_id = npc_id
	return ""


## Освободить вселённого NPC; он возвращается к ближайшей точке патруля (или к расписанию A-Life).
## Возвращает id или "".
func release_npc() -> String:
	if _possessed_npc_id.is_empty():
		return ""
	var npc: WorldNpc = get_npc(_possessed_npc_id)
	var released_id: String = _possessed_npc_id
	_possessed_npc_id = ""
	if npc != null:
		npc.possessed = false
		npc.manual_input = Vector3.ZERO
		npc.velocity = Vector3.ZERO
		if npc.activity == "patrol" or npc.activity.is_empty():
			npc.resume_patrol_from_nearest()
	return released_id


## Ручной ввод для вселённого NPC: направление в мировых XZ (не длиннее 1). Возвращает true, если принято.
func set_manual_input(direction: Vector3) -> bool:
	if _possessed_npc_id.is_empty():
		return false
	var npc: WorldNpc = get_npc(_possessed_npc_id)
	if npc == null:
		return false
	if is_nan(direction.x) or is_nan(direction.z) or is_inf(direction.x) or is_inf(direction.z):
		return false
	var flat: Vector3 = Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() > 1.0:
		flat = flat.normalized()
	if flat.length_squared() <= HeroMotion.STOP_EPSILON_SQ:
		flat = Vector3.ZERO
	npc.manual_input = flat
	return true


## --- Симуляция ---

## Шаг симуляции всех NPC (упрощённый режим/совместимость). ai_enabled = false (пауза): патруль стоит,
## но вселённый NPC всё равно идёт по ручному вводу Мастера. NPC в бою пропускаются.
func step(delta: float, ai_enabled: bool) -> void:
	for npc_variant: Variant in _npcs.values():
		var npc: WorldNpc = npc_variant as WorldNpc
		npc.step(delta, ai_enabled)


## Шаг одного NPC (используется бюджетным планировщиком A-Life).
func step_npc(npc_id: String, delta: float, ai_enabled: bool) -> bool:
	var npc: WorldNpc = get_npc(npc_id)
	if npc == null:
		return false
	npc.step(delta, ai_enabled)
	return true


## --- Снапшоты ---

## Быстрый снапшот позиций NPC (добавляется в 20-Гц снапшот мира).
func build_motion_snapshot() -> Dictionary:
	var npcs_out: Dictionary = {}
	for npc_variant: Variant in _npcs.values():
		var npc: WorldNpc = npc_variant as WorldNpc
		npcs_out[npc.id] = {
			"p": npc.position,
			"v": npc.velocity,
			"yaw": npc.yaw,
		}
	return {"npcs": npcs_out}


## Надёжный снапшот мира: состав, облик, inspector-данные, владение, A-Life-поля.
func get_snapshot() -> Dictionary:
	var npcs_out: Dictionary = {}
	var props_out: Dictionary = {}
	for entity_id: String in _order:
		if _npcs.has(entity_id):
			var npc: WorldNpc = _npcs[entity_id] as WorldNpc
			var patrol_out: Array[Vector2i] = []
			for point: Vector3 in npc.patrol_points:
				patrol_out.append(GridMetrics.world_to_cell(point))
			npcs_out[npc.id] = {
				"id": npc.id,
				"kind": "npc",
				"archetype_id": npc.archetype_id,
				"name": npc.display_name,
				"description": npc.description,
				"hd": npc.hd,
				"hp": npc.hp,
				"max_hp": npc.max_hp,
				"armor_class": npc.armor_class,
				"attack_bonus": npc.attack_bonus,
				"damage_sides": npc.damage_sides,
				"morale": npc.morale,
				"move_speed": npc.move_speed,
				"color": npc.color,
				"cell": npc.cell(),
				"patrol": patrol_out,
				"possessed": npc.possessed,
				"spawned_by_gm": npc.spawned_by_gm,
				"faction_id": npc.faction_id,
				"squad_id": npc.squad_id,
				"activity": npc.activity,
				"activity_label": npc.activity_label,
				"smart_object_id": npc.smart_object_id,
				"in_combat": npc.in_combat,
				"lod": "L2",
			}
		elif _props.has(entity_id):
			var prop: WorldProp = _props[entity_id] as WorldProp
			props_out[prop.id] = {
				"id": prop.id,
				"kind": "prop",
				"prop_id": prop.prop_id,
				"name": prop.display_name,
				"description": prop.description,
				"shape": prop.shape,
				"size": prop.size,
				"color": prop.color,
				"blocking": prop.blocking,
				"position": prop.position,
				"yaw": prop.yaw,
				"cell": prop.cell(),
				"spawned_by_gm": prop.spawned_by_gm,
			}
	return {
		"order": _order.duplicate(),
		"npcs": npcs_out,
		"props": props_out,
		"possessed": _possessed_npc_id,
	}


## Клетки, занятые блокирующими объектами (учитываются боевой сеткой при старте встречи).
func blocking_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for prop_variant: Variant in _props.values():
		var prop: WorldProp = prop_variant as WorldProp
		if not prop.blocking:
			continue
		var prop_cell: Vector2i = prop.cell()
		if ArenaLayout.is_in_bounds(prop_cell) and not cells.has(prop_cell):
			cells.append(prop_cell)
	return cells


## --- Сохранение/загрузка объектов (M1.6) ---

## JSON-совместимое состояние объектов мира. NPC сохраняет AlifeSimulation (постоянные записи).
func export_props_state() -> Dictionary:
	var props_out: Array = []
	for prop: WorldProp in get_props():
		props_out.append({
			"id": prop.id,
			"prop_id": prop.prop_id,
			"display_name": prop.display_name,
			"description": prop.description,
			"shape": prop.shape,
			"size": [prop.size.x, prop.size.y, prop.size.z],
			"color": [prop.color.r, prop.color.g, prop.color.b, prop.color.a],
			"blocking": prop.blocking,
			"position": [prop.position.x, prop.position.y, prop.position.z],
			"yaw": prop.yaw,
			"spawned_by_gm": prop.spawned_by_gm,
		})
	return {"next_prop_uid": _next_prop_uid, "props": props_out}


## Восстановить объекты из сохранения (NPC/materialize делает AlifeSimulation).
## Также поднимает _next_npc_uid выше всех уже материализованных id, чтобы новые id не совпадали.
func import_props_state(state: Dictionary) -> void:
	# Удаляем только объекты; NPC/materialize и вселение остаются под управлением AlifeSimulation.
	for entity_id: String in _order.duplicate():
		if _props.has(entity_id):
			_props.erase(entity_id)
			_order.erase(entity_id)
	var highest_prop: int = 0
	for prop_variant: Variant in state.get("props", []) as Array:
		var entry: Dictionary = prop_variant as Dictionary
		var prop: WorldProp = WorldProp.new()
		prop.id = str(entry.get("id", ""))
		if prop.id.is_empty() or _props.has(prop.id):
			continue
		highest_prop = maxi(highest_prop, _uid_suffix(prop.id, PROP_PREFIX))
		prop.prop_id = str(entry.get("prop_id", ""))
		prop.display_name = str(entry.get("display_name", ""))
		prop.description = str(entry.get("description", ""))
		prop.shape = "cylinder" if str(entry.get("shape", "box")) == "cylinder" else "box"
		prop.size = _vec3_from(entry.get("size", [0.9, 0.9, 0.9]), Vector3(0.9, 0.9, 0.9))
		prop.color = _color_from(entry.get("color", [0.48, 0.32, 0.19, 1.0]), Color(0.48, 0.32, 0.19, 1.0))
		prop.blocking = bool(entry.get("blocking", true))
		prop.position = _vec3_from(entry.get("position", [0.0, 0.0, 0.0]), Vector3.ZERO)
		prop.yaw = float(entry.get("yaw", 0.0))
		prop.spawned_by_gm = bool(entry.get("spawned_by_gm", false))
		_props[prop.id] = prop
		_order.append(prop.id)
	_next_prop_uid = maxi(int(state.get("next_prop_uid", 1)), highest_prop + 1)


## Поднять счётчик NPC-id выше всех материализованных (после загрузки A-Life).
func bump_next_npc_uid_at_least(value: int) -> void:
	_next_npc_uid = maxi(_next_npc_uid, value)
	for npc_id: String in _npcs.keys():
		_next_npc_uid = maxi(_next_npc_uid, _uid_suffix(npc_id, NPC_PREFIX) + 1)


## --- Внутреннее ---

func _create_npc(data: NpcData, cell: Vector2i, with_patrol: bool, by_gm: bool) -> WorldNpc:
	var npc: WorldNpc = _build_npc(data, GridMetrics.cell_center(cell), with_patrol, by_gm)
	npc.id = "%s%d" % [NPC_PREFIX, _next_npc_uid]
	_next_npc_uid += 1
	_register_explicit_npc(npc)
	return npc


func _build_npc(data: NpcData, position: Vector3, with_patrol: bool, by_gm: bool) -> WorldNpc:
	var npc: WorldNpc = WorldNpc.new()
	npc.archetype_id = data.id
	npc.display_name = data.display_name
	npc.description = data.description
	npc.hd = data.hd
	npc.hp = data.hp
	npc.max_hp = data.hp
	npc.armor_class = data.armor_class
	npc.attack_bonus = data.effective_attack_bonus()
	npc.damage_sides = data.damage_sides
	npc.morale = data.morale
	npc.move_speed = data.move_speed
	npc.color = data.color
	npc.tags = data.tags.duplicate()
	npc.faction_id = data.faction_id
	npc.squad_id = data.squad_id
	npc.position = position
	var cell: Vector2i = GridMetrics.world_to_cell(position)
	npc.yaw = HeroSpawnLayout.spawn_yaw(1) if cell == Vector2i.ZERO else atan2(-npc.position.x, -npc.position.z)
	npc.spawned_by_gm = by_gm
	if with_patrol and data.patrol_cells.size() >= 2:
		for patrol_cell: Vector2i in data.patrol_cells:
			npc.patrol_points.append(GridMetrics.cell_center(patrol_cell))
		npc.patrol_index = 0
	return npc


func _register_explicit_npc(npc: WorldNpc) -> void:
	_npcs[npc.id] = npc
	_order.append(npc.id)
	_next_npc_uid = maxi(_next_npc_uid, _uid_suffix(npc.id, NPC_PREFIX) + 1)


static func _uid_suffix(entity_id: String, prefix: String) -> int:
	if not entity_id.begins_with(prefix):
		return 0
	return int(entity_id.trim_prefix(prefix))


static func _vec3_from(value: Variant, fallback: Vector3) -> Vector3:
	if value is Vector3:
		return value as Vector3
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value as Array
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return fallback


static func _color_from(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value as Color
	if value is Array and (value as Array).size() >= 3:
		var arr: Array = value as Array
		return Color(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]) if arr.size() >= 4 else 1.0)
	return fallback
