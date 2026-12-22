class_name WorldEntityRegistry
extends RefCounted
## Серверный реестр лёгких сущностей мира (M1.5): локальные NPC и объекты, заспавненные Мастером.
## Владеет их состоянием и симуляцией (патруль, ручное ведение вселённого NPC).
## Снапшоты: get_snapshot() — надёжный (кто есть, облик, владение), build_motion_snapshot() — быстрый (позиции).
## Сетевой транспорт и UI сюда не входят: реестр вызывает NetSession.

const NPC_PREFIX: String = "npc:"
const PROP_PREFIX: String = "prop:"

var _npcs: Dictionary = {}  # String id -> WorldNpc
var _props: Dictionary = {}  # String id -> WorldProp
var _order: Array[String] = []
var _next_npc_uid: int = 1
var _next_prop_uid: int = 1
var _possessed_npc_id: String = ""


## Создать стартовых NPC из контента (по одному на архетип NpcData, в порядке id).
func configure() -> void:
	clear()
	for data: NpcData in ContentDB.get_all_npcs():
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
## (патрульный маршрут есть у стартовых NPC из data/actors). Возвращает {ok, error, id}.
func spawn_npc(archetype_id: String, cell: Vector2i, by_gm: bool = true) -> Dictionary:
	var data: NpcData = ContentDB.get_npc(archetype_id)
	if data == null:
		return {"ok": false, "error": "NPC не найден в контенте: %s" % archetype_id, "id": ""}
	if not ArenaLayout.is_in_bounds(cell):
		return {"ok": false, "error": "Клетка (%d, %d) за пределами арены" % [cell.x, cell.y], "id": ""}
	var npc: WorldNpc = _create_npc(data, cell, false, by_gm)
	return {"ok": true, "error": "", "id": npc.id}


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
	if _possessed_npc_id == npc_id:
		return ""
	if not _possessed_npc_id.is_empty():
		release_npc()
	npc.possessed = true
	npc.manual_input = Vector3.ZERO
	npc.velocity = Vector3.ZERO
	_possessed_npc_id = npc_id
	return ""


## Освободить вселённого NPC; он возвращается к ближайшей точке патруля. Возвращает id или "".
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

## Шаг симуляции. ai_enabled = false (пауза/бой): автономное поведение (патруль) стоит,
## но вселённый NPC всё равно идёт по ручному вводу Мастера.
func step(delta: float, ai_enabled: bool) -> void:
	for npc_variant: Variant in _npcs.values():
		var npc: WorldNpc = npc_variant as WorldNpc
		npc.step(delta, ai_enabled)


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


## Надёжный снапшот мира: состав, облик, inspector-данные, владение.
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


func _create_npc(data: NpcData, cell: Vector2i, with_patrol: bool, by_gm: bool) -> WorldNpc:
	var npc: WorldNpc = WorldNpc.new()
	npc.id = "%s%d" % [NPC_PREFIX, _next_npc_uid]
	_next_npc_uid += 1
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
	npc.position = GridMetrics.cell_center(cell)
	npc.yaw = HeroSpawnLayout.spawn_yaw(1) if cell == Vector2i.ZERO else atan2(-npc.position.x, -npc.position.z)
	npc.spawned_by_gm = by_gm
	if with_patrol and data.patrol_cells.size() >= 2:
		for patrol_cell: Vector2i in data.patrol_cells:
			npc.patrol_points.append(GridMetrics.cell_center(patrol_cell))
		npc.patrol_index = 0
	_npcs[npc.id] = npc
	_order.append(npc.id)
	return npc
