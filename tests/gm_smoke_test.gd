class_name GmSmokeTest
extends RefCounted
## Юнит-тесты GM-консоли v0 (M1.5): контент NPC/объектов, WorldEntityRegistry (патруль, вселение,
## ручное ведение, спавн/удаление, блокировка клеток), крючки арбитра в Encounter (преимущество
## A/B, помеха, трюк Мастера, мораль, доп. препятствия), GmService (пауза, сообщения, проверки,
## реакция 2d6, журналы, отключение Мастера).
## Запускаются из tests/smoke_test.gd: GmSmokeTest.new().run_all().

var checks: int = 0
var failures: int = 0
var _helper: CombatSmokeTest = null


func run_all() -> Dictionary:
	_helper = CombatSmokeTest.new()
	_test_content()
	_test_registry_initial_and_patrol()
	_test_registry_possess_and_manual()
	_test_registry_spawn_and_blocking()
	_test_encounter_arbiter()
	_test_encounter_gm_stunt_and_morale()
	_test_gm_service_peaceful()
	_test_gm_service_arbiter_in_combat()
	return {"checks": checks, "failures": failures}


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error("[gm-smoke] FAIL: %s" % message)


func _check_eq(actual: Variant, expected: Variant, message: String) -> void:
	checks += 1
	if actual != expected:
		failures += 1
		push_error("[gm-smoke] FAIL: %s (ожидалось: %s, получено: %s)" % [message, str(expected), str(actual)])


## --- Вспомогательные ---

## Выровнять состояние RNG журнала сессии под начало последовательности probe(seed):
## следующий бросок dice совпадёт с первым броском KnaveDice.new(seed).
func _align_dice(dice: KnaveDice, seed_value: int) -> void:
	var probe: KnaveDice = KnaveDice.new(seed_value)
	dice.set_rng_state(probe.get_rng_state())


func _seed_for(steps: Array) -> int:
	var found: int = _helper._find_seed(steps)
	assert(found > 0, "seed не найден для последовательности")
	return found


func _step(sides: int, count: int = 1, check: Callable = Callable()) -> Dictionary:
	return {"sides": sides, "count": count, "check": check}


func _roster(seed_value: int, weapons: Dictionary) -> HeroRoster:
	return _helper._make_roster(seed_value, weapons)


func _new_encounter(def: EncounterData, roster: HeroRoster, seed_value: int, positions: Dictionary = {}, extra: Array[Vector2i] = []) -> Encounter:
	var encounter: Encounter = Encounter.new()
	var start_error: String = encounter.start(def, roster, KnaveDice.new(seed_value), positions, extra)
	assert(start_error == "", "Encounter.start: %s" % start_error)
	return encounter


func _logs_of_kind(snapshot: Dictionary, kind: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry_variant: Variant in snapshot.get("log", []):
		var entry: Dictionary = entry_variant
		if str(entry.get("kind", "")) == kind:
			result.append(entry)
	return result


func _rolls_of_kind(snapshot: Dictionary, kind: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for roll_variant: Variant in snapshot.get("rolls", []):
		var roll: Dictionary = roll_variant
		if str(roll.get("kind", "")) == kind:
			result.append(roll)
	return result


func _rolls_by_actor_kind(snapshot: Dictionary, kind: String, actor: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for roll_variant: Variant in snapshot.get("rolls", []):
		var roll: Dictionary = roll_variant
		if str(roll.get("kind", "")) == kind and str(roll.get("actor", "")) == actor:
			result.append(roll)
	return result


# --- 1. Контент ---

func _test_content() -> void:
	_check_eq(ContentDB.get_all_npcs().size(), 2, "2 архетипа NPC в data/actors")
	_check_eq(ContentDB.get_all_props().size(), 3, "3 объекта в data/props")
	var guard: NpcData = ContentDB.get_npc("npc_guard")
	var merchant: NpcData = ContentDB.get_npc("npc_merchant")
	_check(guard != null and merchant != null, "NPC npc_guard и npc_merchant загружены")
	if guard != null and merchant != null:
		_check_eq(guard.display_name, "Стражник перекрёстка", "имя стражника")
		_check_eq(guard.hp, 5, "стражник: 5 HP")
		_check_eq(guard.armor_class, 13, "стражник: ЗЩ 13")
		_check_eq(guard.effective_attack_bonus(), 1, "стражник: атака +1")
		_check_eq(guard.morale, 8, "стражник: мораль 8")
		_check(is_equal_approx(guard.move_speed, 2.4), "стражник: скорость 2.4 м/с")
		_check_eq(guard.spawn_cell, Vector2i(-5, -3), "стражник стартует в (-5, -3)")
		_check_eq(guard.patrol_cells, [Vector2i(-5, -3), Vector2i(-5, 3)] as Array[Vector2i], "маршрут патруля стражника")
		_check_eq(merchant.patrol_cells.size(), 0, "торговец стоит на месте (без маршрута)")
		_check_eq(merchant.spawn_cell, Vector2i(4, 3), "торговец стартует в (4, 3)")
		_check(not merchant.description.is_empty() and not guard.description.is_empty(), "у NPC есть описание для инспектора")
	for npc_id: String in ["npc_guard", "npc_merchant"]:
		var npc: NpcData = ContentDB.get_npc(npc_id)
		_check(npc != null and ArenaLayout.is_walkable(npc.spawn_cell), "%s: клетка спавна проходима" % npc_id)
		for patrol_cell: Vector2i in npc.patrol_cells:
			_check(ArenaLayout.is_walkable(patrol_cell), "%s: клетка маршрута (%d, %d) проходима" % [npc_id, patrol_cell.x, patrol_cell.y])
	var crate: PropData = ContentDB.get_prop("crate")
	var barrel: PropData = ContentDB.get_prop("barrel")
	var pillar: PropData = ContentDB.get_prop("pillar")
	_check(crate != null and barrel != null and pillar != null, "объекты crate/barrel/pillar загружены")
	if crate != null and barrel != null and pillar != null:
		_check_eq(crate.shape, "box", "ящик — параллелепипед")
		_check(crate.size.is_equal_approx(Vector3(0.9, 0.9, 0.9)), "размер ящика 0.9³")
		_check_eq(barrel.shape, "cylinder", "бочка — цилиндр")
		_check(crate.blocking and barrel.blocking and pillar.blocking, "все объекты непроходимы в бою")
		_check(not crate.description.is_empty(), "у объекта есть описание")
	_check(ContentDB.has_npc("npc_guard") and not ContentDB.has_npc("goblin"), "has_npc различает типы контента")
	_check(ContentDB.has_prop("crate") and not ContentDB.has_prop("goblin"), "has_prop различает типы контента")
	_check(ContentDB.get_npc("") == null and ContentDB.get_prop("") == null, "пустой id не находит NPC/объект")


# --- 2. Реестр: стартовые NPC и патруль ---

func _test_registry_initial_and_patrol() -> void:
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	registry.configure()
	var npcs: Array[WorldNpc] = registry.get_npcs()
	_check_eq(npcs.size(), 2, "configure создаёт 2 стартовых NPC")
	_check_eq(registry.get_props().size(), 0, "на старте заспавненных объектов нет")
	_check_eq(registry.get_possessed_npc_id(), "", "на старте никто не вселён")
	var guard: WorldNpc = registry.get_npc("npc:1")
	var merchant: WorldNpc = registry.get_npc("npc:2")
	_check(guard != null and merchant != null, "NPC получают id npc:1 и npc:2")
	if guard == null or merchant == null:
		return
	_check_eq(guard.archetype_id, "npc_guard", "npc:1 — стражник")
	_check_eq(merchant.archetype_id, "npc_merchant", "npc:2 — торговец")
	_check(guard.position.is_equal_approx(GridMetrics.cell_center(Vector2i(-5, -3))), "стражник стоит в центре клетки (-5, -3)")
	_check(merchant.position.is_equal_approx(GridMetrics.cell_center(Vector2i(4, 3))), "торговец стоит в центре клетки (4, 3)")
	_check_eq(guard.cell(), Vector2i(-5, -3), "cell() стражника")
	_check_eq(guard.patrol_points.size(), 2, "у стражника 2 точки патруля")
	_check_eq(merchant.patrol_points.size(), 0, "у торговца нет патруля")
	_check(not guard.spawned_by_gm and not merchant.spawned_by_gm, "стартовые NPC не созданы Мастером")

	var snapshot: Dictionary = registry.get_snapshot()
	_check_eq(snapshot["order"], ["npc:1", "npc:2"] as Array, "порядок сущностей в снапшоте")
	var npcs_snapshot: Dictionary = snapshot["npcs"] as Dictionary
	_check_eq((npcs_snapshot["npc:1"] as Dictionary)["name"], "Стражник перекрёстка", "снапшот: имя NPC")
	_check_eq((npcs_snapshot["npc:1"] as Dictionary)["cell"], Vector2i(-5, -3), "снапшот: клетка NPC")
	_check_eq((npcs_snapshot["npc:1"] as Dictionary)["patrol"], [Vector2i(-5, -3), Vector2i(-5, 3)] as Array, "снапшот: маршрут патруля")
	_check_eq((npcs_snapshot["npc:1"] as Dictionary)["armor_class"], 13, "снапшот: ЗЩ NPC")
	_check_eq(bool((npcs_snapshot["npc:1"] as Dictionary)["possessed"]), false, "снапшот: NPC не вселён")
	_check_eq(str(snapshot["possessed"]), "", "снапшот: possessed пуст")
	_check_eq((snapshot["props"] as Dictionary).size(), 0, "снапшот: объектов нет")
	var motion: Dictionary = registry.build_motion_snapshot()
	_check_eq((motion["npcs"] as Dictionary).size(), 2, "motion-снапшот содержит 2 NPC")
	_check(((motion["npcs"] as Dictionary)["npc:1"] as Dictionary).has("p") and ((motion["npcs"] as Dictionary)["npc:1"] as Dictionary).has("yaw"), "motion-снапшот NPC содержит позицию и yaw")

	# Патруль: стражник идёт от (-5,-3) к (-5,3) со скоростью 2.4 м/с; торговец стоит.
	var start_pos: Vector3 = guard.position
	registry.step(1.0, true)
	_check(is_equal_approx(guard.position.z, start_pos.z + 2.4), "за 1 с патруля стражник прошёл 2.4 м по +Z")
	_check(is_equal_approx(guard.position.x, start_pos.x), "патруль идёт по прямой x = -5")
	_check(is_equal_approx(absf(guard.yaw), PI), "стражник повёрнут по направлению движения (+Z → yaw ±π)")
	_check(merchant.position.is_equal_approx(GridMetrics.cell_center(Vector2i(4, 3))), "торговец стоит на месте")
	_check(guard.velocity.length() > 2.0, "у идущего стражника ненулевая скорость")
	# На паузе (ai_enabled = false) патруль стоит.
	var paused_pos: Vector3 = guard.position
	registry.step(1.0, false)
	_check(guard.position.is_equal_approx(paused_pos), "на паузе (ai_enabled=false) NPC не двигаются")
	_check_eq(guard.velocity, Vector3.ZERO, "на паузе скорость NPC обнуляется")
	# Долгий прогон: стражник доходит до (-5,3) и разворачивается обратно (туда-обратно).
	var max_z: float = guard.position.z
	for _i: int in range(120):
		registry.step(0.05, true)
		max_z = maxf(max_z, guard.position.z)
	var end_waypoint_z: float = GridMetrics.cell_center(Vector2i(-5, 3)).z
	_check(max_z <= end_waypoint_z + 0.35, "стражник не уходит дальше конечной точки маршрута")
	_check(max_z >= end_waypoint_z - 0.35, "стражник доходит до дальней точки (-5, 3)")
	_check(guard.position.z < max_z - 0.3, "дойдя до конца, стражник разворачивается обратно")
	_check(is_equal_approx(guard.position.x, start_pos.x), "стражник не сходит с линии патруля")


# --- 3. Реестр: вселение, ручное ведение, освобождение ---

func _test_registry_possess_and_manual() -> void:
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	registry.configure()
	var guard: WorldNpc = registry.get_npc("npc:1")
	var merchant: WorldNpc = registry.get_npc("npc:2")
	_check_eq(registry.possess_npc("npc:99"), "NPC не найден: npc:99", "вселение в несуществующего NPC отклонено")
	_check_eq(registry.possess_npc("npc:1"), "", "вселение в стражника разрешено")
	_check_eq(registry.get_possessed_npc_id(), "npc:1", "реестр помнит вселённого NPC")
	_check(guard.possessed, "флаг possessed у стражника")
	_check_eq((((registry.get_snapshot()["npcs"] as Dictionary)["npc:1"] as Dictionary)["possessed"]), true, "снапшот: possessed = true")
	# Вселённый NPC не патрулирует даже при включённом ИИ.
	registry.step(1.0, true)
	_check(guard.position.is_equal_approx(GridMetrics.cell_center(Vector2i(-5, -3))), "вселённый NPC не патрулирует сам")
	# Ручной ввод работает и при выключенном ИИ (пауза): скорость ×1.4.
	var start_pos: Vector3 = guard.position
	_check(registry.set_manual_input(Vector3(1.0, 0.0, 0.0)), "ручной ввод принят для вселённого NPC")
	registry.step(1.0, false)
	_check(is_equal_approx(guard.position.x - start_pos.x, 2.4 * WorldNpc.MANUAL_SPEED_MULTIPLIER), "вселенный NPC идёт по ручному вводу на паузе (2.4 × 1.4 м/с)")
	_check(is_equal_approx(guard.position.z, start_pos.z), "движение строго по вводу (+X)")
	_check(is_equal_approx(guard.yaw, -PI / 2.0), "вселённый NPC повёрнут по направлению ввода")
	# Ввод обрезается до единичной длины.
	registry.set_manual_input(Vector3(50.0, 0.0, 0.0))
	_check(is_equal_approx(guard.manual_input.length(), 1.0), "слишком длинный вектор ввода нормализуется")
	registry.set_manual_input(Vector3(0.0, 0.0, 0.0))
	_check_eq(guard.manual_input, Vector3.ZERO, "нулевой ввод останавливает NPC")
	# Упор в границу арены.
	registry.set_manual_input(Vector3(1.0, 0.0, 0.0))
	for _i: int in range(200):
		registry.step(0.1, false)
	_check(is_equal_approx(guard.position.x, HeroMotion.BOUNDS_HALF_EXTENT), "вселённый NPC упирается в границу арены")
	# Переключение вселения на другого NPC автоматически освобождает прежнего.
	registry.set_manual_input(Vector3(-1.0, 0.0, 0.0))
	registry.step(2.0, false)
	registry.set_manual_input(Vector3.ZERO)
	_check_eq(registry.possess_npc("npc:2"), "", "вселение в торговца разрешено")
	_check_eq(registry.get_possessed_npc_id(), "npc:2", "вселение перешло на торговца")
	_check(not guard.possessed, "прежний NPC освобождён")
	_check(merchant.possessed, "торговец вселён")
	_check_eq(registry.possess_npc("npc:2"), "", "повторное вселение в того же NPC — без ошибки")
	# Освобождённый стражник снова патрулирует (возвращается к ближайшей точке маршрута).
	var guard_before: Vector3 = guard.position
	registry.step(1.0, true)
	_check(not guard.position.is_equal_approx(guard_before), "освобождённый стражник снова идёт к маршруту")
	# Освобождение торговца.
	_check_eq(registry.release_npc(), "npc:2", "release_npc возвращает id освобождённого")
	_check_eq(registry.get_possessed_npc_id(), "", "после освобождения никто не вселён")
	_check(not merchant.possessed, "флаг possessed снят")
	_check_eq(registry.release_npc(), "", "повторное освобождение возвращает пустую строку")
	_check(not registry.set_manual_input(Vector3(1.0, 0.0, 0.0)), "без вселения ручной ввод не принимается")
	# Удаление вселённого NPC снимает вселение.
	_check_eq(registry.possess_npc("npc:1"), "", "снова вселяемся в стражника")
	_check_eq(registry.remove_entity("npc:1"), "", "удаление вселённого NPC разрешено")
	_check_eq(registry.get_possessed_npc_id(), "", "удаление вселённого NPC снимает вселение")
	_check(registry.get_npc("npc:1") == null, "NPC удалён из реестра")
	_check_eq(registry.remove_entity("npc:1"), "Сущность не найдена: npc:1", "повторное удаление отклонено")


# --- 4. Реестр: спавн, удаление, блокирующие клетки ---

func _test_registry_spawn_and_blocking() -> void:
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	registry.configure()
	_check_eq(registry.blocking_cells().size(), 0, "на старте нет блокирующих объектов")
	var res: Dictionary = registry.spawn_prop("crate", Vector2i(1, 1))
	_check(bool(res["ok"]), "спавн ящика разрешён")
	_check_eq(str(res["id"]), "prop:1", "первый объект получает id prop:1")
	_check_eq(str(res["error"]), "", "успешный спавн без ошибки")
	var crate: WorldProp = registry.get_prop("prop:1")
	_check(crate != null, "объект доступен в реестре")
	if crate != null:
		_check_eq(crate.prop_id, "crate", "prop_id = crate")
		_check_eq(crate.display_name, "Ящик", "имя объекта из PropData")
		_check(crate.position.is_equal_approx(GridMetrics.cell_center(Vector2i(1, 1))), "объект стоит в центре клетки (1, 1)")
		_check(crate.cell() == Vector2i(1, 1), "cell() объекта")
		_check(crate.blocking, "ящик блокирует клетку")
		_check(crate.spawned_by_gm, "объект помечен как созданный Мастером")
	_check_eq(registry.blocking_cells(), [Vector2i(1, 1)] as Array[Vector2i], "blocking_cells содержит клетку ящика")
	var barrel_res: Dictionary = registry.spawn_prop("barrel", Vector2i(2, 1))
	_check(bool(barrel_res["ok"]) and str(barrel_res["id"]) == "prop:2", "второй объект получает id prop:2")
	_check_eq(registry.blocking_cells().size(), 2, "две блокирующие клетки")
	_check(not bool(registry.spawn_prop("unknown_prop", Vector2i(0, 1))["ok"]), "неизвестный объект отклонён")
	_check_eq(str(registry.spawn_prop("unknown_prop", Vector2i(0, 1))["error"]), "Объект не найден в контенте: unknown_prop", "текст ошибки неизвестного объекта")
	_check_eq(str(registry.spawn_prop("crate", Vector2i(20, 0))["error"]), "Клетка (20, 0) за пределами арены", "спавн объекта за границей арены отклонён")
	var snap: Dictionary = registry.get_snapshot()
	_check_eq(((snap["props"] as Dictionary)["prop:1"] as Dictionary)["name"], "Ящик", "снапшот: имя объекта")
	_check_eq(((snap["props"] as Dictionary)["prop:1"] as Dictionary)["shape"], "box", "снапшот: форма объекта")
	_check_eq(((snap["props"] as Dictionary)["prop:1"] as Dictionary)["cell"], Vector2i(1, 1), "снапшот: клетка объекта")
	_check_eq(bool(((snap["props"] as Dictionary)["prop:1"] as Dictionary)["blocking"]), true, "снапшот: blocking")
	_check_eq(snap["order"].size(), 4, "в порядке 2 NPC + 2 объекта")

	# NPC от Мастера: стоит на месте (без патруля), помечен spawned_by_gm.
	var npc_res: Dictionary = registry.spawn_npc("npc_guard", Vector2i(3, 0))
	_check(bool(npc_res["ok"]), "спавн NPC разрешён")
	_check_eq(str(npc_res["id"]), "npc:3", "новый NPC получает id npc:3")
	var spawned: WorldNpc = registry.get_npc("npc:3")
	_check(spawned != null, "заспавненный NPC доступен")
	if spawned != null:
		_check(spawned.spawned_by_gm, "NPC помечен как созданный Мастером")
		_check_eq(spawned.patrol_points.size(), 0, "заспавненный NPC не патрулирует")
		_check(spawned.position.is_equal_approx(GridMetrics.cell_center(Vector2i(3, 0))), "NPC стоит в центре клетки (3, 0)")
		var npc_start: Vector3 = spawned.position
		registry.step(1.0, true)
		_check(spawned.position.is_equal_approx(npc_start), "заспавненный NPC стоит на месте при включённом ИИ")
	_check_eq(str(registry.spawn_npc("npc_dragon", Vector2i(0, 1))["error"]), "NPC не найден в контенте: npc_dragon", "неизвестный архетип NPC отклонён")
	_check_eq(str(registry.spawn_npc("npc_guard", Vector2i(0, 30))["error"]), "Клетка (0, 30) за пределами арены", "спавн NPC за границей арены отклонён")

	# Удаление объектов.
	_check_eq(registry.remove_entity("prop:1"), "", "удаление ящика разрешено")
	_check(registry.get_prop("prop:1") == null, "ящик удалён")
	_check_eq(registry.blocking_cells(), [Vector2i(2, 1)] as Array[Vector2i], "после удаления ящика блокирует только бочка")
	_check_eq(registry.remove_entity("prop:99"), "Сущность не найдена: prop:99", "удаление несуществующего объекта отклонено")
	# Очистка.
	registry.clear()
	_check_eq(registry.get_npcs().size(), 0, "clear очищает NPC")
	_check_eq(registry.get_props().size(), 0, "clear очищает объекты")
	_check_eq(registry.get_possessed_npc_id(), "", "clear сбрасывает вселение")


# --- 5. Encounter: доп. препятствия и арбитраж преимущества (A/B/помеха) ---

func _test_encounter_arbiter() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var hero_turn: Callable = CombatSmokeTest._hero_turn

	# Доп. препятствия (объекты Мастера) непроходимы и учитываются при расстановке.
	var roster_block: HeroRoster = _roster(5101, {1: "heavy_weapon"})
	var seed_block: int = _seed_for([_step(6, 1, hero_turn)])
	var extra: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(0, -6)]
	var encounter_block: Encounter = _new_encounter(def, roster_block, seed_block, {1: GridMetrics.cell_center(Vector2i(-2, 0))}, extra)
	_check_eq(encounter_block.request_move(1, Vector2i(-1, 0)), "Клетка занята препятствием", "клетка объекта Мастера непроходима в бою")
	_check_eq(encounter_block.get_combatant("enemy:0").cell, Vector2i(-1, -6), "вожак, чья клетка занята объектом, встаёт на ближайшую свободную (-1, -6) по порядку обхода")
	_check_eq(encounter_block.get_combatant("enemy:1").cell, Vector2i(-2, -5), "остальные противники встают на свои клетки")
	var block_snapshot: Dictionary = encounter_block.get_snapshot()
	_check((block_snapshot["blocked_cells"] as Array).has(Vector2i(-1, 0)), "снапшот: клетка объекта Мастера в blocked_cells")

	# Преимущество (режим A): следующий бросок атаки — 2d20 (большая), затем эффект расходуется.
	var seed_adv: int = _seed_for([
		_step(6, 1, hero_turn),
		_step(20, 2, CombatSmokeTest._max_between(15, 19)),
		_step(10, 1),
	])
	var roster: HeroRoster = _roster(5102, {1: "heavy_weapon"})
	var encounter: Encounter = _new_encounter(def, roster, seed_adv, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	var idle: Encounter = Encounter.new()
	_check_eq(idle.gm_grant_arbiter("hero:1", "advantage", "A"), "Сейчас нет активного боя", "арбитраж вне боя отклонён")
	_check_eq(encounter.gm_grant_arbiter("enemy:99", "advantage", "A"), "Участник не найден: enemy:99", "арбитраж по несуществующей цели отклонён")
	_check_eq(encounter.gm_grant_arbiter("hero:1", "blessing", "A"), "Неизвестный вид арбитража: blessing", "неизвестный вид арбитража отклонён")
	_check_eq(encounter.gm_grant_arbiter("enemy:0", "advantage", "B"), "Режим B (атака + трюк) доступен только героям", "режим B недоступен противникам")
	_check_eq(encounter.get_snapshot()["combatants"]["hero:1"]["arbiter"]["mode"], "", "до выдачи режим арбитра пуст")
	_check_eq(encounter.gm_grant_arbiter("hero:1", "advantage", "A"), "", "преимущество (режим A) выдано герою")
	_check_eq(str((encounter.get_snapshot()["combatants"] as Dictionary)["hero:1"]["arbiter"]["mode"]), "advantage", "снапшот: arbiter.mode = advantage")
	_check_eq(_logs_of_kind(encounter.get_snapshot(), "arbiter").size(), 1, "в логе боя запись арбитра о преимуществе")
	_check(str((_logs_of_kind(encounter.get_snapshot(), "arbiter")[0] as Dictionary)["text"]).contains("преимущество"), "текст записи: преимущество")
	_check_eq(encounter.request_attack(1, "enemy:1"), "", "атака с выданным преимуществом")
	var adv_rolls: Array[Dictionary] = _rolls_of_kind(encounter.get_snapshot(), "attack")
	_check_eq(adv_rolls.size(), 1, "бросок атаки в журнале")
	if not adv_rolls.is_empty():
		_check_eq(str(adv_rolls[0]["mode"]), "advantage", "бросок атаки — с преимуществом (арбитр Мастера)")
		_check_eq((adv_rolls[0]["dice"] as Array).size(), 2, "преимущество бросает 2d20")
		_check_eq(int(adv_rolls[0]["kept"]), maxi(int(adv_rolls[0]["dice"][0]), int(adv_rolls[0]["dice"][1])), "берётся большая d20")
		_check(bool(adv_rolls[0]["success"]), "атака с преимуществом попала")
	_check_eq(encounter.get_combatant("hero:1").arbiter_mode, "", "выданное преимущество израсходовано на бросок")

	# Помеха от Мастера перекрывает естественное преимущество (цель сбита с ног — обычно преимущество).
	var seed_dis: int = _seed_for([
		_step(6, 1, hero_turn),
		_step(20, 2, CombatSmokeTest._min_between(15, 18)),
		_step(10, 1),
	])
	var roster_dis: HeroRoster = _roster(5103, {1: "heavy_weapon"})
	var encounter_dis: Encounter = _new_encounter(def, roster_dis, seed_dis, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter_dis.get_combatant("enemy:1").prone = true
	_check_eq(encounter_dis.gm_grant_arbiter("hero:1", "disadvantage", "A"), "", "помеха выдана герою")
	_check_eq(str((encounter_dis.get_snapshot()["combatants"] as Dictionary)["hero:1"]["arbiter"]["mode"]), "disadvantage", "снапшот: arbiter.mode = disadvantage")
	_check_eq(encounter_dis.request_attack(1, "enemy:1"), "", "атака с помехой по сбитому с ног")
	var dis_rolls: Array[Dictionary] = _rolls_of_kind(encounter_dis.get_snapshot(), "attack")
	if not dis_rolls.is_empty():
		_check_eq(str(dis_rolls[0]["mode"]), "disadvantage", "арбитраж Мастера имеет приоритет над естественным преимуществом")
		_check_eq(int(dis_rolls[0]["kept"]), mini(int(dis_rolls[0]["dice"][0]), int(dis_rolls[0]["dice"][1])), "при помехе берётся меньшая d20")
	_check_eq(_logs_of_kind(encounter_dis.get_snapshot(), "arbiter").size(), 1, "в логе запись о помехе")
	_check(str((_logs_of_kind(encounter_dis.get_snapshot(), "arbiter")[0] as Dictionary)["text"]).contains("помеху"), "текст записи: помеху")

	# Снятие арбитражных эффектов.
	var roster_clear: HeroRoster = _roster(5104, {1: "medium_weapon"})
	var encounter_clear: Encounter = _new_encounter(def, roster_clear, _seed_for([_step(6, 1, hero_turn)]), {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter_clear.gm_grant_arbiter("hero:1", "advantage", "A")
	_check_eq(encounter_clear.gm_clear_arbiter("hero:1"), "", "снятие эффектов разрешено")
	_check_eq(encounter_clear.get_combatant("hero:1").arbiter_mode, "", "после снятия режим пуст")
	_check_eq(_logs_of_kind(encounter_clear.get_snapshot(), "arbiter").size(), 2, "в логе две записи: выдача и снятие")
	# Герой, завершивший ход, не переносит выданный режим: при завершении хода флаги сбрасываются.
	encounter_clear.gm_grant_arbiter("hero:1", "advantage", "A")
	encounter_clear.request_end_turn(1)
	if encounter_clear.is_active():
		_check_eq(encounter_clear.get_combatant("hero:1").arbiter_mode, "", "завершение хода сбрасывает арбитражный режим героя")

	# Режим B: атака + трюк в одном ходу без преимущества.
	var seed_b: int = _seed_for([
		_step(6, 1, hero_turn),
		_step(20, 1, CombatSmokeTest._eq_die(5)),
		_step(20, 1, CombatSmokeTest._eq_die(20)),
	])
	var roster_b: HeroRoster = _roster(5105, {1: "medium_weapon", 2: "medium_weapon"})
	var encounter_b: Encounter = _new_encounter(def, roster_b, seed_b, {
		1: GridMetrics.cell_center(Vector2i(-2, -4)), 2: GridMetrics.cell_center(Vector2i(0, 2)),
	})
	_check_eq(encounter_b.gm_grant_arbiter("hero:1", "advantage", "B"), "", "преимущество (режим B) выдано герою")
	var hero_b: Combatant = encounter_b.get_combatant("hero:1")
	_check_eq(hero_b.arbiter_combo, true, "режим B: флаг combo")
	_check_eq(hero_b.arbiter_mode, "", "режим B не даёт преимущества на бросок")
	_check_eq(str((encounter_b.get_snapshot()["combatants"] as Dictionary)["hero:1"]["arbiter"]["combo"]), "true", "снапшот: arbiter.combo = true")
	_check_eq(encounter_b.request_attack(1, "enemy:1"), "", "атака по режиму B (d20=5 — промах)")
	_check_eq(hero_b.action_used, false, "после атаки по режиму B действие ещё не потрачено")
	_check_eq(hero_b.arbiter_free_stunt, true, "после атаки по режиму B доступен бесплатный трюк")
	_check_eq(hero_b.arbiter_combo, false, "флаг combo израсходован атакой")
	var b_rolls: Array[Dictionary] = _rolls_kind_actor(encounter_b.get_snapshot(), "attack", "peer:1")
	if not b_rolls.is_empty():
		_check_eq(str(b_rolls[0]["mode"]), "normal", "атака по режиму B — без преимущества")
		_check(not bool(b_rolls[0]["success"]), "d20=5 — промах")
	_check(str(_logs_of_kind(encounter_b.get_snapshot(), "arbiter").back()["text"]).contains("режим B"), "в логе запись о режиме B")
	_check_eq(encounter_b.request_attack(1, "enemy:1"), "В этом ходу по режиму B доступен только трюк", "вторая атака по режиму B запрещена")
	_check_eq(encounter_b.request_cast(1, 1, "enemy:1"), "В этом ходу по режиму B доступен только трюк", "заклинание по режиму B запрещено")
	_check_eq(encounter_b.request_second_move(1), "В этом ходу по режиму B доступен только трюк", "второе перемещение по режиму B запрещено")
	_check_eq(encounter_b.request_stunt(1, Encounter.STUNT_PRONE, "enemy:1"), "", "трюк по режиму B (d20=20) разрешён")
	_check_eq(encounter_b.get_combatant("enemy:1").prone, true, "трюк по режиму B сбил гоблина с ног")
	_check_eq(hero_b.action_used, true, "трюк по режиму B потратил действие")
	_check_eq(hero_b.arbiter_free_stunt, false, "флаг бесплатного трюка снят")
	_check_eq(encounter_b.request_stunt(1, Encounter.STUNT_PUSH, "enemy:1"), "Действие уже использовано", "после трюка действие уже потрачено")
	# Если герой завершает ход, не воспользовавшись трюком, флаги сбрасываются.
	var roster_b2: HeroRoster = _roster(5106, {1: "medium_weapon"})
	var encounter_b2: Encounter = _new_encounter(def, roster_b2, _seed_for([_step(6, 1, hero_turn)]), {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter_b2.gm_grant_arbiter("hero:1", "advantage", "B")
	encounter_b2.request_attack(1, "enemy:1")
	_check_eq(encounter_b2.request_end_turn(1), "", "герой может завершить ход, не используя трюк")
	_check_eq(encounter_b2.get_combatant("hero:1").arbiter_free_stunt, false, "завершение хода сбрасывает флаг трюка")

	# Преимущество, выданное противнику: его атака в фазе противников бросается с преимуществом.
	var seed_enemy_adv: int = _seed_for([
		_step(6, 1, hero_turn),
		_step(6, 1, CombatSmokeTest._enemy_turn),
		_step(20, 2, CombatSmokeTest._max_between(2, 7)),
		_step(20, 1, func(vals: Array) -> bool: return int(vals[0]) <= 7),
		_step(20, 1, func(vals: Array) -> bool: return int(vals[0]) <= 7),
		_step(6, 1, hero_turn),
	])
	var roster_ea: HeroRoster = _roster(5107, {1: "heavy_weapon"})
	var encounter_ea: Encounter = _new_encounter(def, roster_ea, seed_enemy_adv, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	_check_eq(encounter_ea.gm_grant_arbiter("enemy:0", "advantage", "A"), "", "преимущество выдано вожаку")
	_check_eq(encounter_ea.request_end_turn(1), "", "герой завершает ход")
	var ea_snapshot: Dictionary = encounter_ea.get_snapshot()
	var chief_rolls: Array[Dictionary] = _rolls_by_actor_kind(ea_snapshot, "attack", "enemy:0")
	_check_eq(chief_rolls.size(), 1, "вожак атаковал в фазе противников")
	if not chief_rolls.is_empty():
		_check_eq(str(chief_rolls[0]["mode"]), "advantage", "атака вожака — с преимуществом от Мастера")
		_check_eq((chief_rolls[0]["dice"] as Array).size(), 2, "преимущество вожака — 2d20")
		_check(not bool(chief_rolls[0]["success"]), "d20 2–7 (+2 ≤ 9) — промах по ЗЩ 11")
	_check_eq(encounter_ea.get_combatant("enemy:0").arbiter_mode, "", "режим вожака израсходован")
	_check_eq(encounter_ea.round_number, 3, "после фазы противников снова раунд героев")


func _rolls_kind_actor(snapshot: Dictionary, kind: String, actor: String) -> Array[Dictionary]:
	return _rolls_by_actor_kind(snapshot, kind, actor)


# --- 6. Encounter: трюк Мастера и мораль по требованию ---

func _test_encounter_gm_stunt_and_morale() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var hero_turn: Callable = CombatSmokeTest._hero_turn
	var seed_init_heroes: int = _seed_for([_step(6, 1, hero_turn)])

	# Трюк Мастера: провал спасброска → цель сбита с ног; бросок в журнале (kind = gm_stunt_save).
	var seed_fail_save: int = _seed_for([_step(6, 1, hero_turn), _step(20, 1, CombatSmokeTest._eq_die(1))])
	var roster: HeroRoster = _roster(5201, {1: "heavy_weapon"})
	var encounter: Encounter = _new_encounter(def, roster, seed_fail_save, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	var stunt_res: Dictionary = encounter.gm_stunt("enemy:0", "str", 15, "prone", "Сбить с ног")
	_check(bool(stunt_res["ok"]), "трюк Мастера выполнен")
	_check_eq(bool(stunt_res["saved"]), false, "спасбросок d20=1 провален")
	_check_eq(bool(stunt_res["applied"]), true, "состояние применено")
	_check_eq(encounter.get_combatant("enemy:0").prone, true, "вожак сбит с ног трюком Мастера")
	var save_rolls: Array[Dictionary] = _rolls_of_kind(encounter.get_snapshot(), "gm_stunt_save")
	_check_eq(save_rolls.size(), 1, "в журнале бросок спасброска трюка Мастера")
	if not save_rolls.is_empty():
		_check_eq(str(save_rolls[0]["actor"]), "enemy:0", "спасбросок бросает цель")
		_check_eq(int(save_rolls[0]["bonus"]), 2, "бонус спасброска вожака = HD 2")
		_check_eq(int(save_rolls[0]["target"]), 15, "сложность спасброска = DC 15")
		_check_eq(str(save_rolls[0]["meta"].get("state", "")), "prone", "meta: state = prone")
		_check_eq(str(save_rolls[0]["meta"].get("ability", "")), "str", "meta: ability = str")
		_check_eq(str(save_rolls[0]["meta"].get("label", "")), "Сбить с ног", "meta: label трюка")
	_check(str(stunt_res["text"]).contains("Сбить с ног") and str(stunt_res["text"]).contains("Цель сбита с ног"), "текст трюка для игроков")
	_check_eq(_logs_of_kind(encounter.get_snapshot(), "arbiter").size(), 1, "в логе боя запись трюка Мастера")
	# Сбитый с ног вожак даёт преимущество атакующему герою.
	_check_eq(_rolls_of_kind(encounter.get_snapshot(), "gm_stunt_save").size(), 1, "один бросок на один трюк")

	# Успешный спасбросок: эффект не применяется.
	var seed_save_ok: int = _seed_for([_step(6, 1, hero_turn), _step(20, 1, CombatSmokeTest._eq_die(20))])
	var roster2: HeroRoster = _roster(5202, {1: "heavy_weapon"})
	var encounter2: Encounter = _new_encounter(def, roster2, seed_save_ok, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	var stunt_ok: Dictionary = encounter2.gm_stunt("enemy:0", "str", 15, "prone", "Сбить с ног")
	_check_eq(bool(stunt_ok["saved"]), true, "спасбросок d20=20 успешен (20 + 2 > 15)")
	_check_eq(bool(stunt_ok["applied"]), false, "при успехе состояние не применяется")
	_check_eq(encounter2.get_combatant("enemy:0").prone, false, "вожак устоял")
	_check(str(stunt_ok["text"]).contains("Эффект не применён"), "текст при успешном спасброске")

	# Обезоруживание героя трюком Мастера: герой бьёт без оружия (d2), пока обезоружен.
	var seed_hero_disarm: int = _seed_for([_step(6, 1, hero_turn), _step(20, 1, CombatSmokeTest._eq_die(1))])
	var roster3: HeroRoster = _roster(5203, {1: "heavy_weapon"})
	var encounter3: Encounter = _new_encounter(def, roster3, seed_hero_disarm, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	var disarm_hero: Dictionary = encounter3.gm_stunt("hero:1", "dex", 15, "disarm", "Обезоружить")
	_check(bool(disarm_hero["applied"]), "герой обезоружен трюком Мастера")
	var hero_disarmed: Dictionary = (encounter3.get_snapshot()["combatants"] as Dictionary)["hero:1"] as Dictionary
	_check_eq(bool((hero_disarmed["weapon"] as Dictionary)["armed"]), false, "снапшот: обезоруженный герой без оружия")
	_check_eq(int((hero_disarmed["weapon"] as Dictionary)["damage_sides"]), Encounter.UNARMED_DAMAGE_SIDES, "снапшот: урон без оружия d2")
	_check_eq(_logs_of_kind(encounter3.get_snapshot(), "arbiter").size(), 1, "в логе запись трюка с обезоруживанием")

	# Состояние «спит» и «none».
	var seed_misc: int = _seed_for([_step(6, 1, hero_turn), _step(20, 1, CombatSmokeTest._eq_die(1)), _step(20, 1, CombatSmokeTest._eq_die(1))])
	var roster4: HeroRoster = _roster(5204, {1: "heavy_weapon"})
	var encounter4: Encounter = _new_encounter(def, roster4, seed_misc, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	var sleep_res: Dictionary = encounter4.gm_stunt("enemy:1", "con", 15, "asleep", "Сон")
	_check(bool(sleep_res["applied"]) and encounter4.get_combatant("enemy:1").asleep, "трюк Мастера усыпляет гоблина")
	var none_res: Dictionary = encounter4.gm_stunt("enemy:2", "wis", 15, "none", "Испуг")
	_check(bool(none_res["ok"]) and not bool(none_res["applied"]), "трюк без состояния не применяет эффект")
	# Ошибки валидации.
	_check_eq(str(encounter4.gm_stunt("enemy:1", "luck", 15, "prone")["error"]), "Неизвестная характеристика: luck", "неизвестная характеристика спасброска")
	_check_eq(str(encounter4.gm_stunt("enemy:1", "str", 0, "prone")["error"]), "Сложность должна быть от 1 до 40", "DC вне диапазона")
	_check_eq(str(encounter4.gm_stunt("enemy:1", "str", 15, "fly")["error"]), "Неизвестное состояние: fly", "неизвестное состояние")
	_check_eq(str(encounter4.gm_stunt("enemy:9", "str", 15, "prone")["error"]), "Участник не найден: enemy:9", "несуществующая цель трюка")
	var idle: Encounter = Encounter.new()
	_check_eq(str(idle.gm_stunt("enemy:0", "str", 15, "prone")["error"]), "Сейчас нет активного боя", "трюк Мастера вне боя отклонён")

	# Проверка морали по требованию Мастера.
	var seed_morale: int = _seed_for([
		_step(6, 1, hero_turn),
		_step(6, 2, CombatSmokeTest._sum_at_least(8)),
		_step(6, 2, CombatSmokeTest._sum_between(7, 8)),
	])
	var roster5: HeroRoster = _roster(5205, {1: "heavy_weapon"})
	var encounter5: Encounter = _new_encounter(def, roster5, seed_morale, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	var morale_hero: Dictionary = encounter5.gm_force_morale("hero:1")
	_check_eq(str(morale_hero["error"]), "Проверка морали доступна только противникам", "мораль для героя не проверяется")
	var morale_goblin: Dictionary = encounter5.gm_force_morale("enemy:1")
	_check(bool(morale_goblin["ok"]), "проверка морали гоблина выполнена")
	_check_eq(int(morale_goblin["morale"]), 7, "рейтинг морали гоблина 7")
	_check(int(morale_goblin["total"]) >= 8, "2d6 ≥ 8")
	_check_eq(bool(morale_goblin["fled"]), true, "гоблин бежит (2d6 > 7)")
	_check_eq(encounter5.get_combatant("enemy:1").fled, true, "флаг fled у гоблина")
	_check_eq(_rolls_by_actor_kind(encounter5.get_snapshot(), "morale", "enemy:1").size(), 1, "бросок морали гоблина в журнале")
	_check_eq(str((_rolls_by_actor_kind(encounter5.get_snapshot(), "morale", "enemy:1")[0] as Dictionary)["meta"].get("reason", "")), "Мастер", "причина проверки — Мастер")
	_check_eq(str(encounter5.gm_force_morale("enemy:1")["error"]), "Гоблин вне боя", "повторная проверка сбежавшего отклонена (он уже вне боя)")
	var morale_archer: Dictionary = encounter5.gm_force_morale("enemy:2")
	_check(bool(morale_archer["ok"]) and bool(morale_archer["fled"]), "лучник (мораль 6, 2d6 = 7..8) тоже бежит")
	_check_eq(str(encounter5.get_snapshot()["status"]), "active", "вожак ещё в строю — бой продолжается")
	encounter5.get_combatant("enemy:0").asleep = true
	_check_eq(str(encounter5.gm_force_morale("enemy:0")["error"]), "Гоблин-вожак спит и не может бежать", "спящий противник не проверяет мораль")
	encounter5.get_combatant("enemy:0").asleep = false
	encounter5.get_combatant("enemy:0").conscious = false
	_check_eq(str(encounter5.gm_force_morale("enemy:0")["error"]), "Гоблин-вожак без сознания", "противник без сознания не проверяет мораль")

	# gm_add_log добавляет запись в журнал боя и испускает changed.
	var roster6: HeroRoster = _roster(5206, {1: "heavy_weapon"})
	var encounter6: Encounter = _new_encounter(def, roster6, seed_init_heroes, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	var changed_count: Array[int] = [0]
	encounter6.changed.connect(func() -> void: changed_count[0] += 1)
	encounter6.gm_add_log("arbiter", "Мастер: проверка STR — тест", {})
	_check_eq(changed_count[0], 1, "gm_add_log испускает changed")
	var log_entries: Array = encounter6.get_snapshot()["log"] as Array
	_check_eq(str((log_entries[log_entries.size() - 1] as Dictionary)["text"]), "Мастер: проверка STR — тест", "gm_add_log дописывает текст в лог боя")
	_check_eq(str((log_entries[log_entries.size() - 1] as Dictionary)["kind"]), "arbiter", "gm_add_log пишет вид arbiter")


# --- 7. GmService: пауза, сообщения, спавн/вселение, проверки и реакция вне боя ---

func _test_gm_service_peaceful() -> void:
	_check_eq(GmService.reaction_label(2), "враждебно", "реакция 2 — враждебно")
	_check_eq(GmService.reaction_label(3), "неприязненно", "реакция 3 — неприязненно")
	_check_eq(GmService.reaction_label(5), "неприязненно", "реакция 5 — неприязненно")
	_check_eq(GmService.reaction_label(6), "неуверенно", "реакция 6 — неуверенно")
	_check_eq(GmService.reaction_label(8), "неуверенно", "реакция 8 — неуверенно")
	_check_eq(GmService.reaction_label(9), "разговорчиво", "реакция 9 — разговорчиво")
	_check_eq(GmService.reaction_label(11), "разговорчиво", "реакция 11 — разговорчиво")
	_check_eq(GmService.reaction_label(12), "дружелюбно", "реакция 12 — дружелюбно")

	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	registry.configure()
	var roster: HeroRoster = _roster(5301, {1: "medium_weapon", 2: "bow"})
	var gm: GmService = GmService.new()
	gm.configure(registry, roster)
	_check_eq(gm.paused, false, "на старте пауза выключена")
	_check(gm.get_journal().size() > 0, "журнал бросков доступен (броски создания героев)")
	_check_eq(gm.get_journal(5).size(), 5, "get_journal(limit) ограничивает длину")
	var dice_log_size_before: int = roster.get_dice().log_size()

	# Пауза.
	var pause_res: Dictionary = gm.execute("pause", {"paused": true}, null)
	_check(bool(pause_res["ok"]), "пауза включается")
	_check_eq(gm.paused, true, "gm.paused = true")
	_check(gm.gm_log.size() == 1, "в журнале действий запись о паузе")
	_check(str((gm.gm_log[0] as Dictionary)["text"]).contains("паузу"), "текст записи о паузе")
	_check(bool(gm.execute("pause", {"paused": true}, null)["ok"]) and gm.gm_log.size() == 1, "повторная пауза не дублирует запись")
	_check(bool(gm.execute("pause", {}, null)["ok"]) and gm.paused == false, "pause без параметра переключает паузу")
	_check(gm.gm_log.size() == 2 and str((gm.gm_log[1] as Dictionary)["text"]).contains("снимает паузу"), "запись о снятии паузы")

	# Сообщения игрокам.
	var msg_res: Dictionary = gm.execute("message", {"text": "  Привет, герои!  "}, null)
	_check(bool(msg_res["ok"]), "сообщение игрокам отправлено")
	_check_eq(str(msg_res["notice"]), "Мастер: Привет, герои!", "notice сообщения с префиксом «Мастер:»")
	_check(str((gm.gm_log.back() as Dictionary)["text"]).contains("Привет, герои!"), "сообщение записано в журнал действий")
	_check_eq(str(gm.execute("message", {"text": "   "}, null)["error"]), "Пустое сообщение", "пустое сообщение отклонено")
	var long_text: String = "а".repeat(250)
	var long_res: Dictionary = gm.execute("message", {"text": long_text}, null)
	_check(bool(long_res["ok"]), "длинное сообщение обрезается, а не отклоняется")
	_check_eq(str(long_res["notice"]).length(), "Мастер: ".length() + GmService.MAX_MESSAGE_LENGTH, "длина сообщения ограничена 200 символами")

	# Вселение в NPC (по id или по архетипу).
	var possess_res: Dictionary = gm.execute("possess", {"npc_id": "npc_guard"}, null)
	_check(bool(possess_res["ok"]), "вселение по архетипу npc_guard разрешено")
	_check_eq(registry.get_possessed_npc_id(), "npc:1", "вселение нашло NPC npc:1")
	_check(str((gm.gm_log.back() as Dictionary)["text"]).contains("Стражник перекрёстка"), "в журнале — имя NPC, в которого вселились")
	_check_eq(str(gm.execute("possess", {"npc_id": "npc_ghost"}, null)["error"]), "NPC не найден: npc_ghost", "вселение в неизвестного NPC отклонено")
	_check(bool(gm.execute("release", {}, null)["ok"]) and registry.get_possessed_npc_id() == "", "освобождение NPC через сервис")
	_check_eq(str(gm.execute("release", {}, null)["error"]), "Мастер ни в кого не вселён", "повторное освобождение отклонено")

	# Спавн/удаление через сервис.
	_check(bool(gm.execute("spawn_prop", {"prop_id": "barrel", "cell": Vector2i(1, 2)}, null)["ok"]), "спавн бочки через сервис")
	_check_eq(registry.get_props().size(), 1, "в реестре 1 объект")
	_check(str((gm.gm_log.back() as Dictionary)["text"]).contains("Бочка") and str((gm.gm_log.back() as Dictionary)["text"]).contains("(1, 2)"), "запись журнала о создании объекта")
	_check_eq(str(gm.execute("spawn_prop", {"prop_id": "barrel"}, null)["error"]), "Не указана клетка для объекта", "спавн объекта без клетки отклонён")
	_check_eq(str(gm.execute("spawn_npc", {"archetype_id": "npc_merchant", "cell": Vector2i(0, 2)}, null)["ok"]), "true", "спавн NPC через сервис")
	_check_eq(registry.get_npcs().size(), 3, "в реестре 3 NPC")
	_check_eq(str(gm.execute("spawn_npc", {"archetype_id": "npc_merchant"}, null)["error"]), "Не указана клетка для NPC", "спавн NPC без клетки отклонён")
	_check(bool(gm.execute("remove_entity", {"id": "prop:1"}, null)["ok"]) and registry.get_props().size() == 0, "удаление объекта через сервис")
	_check_eq(str(gm.execute("remove_entity", {"id": "prop:1"}, null)["error"]), "Сущность не найдена: prop:1", "удаление несуществующего через сервис отклонено")

	# Реакция NPC 2d6 — работает вне боя, пишется в общий журнал бросков.
	var reaction_res: Dictionary = gm.execute("arbiter_reaction", {}, null)
	_check(bool(reaction_res["ok"]), "реакция NPC выполнена")
	_check_eq(str(reaction_res["notice"]), "", "реакция не рассылается игрокам (только Мастеру)")
	var reaction: Dictionary = gm.last_reaction
	_check(int(reaction.get("total", 0)) >= 2 and int(reaction.get("total", 0)) <= 12, "реакция 2d6 в диапазоне 2..12")
	_check_eq(str(reaction.get("label", "")), GmService.reaction_label(int(reaction.get("total", 0))), "метка реакции соответствует таблице")
	_check_eq((reaction.get("dice", []) as Array).size(), 2, "реакция бросает 2 кости")
	_check_eq(roster.get_dice().log_size(), dice_log_size_before + 1, "реакция добавила запись в журнал KnaveDice")
	var last_roll: Dictionary = gm.get_journal(1)[0] as Dictionary
	_check_eq(str(last_roll.get("kind", "")), "reaction", "вид записи журнала — reaction")
	_check_eq(str(last_roll.get("actor", "")), "gm", "actor реакции — gm")
	_check(str(gm.last_result).contains("Реакция NPC") and str(gm.last_result).contains(str(reaction.get("label", ""))), "итог реакции сохранён для панели")
	_check(str((gm.gm_log.back() as Dictionary)["text"]).contains("Реакция NPC"), "реакция записана в журнал действий Мастера")

	# Проверка героя вне боя: d20 + бонус характеристики > DC; notice для игроков; запись в журнале.
	var hero1: KnaveHero = roster.get_hero(1)
	var check_res: Dictionary = gm.execute("arbiter_check", {"target": "hero:1", "ability": "str", "dc": 15, "mode": "normal"}, null)
	_check(bool(check_res["ok"]), "проверка STR героя вне боя выполнена")
	var notice: String = str(check_res["notice"])
	_check(notice.begins_with("Мастер: проверка STR — %s:" % hero1.display_name), "notice проверки называет характеристику и героя")
	_check_eq(gm.last_result, notice, "итог проверки сохранён для панели")
	var check_roll: Dictionary = gm.get_journal(1)[0] as Dictionary
	_check_eq(str(check_roll.get("kind", "")), "gm_check", "вид записи — gm_check")
	_check_eq(str(check_roll.get("actor", "")), "peer:1", "actor проверки — peer:1")
	_check_eq(int(check_roll.get("bonus", 0)), hero1.get_ability_bonus(KnaveRules.ABILITY_STR), "бонус проверки = бонус STR героя")
	_check_eq(int(check_roll.get("target", 0)), 15, "цель проверки = DC 15")
	_check(str(notice).contains("успех") or str(notice).contains("провал"), "notice содержит итог проверки")
	_check(gm.gm_log.size() >= 1 and str((gm.gm_log.back() as Dictionary)["text"]).begins_with("Мастер: проверка STR"), "проверка записана в журнал действий")
	var check_adv: Dictionary = gm.execute("arbiter_check", {"target": "hero:2", "ability": "wis", "dc": 12, "mode": "advantage"}, null)
	_check(bool(check_adv["ok"]), "проверка с преимуществом выполнена")
	var adv_roll: Dictionary = gm.get_journal(1)[0] as Dictionary
	_check_eq(str(adv_roll.get("mode", "")), "advantage", "режим проверки — advantage")
	_check_eq((adv_roll.get("dice", []) as Array).size(), 2, "преимущество в проверке бросает 2d20")
	_check_eq(int(adv_roll.get("target", 0)), 12, "цель проверки = DC 12")
	_check_eq(str(adv_roll.get("actor", "")), "peer:2", "actor проверки второго героя — peer:2")
	# Ошибки проверок.
	_check_eq(str(gm.execute("arbiter_check", {"target": "hero:1", "ability": "luck", "dc": 15}, null)["error"]), "Неизвестная характеристика: luck", "неизвестная характеристика проверки")
	_check_eq(str(gm.execute("arbiter_check", {"target": "hero:1", "ability": "str", "dc": 100}, null)["error"]), "Сложность проверки должна быть от 5 до 25", "DC проверки вне диапазона")
	_check_eq(str(gm.execute("arbiter_check", {"target": "hero:99", "ability": "str", "dc": 15}, null)["error"]), "Герой не найден: hero:99", "несуществующий герой в проверке")
	_check_eq(str(gm.execute("arbiter_check", {"target": "enemy:0", "ability": "str", "dc": 15}, null)["error"]), "Проверка доступна только для героев или участников активного боя", "проверка противника вне боя отклонена")
	_check_eq(str(gm.execute("arbiter_check", {"target": "", "ability": "str", "dc": 15}, null)["error"]), "Не указана цель проверки", "проверка без цели отклонена")

	# Арбитраж, требующий боя, вне боя отклоняется.
	for action_name: String in ["arbiter_advantage", "arbiter_clear", "arbiter_stunt", "arbiter_morale"]:
		var combat_only_res: Dictionary = gm.execute(action_name, {"target": "hero:1"}, null)
		_check_eq(str(combat_only_res["error"]), "Арбитраж доступен только во время активного боя", "%s вне боя отклонён" % action_name)
	_check_eq(str(gm.execute("dance", {}, null)["error"]), "Неизвестная команда Мастера: dance", "неизвестная команда Мастера отклонена")

	# Отключение Мастера: пауза снимается, вселение прекращается.
	gm.execute("pause", {"paused": true}, null)
	gm.execute("possess", {"npc_id": "npc:1"}, null)
	_check_eq(gm.handle_gm_disconnected(), true, "отключение Мастера меняет состояние (пауза + вселение)")
	_check_eq(gm.paused, false, "пауза снята при отключении Мастера")
	_check_eq(registry.get_possessed_npc_id(), "", "вселение снято при отключении Мастера")
	_check(str((gm.gm_log.back() as Dictionary)["text"]).contains("Мастер отключился"), "в журнале есть запись об отключении Мастера")
	_check_eq(gm.handle_gm_disconnected(), false, "повторное отключение без изменений возвращает false")


# --- 8. GmService: арбитраж в активном бою ---

func _test_gm_service_arbiter_in_combat() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var hero_turn: Callable = CombatSmokeTest._hero_turn
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	registry.configure()
	var roster: HeroRoster = _roster(5401, {1: "heavy_weapon"})
	var gm: GmService = GmService.new()
	gm.configure(registry, roster)
	var dice: KnaveDice = roster.get_dice()

	# Сценарий 1: преимущество (A) через сервис, затем атака героя использует его.
	var seed_scenario1: int = _seed_for([
		_step(6, 1, hero_turn),
		_step(20, 2, CombatSmokeTest._max_between(15, 19)),
		_step(10, 1),
	])
	_align_dice(dice, seed_scenario1)
	var encounter: Encounter = Encounter.new()
	_check_eq(encounter.start(def, roster, dice, {1: GridMetrics.cell_center(Vector2i(-2, -4))}), "", "бой для арбитража начат")
	var grant_res: Dictionary = gm.execute("arbiter_advantage", {"target": "hero:1", "kind": "advantage", "mode": "A"}, encounter)
	_check(bool(grant_res["ok"]), "arbiter_advantage через сервис выполнен")
	_check_eq(str(grant_res["notice"]), "", "выдача преимущества не рассылает notice игрокам (видно в журнале боя)")
	_check_eq(encounter.get_combatant("hero:1").arbiter_mode, "advantage", "режим преимущества установлен в бою")
	_check(str(gm.last_result).contains("преимущество") and str(gm.last_result).contains(roster.get_hero(1).display_name), "итог арбитража сохранён для панели")
	_check(str((gm.gm_log.back() as Dictionary)["text"]).begins_with("Арбитр:"), "запись в журнале действий с префиксом «Арбитр:»")
	_check_eq(encounter.request_attack(1, "enemy:1"), "", "атака героя с преимуществом от Мастера")
	var attack_rolls: Array[Dictionary] = _rolls_by_actor_kind(encounter.get_snapshot(), "attack", "peer:1")
	_check_eq(attack_rolls.size(), 1, "бросок атаки в журнале боя")
	if not attack_rolls.is_empty():
		_check_eq(str(attack_rolls[0]["mode"]), "advantage", "бросок атаки прошёл с преимуществом")
		_check(bool(attack_rolls[0]["success"]), "атака с преимуществом попала")
	# Снятие эффектов через сервис.
	var roster2: HeroRoster = _roster(5402, {1: "medium_weapon"})
	var gm2: GmService = GmService.new()
	gm2.configure(registry, roster2)
	_align_dice(roster2.get_dice(), _seed_for([_step(6, 1, hero_turn)]))
	var encounter2: Encounter = Encounter.new()
	encounter2.start(def, roster2, roster2.get_dice(), {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	_check(bool(gm2.execute("arbiter_advantage", {"target": "hero:1", "kind": "advantage", "mode": "B"}, encounter2)["ok"]), "режим B через сервис")
	_check_eq(encounter2.get_combatant("hero:1").arbiter_combo, true, "режим B выставил combo")
	_check(str(gm2.last_result).contains("режим B"), "итог режима B для панели")
	_check(bool(gm2.execute("arbiter_clear", {"target": "hero:1"}, encounter2)["ok"]), "снятие эффектов через сервис")
	_check_eq(encounter2.get_combatant("hero:1").arbiter_combo, false, "после снятия combo = false")
	_check_eq(str(gm2.execute("arbiter_advantage", {"target": "enemy:77", "kind": "advantage", "mode": "A"}, encounter2)["error"]), "Участник не найден: enemy:77", "ошибка цели арбитража доставлена")
	_check_eq(str(gm2.execute("arbiter_advantage", {"target": "enemy:0", "kind": "advantage", "mode": "B"}, encounter2)["error"]), "Режим B (атака + трюк) доступен только героям", "ошибка режима B для врага доставлена")

	# Сценарий 2: проверка противника в бою и трюк Мастера — с записью в журнал боя и notice.
	var roster3: HeroRoster = _roster(5403, {1: "heavy_weapon"})
	var gm3: GmService = GmService.new()
	gm3.configure(registry, roster3)
	var dice3: KnaveDice = roster3.get_dice()
	# Броски после инициативы: 1) проверка CON вожака d20=1; 2) спасбросок STR вожака от трюка d20=1; 3) мораль гоблина 2d6 ≥ 8.
	_align_dice(dice3, _seed_for([
		_step(6, 1, hero_turn),
		_step(20, 1, CombatSmokeTest._eq_die(1)),
		_step(20, 1, CombatSmokeTest._eq_die(1)),
		_step(6, 2, CombatSmokeTest._sum_at_least(8)),
	]))
	var encounter3: Encounter = Encounter.new()
	encounter3.start(def, roster3, dice3, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	var check_res: Dictionary = gm3.execute("arbiter_check", {"target": "enemy:0", "ability": "con", "dc": 12, "mode": "normal"}, encounter3)
	_check(bool(check_res["ok"]), "проверка противника в бою выполнена")
	var check_notice: String = str(check_res["notice"])
	_check(check_notice.begins_with("Мастер: проверка CON — Гоблин-вожак:"), "notice проверки противника")
	var check_log: Array[Dictionary] = _logs_of_kind(encounter3.get_snapshot(), "arbiter")
	_check_eq(check_log.size(), 1, "проверка в бою добавлена в журнал боя")
	_check_eq(str(check_log[0]["text"]), check_notice, "текст в журнале боя совпадает с notice")
	_check_eq(int((check_log[0]["roll_ids"] as Array).size()), 1, "запись лога ссылается на бросок")
	_check_eq(_rolls_by_actor_kind(encounter3.get_snapshot(), "gm_check", "enemy:0").size(), 1, "бросок gm_check в rolls снапшота боя")
	var check_roll3: Dictionary = _rolls_by_actor_kind(encounter3.get_snapshot(), "gm_check", "enemy:0")[0]
	_check_eq(int(check_roll3["bonus"]), 2, "бонус проверки противника = HD 2")
	_check_eq(int(check_roll3["target"]), 12, "DC проверки противника = 12")
	_check(not bool(check_roll3["success"]), "d20=1 + 2 ≤ 12 — провал")
	# Трюк Мастера через сервис: вожак сбит с ног, notice для игроков.
	var stunt_res: Dictionary = gm3.execute("arbiter_stunt", {"target": "enemy:0", "ability": "str", "dc": 15, "state": "prone", "label": "Сбить с ног"}, encounter3)
	_check(bool(stunt_res["ok"]), "трюк Мастера через сервис выполнен")
	var stunt_notice: String = str(stunt_res["notice"])
	_check(stunt_notice.begins_with("Мастер: трюк «Сбить с ног»"), "notice трюка называет трюк")
	_check(stunt_notice.contains("Цель сбита с ног"), "notice трюка сообщает о состоянии")
	_check_eq(encounter3.get_combatant("enemy:0").prone, true, "вожак сбит с ног")
	_check_eq(_logs_of_kind(encounter3.get_snapshot(), "arbiter").size(), 2, "трюк добавлен в журнал боя")
	_check_eq(str(gm3.last_result), stunt_notice, "итог трюка сохранён для панели")
	_check_eq(str(gm3.execute("arbiter_stunt", {"target": "enemy:0", "ability": "luck", "dc": 15, "state": "prone"}, encounter3)["error"]), "Неизвестная характеристика: luck", "ошибка трюка через сервис доставлена")
	# Мораль через сервис: гоблин бежит.
	var morale_res: Dictionary = gm3.execute("arbiter_morale", {"target": "enemy:1"}, encounter3)
	_check(bool(morale_res["ok"]), "мораль через сервис выполнена")
	_check_eq(encounter3.get_combatant("enemy:1").fled, true, "гоблин бежит по требованию Мастера")
	_check(str(gm3.last_result).contains("Мораль") and str(gm3.last_result).contains("бежит"), "итог морали сохранён для панели")
	_check(str((gm3.gm_log.back() as Dictionary)["text"]).begins_with("Мораль"), "запись о морали в журнале действий")
	_check_eq(str(gm3.execute("arbiter_morale", {"target": "hero:1"}, encounter3)["error"]), "Проверка морали доступна только противникам", "мораль героя через сервис отклонена")
