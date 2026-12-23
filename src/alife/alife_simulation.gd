class_name AlifeSimulation
extends RefCounted
## A-Life seed v0 (M1.6): один регион Crossroads.
## Владеет: WorldClock, бюджетным AlifeScheduler, постоянными записями NPC (L1/L2),
## отрядами-токенами L1, smart objects (claims), расписаниями и сейвом/загрузкой среза.
## Материализованные L2-акторы живут в WorldEntityRegistry; уход в L1 — снимок в запись и
## удаление из реестра, возврат в L2 — материализация с тем же id, позицией, HP и патрулём.
## Втягивание в бой и матрица отношений — RelationshipMatrix + Encounter (вызывает NetSession).

const LOD_L2: String = "L2"
const LOD_L1: String = "L1"
const SAVE_VERSION: int = 1
const MAX_EVENT_LOG: int = 80
const MAX_SNAPSHOT_EVENTS: int = 24
const FREE_CELL_FALLBACK_LABEL: String = "Ждёт свободное место"

var registry: WorldEntityRegistry = null
var region: RegionData = null
var clock: WorldClock = null
var scheduler: AlifeScheduler = null

var _seed: int = 1
var _records: Dictionary = {}  # String id -> Dictionary (постоянная запись NPC)
var _record_order: Array[String] = []
var _squads: Dictionary = {}  # String id -> Dictionary (токен L1)
var _squad_order: Array[String] = []
var _objects: Dictionary = {}  # String id -> Dictionary (smart object)
var _object_order: Array[String] = []
var _focus_cells: Array[Vector2i] = []
var _activation_queue: Array[String] = []
var _deactivation_queue: Array[String] = []
var _next_npc_uid: int = 1
var _events: Array[Dictionary] = []
var _event_seq: int = 0
var _path_plans_used_this_tick: int = 0


## --- Настройка ---

## Создать регион: объекты, отряды-токены, записи NPC и начальные L2/L1 по пузырю вокруг героев.
## p_region == null — регион по умолчанию из ContentDB (crossroads).
## initial_focus — клетки фокуса (обычно позиции героев); пусто — точки спавна героев.
func configure(
	p_registry: WorldEntityRegistry,
	p_region: RegionData = null,
	world_seed: int = 0,
	initial_focus: Array[Vector2i] = []
) -> void:
	registry = p_registry
	if registry == null:
		return
	registry.clear()
	region = p_region if p_region != null else ContentDB.get_default_region()
	clock = WorldClock.new()
	scheduler = AlifeScheduler.new()
	_records.clear()
	_record_order.clear()
	_squads.clear()
	_squad_order.clear()
	_objects.clear()
	_object_order.clear()
	_focus_cells.clear()
	_activation_queue.clear()
	_deactivation_queue.clear()
	_events.clear()
	_event_seq = 0
	_next_npc_uid = 1
	_seed = world_seed if world_seed != 0 else 1
	scheduler.configure({})
	if region == null:
		return
	clock.configure(region.start_hour, region.start_minute, region.game_minutes_per_real_second)
	_load_objects()
	_load_squads()
	_load_population()
	var focus: Array[Vector2i] = initial_focus.duplicate() if not initial_focus.is_empty() else HeroSpawnLayout.SPAWN_CELLS.duplicate()
	update_focus(focus, true)
	_log_event("start", "Регион «%s» запущен: NPC %d, отрядов %d, smart objects %d." % [
		region.display_name, _record_order.size(), _squad_order.size(), _object_order.size()
	])


func _load_objects() -> void:
	if region == null:
		return
	for object_data: SmartObjectData in region.smart_objects:
		if object_data == null or object_data.id.is_empty() or _objects.has(object_data.id):
			continue
		_objects[object_data.id] = {
			"id": object_data.id,
			"name": object_data.display_name,
			"description": object_data.description,
			"kind": object_data.kind,
			"cell": object_data.cell,
			"capacity": maxi(1, object_data.capacity),
			"claimed_by": [],
		}
		_object_order.append(object_data.id)


func _load_squads() -> void:
	if region == null:
		return
	for squad_id: String in region.squad_ids:
		var data: SquadData = ContentDB.get_squad(squad_id)
		if data == null or _squads.has(squad_id):
			continue
		var route: Array[Vector2i] = data.route_cells.duplicate()
		var start_index: int = 0
		if not route.is_empty():
			start_index = posmod(data.start_route_index, route.size())
		_squads[squad_id] = {
			"id": squad_id,
			"name": data.display_name,
			"faction_id": data.faction_id,
			"role_label": data.role_label,
			"route": route,
			"route_index": start_index,
			"token_cell": route[start_index] if not route.is_empty() else Vector2i.ZERO,
			"steps": 0,
			"last_tick_minute": 0.0,
		}
		_squad_order.append(squad_id)


func _load_population() -> void:
	if region == null:
		return
	for archetype_id: String in region.npc_ids:
		var data: NpcData = ContentDB.get_npc(archetype_id)
		if data == null:
			push_warning("AlifeSimulation: NPC-архетип не найден: %s" % archetype_id)
			continue
		var npc_id: String = "npc:%d" % _next_npc_uid
		_next_npc_uid += 1
		var rec: Dictionary = _new_record(npc_id, data, data.spawn_cell, false)
		_records[npc_id] = rec
		_record_order.append(npc_id)


func _new_record(npc_id: String, data: NpcData, cell: Vector2i, by_gm: bool) -> Dictionary:
	var position: Vector3 = GridMetrics.cell_center(cell)
	var yaw: float = HeroSpawnLayout.spawn_yaw(1) if cell == Vector2i.ZERO else atan2(-position.x, -position.z)
	return {
		"id": npc_id,
		"archetype_id": data.id,
		"name": data.display_name,
		"squad_id": data.squad_id if not by_gm else "",
		"faction_id": data.faction_id,
		"lod": LOD_L1,
		"hp": data.hp,
		"max_hp": data.hp,
		"position": position,
		"yaw": yaw,
		"patrol_index": 0,
		"patrol_direction": 1,
		"activity": "",
		"activity_label": "",
		"smart_object_id": "",
		"in_combat": false,
		"downed": false,
		"spawned_by_gm": by_gm,
		"schedule_key": "",
		"threat_by": {},
	}


# --- Публичное управление ---

func set_budget(key: String, value: int) -> void:
	if scheduler != null:
		scheduler.set_budget(key, value)


## Обновить фокус (клетки героев). L2→L1 при расстоянии > outer, L1→L2 при <= inner (гистерезис).
## immediate = true — сразу обработать очереди переходов без бюджета (старт/загрузка/тест).
func update_focus(cells: Array[Vector2i], immediate: bool = false) -> void:
	if cells.is_empty():
		return
	_focus_cells = cells.duplicate()
	for npc_id: String in _record_order:
		var rec: Dictionary = _records[npc_id]
		if bool(rec.get("in_combat", false)):
			continue
		var npc: WorldNpc = registry.get_npc(npc_id) if registry != null else null
		if npc != null and npc.possessed:
			continue
		var dist: int = _distance_to_focus(rec["position"] as Vector3)
		if str(rec["lod"]) == LOD_L2:
			if dist > region.l2_outer_radius_cells:
				_enqueue_unique(_deactivation_queue, npc_id)
		else:
			if dist <= region.l2_inner_radius_cells:
				_enqueue_unique(_activation_queue, npc_id)
	if immediate:
		_path_plans_used_this_tick = 0
		_process_transitions(999999, true)


## Шаг A-Life. Вызывается из физического тика сервера.
## ai_enabled = false (пауза Мастера): автономная симуляция стоит, но вселённый NPC идёт по ручному вводу.
## encounter_active = true: часы и L1-токены стоят; L2-акторы (включая бегство нейтралов) продолжают шаг.
func step(delta: float, ai_enabled: bool, encounter_active: bool = false, encounter_context: Dictionary = {}) -> void:
	if registry == null or region == null or scheduler == null:
		return
	scheduler.begin_tick(delta)
	if not ai_enabled:
		_step_possessed(delta)
		scheduler.end_tick()
		return
	if not encounter_active:
		clock.advance_real_seconds(delta)
	# Ручное ведение вселённого NPC — каждый физический тик (плавно), независимо от 10-Гц сетки L2.
	_step_possessed(delta)
	var l2_ticks: int = scheduler.take_l2_ticks(delta)
	for _index: int in range(l2_ticks):
		_run_l2_tick(AlifeScheduler.L2_TICK_INTERVAL, encounter_active, encounter_context)
	if not encounter_active:
		var l1_ticks: int = scheduler.take_l1_ticks(delta)
		for _index: int in range(l1_ticks):
			_run_l1_tick()
	scheduler.end_tick()


func _step_possessed(delta: float) -> void:
	for npc_id: String in _record_order:
		var rec: Dictionary = _records[npc_id]
		if str(rec["lod"]) != LOD_L2:
			continue
		var npc: WorldNpc = registry.get_npc(npc_id)
		if npc == null or not npc.possessed:
			continue
		registry.step_npc(npc_id, delta, false)
		_sync_record_from_npc(rec, npc)


func _run_l2_tick(dt: float, encounter_active: bool, encounter_context: Dictionary) -> void:
	_path_plans_used_this_tick = 0
	var l2_ids: Array[String] = []
	for npc_id: String in _record_order:
		if str((_records[npc_id] as Dictionary)["lod"]) == LOD_L2:
			l2_ids.append(npc_id)
	var selection: Dictionary = scheduler.select_l2_indices(l2_ids.size())
	scheduler.note_l2_skips(int(selection.get("skipped", 0)))
	for index_variant: Variant in selection.get("indices", []) as Array:
		var npc_id: String = l2_ids[int(index_variant)]
		var rec: Dictionary = _records[npc_id]
		var npc: WorldNpc = registry.get_npc(npc_id)
		if npc == null:
			continue
		if npc.possessed:
			_sync_record_from_npc(rec, npc)
			continue
		scheduler.note_l2_step()
		_step_l2_actor(rec, npc, dt, encounter_active, encounter_context)
	_process_transitions(scheduler.transition_budget, false)


func _step_l2_actor(rec: Dictionary, npc: WorldNpc, dt: float, encounter_active: bool, _context: Dictionary) -> void:
	if npc.in_combat:
		_sync_record_from_npc(rec, npc)
		return
	if npc.activity == "flee" and encounter_active:
		# Нейтральный NPC в ауре боя: паника, уходит по маршруту L2 (не входит в очередь ходов).
		registry.step_npc(npc.id, dt, true)
		_sync_record_from_npc(rec, npc)
		return
	if npc.activity == "flee" and not encounter_active:
		# Бой закончился — возвращаемся к расписанию.
		npc.activity = "idle"
		npc.activity_label = ""
		npc.clear_path()
		rec["schedule_key"] = ""
	_apply_schedule_if_needed(rec, npc, false)
	registry.step_npc(npc.id, dt, true)
	_sync_record_from_npc(rec, npc)


func _run_l1_tick() -> void:
	var count: int = _squad_order.size()
	if count <= 0:
		return
	var selection: Dictionary = scheduler.select_l1_indices(count)
	scheduler.note_l1_skips(int(selection.get("skipped", 0)))
	for index_variant: Variant in selection.get("indices", []) as Array:
		var squad_id: String = _squad_order[int(index_variant)]
		var token: Dictionary = _squads[squad_id]
		var route: Array = token["route"] as Array
		if route.is_empty():
			continue
		token["route_index"] = (int(token["route_index"]) + 1) % route.size()
		token["token_cell"] = route[int(token["route_index"])]
		token["steps"] = int(token["steps"]) + 1
		token["last_tick_minute"] = clock.total_minutes
		scheduler.note_l1_step()


## --- Расписание и smart objects ---

func _apply_schedule_if_needed(rec: Dictionary, npc: WorldNpc, force: bool) -> void:
	if bool(rec.get("downed", false)):
		if force or str(rec["schedule_key"]) != "downed":
			_release_claim(rec)
			npc.clear_path()
			npc.activity = "idle"
			npc.activity_label = "Без сознания"
			npc.smart_object_id = ""
			rec["smart_object_id"] = ""
			rec["schedule_key"] = "downed"
		return
	var data: NpcData = ContentDB.get_npc(str(rec["archetype_id"]))
	if data == null or bool(rec.get("spawned_by_gm", false)) or data.schedule.is_empty():
		var static_key: String = "static"
		if force or str(rec["schedule_key"]) != static_key:
			_release_claim(rec)
			npc.clear_path()
			npc.activity = "idle"
			npc.activity_label = "Стоит на месте" if bool(rec.get("spawned_by_gm", false)) else "Свободное время"
			npc.smart_object_id = ""
			rec["smart_object_id"] = ""
			rec["schedule_key"] = static_key
		return
	var entry: Dictionary = data.schedule_entry_at(clock.minute_of_day())
	var key: String = "%d|%d|%s|%s|%s" % [
		int(entry.get("start", 0)), int(entry.get("end", 0)),
		str(entry.get("activity", "idle")), str(entry.get("object_kind", "")), str(entry.get("label", "")),
	]
	if not force and key == str(rec["schedule_key"]):
		return
	var activity: String = str(entry.get("activity", "idle"))
	var label: String = str(entry.get("label", "Занятие"))
	# Патруль: маршрут уже в npc.patrol_points; позиция и patrol_index сохраняются между L2↔L1.
	if activity == "patrol" and data.patrol_cells.size() >= 2:
		_release_claim(rec)
		npc.clear_path()
		npc.activity = "patrol"
		npc.activity_label = label
		npc.smart_object_id = ""
		rec["smart_object_id"] = ""
		rec["schedule_key"] = key
		return
	if activity == "object":
		var kind: String = str(entry.get("object_kind", ""))
		var obj: Dictionary = _find_object_for(kind, npc.cell())
		if obj.is_empty():
			_release_claim(rec)
			npc.clear_path()
			npc.activity = "idle"
			npc.activity_label = "%s: %s" % [FREE_CELL_FALLBACK_LABEL, label]
			npc.smart_object_id = ""
			rec["smart_object_id"] = ""
			rec["schedule_key"] = key
			return
		var plan: Dictionary = _plan_path_for_npc(npc, obj["cell"] as Vector2i)
		if bool(plan.get("deferred", false)):
			scheduler.note_path_deferred()
			return
		if not _claim_object(rec, npc, obj, label, plan["path"] as Array[Vector2i]):
			# Нет маршрута к объекту — стоим на месте до следующей смены/тика.
			rec["schedule_key"] = key
		return
	# idle / неизвестное занятие.
	_release_claim(rec)
	npc.clear_path()
	npc.activity = "idle"
	npc.activity_label = label
	npc.smart_object_id = ""
	rec["smart_object_id"] = ""
	rec["schedule_key"] = key


func _claim_object(rec: Dictionary, npc: WorldNpc, obj: Dictionary, label: String, path: Array[Vector2i]) -> bool:
	var target: Vector2i = obj["cell"] as Vector2i
	if path.is_empty() and npc.cell() != target:
		# Цель занята/недостижима и свободной клетки рядом нет — не бронируем.
		_release_claim(rec)
		npc.clear_path()
		npc.activity = "idle"
		npc.activity_label = "%s: %s" % [FREE_CELL_FALLBACK_LABEL, label]
		return false
	_release_claim(rec)
	(obj["claimed_by"] as Array).append(npc.id)
	rec["smart_object_id"] = obj["id"]
	npc.smart_object_id = str(obj["id"])
	npc.activity = "use_object"
	npc.activity_label = "%s: %s" % [label, str(obj["name"])]
	npc.set_path_cells(path)
	rec["activity"] = npc.activity
	rec["activity_label"] = npc.activity_label
	rec["schedule_key"] = _schedule_key_for_record(rec)
	return true


func _schedule_key_for_record(rec: Dictionary) -> String:
	var data: NpcData = ContentDB.get_npc(str(rec["archetype_id"]))
	if data == null:
		return ""
	var entry: Dictionary = data.schedule_entry_at(clock.minute_of_day())
	return "%d|%d|%s|%s|%s" % [
		int(entry.get("start", 0)), int(entry.get("end", 0)),
		str(entry.get("activity", "idle")), str(entry.get("object_kind", "")), str(entry.get("label", "")),
	]


func _find_object_for(kind: String, from_cell: Vector2i) -> Dictionary:
	var best: Dictionary = {}
	var best_distance: int = 1 << 30
	for object_id: String in _object_order:
		var obj: Dictionary = _objects[object_id]
		if str(obj["kind"]) != kind:
			continue
		if (obj["claimed_by"] as Array).size() >= int(obj["capacity"]):
			continue
		var dist: int = GridMetrics.manhattan_distance(from_cell, obj["cell"] as Vector2i)
		if dist < best_distance:
			best_distance = dist
			best = obj
	return best


func _release_claim(rec: Dictionary) -> void:
	var object_id: String = str(rec.get("smart_object_id", ""))
	if object_id.is_empty() or not _objects.has(object_id):
		rec["smart_object_id"] = ""
		return
	var obj: Dictionary = _objects[object_id]
	var claimed: Array = obj["claimed_by"] as Array
	var idx: int = claimed.find(str(rec["id"]))
	if idx >= 0:
		claimed.remove_at(idx)
	rec["smart_object_id"] = ""


## Рассчитать путь NPC к цели с учётом препятствий арены, блокирующих объектов и других L2-NPC.
## Учитывает бюджет path_plan_budget на L2-тик: {deferred, path, target}.
func _plan_path_for_npc(npc: WorldNpc, goal_cell: Vector2i) -> Dictionary:
	var blocked: Dictionary = CombatGrid.make_blocked(registry.blocking_cells() if registry != null else [])
	if registry != null:
		for other: WorldNpc in registry.get_npcs():
			if other.id == npc.id or other.in_combat:
				continue
			blocked[other.cell()] = true
	var target: Vector2i = goal_cell
	if not CombatGrid.is_free(target, blocked):
		target = CombatGrid.nearest_free_cell(goal_cell, blocked)
	var from_cell: Vector2i = npc.cell()
	if target == from_cell:
		return {"deferred": false, "path": [] as Array[Vector2i], "target": target}
	if _path_plans_used_this_tick >= scheduler.path_plan_budget:
		return {"deferred": true, "path": [] as Array[Vector2i], "target": target}
	_path_plans_used_this_tick += 1
	scheduler.note_path_plan()
	var path: Array[Vector2i] = CombatGrid.shortest_path(from_cell, target, blocked)
	return {"deferred": false, "path": path, "target": target}


## --- Переходы LOD ---

func _process_transitions(limit: int, apply_schedule_now: bool) -> void:
	var processed: int = 0
	while processed < limit and not _deactivation_queue.is_empty():
		var npc_id: String = _deactivation_queue[0]
		_deactivation_queue.remove_at(0)
		var rec: Dictionary = _records.get(npc_id, {}) as Dictionary
		if rec.is_empty() or str(rec["lod"]) != LOD_L2:
			continue
		var npc: WorldNpc = registry.get_npc(npc_id)
		if npc != null and (npc.possessed or npc.in_combat):
			continue
		_deactivate_record(rec, npc)
		processed += 1
	while processed < limit and not _activation_queue.is_empty():
		var npc_id: String = _activation_queue[0]
		_activation_queue.remove_at(0)
		var rec: Dictionary = _records.get(npc_id, {}) as Dictionary
		if rec.is_empty() or str(rec["lod"]) != LOD_L1:
			continue
		if _distance_to_focus(rec["position"] as Vector3) > region.l2_inner_radius_cells:
			continue
		if _activate_record(rec, apply_schedule_now):
			processed += 1
	var pending: int = _activation_queue.size() + _deactivation_queue.size()
	if pending > 0:
		scheduler.note_transition_deferred(pending)


func _deactivate_record(rec: Dictionary, npc: WorldNpc) -> void:
	var npc_id: String = str(rec["id"])
	if npc != null:
		_sync_record_from_npc(rec, npc)
	_release_claim(rec)
	if npc != null:
		npc.clear_path()
		npc.activity = ""
		npc.activity_label = ""
		npc.smart_object_id = ""
	rec["activity"] = ""
	rec["activity_label"] = ""
	rec["schedule_key"] = ""
	rec["smart_object_id"] = ""
	rec["lod"] = LOD_L1
	if registry != null:
		registry.remove_entity(npc_id)
	scheduler.note_transition()
	_log_event("lod", "%s уходит в L1 (клетка (%d, %d))." % [str(rec["name"]), (rec["position"] as Vector3).x, (rec["position"] as Vector3).z])


func _activate_record(rec: Dictionary, apply_schedule_now: bool) -> bool:
	var data: NpcData = ContentDB.get_npc(str(rec["archetype_id"]))
	if data == null or registry == null:
		return false
	rec["schedule_key"] = ""
	rec["activity"] = ""
	rec["activity_label"] = ""
	rec["smart_object_id"] = ""
	var npc: WorldNpc = registry.materialize_npc(data, rec, true, bool(rec.get("spawned_by_gm", false)))
	if npc == null:
		return false
	rec["lod"] = LOD_L2
	if apply_schedule_now:
		_apply_schedule_if_needed(rec, npc, true)
		_sync_record_from_npc(rec, npc)
	scheduler.note_transition()
	_log_event("lod", "%s возвращается в L2 (клетка (%d, %d))." % [str(rec["name"]), (rec["position"] as Vector3).x, (rec["position"] as Vector3).z])
	return true


func _sync_record_from_npc(rec: Dictionary, npc: WorldNpc) -> void:
	rec["position"] = npc.position
	rec["yaw"] = npc.yaw
	rec["hp"] = npc.hp
	rec["patrol_index"] = npc.patrol_index
	rec["patrol_direction"] = npc.patrol_direction
	rec["activity"] = npc.activity
	rec["activity_label"] = npc.activity_label
	rec["smart_object_id"] = npc.smart_object_id


func _sync_all_l2_records() -> void:
	if registry == null:
		return
	for npc_id: String in _record_order:
		var rec: Dictionary = _records[npc_id]
		if str(rec["lod"]) != LOD_L2:
			continue
		var npc: WorldNpc = registry.get_npc(npc_id)
		if npc != null:
			_sync_record_from_npc(rec, npc)


# --- Втягивание в бой (вызывается NetSession) ---

func has_npc_record(npc_id: String) -> bool:
	return _records.has(npc_id)


func get_record(npc_id: String) -> Dictionary:
	if not _records.has(npc_id):
		return {}
	var rec: Dictionary = _records[npc_id]
	if str(rec["lod"]) == LOD_L2 and registry != null:
		var npc: WorldNpc = registry.get_npc(npc_id)
		if npc != null:
			_sync_record_from_npc(rec, npc)
	return rec.duplicate(true)


func note_npc_threat(npc_id: String, attacker_team: String) -> void:
	if not _records.has(npc_id):
		return
	var threats: Dictionary = (_records[npc_id] as Dictionary)["threat_by"] as Dictionary
	threats[attacker_team] = true


func on_npc_joined_combat(npc_id: String, team: String, side_info: Dictionary) -> void:
	if not _records.has(npc_id):
		return
	var rec: Dictionary = _records[npc_id]
	var npc: WorldNpc = registry.get_npc(npc_id) if registry != null else null
	_release_claim(rec)
	rec["in_combat"] = true
	rec["combat_team"] = team
	rec["combat_side"] = side_info.duplicate(true)
	rec["schedule_key"] = ""
	rec["smart_object_id"] = ""
	if npc != null:
		_sync_record_from_npc(rec, npc)
		npc.in_combat = true
		npc.velocity = Vector3.ZERO
		npc.clear_path()
		npc.smart_object_id = ""
		npc.activity = "combat"
		npc.activity_label = "В бою (%s)" % ("союзник героев" if team == Combatant.TEAM_HEROES else "сторона противников")
		_sync_record_from_npc(rec, npc)
	_log_event("combat_join", "%s вступает в бой: %s (%s)." % [
		str(rec["name"]), "сторона героев" if team == Combatant.TEAM_HEROES else "сторона противников",
		RelationshipMatrix.reason_label(str(side_info.get("reason", ""))),
	])


## M1.7: восстановить участие NPC в бою после загрузки сохранения (без дублирующего события).
## Запись уже материализована AlifeSimulation.import_state; claim освобождается, HP/клетка/yaw
## досинхронизируются из Encounter через sync_npc_in_combat.
func restore_npc_in_combat(npc_id: String, team: String, side_info: Dictionary) -> void:
	if not _records.has(npc_id):
		return
	var rec: Dictionary = _records[npc_id]
	var npc: WorldNpc = registry.get_npc(npc_id) if registry != null else null
	_release_claim(rec)
	rec["in_combat"] = true
	rec["combat_team"] = team
	rec["combat_side"] = side_info.duplicate(true)
	rec["schedule_key"] = ""
	rec["smart_object_id"] = ""
	if npc != null:
		_sync_record_from_npc(rec, npc)
		npc.in_combat = true
		npc.velocity = Vector3.ZERO
		npc.clear_path()
		npc.smart_object_id = ""
		npc.activity = "combat"
		npc.activity_label = "В бою (%s)" % ("союзник героев" if team == Combatant.TEAM_HEROES else "сторона противников")
		_sync_record_from_npc(rec, npc)


## Синхронизировать NPC-бойца с Encounter. active = true — бой идёт; active = false — бой завершён.
func sync_npc_in_combat(npc_id: String, hp: int, cell: Vector2i, yaw: float, active: bool, alive: bool, fled: bool) -> void:
	if not _records.has(npc_id):
		return
	var rec: Dictionary = _records[npc_id]
	var npc: WorldNpc = registry.get_npc(npc_id) if registry != null else null
	var center: Vector3 = GridMetrics.cell_center(cell)
	rec["hp"] = hp
	rec["position"] = center
	rec["yaw"] = yaw
	if active:
		if npc != null:
			npc.hp = hp
			npc.position = center
			npc.yaw = yaw
			npc.velocity = Vector3.ZERO
		return
	# Бой окончен.
	rec["in_combat"] = false
	rec.erase("combat_team")
	rec.erase("combat_side")
	var was_name: String = str(rec["name"])
	if not alive or fled:
		_remove_record(npc_id)
		_log_event("combat_out", "%s выбывает из мира после боя (%s)." % [was_name, "погиб" if not alive else "сбежал"])
		return
	var downed: bool = hp <= 0
	rec["downed"] = downed
	rec["activity"] = ""
	rec["activity_label"] = "Без сознания" if downed else ""
	rec["smart_object_id"] = ""
	rec["schedule_key"] = ""
	if npc != null:
		npc.in_combat = false
		npc.hp = hp
		npc.position = center
		npc.yaw = yaw
		npc.velocity = Vector3.ZERO
		npc.clear_path()
		npc.smart_object_id = ""
		npc.activity = "idle"
		npc.activity_label = "Без сознания" if downed else "После боя"
		_sync_record_from_npc(rec, npc)
	_log_event("combat_out", "%s возвращается в мир после боя (HP %d)." % [was_name, hp])


## Нейтральный NPC в ауре боя пугается и уходит по маршруту L2 (не входит в очередь ходов).
func flee_npc(npc_id: String, threat_center: Vector2i, danger_cells: Array[Vector2i] = []) -> bool:
	if not _records.has(npc_id) or registry == null:
		return false
	var rec: Dictionary = _records[npc_id]
	var npc: WorldNpc = registry.get_npc(npc_id)
	if npc == null or npc.in_combat or npc.possessed or bool(rec.get("downed", false)):
		return false
	if npc.activity == "flee" and npc.on_path:
		return true
	_release_claim(rec)
	rec["schedule_key"] = ""
	rec["activity"] = "flee"
	rec["activity_label"] = "Пугливо уходит"
	var blocked: Dictionary = CombatGrid.make_blocked(registry.blocking_cells())
	for other: WorldNpc in registry.get_npcs():
		if other.id == npc.id or other.in_combat:
			continue
		blocked[other.cell()] = true
	var danger: Dictionary = {}
	for cell: Vector2i in danger_cells:
		danger[cell] = true
	var best_cell: Vector2i = npc.cell()
	var best_score: int = -1
	for x: int in range(-ArenaLayout.HALF_EXTENT, ArenaLayout.HALF_EXTENT + 1):
		for y: int in range(-ArenaLayout.HALF_EXTENT, ArenaLayout.HALF_EXTENT + 1):
			var candidate: Vector2i = Vector2i(x, y)
			if not CombatGrid.is_free(candidate, blocked):
				continue
			var dist: int = GridMetrics.manhattan_distance(candidate, threat_center)
			# Ячейки вне ауры предпочтительнее; среди них — дальше от угрозы.
			var score: int = dist + (1000 if not danger.has(candidate) else 0)
			if score > best_score:
				best_score = score
				best_cell = candidate
	var path: Array[Vector2i] = []
	if best_cell != npc.cell():
		path = CombatGrid.shortest_path(npc.cell(), best_cell, blocked)
	npc.activity = "flee"
	npc.activity_label = "Пугливо уходит"
	npc.smart_object_id = ""
	npc.set_path_cells(path)
	_sync_record_from_npc(rec, npc)
	_log_event("flee", "%s пугается боя и уходит из ауры." % str(rec["name"]))
	return true


# --- GM-хуки ---

## Взять под A-Life NPC, заспавненного Мастером (постоянная запись, L2, без расписания).
func adopt_gm_npc(npc_id: String) -> bool:
	if registry == null or _records.has(npc_id):
		return _records.has(npc_id)
	var npc: WorldNpc = registry.get_npc(npc_id)
	if npc == null:
		return false
	var data: NpcData = ContentDB.get_npc(npc.archetype_id)
	if data == null:
		return false
	var cell: Vector2i = npc.cell()
	var rec: Dictionary = _new_record(npc_id, data, cell, true)
	rec["lod"] = LOD_L2
	rec["position"] = npc.position
	rec["yaw"] = npc.yaw
	rec["patrol_index"] = npc.patrol_index
	rec["patrol_direction"] = npc.patrol_direction
	rec["faction_id"] = npc.faction_id
	rec["activity"] = "idle"
	rec["activity_label"] = "Стоит на месте"
	rec["schedule_key"] = "static"
	_records[npc_id] = rec
	_record_order.append(npc_id)
	_next_npc_uid = maxi(_next_npc_uid, _uid_suffix(npc_id) + 1)
	_log_event("gm", "Мастер создал NPC «%s» (%s)." % [npc.display_name, npc_id])
	return true


## Мастер освободил вселённого NPC: со следующего L2-тика заново применить расписание
## (NPC мог быть сдвинут ручным вводом далеко от своего smart object/маршрута).
func on_npc_released(npc_id: String) -> void:
	if not _records.has(npc_id):
		return
	var rec: Dictionary = _records[npc_id]
	if bool(rec.get("in_combat", false)):
		return
	rec["schedule_key"] = ""
	if registry != null:
		var npc: WorldNpc = registry.get_npc(npc_id)
		if npc != null:
			npc.clear_path()
			npc.activity = ""
			npc.activity_label = ""
			_sync_record_from_npc(rec, npc)


## Удалить NPC из A-Life и реестра (Мастер/гибель). Возвращает текст ошибки или "".
func remove_npc(npc_id: String) -> String:
	if not _records.has(npc_id):
		return ""
	_remove_record(npc_id)
	return ""


func _remove_record(npc_id: String) -> void:
	if not _records.has(npc_id):
		return
	var rec: Dictionary = _records[npc_id]
	_release_claim(rec)
	_records.erase(npc_id)
	_record_order.erase(npc_id)
	_activation_queue.erase(npc_id)
	_deactivation_queue.erase(npc_id)
	if registry != null and registry.get_npc(npc_id) != null:
		registry.remove_entity(npc_id)


# --- Снапшоты ---

func get_snapshot() -> Dictionary:
	_sync_all_l2_records()
	var records_out: Dictionary = {}
	var l2_count: int = 0
	var l1_count: int = 0
	for npc_id: String in _record_order:
		var rec: Dictionary = _records[npc_id]
		if str(rec["lod"]) == LOD_L2:
			l2_count += 1
		else:
			l1_count += 1
		var pos: Vector3 = rec["position"] as Vector3
		records_out[npc_id] = {
			"id": npc_id,
			"archetype_id": str(rec["archetype_id"]),
			"name": str(rec["name"]),
			"faction_id": str(rec["faction_id"]),
			"squad_id": str(rec["squad_id"]),
			"lod": str(rec["lod"]),
			"hp": int(rec["hp"]),
			"max_hp": int(rec["max_hp"]),
			"position": pos,
			"cell": GridMetrics.world_to_cell(pos),
			"patrol_index": int(rec["patrol_index"]),
			"activity": str(rec["activity"]),
			"activity_label": str(rec["activity_label"]),
			"smart_object_id": str(rec["smart_object_id"]),
			"in_combat": bool(rec.get("in_combat", false)),
			"downed": bool(rec.get("downed", false)),
			"spawned_by_gm": bool(rec.get("spawned_by_gm", false)),
			"threat_by": (rec.get("threat_by", {}) as Dictionary).duplicate(true),
		}
	var squads_out: Dictionary = {}
	for squad_id: String in _squad_order:
		var token: Dictionary = _squads[squad_id]
		var all_members: Array = []
		var l1_members: Array = []
		var l2_members: Array = []
		for npc_id: String in _record_order:
			var rec: Dictionary = _records[npc_id]
			if str(rec["squad_id"]) != squad_id:
				continue
			all_members.append(npc_id)
			if str(rec["lod"]) == LOD_L1:
				l1_members.append(npc_id)
			else:
				l2_members.append(npc_id)
		squads_out[squad_id] = {
			"id": squad_id,
			"name": str(token["name"]),
			"faction_id": str(token["faction_id"]),
			"role_label": str(token["role_label"]),
			"token_cell": token["token_cell"],
			"route_index": int(token["route_index"]),
			"route": (token["route"] as Array).duplicate(),
			"steps": int(token["steps"]),
			"members_all": all_members,
			"members_l1": l1_members,
			"members_l2": l2_members,
		}
	var objects_out: Dictionary = {}
	var claimed_objects: int = 0
	for object_id: String in _object_order:
		var obj: Dictionary = _objects[object_id]
		var claimed: Array = (obj["claimed_by"] as Array).duplicate()
		if not claimed.is_empty():
			claimed_objects += 1
		objects_out[object_id] = {
			"id": object_id,
			"name": str(obj["name"]),
			"description": str(obj["description"]),
			"kind": str(obj["kind"]),
			"cell": obj["cell"],
			"capacity": int(obj["capacity"]),
			"claimed_by": claimed,
		}
	return {
		"region_id": region.id if region != null else "",
		"region_name": region.display_name if region != null else "",
		"seed": _seed,
		"clock": {
			"total_minutes": clock.total_minutes if clock != null else 0.0,
			"day": clock.day if clock != null else 1,
			"hour": clock.hour() if clock != null else 0,
			"minute": clock.minute() if clock != null else 0,
			"time_text": clock.time_text() if clock != null else "00:00",
			"full_text": clock.full_text() if clock != null else "",
			"minutes_per_real_second": clock.minutes_per_real_second if clock != null else 0.0,
		},
		"radii": {
			"inner": region.l2_inner_radius_cells if region != null else 0,
			"outer": region.l2_outer_radius_cells if region != null else 0,
		},
		"focus_cells": _focus_cells.duplicate(),
		"records": records_out,
		"record_order": _record_order.duplicate(),
		"squads": squads_out,
		"squad_order": _squad_order.duplicate(),
		"objects": objects_out,
		"object_order": _object_order.duplicate(),
		"counts": {
			"records": _record_order.size(),
			"l2": l2_count,
			"l1": l1_count,
			"squads": _squad_order.size(),
			"objects": _object_order.size(),
			"claimed_objects": claimed_objects,
			"pending_activations": _activation_queue.size(),
			"pending_deactivations": _deactivation_queue.size(),
		},
		"scheduler": scheduler.get_snapshot() if scheduler != null else {},
		"events": _recent_events(MAX_SNAPSHOT_EVENTS),
	}


func _recent_events(limit: int) -> Array:
	var out: Array = []
	var start: int = maxi(0, _events.size() - maxi(1, limit))
	for index: int in range(start, _events.size()):
		out.append((_events[index] as Dictionary).duplicate(true))
	return out


# --- Сохранение/загрузка ---

static func slot_path(slot: String) -> String:
	var safe: String = ""
	for index: int in range(slot.length()):
		var ch: String = slot[index]
		if ch == "_" or ch == "-" or (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9"):
			safe += ch
	if safe.is_empty():
		safe = "quick"
	return "user://saves/%s.json" % safe


func save_to_file(path: String) -> String:
	if path.is_empty():
		return "Не указан путь сохранения"
	var dir_path: String = path.get_base_dir()
	if not dir_path.is_empty():
		var absolute_dir: String = ProjectSettings.globalize_path(dir_path)
		if not DirAccess.dir_exists_absolute(absolute_dir):
			var mkdir_error: Error = DirAccess.make_dir_recursive_absolute(absolute_dir)
			if mkdir_error != OK:
				return "Не удалось создать каталог сохранения: %s" % absolute_dir
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "Не удалось открыть файл сохранения на запись: %s" % path
	file.store_string(JSON.stringify(export_state(), "\t"))
	file.close()
	return ""


func load_from_file(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "Сохранение не найдено: %s" % path
	var text: String = FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return "Повреждённый файл сохранения: %s" % path
	return import_state(parsed as Dictionary)


## JSON-совместимое состояние среза A-Life (без активного боя; вызывающий проверяет это сам).
func export_state() -> Dictionary:
	_sync_all_l2_records()
	var records_out: Array = []
	for npc_id: String in _record_order:
		records_out.append(_record_to_save(_records[npc_id] as Dictionary))
	var squads_out: Array = []
	for squad_id: String in _squad_order:
		var token: Dictionary = _squads[squad_id]
		squads_out.append({
			"id": squad_id,
			"route_index": int(token["route_index"]),
			"steps": int(token["steps"]),
			"last_tick_minute": float(token["last_tick_minute"]),
		})
	var objects_out: Array = []
	for object_id: String in _object_order:
		var obj: Dictionary = _objects[object_id]
		objects_out.append({
			"id": object_id,
			"name": str(obj["name"]),
			"description": str(obj["description"]),
			"kind": str(obj["kind"]),
			"cell": _cell_to_save(obj["cell"] as Vector2i),
			"capacity": int(obj["capacity"]),
		})
	var focus_out: Array = []
	for cell: Vector2i in _focus_cells:
		focus_out.append(_cell_to_save(cell))
	return {
		"version": SAVE_VERSION,
		"region_id": region.id if region != null else "",
		"seed": _seed,
		"clock": clock.to_dict() if clock != null else {},
		"next_npc_uid": _next_npc_uid,
		"focus_cells": focus_out,
		"records": records_out,
		"squads": squads_out,
		"objects": objects_out,
		"registry_props": registry.export_props_state() if registry != null else {},
		"events": _recent_events(20),
	}


func import_state(data: Dictionary) -> String:
	if registry == null:
		return "Реестр мира недоступен"
	var version: int = int(data.get("version", 0))
	if version != SAVE_VERSION:
		return "Неподдерживаемая версия сохранения: %d" % version
	var region_id: String = str(data.get("region_id", ""))
	var loaded_region: RegionData = ContentDB.get_region(region_id)
	if loaded_region == null:
		return "Регион из сохранения не найден: %s" % region_id
	var saved_clock: Dictionary = data.get("clock", {}) as Dictionary
	var loaded_clock: WorldClock = WorldClock.new()
	loaded_clock.from_dict(saved_clock)
	# Сбрасываем runtime-состояние, сохраняя переданный реестр.
	region = loaded_region
	clock = loaded_clock
	if scheduler == null:
		scheduler = AlifeScheduler.new()
	scheduler.configure(scheduler.get_budgets())
	scheduler.reset_runtime()
	_records.clear()
	_record_order.clear()
	_squads.clear()
	_squad_order.clear()
	_objects.clear()
	_object_order.clear()
	_focus_cells.clear()
	_activation_queue.clear()
	_deactivation_queue.clear()
	_events.clear()
	_event_seq = 0
	_seed = int(data.get("seed", 1))
	_next_npc_uid = maxi(1, int(data.get("next_npc_uid", 1)))
	# Объекты мира (сундуки/ящики Мастера) и smart objects.
	for object_variant: Variant in data.get("objects", []) as Array:
		var entry: Dictionary = object_variant as Dictionary
		var object_id: String = str(entry.get("id", ""))
		if object_id.is_empty() or _objects.has(object_id):
			continue
		_objects[object_id] = {
			"id": object_id,
			"name": str(entry.get("name", object_id)),
			"description": str(entry.get("description", "")),
			"kind": str(entry.get("kind", "")),
			"cell": _cell_from_save(entry.get("cell", [0, 0])),
			"capacity": maxi(1, int(entry.get("capacity", 1))),
			"claimed_by": [],
		}
		_object_order.append(object_id)
	# Отряды-токены.
	for squad_variant: Variant in data.get("squads", []) as Array:
		var entry: Dictionary = squad_variant as Dictionary
		var squad_id: String = str(entry.get("id", ""))
		var squad_data: SquadData = ContentDB.get_squad(squad_id)
		if squad_data == null or _squads.has(squad_id):
			continue
		var route: Array[Vector2i] = squad_data.route_cells.duplicate()
		var route_index: int = posmod(int(entry.get("route_index", 0)), maxi(1, route.size()))
		_squads[squad_id] = {
			"id": squad_id,
			"name": squad_data.display_name,
			"faction_id": squad_data.faction_id,
			"role_label": squad_data.role_label,
			"route": route,
			"route_index": route_index,
			"token_cell": route[route_index] if not route.is_empty() else Vector2i.ZERO,
			"steps": int(entry.get("steps", 0)),
			"last_tick_minute": float(entry.get("last_tick_minute", 0.0)),
		}
		_squad_order.append(squad_id)
	# Постоянные записи NPC.
	for record_variant: Variant in data.get("records", []) as Array:
		var rec: Dictionary = _record_from_save(record_variant as Dictionary)
		if rec.is_empty():
			continue
		var npc_id: String = str(rec["id"])
		if _records.has(npc_id):
			continue
		_records[npc_id] = rec
		_record_order.append(npc_id)
		_next_npc_uid = maxi(_next_npc_uid, _uid_suffix(npc_id) + 1)
	# Реестр: чистим NPC/объекты, восстанавливаем объекты Мастера и материализуем L2-записи.
	registry.clear()
	registry.import_props_state(data.get("registry_props", {}) as Dictionary)
	_path_plans_used_this_tick = 0
	var saved_path_budget: int = scheduler.path_plan_budget
	scheduler.path_plan_budget = 999
	for npc_id: String in _record_order:
		var rec: Dictionary = _records[npc_id]
		if bool(rec.get("in_combat", false)):
			rec["in_combat"] = false
			rec["downed"] = false
		if str(rec["lod"]) == LOD_L2:
			rec["lod"] = LOD_L1
			if not _activate_record(rec, true):
				rec["lod"] = LOD_L1
	scheduler.path_plan_budget = saved_path_budget
	for cell_variant: Variant in data.get("focus_cells", []) as Array:
		_focus_cells.append(_cell_from_save(cell_variant))
	if _focus_cells.is_empty():
		_focus_cells = HeroSpawnLayout.SPAWN_CELLS.duplicate()
	registry.bump_next_npc_uid_at_least(_next_npc_uid)
	if not (data.get("events", []) is Array):
		_events.clear()
	for event_variant: Variant in data.get("events", []) as Array:
		var event: Dictionary = event_variant as Dictionary
		_events.append({
			"seq": int(event.get("seq", 0)),
			"minute": float(event.get("minute", 0.0)),
			"time": str(event.get("time", "")),
			"kind": str(event.get("kind", "")),
			"text": str(event.get("text", "")),
		})
		_event_seq = maxi(_event_seq, int(event.get("seq", 0)))
	_events.append(_make_event("load", "Мир загружен из сохранения (регион «%s»)." % region.display_name))
	return ""


func _record_to_save(rec: Dictionary) -> Dictionary:
	var pos: Vector3 = rec["position"] as Vector3
	return {
		"id": str(rec["id"]),
		"archetype_id": str(rec["archetype_id"]),
		"name": str(rec["name"]),
		"squad_id": str(rec["squad_id"]),
		"faction_id": str(rec["faction_id"]),
		"lod": str(rec["lod"]),
		"hp": int(rec["hp"]),
		"max_hp": int(rec["max_hp"]),
		"position": [pos.x, pos.y, pos.z],
		"yaw": float(rec["yaw"]),
		"patrol_index": int(rec["patrol_index"]),
		"patrol_direction": int(rec["patrol_direction"]),
		"activity": str(rec["activity"]),
		"activity_label": str(rec["activity_label"]),
		"smart_object_id": str(rec["smart_object_id"]),
		"in_combat": bool(rec.get("in_combat", false)),
		"downed": bool(rec.get("downed", false)),
		"spawned_by_gm": bool(rec.get("spawned_by_gm", false)),
		"threat_by": (rec.get("threat_by", {}) as Dictionary).duplicate(true),
	}


func _record_from_save(data: Dictionary) -> Dictionary:
	var npc_id: String = str(data.get("id", ""))
	var archetype_id: String = str(data.get("archetype_id", ""))
	var npc_data: NpcData = ContentDB.get_npc(archetype_id)
	if npc_id.is_empty() or npc_data == null:
		return {}
	var pos_value: Variant = data.get("position", [0.0, 0.0, 0.0])
	var position: Vector3 = GridMetrics.cell_center(npc_data.spawn_cell)
	if pos_value is Array and (pos_value as Array).size() >= 3:
		var arr: Array = pos_value as Array
		position = Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	var lod: String = LOD_L2 if str(data.get("lod", LOD_L1)) == LOD_L2 else LOD_L1
	return {
		"id": npc_id,
		"archetype_id": archetype_id,
		"name": str(data.get("name", npc_data.display_name)),
		"squad_id": str(data.get("squad_id", "")),
		"faction_id": str(data.get("faction_id", npc_data.faction_id)),
		"lod": lod,
		"hp": int(data.get("hp", npc_data.hp)),
		"max_hp": int(data.get("max_hp", npc_data.hp)),
		"position": position,
		"yaw": float(data.get("yaw", 0.0)),
		"patrol_index": int(data.get("patrol_index", 0)),
		"patrol_direction": 1 if int(data.get("patrol_direction", 1)) >= 0 else -1,
		"activity": str(data.get("activity", "")),
		"activity_label": str(data.get("activity_label", "")),
		"smart_object_id": "",
		"in_combat": bool(data.get("in_combat", false)),
		"downed": bool(data.get("downed", false)),
		"spawned_by_gm": bool(data.get("spawned_by_gm", false)),
		"schedule_key": "",
		"threat_by": (data.get("threat_by", {}) as Dictionary).duplicate(true),
	}


# --- Служебное ---

func _distance_to_focus(position: Vector3) -> int:
	if _focus_cells.is_empty():
		return 0
	var cell: Vector2i = GridMetrics.world_to_cell(position)
	var best: int = 1 << 30
	for focus_cell: Vector2i in _focus_cells:
		best = mini(best, GridMetrics.manhattan_distance(cell, focus_cell))
	return best


func _enqueue_unique(queue: Array[String], npc_id: String) -> void:
	if not queue.has(npc_id):
		queue.append(npc_id)


func _log_event(kind: String, text: String) -> void:
	_events.append(_make_event(kind, text))
	while _events.size() > MAX_EVENT_LOG:
		_events.pop_front()


func _make_event(kind: String, text: String) -> Dictionary:
	_event_seq += 1
	return {
		"seq": _event_seq,
		"minute": clock.total_minutes if clock != null else 0.0,
		"time": clock.full_text() if clock != null else "",
		"kind": kind,
		"text": text,
	}


func _uid_suffix(entity_id: String) -> int:
	if not entity_id.begins_with("npc:"):
		return 0
	return int(entity_id.trim_prefix("npc:"))


static func _cell_to_save(cell: Vector2i) -> Array:
	return [cell.x, cell.y]


static func _cell_from_save(value: Variant) -> Vector2i:
	if value is Vector2i:
		return value as Vector2i
	if value is Array and (value as Array).size() >= 2:
		var arr: Array = value as Array
		return Vector2i(int(arr[0]), int(arr[1]))
	return Vector2i.ZERO
