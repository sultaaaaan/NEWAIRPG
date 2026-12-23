class_name AlifeSmokeTest
extends RefCounted
## Юнит-тесты A-Life seed v0 (M1.6): контент региона/фракций/отрядов/smart objects, WorldClock,
## бюджетный AlifeScheduler, AlifeSimulation (расписание, патруль, claims, L2↔L1 с гистерезисом,
## L1-токены, сейв/загрузка, бегство), RelationshipMatrix (приоритеты сторон) и втягивание NPC
## в Encounter (союзник/противник, ИИ, колбэк угрозы).
## Запускаются из tests/smoke_test.gd: AlifeSmokeTest.new().run_all().

const TEST_SAVE_PATH: String = "user://saves/_alife_smoke_test.json"
const TEST_GM_SLOT: String = "smoke_alife_slot"

var checks: int = 0
var failures: int = 0
var _helper: CombatSmokeTest = null


func run_all() -> Dictionary:
	_helper = CombatSmokeTest.new()
	_test_content()
	_test_world_clock()
	_test_scheduler()
	_test_configure_and_schedule()
	_test_schedule_cycle_and_claims()
	_test_lod_hysteresis_and_patrol_survival()
	_test_tick_budget_rotation()
	_test_l1_tokens_and_combat_pause()
	_test_flee_and_schedule_resume()
	_test_save_load()
	_test_gm_save_load_commands()
	_test_relationship_matrix()
	_test_encounter_npc_join_and_ai()
	_cleanup_temp_files()
	return {"checks": checks, "failures": failures}


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error("[alife-smoke] FAIL: %s" % message)


func _check_eq(actual: Variant, expected: Variant, message: String) -> void:
	checks += 1
	if actual != expected:
		failures += 1
		push_error("[alife-smoke] FAIL: %s (ожидалось: %s, получено: %s)" % [message, str(expected), str(actual)])


func _cleanup_temp_files() -> void:
	for path: String in [TEST_SAVE_PATH, AlifeSimulation.slot_path(TEST_GM_SLOT)]:
		var absolute: String = ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(absolute)


func _new_sim(seed_value: int = 4242) -> Array:
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	var sim: AlifeSimulation = AlifeSimulation.new()
	sim.configure(registry, null, seed_value)
	return [sim, registry]


func _npc_record(sim: AlifeSimulation, npc_id: String) -> Dictionary:
	return sim.get_record(npc_id)


## Тестовый шов: поставить NPC первым в очередь ходов (сразу за ним — герои, чтобы цикл step
## остановился на ходе игрока после исполнения ИИ NPC).
func _force_ai_turn(enc: Encounter, npc_combatant_id: String) -> void:
	var order: Array[String] = [npc_combatant_id]
	for c: Combatant in enc.get_combatants():
		if c.is_hero():
			order.append(c.id)
	for c: Combatant in enc.get_combatants():
		if not order.has(c.id):
			order.append(c.id)
	enc.set("_turn_order", order)
	enc.set("_turn_index", -1)
	enc.call("_advance_turn")


func _all_claims_valid(snapshot: Dictionary) -> bool:
	var objects: Dictionary = snapshot.get("objects", {}) as Dictionary
	for object_variant: Variant in objects.values():
		var obj: Dictionary = object_variant as Dictionary
		var claimed: Array = obj.get("claimed_by", []) as Array
		if claimed.size() > int(obj.get("capacity", 1)):
			return false
		for npc_id_variant: Variant in claimed:
			var rec: Dictionary = (snapshot.get("records", {}) as Dictionary).get(str(npc_id_variant), {}) as Dictionary
			if rec.is_empty() or str(rec.get("smart_object_id", "")) != str(obj.get("id", "")):
				return false
	return true


func _claimed_count(snapshot: Dictionary) -> int:
	var total: int = 0
	for object_variant: Variant in (snapshot.get("objects", {}) as Dictionary).values():
		total += ((object_variant as Dictionary).get("claimed_by", []) as Array).size()
	return total


# --- 1. Контент ---

func _test_content() -> void:
	_check_eq(ContentDB.reload_content(), 99, "reload_content: 77 предметов + 3 противника + 1 встреча + 8 NPC + 3 объекта + 4 фракции + 2 отряда + 1 регион")
	_check_eq(ContentDB.get_all_npcs().size(), 8, "NPC мира 8 (data/actors)")
	_check_eq(ContentDB.get_all_factions().size(), 4, "фракций 4 (data/factions)")
	_check_eq(ContentDB.get_all_squads().size(), 2, "отрядов-токенов 2 (data/squads)")
	_check_eq(ContentDB.get_all_regions().size(), 1, "регионов 1 (data/regions)")
	var region: RegionData = ContentDB.get_default_region()
	_check(region != null and region.id == "crossroads", "регион по умолчанию — crossroads")
	if region == null:
		return
	_check_eq(region.display_name, "Перекрёсток", "имя региона")
	_check_eq(region.npc_ids.size(), 8, "в регионе 8 NPC")
	_check_eq(region.squad_ids.size(), 2, "в регионе 2 отряда-токена")
	_check_eq(region.smart_objects.size(), 8, "в регионе 8 smart objects")
	_check_eq(region.start_hour, 8, "старт региона в 08:00")
	_check(region.l2_inner_radius_cells < region.l2_outer_radius_cells, "гистерезис пузыря L2: inner < outer")
	_check(is_equal_approx(region.game_minutes_per_real_second, 5.0), "скорость часов по умолчанию 5 игровых минут/с")
	var seen_objects: Dictionary = {}
	for object_data: SmartObjectData in region.smart_objects:
		_check(object_data != null and not object_data.id.is_empty(), "smart object имеет id")
		if object_data == null:
			continue
		_check(not seen_objects.has(object_data.id), "уникальный id smart object: %s" % object_data.id)
		seen_objects[object_data.id] = true
		_check(ArenaLayout.is_walkable(object_data.cell), "smart object %s стоит на проходимой клетке" % object_data.id)
		_check(object_data.capacity >= 1 and not object_data.kind.is_empty(), "smart object %s имеет kind и capacity" % object_data.id)

	var guard: NpcData = ContentDB.get_npc("npc_guard")
	var merchant: NpcData = ContentDB.get_npc("npc_merchant")
	var blacksmith: NpcData = ContentDB.get_npc("npc_blacksmith")
	var villager: NpcData = ContentDB.get_npc("npc_villager")
	var goblin_scout: NpcData = ContentDB.get_npc("npc_goblin_scout")
	_check(guard != null and merchant != null and blacksmith != null and villager != null and goblin_scout != null, "ключевые NPC загружены")
	if guard == null or merchant == null or villager == null or goblin_scout == null:
		return
	_check_eq(guard.faction_id, "crossroads_guard", "стражник — фракция стражи")
	_check_eq(guard.squad_id, "guard_patrol", "стражник — в отряде guard_patrol")
	_check_eq(guard.schedule.size(), 2, "у стражника 2 смены расписания")
	_check_eq(str(guard.schedule_entry_at(12 * 60).get("activity", "")), "patrol", "стражник днём патрулирует")
	_check_eq(str(guard.schedule_entry_at(23 * 60).get("activity", "")), "object", "стражник ночью идёт к объекту")
	_check_eq(str(guard.schedule_entry_at(23 * 60).get("object_kind", "")), "bed", "ночью стражник идёт на койку")
	_check_eq(str(merchant.schedule_entry_at(12 * 60).get("object_kind", "")), "market_stall", "торговец днём за прилавком")
	_check_eq(merchant.faction_id, "merchants_guild", "торговец — гильдия")
	_check_eq(villager.faction_id, "villagers", "селянин — поселенец")
	_check_eq(goblin_scout.faction_id, "goblins", "гоблин-разведчик — гоблины")
	_check_eq(blacksmith.faction_id, "villagers", "кузнец — поселенец")
	for npc_data: NpcData in ContentDB.get_all_npcs():
		_check(ArenaLayout.is_walkable(npc_data.spawn_cell), "%s: клетка спавна проходима" % npc_data.id)
		for patrol_cell: Vector2i in npc_data.patrol_cells:
			_check(ArenaLayout.is_walkable(patrol_cell), "%s: клетка маршрута (%d, %d) проходима" % [npc_data.id, patrol_cell.x, patrol_cell.y])
		_check(ContentDB.has_faction(npc_data.faction_id), "%s: фракция есть в ContentDB" % npc_data.id)
		if not npc_data.squad_id.is_empty():
			_check(ContentDB.has_squad(npc_data.squad_id), "%s: отряд есть в ContentDB" % npc_data.id)

	var guard_faction: FactionData = ContentDB.get_faction("crossroads_guard")
	var villager_faction: FactionData = ContentDB.get_faction("villagers")
	var goblin_faction: FactionData = ContentDB.get_faction("goblins")
	_check(guard_faction != null and villager_faction != null and goblin_faction != null, "фракции читаются из ContentDB")
	if guard_faction != null and villager_faction != null and goblin_faction != null:
		_check(guard_faction.relation_to("goblins") < -50, "стража враждебна гоблинам")
		_check(guard_faction.relation_to("heroes") > 0, "стража дружелюбна героям")
		_check(guard_faction.relation_to("crossroads_guard") == 100, "своя фракция = +100")
		_check(villager_faction.relation_to("heroes") == 0 and villager_faction.relation_to("goblins") == 0, "поселенцы нейтральны к сторонам боя")
		_check(goblin_faction.relation_to("heroes") < 0, "гоблины враждебны героям")
	for squad_data: SquadData in ContentDB.get_all_squads():
		_check(squad_data.route_cells.size() >= 2, "отряд %s имеет маршрут" % squad_data.id)
		for route_cell: Vector2i in squad_data.route_cells:
			_check(ArenaLayout.is_walkable(route_cell), "отряд %s: клетка маршрута (%d, %d) проходима" % [squad_data.id, route_cell.x, route_cell.y])
	var encounter_data: EncounterData = ContentDB.get_encounter("goblin_patrol")
	_check(encounter_data != null and encounter_data.enemy_faction_id == "goblins", "встреча goblin_patrol: фракция противников goblins")


# --- 2. Часы ---

func _test_world_clock() -> void:
	var clock: WorldClock = WorldClock.new()
	clock.configure(8, 0, 5.0)
	_check_eq(clock.day, 1, "часы: день 1")
	_check_eq(clock.time_text(), "08:00", "часы: 08:00 на старте")
	clock.advance_real_seconds(12.0)
	_check_eq(clock.time_text(), "09:00", "12 реальных секунд = 1 игровой час (5 мин/с)")
	clock.advance_minutes(14 * 60 + 59)
	_check_eq(clock.time_text(), "23:59", "часы доходят до 23:59")
	clock.advance_minutes(2)
	_check_eq(clock.day, 2, "после полуночи наступает день 2")
	_check_eq(clock.time_text(), "00:01", "время после полуночи 00:01")
	_check_eq(clock.full_text(), "День 2, 00:01", "full_text")
	_check(WorldClock.is_time_in_range(23 * 60, 22 * 60, 6 * 60), "интервал через полночь включает 23:00")
	_check(WorldClock.is_time_in_range(5 * 60 + 59, 22 * 60, 6 * 60), "интервал через полночь включает 05:59")
	_check(not WorldClock.is_time_in_range(12 * 60, 22 * 60, 6 * 60), "интервал через полночь не включает 12:00")
	_check(not WorldClock.is_time_in_range(6 * 60, 22 * 60, 6 * 60), "конец интервала не включается")
	_check(WorldClock.is_time_in_range(0, 0, 0), "start == end — круглосуточно")
	var copy: WorldClock = WorldClock.new()
	copy.from_dict(clock.to_dict())
	_check_eq(copy.full_text(), clock.full_text(), "часы сериализуются/восстанавливаются")
	_check(is_equal_approx(copy.total_minutes, clock.total_minutes), "total_minutes сохраняется")


# --- 3. Планировщик ---

func _test_scheduler() -> void:
	var sched: AlifeScheduler = AlifeScheduler.new()
	sched.configure({"l2_actors": 2, "l1_tokens": 1, "transitions": 1, "path_plans": 3})
	_check_eq(sched.l2_actor_budget, 2, "бюджет L2-акторов = 2")
	_check_eq(sched.l1_token_budget, 1, "бюджет L1-токенов = 1")
	_check_eq(sched.transition_budget, 1, "бюджет переходов = 1")
	_check_eq(sched.path_plan_budget, 3, "бюджет планов пути = 3")
	sched.begin_tick(0.25)
	_check_eq(sched.take_l2_ticks(0.25), 2, "0.25 с = два L2-тика (10 Гц)")
	_check_eq(sched.take_l2_ticks(0.05), 0, "остаток 0.05 с не даёт L2-тик")
	_check_eq(sched.take_l2_ticks(0.06), 1, "накопленные 0.11 с дают ещё один L2-тик")
	var first: Dictionary = sched.select_l2_indices(8)
	_check_eq(first["indices"], [0, 1] as Array, "первый выбор L2: индексы 0,1")
	_check_eq(int(first["skipped"]), 6, "пропущено 6 акторов из 8")
	var second: Dictionary = sched.select_l2_indices(8)
	_check_eq(second["indices"], [2, 3] as Array, "честная ротация L2: следующие 2,3")
	var third: Dictionary = sched.select_l2_indices(8)
	_check_eq(third["indices"], [4, 5] as Array, "честная ротация L2: 4,5")
	_check_eq(sched.select_l2_indices(1)["indices"], [0] as Array, "при count < бюджета берётся count и курсор возвращается")
	_check_eq(sched.select_l1_indices(2)["indices"], [0] as Array, "L1: бюджет 1 — индекс 0")
	_check_eq(sched.select_l1_indices(2)["indices"], [1] as Array, "L1: следующий — индекс 1")
	_check_eq(sched.select_l1_indices(2)["indices"], [0] as Array, "L1: ротация по кругу")
	_check_eq(sched.take_l1_ticks(1.6), 1, "1.6 с = один L1-тик (1.5 с)")
	sched.note_l2_step()
	sched.note_l2_skips(6)
	sched.note_l1_step()
	sched.note_transition()
	sched.note_path_plan()
	sched.note_path_deferred(2)
	sched.end_tick()
	var snap: Dictionary = sched.get_snapshot()
	_check_eq(int(snap["l2_ticks"]), 3, "метрика: 3 L2-тика")
	_check_eq(int(snap["l1_ticks"]), 1, "метрика: 1 L1-тик")
	_check_eq(int(snap["l2_actor_steps_total"]), 1, "метрика: шагов L2 — 1")
	_check_eq(int(snap["l2_actor_skips"]), 6, "метрика: пропусков L2 — 6")
	_check_eq(int(snap["l1_token_steps_total"]), 1, "метрика: шагов L1 — 1")
	_check_eq(int(snap["transitions"]), 1, "метрика: переходов — 1")
	_check_eq(int(snap["path_plans"]), 1, "метрика: планов пути — 1")
	_check_eq(int(snap["path_plans_deferred"]), 2, "метрика: отложенных планов — 2")
	_check(float(snap["max_tick_ms"]) >= 0.0 and int(snap["tick_count"]) == 1, "метрика: длительность тика и счётчик")
	sched.set_budget("l2_actors", 99)
	_check_eq(sched.l2_actor_budget, 99, "set_budget меняет бюджет L2")
	_check_eq(int(sched.get_budgets()["path_plans"]), 3, "get_budgets содержит бюджеты")


# --- 4. Настройка региона и стартовая раскладка ---

func _test_configure_and_schedule() -> void:
	var pair: Array = _new_sim()
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	var snap: Dictionary = sim.get_snapshot()
	var counts: Dictionary = snap["counts"] as Dictionary
	_check_eq(int(counts["records"]), 8, "A-Life: 8 постоянных записей NPC")
	_check_eq(int(counts["l2"]), 8, "на старте все 8 NPC в L2 (фокус — точки спавна героев)")
	_check_eq(int(counts["l1"]), 0, "на старте L1-записей нет")
	_check_eq(registry.get_npcs().size(), 8, "в реестре 8 материализованных NPC")
	_check_eq(int(counts["squads"]), 2, "2 отряда-токена L1")
	_check_eq(int(counts["objects"]), 8, "8 smart objects региона")
	_check_eq(int(counts["claimed_objects"]), 4, "на старте занято 4 smart object (рынок, верстак, 2 костра)")
	_check_eq(str((snap["clock"] as Dictionary)["time_text"]), "08:00", "стартовое время 08:00")
	_check_eq(str(snap["region_id"]), "crossroads", "регион в снапшоте")
	_check_eq((snap["record_order"] as Array).size(), 8, "порядок записей сохранён")
	_check(_all_claims_valid(snap), "все claims корректны и не превышают capacity")
	_check_eq(str((snap["records"] as Dictionary)["npc:1"]["archetype_id"]), "npc_guard", "npc:1 — стражник")
	_check_eq(str((snap["records"] as Dictionary)["npc:2"]["archetype_id"]), "npc_merchant", "npc:2 — торговец")

	var guard: WorldNpc = registry.get_npc("npc:1")
	var merchant: WorldNpc = registry.get_npc("npc:2")
	_check(guard != null and merchant != null, "npc:1 и npc:2 материализованы")
	if guard == null or merchant == null:
		return
	_check_eq(guard.activity, "patrol", "стражник в 08:00 патрулирует")
	_check_eq(guard.activity_label, "Дневной патруль", "подпись занятия стражника")
	_check_eq(guard.faction_id, "crossroads_guard", "фракция материализованного NPC")
	_check_eq(guard.squad_id, "guard_patrol", "отряд материализованного NPC")
	_check_eq(merchant.activity, "use_object", "торговец в 08:00 использует объект")
	_check_eq(merchant.smart_object_id, "smart_market_stall", "торговец занял торговое место")
	_check_eq(merchant.activity_label, "Торговля у ящиков: Торговое место", "подпись занятия торговца")
	var blacksmith: WorldNpc = registry.get_npc("npc:3")
	var innkeeper: WorldNpc = registry.get_npc("npc:4")
	var hunter: WorldNpc = registry.get_npc("npc:5")
	var villager: WorldNpc = registry.get_npc("npc:6")
	var caravan_guard: WorldNpc = registry.get_npc("npc:7")
	var goblin_scout: WorldNpc = registry.get_npc("npc:8")
	_check(blacksmith != null and blacksmith.smart_object_id == "smart_workbench_blacksmith", "кузнец занял верстак")
	_check(innkeeper != null and innkeeper.smart_object_id == "smart_campfire_west", "трактирщица заняла западный костёр")
	_check(hunter != null and hunter.activity == "patrol", "охотник патрулирует")
	_check(villager != null and villager.smart_object_id == "smart_campfire_east", "селянин занял восточный костёр")
	_check(caravan_guard != null and caravan_guard.activity == "patrol", "охранник каравана патрулирует")
	_check(goblin_scout != null and goblin_scout.activity == "idle" and goblin_scout.activity_label == "Затаился в юго-западном углу", "гоблин-разведчик затаился в юго-западном углу")
	# Стартовая позиция стражника и движение за 0.25 с (2 L2-тика по 0.1 с).
	var start_pos: Vector3 = guard.position
	sim.step(0.25, true)
	_check(guard.position.z > start_pos.z + 0.2, "стражник идёт по маршруту патруля (+Z)")
	_check(is_equal_approx(guard.position.x, start_pos.x), "стражник не сходит с линии x=-7")
	_check(sim.clock.time_text() == "08:01", "за 0.25 с часы прошли ~1.25 минуты (08:01)")
	_check(sim.clock.total_minutes > 480.0 + 1.2 and sim.clock.total_minutes < 480.0 + 1.3, "часы идут со скоростью 5 игровых минут/с")
	var metrics: Dictionary = (sim.get_snapshot()["scheduler"] as Dictionary)
	_check(int(metrics["l2_ticks"]) == 2, "за 0.25 с выполнено 2 L2-тика")
	_check(int(metrics["l2_actor_steps_total"]) >= 16, "L2-акторы шагали в обоих тиках (8 акторов × 2)")
	_check(int(metrics["max_tick_ms"]) >= 0.0, "метрика длительности тика пишется")
	# Пауза: часы и акторы стоят.
	var paused_pos: Vector3 = guard.position
	var paused_minutes: float = sim.clock.total_minutes
	sim.step(0.5, false)
	_check(guard.position.is_equal_approx(paused_pos), "на паузе NPC не двигается")
	_check(is_equal_approx(sim.clock.total_minutes, paused_minutes), "на паузе часы стоят")


# --- 5. Смена расписания и claims ---

func _test_schedule_cycle_and_claims() -> void:
	var pair: Array = _new_sim()
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	# 23:00 — ночная смена: все, кроме гоблина-разведчика, идут спать.
	sim.clock.configure(23, 0, 5.0)
	sim.step(0.25, true)
	var snap: Dictionary = sim.get_snapshot()
	_check(_all_claims_valid(snap), "ночные claims корректны")
	var objects: Dictionary = snap["objects"] as Dictionary
	_check(((objects["smart_workbench_blacksmith"] as Dictionary)["claimed_by"] as Array).is_empty(), "ночью верстак свободен")
	_check(((objects["smart_market_stall"] as Dictionary)["claimed_by"] as Array).is_empty(), "ночью торговое место свободно")
	var guard: WorldNpc = registry.get_npc("npc:1")
	var merchant: WorldNpc = registry.get_npc("npc:2")
	var blacksmith: WorldNpc = registry.get_npc("npc:3")
	var hunter: WorldNpc = registry.get_npc("npc:5")
	_check(guard != null and guard.activity == "use_object" and guard.smart_object_id.begins_with("smart_bed"), "стражник ночью идёт на койку")
	_check(merchant != null and merchant.activity == "use_object" and merchant.smart_object_id == "smart_bed_merchant", "торговец ночью идёт на свой тюфяк")
	_check(blacksmith != null and blacksmith.activity == "use_object" and blacksmith.smart_object_id.begins_with("smart_bed"), "кузнец ночью идёт на общую койку")
	_check(hunter != null and hunter.activity == "use_object" and hunter.smart_object_id.begins_with("smart_bed"), "охотник ночью идёт на койку")
	_check_eq(_claimed_count(snap), 7, "ночью 7 NPC забронировали койки (гоблин-разведчик остаётся в патруле)")
	_check_eq(int((snap["counts"] as Dictionary)["claimed_objects"]), 4, "заняты 4 объекта: 4 койки (у коек capacity 1/1/3/3)")
	# Один NPC на capacity-1 объект: вторая заявка не проходит — ищем другой объект.
	for npc_id: String in ["npc:2", "npc:7", "npc:6"]:
		var rec: Dictionary = _npc_record(sim, npc_id)
		_check(str(rec["activity"]) == "use_object", "%s ночью использует объект" % npc_id)
	# 09:00 следующего дня — возврат к дневным занятиям.
	sim.clock.configure(9, 0, 5.0)
	sim.step(0.25, true)
	snap = sim.get_snapshot()
	objects = snap["objects"] as Dictionary
	guard = registry.get_npc("npc:1")
	merchant = registry.get_npc("npc:2")
	blacksmith = registry.get_npc("npc:3")
	_check(_all_claims_valid(snap), "дневные claims после смены смены корректны")
	_check(guard != null and guard.activity == "patrol" and guard.smart_object_id.is_empty(), "днём стражник снова патрулирует, койка освобождена")
	_check(merchant != null and merchant.smart_object_id == "smart_market_stall", "днём торговец снова за прилавком")
	_check(blacksmith != null and blacksmith.smart_object_id == "smart_workbench_blacksmith", "днём кузнец снова за верстаком")
	_check_eq(((objects["smart_bed_merchant"] as Dictionary)["claimed_by"] as Array).size(), 0, "койка торговца освобождена")
	for bed_id: String in ["smart_bed_guard", "smart_bed_west", "smart_bed_merchant", "smart_bed_east"]:
		_check(((objects[bed_id] as Dictionary)["claimed_by"] as Array).is_empty(), "днём %s свободен" % bed_id)
	_check_eq(_claimed_count(snap), 4, "днём снова 4 занятых smart object")
	# Переход в 20:00: торговец уходит с рынка, но охранник каравана может занять его же (capacity 2).
	sim.clock.configure(20, 30, 5.0)
	sim.step(0.25, true)
	snap = sim.get_snapshot()
	objects = snap["objects"] as Dictionary
	merchant = registry.get_npc("npc:2")
	_check(merchant != null and merchant.smart_object_id == "smart_bed_merchant", "в 20:30 торговец уже на тюфяке (смена с 20:00)")
	_check(((objects["smart_market_stall"] as Dictionary)["claimed_by"] as Array).is_empty(), "торговое место в 20:30 свободно")
	# Гоблин-разведчик круглосуточно остаётся в засаде (не занимает койки/объекты).
	sim.clock.configure(0, 0, 5.0)
	sim.step(0.25, true)
	var goblin_rec: Dictionary = _npc_record(sim, "npc:8")
	_check_eq(str(goblin_rec["activity"]), "idle", "гоблин-разведчик круглосуточно в засаде")
	_check_eq(str(goblin_rec["smart_object_id"]), "", "гоблин-разведчик не бронирует smart objects")


# --- 6. L2↔L1, гистерезис и выживание патрульного ---

func _test_lod_hysteresis_and_patrol_survival() -> void:
	var pair: Array = _new_sim()
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	sim.step(0.6, true)
	var guard: WorldNpc = registry.get_npc("npc:1")
	_check(guard != null, "стражник в L2 перед переходом")
	if guard == null:
		return
	var pos_before: Vector3 = guard.position
	var patrol_index_before: int = guard.patrol_index
	_check(guard.activity == "patrol", "патрульный идёт по маршруту до ухода в L1")
	# Уводим фокус далеко вправо-вниз: стражник слева оказывается за outer-радиусом → L1.
	sim.update_focus([Vector2i(10, 10)], true)
	var rec: Dictionary = _npc_record(sim, "npc:1")
	_check_eq(str(rec["lod"]), "L1", "стражник ушёл в L1 при фокусе (10, 10)")
	_check(registry.get_npc("npc:1") == null, "L1-запись снята с арены (нет в реестре)")
	_check((rec["position"] as Vector3).is_equal_approx(pos_before), "L1-снимок сохранил точную позицию патрульного")
	_check_eq(int(rec["patrol_index"]), patrol_index_before, "L1-снимок сохранил индекс точки патруля")
	_check_eq(str(rec["activity"]), "", "у L1-записи нет активного занятия")
	var snap: Dictionary = sim.get_snapshot()
	_check_eq(str((snap["records"] as Dictionary)["npc:1"]["lod"]), "L1", "снапшот: npc:1 в L1")
	_check(int((snap["counts"] as Dictionary)["l1"]) >= 1, "снапшот: есть L1-записи")
	_check(int((snap["counts"] as Dictionary)["l2"]) < 8, "снапшот: L2-акторов стало меньше 8")
	_check((snap["records"] as Dictionary).has("npc:1"), "L1-запись остаётся в снапшоте (постоянная запись)")
	# Гистерезис: фокус на (8,5) — расстояние до клетки стражника (-7,5) = 15 (между inner=14 и outer=17) → остаётся в L1.
	sim.update_focus([Vector2i(8, 5)], true)
	rec = _npc_record(sim, "npc:1")
	_check_eq(str(rec["lod"]), "L1", "гистерезис: в зазоре inner..outer NPC не возвращается в L2")
	_check(registry.get_npc("npc:1") == null, "гистерезис: в зазоре NPC всё ещё не материализован")
	# Возвращаем фокус на клетку стражника → L2, тот же id, позиция и патруль.
	var focus_cell: Vector2i = GridMetrics.world_to_cell(pos_before)
	sim.update_focus([focus_cell], true)
	guard = registry.get_npc("npc:1")
	_check(guard != null, "стражник снова материализован в L2")
	if guard == null:
		return
	rec = _npc_record(sim, "npc:1")
	_check_eq(str(rec["lod"]), "L2", "снапшот: npc:1 снова L2")
	_check(guard.position.is_equal_approx(pos_before), "возврат в L2: позиция патрульного совпадает с сохранённой")
	_check_eq(guard.patrol_index, patrol_index_before, "возврат в L2: индекс патруля сохранён")
	_check_eq(guard.activity, "patrol", "возврат в L2: расписание снова даёт патруль")
	_check_eq(guard.display_name, "Стражник перекрёстка", "возврат в L2: тот же NPC")
	# Патруль продолжается с сохранённого места.
	sim.step(0.3, true)
	_check(not guard.position.is_equal_approx(pos_before), "после возврата в L2 патрульный продолжает движение")
	_check(guard.position.x > pos_before.x - 0.01 and guard.position.x < pos_before.x + 0.01, "патруль продолжается по той же линии x=-7")
	_check(int((sim.get_snapshot()["scheduler"] as Dictionary)["transitions"]) >= 2, "метрика: переходы L2→L1→L2 учтены")
	# Вселённый NPC не деактивируется, даже если фокус далеко.
	_check_eq(registry.possess_npc("npc:1"), "", "вселение в стражника перед проверкой LOD")
	sim.update_focus([Vector2i(10, 10)], true)
	_check(registry.get_npc("npc:1") != null, "вселённый NPC не уходит в L1 (под контролем Мастера)")
	registry.release_npc()


# --- 7. Бюджет тика и честная ротация ---

func _test_tick_budget_rotation() -> void:
	var pair: Array = _new_sim()
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	sim.set_budget("l2_actors", 2)
	sim.step(0.2, true)  # ровно 2 L2-тика × 2 актора = 4 шага, 12 пропусков
	var m: Dictionary = sim.get_snapshot()["scheduler"] as Dictionary
	_check_eq(int(m["l2_actor_steps_total"]), 4, "бюджет 2: за 2 тика обслужено 4 актора")
	_check_eq(int(m["l2_actor_skips"]), 12, "бюджет 2: 12 пропусков за 2 тика (6 на тик)")
	_check_eq(int(m["l2_ticks"]), 2, "бюджет 2: два L2-тика")
	# Первый тик обслужит npc:1 и npc:2 — стражник успел сдвинуться, остальные ещё нет.
	var guard: WorldNpc = registry.get_npc("npc:1")
	var goblin: WorldNpc = registry.get_npc("npc:8")
	_check(guard != null and guard.position.z > GridMetrics.cell_center(Vector2i(-7, 4)).z + 0.1, "стражник (индекс 0) двигался в первом тике")
	_check(goblin != null and goblin.position.is_equal_approx(GridMetrics.cell_center(Vector2i(-8, -8))), "гоблин (индекс 7) стоит в (-8, -8)")
	# Ещё один вызов (2 тика) обслуживает оставшиеся индексы 4..7: все получили ход за 0.4 с.
	var goblin_rec_before: Dictionary = _npc_record(sim, "npc:8")
	sim.step(0.2, true)
	m = sim.get_snapshot()["scheduler"] as Dictionary
	_check_eq(int(m["l2_actor_steps_total"]), 8, "за 2 вызова обслужены все 8 акторов ровно по разу")
	var goblin_rec_after: Dictionary = _npc_record(sim, "npc:8")
	_check_eq(str(goblin_rec_after["activity"]), "idle", "гоблин получил ход во втором вызове (честная ротация, занятие idle)")
	_check(goblin_rec_after.has("activity_label") and not goblin_rec_before.is_empty(), "снимок записи гоблина доступен до и после ротации")
	_check_eq(int(m["l2_actor_skips"]), 12, "бюджет 2: в каждом тике по-прежнему 6 пропущенных, но ротация обошла всех")
	sim.set_budget("l2_actors", 8)
	sim.step(0.2, true)
	m = sim.get_snapshot()["scheduler"] as Dictionary
	_check_eq(int(m["l2_actor_steps"]), 16, "бюджет 8: за 2 тика обслужены все 8×2")
	_check_eq(int(m["l2_actor_steps_total"]), 24, "бюджет 8: суммарно 24 шага L2")
	_check_eq(int(m["l2_actor_skips"]), 0, "бюджет 8: пропусков нет")
	# L1-бюджет: 2 токена, бюджет 1 — за тик двигается один, курсор чередует.
	sim.set_budget("l1_tokens", 1)
	sim.step(1.5, true)
	m = sim.get_snapshot()["scheduler"] as Dictionary
	_check_eq(int(m["l1_token_steps"]), 1, "L1-бюджет 1: за тик двигается один токен")
	_check_eq(int(m["l1_token_skips"]), 1, "L1-бюджет 1: второй токен пропущен")
	_check_eq(int(m["l1_token_steps_total"]), 1, "L1-бюджет 1: всего один шаг токена")
	sim.step(1.5, true)
	m = sim.get_snapshot()["scheduler"] as Dictionary
	_check_eq(int(m["l1_token_steps_total"]), 2, "L1-бюджет 1: за два L1-тика шагнули оба токена (1+1)")


# --- 8. L1-токены и пауза во время боя ---

func _test_l1_tokens_and_combat_pause() -> void:
	var pair: Array = _new_sim()
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	var snap: Dictionary = sim.get_snapshot()
	var squads: Dictionary = snap["squads"] as Dictionary
	var guard_token: Dictionary = squads["guard_patrol"] as Dictionary
	var caravan_token: Dictionary = squads["merchant_caravan"] as Dictionary
	_check_eq(guard_token["token_cell"], Vector2i(-8, 3), "токен guard_patrol стартует в (-8, 3)")
	_check_eq(caravan_token["token_cell"], Vector2i(8, 3), "токен merchant_caravan стартует в (8, 3)")
	_check_eq((guard_token["members_all"] as Array).size(), 2, "в guard_patrol 2 участника (стражник и охотник)")
	_check_eq((caravan_token["members_all"] as Array).size(), 2, "в merchant_caravan 2 участника (торговец и охранник)")
	# 0.25 с — L1-тик (1.5 с) ещё не наступил.
	sim.step(0.25, true)
	snap = sim.get_snapshot()
	_check_eq(int(((snap["squads"] as Dictionary)["guard_patrol"] as Dictionary)["steps"]), 0, "до 1.5 с токены не двигаются")
	# 6 × 0.25 с = 1.5 с → один L1-тик, оба токена делают шаг по маршруту.
	for _i: int in range(5):
		sim.step(0.25, true)
	snap = sim.get_snapshot()
	guard_token = (snap["squads"] as Dictionary)["guard_patrol"] as Dictionary
	caravan_token = (snap["squads"] as Dictionary)["merchant_caravan"] as Dictionary
	_check_eq(int(guard_token["steps"]), 1, "через 1.5 с токен guard_patrol сделал 1 шаг")
	_check_eq(guard_token["token_cell"], Vector2i(-8, 6), "токен guard_patrol перешёл в (-8, 6)")
	_check_eq(int(guard_token["route_index"]), 1, "route_index токена = 1")
	_check_eq(int(caravan_token["steps"]), 1, "токен merchant_caravan тоже сделал 1 шаг")
	_check_eq(caravan_token["token_cell"], Vector2i(8, 5), "токен merchant_caravan перешёл в (8, 5)")
	_check_eq(int((snap["scheduler"] as Dictionary)["l1_token_steps_total"]), 2, "метрика: 2 шага L1-токенов")
	# Активный бой: часы и L1-токены стоят, L2-акторы продолжают шаг (нейтралы могут убегать).
	var minutes_before: float = sim.clock.total_minutes
	var guard_before: Vector3 = (registry.get_npc("npc:1") as WorldNpc).position
	sim.step(1.5, true, true)
	_check(is_equal_approx(sim.clock.total_minutes, minutes_before), "во время боя игровые часы стоят")
	snap = sim.get_snapshot()
	_check_eq(int(((snap["squads"] as Dictionary)["guard_patrol"] as Dictionary)["steps"]), 1, "во время боя L1-токены стоят")
	_check(not (registry.get_npc("npc:1") as WorldNpc).position.is_equal_approx(guard_before), "во время боя L2-акторы вне боя продолжают жить")
	# После боя часы и токены снова идут.
	sim.step(1.5, true, false)
	_check(sim.clock.total_minutes > minutes_before + 7.0, "после боя часы снова идут (1.5 с × 5 мин/с)")
	_check_eq(int((sim.get_snapshot()["squads"] as Dictionary)["guard_patrol"]["steps"]), 2, "после боя токены снова двигаются")


# --- 9. Бегство нейтрала и возврат к расписанию ---

func _test_flee_and_schedule_resume() -> void:
	var pair: Array = _new_sim()
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	var villager: WorldNpc = registry.get_npc("npc:6")
	_check(villager != null and villager.smart_object_id == "smart_campfire_east", "селянин до боя у восточного костра")
	if villager == null:
		return
	var start_pos: Vector3 = villager.position
	_check(sim.flee_npc("npc:6", Vector2i(0, -4), []), "нейтральный селянин пугается и получает маршрут бегства")
	var rec: Dictionary = _npc_record(sim, "npc:6")
	_check_eq(str(rec["activity"]), "flee", "запись: занятие flee")
	_check_eq(villager.activity, "flee", "NPC: занятие flee")
	_check(villager.smart_object_id.is_empty(), "убегающий NPC освободил костёр")
	var objects: Dictionary = sim.get_snapshot()["objects"] as Dictionary
	_check(((objects["smart_campfire_east"] as Dictionary)["claimed_by"] as Array).is_empty(), "claim на костёр снят при бегстве")
	var minutes_before: float = sim.clock.total_minutes
	# Во время боя бегство идёт по L2 (0.5 с = 5 тиков), часы стоят.
	sim.step(0.5, true, true)
	_check(is_equal_approx(sim.clock.total_minutes, minutes_before), "во время бегства в бою часы стоят")
	_check(villager.position.distance_to(start_pos) > 0.4, "селянин убегает из ауры боя")
	_check_eq(villager.activity, "flee", "во время боя занятие остаётся flee")
	# Повторный вызов для уже убегающего не ломает маршрут и не дублирует событие.
	var events_before: int = (sim.get_snapshot()["events"] as Array).size()
	_check(sim.flee_npc("npc:6", Vector2i(0, -4), []), "flee_npc для уже убегающего возвращает true")
	_check_eq((sim.get_snapshot()["events"] as Array).size(), events_before, "повторный flee не добавляет событие")
	# Бой закончился: расписание возвращается, NPC снова занимает костёр.
	sim.step(0.5, true, false)
	_check_eq(villager.activity, "use_object", "после боя селянин возвращается к расписанию")
	_check_eq(villager.smart_object_id, "smart_campfire_east", "после боя селянин снова бронирует костёр")


# --- 10. Сохранение/загрузка ---

func _test_save_load() -> void:
	_cleanup_temp_files()
	var pair: Array = _new_sim(777)
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	sim.clock.configure(17, 30, 5.0)
	sim.step(0.75, true)
	var guard: WorldNpc = registry.get_npc("npc:1")
	_check(guard != null, "стражник перед сохранением")
	if guard == null:
		return
	var guard_pos_saved: Vector3 = guard.position
	var guard_patrol_saved: int = guard.patrol_index
	var guard_rec_saved: Dictionary = _npc_record(sim, "npc:1")
	# Часть NPC уходит в L1 (левый край вне пузыря вокруг (10,10)), правые остаются в L2.
	sim.update_focus([Vector2i(10, 10)], true)
	_check_eq(_npc_record(sim, "npc:1")["lod"], "L1", "перед сохранением стражник в L1")
	# Объект и NPC Мастера тоже входят в срез.
	var crate_res: Dictionary = registry.spawn_prop("crate", Vector2i(1, 1), true)
	_check(bool(crate_res["ok"]), "спавн ящика перед сохранением")
	var gm_npc_res: Dictionary = registry.spawn_npc("npc_merchant", Vector2i(0, 1), true)
	_check(bool(gm_npc_res["ok"]), "спавн NPC Мастера перед сохранением")
	_check(sim.adopt_gm_npc(str(gm_npc_res["id"])), "NPC Мастера принят в A-Life")
	var gm_npc_id: String = str(gm_npc_res["id"])
	var snapshot_before: Dictionary = sim.get_snapshot()
	var saved_squads: Dictionary = snapshot_before["squads"] as Dictionary
	# Сохранение.
	var save_error: String = sim.save_to_file(TEST_SAVE_PATH)
	_check_eq(save_error, "", "save_to_file без ошибки")
	_check(FileAccess.file_exists(TEST_SAVE_PATH), "файл сохранения создан")
	# Новая симуляция загружает срез (сначала создаём пустой регион, затем импортируем сохранение).
	var registry2: WorldEntityRegistry = WorldEntityRegistry.new()
	var sim2: AlifeSimulation = AlifeSimulation.new()
	sim2.configure(registry2, null, 1)
	var load_error: String = sim2.load_from_file(TEST_SAVE_PATH)
	_check_eq(load_error, "", "load_from_file без ошибки")
	var snap2: Dictionary = sim2.get_snapshot()
	_check_eq(str((snap2["clock"] as Dictionary)["time_text"]), str((snapshot_before["clock"] as Dictionary)["time_text"]), "после загрузки время совпадает")
	_check_eq(int((snap2["counts"] as Dictionary)["records"]), 9, "после загрузки 9 записей (8 жителей + NPC Мастера)")
	var rec_guard2: Dictionary = _npc_record(sim2, "npc:1")
	_check_eq(str(rec_guard2["lod"]), "L1", "после загрузки стражник остаётся в L1")
	_check((rec_guard2["position"] as Vector3).is_equal_approx(guard_pos_saved), "после загрузки позиция L1-стражника совпадает")
	_check_eq(int(rec_guard2["patrol_index"]), guard_patrol_saved, "после загрузки patrol_index стражника совпадает")
	_check_eq(int(rec_guard2["hp"]), int(guard_rec_saved["hp"]), "после загрузки HP стражника совпадает")
	_check(registry2.get_npc("npc:1") == null, "L1-стражник после загрузки не материализован")
	var merchant_rec2: Dictionary = _npc_record(sim2, "npc:2")
	if str(merchant_rec2["lod"]) == "L2":
		_check(registry2.get_npc("npc:2") != null, "L2-торговец после загрузки материализован")
		_check_eq((registry2.get_npc("npc:2") as WorldNpc).smart_object_id, "smart_market_stall", "L2-торговец после загрузки снова бронирует торговое место по расписанию (17:33)")
	_check(registry2.get_prop("prop:1") != null, "ящик Мастера восстановлен после загрузки")
	var crate2: WorldProp = registry2.get_prop("prop:1")
	_check(crate2 != null and crate2.cell() == Vector2i(1, 1) and crate2.prop_id == "crate", "ящик после загрузки на прежней клетке")
	_check(registry2.get_npc(gm_npc_id) != null, "NPC Мастера восстановлен после загрузки")
	var gm_rec2: Dictionary = _npc_record(sim2, gm_npc_id)
	_check(bool(gm_rec2["spawned_by_gm"]), "NPC Мастера сохраняет флаг spawned_by_gm")
	_check_eq(str(gm_rec2["activity_label"]), "Стоит на месте", "NPC Мастера после загрузки снова стоит на месте")
	_check_eq((registry2.get_npc(gm_npc_id) as WorldNpc).cell(), Vector2i(0, 1), "NPC Мастера после загрузки на своей клетке")
	var squads2: Dictionary = snap2["squads"] as Dictionary
	_check_eq(((squads2["guard_patrol"] as Dictionary)["token_cell"]), ((saved_squads["guard_patrol"] as Dictionary)["token_cell"]), "токен guard_patrol после загрузки на той же клетке")
	_check_eq(int(((squads2["merchant_caravan"] as Dictionary)["steps"])), int(((saved_squads["merchant_caravan"] as Dictionary)["steps"])), "шаги токена merchant_caravan сохранены")
	_check(_all_claims_valid(snap2), "claims после загрузки корректны")
	_check_eq(int((snap2["scheduler"] as Dictionary)["l2_ticks"]), 0, "метрики планировщика после загрузки начинаются с нуля")
	# Новые id не пересекаются со старыми.
	var next_prop_res: Dictionary = registry2.spawn_prop("barrel", Vector2i(2, 1), true)
	_check_eq(str(next_prop_res["id"]), "prop:2", "после загрузки новый объект получает prop:2")
	var next_npc_res: Dictionary = registry2.spawn_npc("npc_guard", Vector2i(0, 2), true)
	_check_eq(str(next_npc_res["id"]), "npc:10", "после загрузки новый NPC получает npc:10")
	# Патрульный после загрузки возвращается в L2 и продолжает путь с сохранённого места.
	sim2.update_focus([GridMetrics.world_to_cell(guard_pos_saved)], true)
	var guard2: WorldNpc = registry2.get_npc("npc:1")
	_check(guard2 != null, "после загрузки стражник вернулся в L2")
	if guard2 != null:
		_check(guard2.position.is_equal_approx(guard_pos_saved), "вернувшийся стражник стоит на сохранённой позиции")
		_check_eq(guard2.patrol_index, guard_patrol_saved, "вернувшийся стражник сохранил индекс патруля")
		sim2.step(0.3, true)
		_check(not guard2.position.is_equal_approx(guard_pos_saved), "после загрузки патрульный продолжает движение")
	# Ошибки загрузки.
	_check(sim2.load_from_file("user://saves/_no_such_save_file.json") != "", "загрузка несуществующего файла — ошибка")
	_check(sim2.import_state({"version": 999}) != "", "неподдерживаемая версия сохранения — ошибка")


# --- 11. Команды Мастера save_world/load_world ---

func _test_gm_save_load_commands() -> void:
	var pair: Array = _new_sim(555)
	var sim: AlifeSimulation = pair[0] as AlifeSimulation
	var registry: WorldEntityRegistry = pair[1] as WorldEntityRegistry
	var roster: HeroRoster = _helper._make_roster(6100, {1: "medium_weapon"})
	var gm: GmService = GmService.new()
	gm.configure(registry, roster, sim)
	var save_res: Dictionary = gm.execute("save_world", {"slot": TEST_GM_SLOT}, null)
	_check(bool(save_res["ok"]), "GM-команда save_world выполнена")
	_check(FileAccess.file_exists(AlifeSimulation.slot_path(TEST_GM_SLOT)), "слот сохранения Мастера создан")
	_check(str(gm.gm_log.back()["text"]).contains("сохранил мир"), "save_world пишется в журнал Мастера")
	# Меняем состояние и загружаем — время и записи возвращаются.
	sim.clock.advance_minutes(300)
	sim.step(1.0, true)
	_check(sim.clock.time_text() != "08:00", "до загрузки время изменилось")
	var load_res: Dictionary = gm.execute("load_world", {"slot": TEST_GM_SLOT}, null)
	_check(bool(load_res["ok"]), "GM-команда load_world выполнена")
	_check_eq(_npc_record(sim, "npc:1")["name"], "Стражник перекрёстка", "после load_world запись стражника на месте")
	_check(sim.clock.time_text() == "08:00" or sim.clock.time_text() == "08:01", "после load_world время вернулось к сохранённому")
	_check(str(gm.gm_log.back()["text"]).contains("загрузил мир"), "load_world пишется в журнал Мастера")
	# Во время активного боя save/load запрещены.
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var encounter: Encounter = Encounter.new()
	encounter.turn_order_override = _helper._fixed_order(roster, def)
	encounter.start(def, roster, KnaveDice.new(1), {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	_check_eq(str(gm.execute("save_world", {"slot": TEST_GM_SLOT}, encounter)["error"]), "Нельзя сохранить мир во время активного боя", "save_world в бою запрещён")
	_check_eq(str(gm.execute("load_world", {"slot": TEST_GM_SLOT}, encounter)["error"]), "Нельзя загрузить мир во время активного боя", "load_world в бою запрещён")
	# Спавн NPC Мастера через сервис добавляет постоянную запись, удаление — убирает.
	var before_records: int = int((sim.get_snapshot()["counts"] as Dictionary)["records"])
	var spawn_res: Dictionary = gm.execute("spawn_npc", {"archetype_id": "npc_guard", "cell": Vector2i(1, 2)}, null)
	_check(bool(spawn_res["ok"]), "спавн NPC через GmService")
	_check_eq(int((sim.get_snapshot()["counts"] as Dictionary)["records"]), before_records + 1, "спавн NPC создал A-Life-запись")
	var spawned_id: String = "npc:9"
	_check(sim.has_npc_record(spawned_id), "запись заспавненного NPC доступна в A-Life")
	var remove_res: Dictionary = gm.execute("remove_entity", {"id": spawned_id}, null)
	_check(bool(remove_res["ok"]), "удаление NPC через GmService")
	_check(not sim.has_npc_record(spawned_id), "удаление NPC убрало A-Life-запись")
	_check(registry.get_npc(spawned_id) == null, "удаление NPC убрало его из реестра")


# --- 12. Матрица отношений ---

func _test_relationship_matrix() -> void:
	var participants: Dictionary = {
		"heroes": [
			{"id": "hero:1", "faction_id": "heroes"},
			{"id": "hero:2", "faction_id": "heroes"},
		],
		"enemies": [
			{"id": "enemy:0", "faction_id": "goblins"},
			{"id": "enemy:1", "faction_id": "goblins"},
		],
	}
	var guard: NpcData = ContentDB.get_npc("npc_guard")
	var merchant: NpcData = ContentDB.get_npc("npc_merchant")
	var villager: NpcData = ContentDB.get_npc("npc_villager")
	var goblin_scout: NpcData = ContentDB.get_npc("npc_goblin_scout")
	var guard_info: Dictionary = RelationshipMatrix.resolve_side(guard, {}, participants)
	_check_eq(str(guard_info["side"]), "heroes", "стражник встаёт на сторону героев")
	_check_eq(str(guard_info["reason"]), "faction", "стражник: причина — фракция")
	_check_eq(int((guard_info["faction"] as Dictionary)["heroes"]), 30, "стражник: фракция +30 к героям")
	_check_eq(int((guard_info["faction"] as Dictionary)["enemies"]), -90, "стражник: фракция -90 к гоблинам")
	var merchant_info: Dictionary = RelationshipMatrix.resolve_side(merchant, {}, participants)
	_check_eq(str(merchant_info["side"]), "neutral", "торговец (гильдия) нейтрален к сторонам боя")
	_check_eq(str(merchant_info["reason"]), "none", "торговец: причина — none (гильдия нейтральна)")
	var villager_info: Dictionary = RelationshipMatrix.resolve_side(villager, {}, participants)
	_check_eq(str(villager_info["side"]), "neutral", "селянин нейтрален")
	_check_eq(str(villager_info["reason"]), "none", "селянин: причина — none")
	var goblin_info: Dictionary = RelationshipMatrix.resolve_side(goblin_scout, {}, participants)
	_check_eq(str(goblin_info["side"]), "enemies", "гоблин-разведчик встаёт на сторону гоблинов")
	_check_eq(str(goblin_info["reason"]), "faction", "гоблин-разведчик: причина — фракция")
	_check_eq(int((goblin_info["faction"] as Dictionary)["enemies"]), 100, "своя фракция даёт +100")

	# 1) Личное отношение имеет наивысший приоритет и перекрывает фракцию и угрозу.
	var custom: NpcData = NpcData.new()
	custom.id = "npc_custom"
	custom.faction_id = "crossroads_guard"
	custom.personal_relations = {"faction:heroes": -30}
	var personal_info: Dictionary = RelationshipMatrix.resolve_side(custom, {"enemies": true}, participants)
	_check_eq(str(personal_info["reason"]), "personal", "личное отношение перекрывает угрозу и фракцию")
	_check_eq(str(personal_info["side"]), "enemies", "личная вражда к героям ведёт NPC к гоблинам")
	_check_eq(int((personal_info["personal"] as Dictionary)["heroes"]), -30, "личный счёт к героям = -30")
	# Личная симпатия к конкретному участнику: hero:1 +40, фракция стражи дала бы героев; проверим перекрытие фракции.
	var custom2: NpcData = NpcData.new()
	custom2.id = "npc_custom2"
	custom2.faction_id = "goblins"
	custom2.personal_relations = {"hero:2": 50}
	var personal2: Dictionary = RelationshipMatrix.resolve_side(custom2, {}, participants)
	_check_eq(str(personal2["side"]), "heroes", "личная симпатия к hero:2 ведёт NPC к героям даже при фракции гоблинов")
	_check_eq(str(personal2["reason"]), "personal", "причина — personal")
	# 2) Угроза перекрывает фракцию, если личных отношений нет.
	var threatened: NpcData = NpcData.new()
	threatened.id = "npc_threatened"
	threatened.faction_id = "crossroads_guard"
	var threat_info: Dictionary = RelationshipMatrix.resolve_side(threatened, {"heroes": true}, participants)
	_check_eq(str(threat_info["reason"]), "threat", "угроза от героев перекрывает дружественную фракцию")
	_check_eq(str(threat_info["side"]), "enemies", "атакованный героями NPC встаёт против них")
	var threat_info2: Dictionary = RelationshipMatrix.resolve_side(threatened, {"enemies": true}, participants)
	_check_eq(str(threat_info2["side"]), "heroes", "атакованный гоблинами NPC встаёт на сторону героев")
	_check_eq(str(threat_info2["reason"]), "threat", "причина — threat")
	var both_threats: Dictionary = RelationshipMatrix.resolve_side(villager, {"heroes": true, "enemies": true}, participants)
	_check_eq(str(both_threats["side"]), "neutral", "угроза с обеих сторон не даёт решения — нейтралитет")
	_check(bool((both_threats["threat"] as Dictionary)["heroes"]) and bool((both_threats["threat"] as Dictionary)["enemies"]), "обе угрозы отмечены в результате")
	# 3) Репутация — когда фракция нейтральна.
	var rep_npc: NpcData = NpcData.new()
	rep_npc.id = "npc_rep"
	rep_npc.faction_id = "villagers"
	rep_npc.reputation = {"faction:heroes": -20, "faction:goblins": 10}
	var rep_info: Dictionary = RelationshipMatrix.resolve_side(rep_npc, {}, participants)
	_check_eq(str(rep_info["reason"]), "reputation", "репутация решает при нейтральной фракции")
	_check_eq(str(rep_info["side"]), "enemies", "негативная репутация к героям ведёт к гоблинам")
	_check_eq(int((rep_info["reputation"] as Dictionary)["enemies"]), 10, "репутационный счёт к гоблинам = 10")
	# 4) Нейтральная фракция + нулевая репутация = нейтралитет.
	var neutral_rep: NpcData = NpcData.new()
	neutral_rep.id = "npc_neutral_rep"
	neutral_rep.faction_id = "villagers"
	neutral_rep.reputation = {"faction:heroes": 10, "faction:goblins": 10}
	var neutral_info: Dictionary = RelationshipMatrix.resolve_side(neutral_rep, {}, participants)
	_check_eq(str(neutral_info["side"]), "neutral", "равная репутация к сторонам — нейтралитет")
	_check_eq(str(neutral_info["reason"]), "none", "причина — none")
	# 4b) Каскад фракций: втянутые союзники-стражи не должны утягивать нейтральных поселенцев в бой.
	var with_allies: Dictionary = {
		"heroes": [
			{"id": "hero:1", "faction_id": "heroes", "core": true},
			{"id": "npc:1", "faction_id": "crossroads_guard", "core": false},
		],
		"enemies": [
			{"id": "enemy:0", "faction_id": "goblins", "core": true},
			{"id": "npc:8", "faction_id": "goblins", "core": false},
		],
	}
	var villager_cascade: Dictionary = RelationshipMatrix.resolve_side(villager, {}, with_allies)
	_check_eq(str(villager_cascade["side"]), "neutral", "союзный NPC-страж не утягивает нейтрального селянина в бой (нет каскада фракций)")
	var merchant_cascade: Dictionary = RelationshipMatrix.resolve_side(merchant, {}, with_allies)
	_check_eq(str(merchant_cascade["side"]), "neutral", "нейтральный торговец остаётся нейтральным при союзных NPC")
	var guard_still: Dictionary = RelationshipMatrix.resolve_side(guard, {}, with_allies)
	_check_eq(str(guard_still["side"]), "heroes", "стражник по-прежнему встаёт на сторону героев")
	# 5) Подписи причин.
	_check_eq(RelationshipMatrix.reason_label("personal"), "личное отношение", "подпись personal")
	_check_eq(RelationshipMatrix.reason_label("threat"), "прямая угроза", "подпись threat")
	_check_eq(RelationshipMatrix.reason_label("faction"), "фракция", "подпись faction")
	_check_eq(RelationshipMatrix.reason_label("reputation"), "репутация", "подпись reputation")
	_check_eq(RelationshipMatrix.reason_label("none"), "нейтралитет", "подпись none")
	_check_eq(participants["heroes"].size() + participants["enemies"].size(), 4, "в матрице 4 участника (2 героя + 2 гоблина)")


# --- 13. Encounter: NPC в бою ---

func _test_encounter_npc_join_and_ai() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var guard_npc: WorldNpc = WorldNpc.new()
	guard_npc.id = "npc:test_ally"
	guard_npc.archetype_id = "npc_guard"
	guard_npc.display_name = "Стражник-союзник"
	guard_npc.hd = 1
	guard_npc.hp = 5
	guard_npc.max_hp = 5
	guard_npc.armor_class = 13
	guard_npc.attack_bonus = 5
	guard_npc.damage_sides = 6
	guard_npc.morale = 8
	guard_npc.faction_id = "crossroads_guard"

	# Союзник героев: входит в очередь, ИИ бьёт ближайшего гоблина.
	var roster: HeroRoster = _helper._make_roster(6201, {1: "heavy_weapon"})
	var seed_hit: int = _helper._find_seed([_helper._step(20, 1, func(vals: Array) -> bool: return int(vals[0]) >= 12)])
	var enc: Encounter = Encounter.new()
	enc.turn_order_override = ["enemy:0", "enemy:1", "enemy:2", "hero:1"]
	var start_err: String = enc.start(def, roster, KnaveDice.new(seed_hit), {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	_check_eq(start_err, "", "бой для NPC-союзника начат")
	var join_res: Dictionary = enc.join_npc(guard_npc, Vector2i(0, -5), Combatant.TEAM_HEROES, {"side": "heroes", "reason": "faction"})
	_check(bool(join_res["ok"]), "join_npc: союзник входит в бой")
	var ally: Combatant = enc.get_combatant("npc:test_ally")
	_check(ally != null, "союзник есть среди бойцов")
	if ally == null:
		return
	_check(ally.is_npc(), "союзник имеет kind = npc")
	_check_eq(ally.team, "heroes", "союзник на стороне героев")
	_check_eq(ally.world_npc_id, "npc:test_ally", "world_npc_id заполнен")
	_check_eq(ally.faction_id, "crossroads_guard", "faction_id бойца заполнен")
	_check_eq(ally.side_reason, "faction", "side_reason = faction")
	_check_eq(ally.cell, Vector2i(0, -5), "союзник занял ближайшую свободную клетку (0, -5)")
	_check(enc.get_snapshot()["turn_order"].has("npc:test_ally"), "союзник вставлен в очередь ходов")
	_check(enc.get_snapshot()["turn_order"].find("npc:test_ally") == 1, "союзник в очереди сразу после активного enemy:0")
	var ally_snap: Dictionary = (enc.get_snapshot()["combatants"] as Dictionary)["npc:test_ally"] as Dictionary
	_check_eq(str(ally_snap["kind"]), "npc", "снапшот: kind = npc")
	_check_eq(str(ally_snap["team"]), "heroes", "снапшот: team = heroes")
	_check_eq(str(ally_snap["world_npc_id"]), "npc:test_ally", "снапшот: world_npc_id")
	_check_eq(str(ally_snap["side_reason"]), "faction", "снапшот: side_reason")
	_check_eq(bool(ally_snap["can_act"]), false, "NPC-союзник не может ходить по вводу героя (can_act = false)")
	# Повторный вход и неверная сторона отклоняются.
	_check(not bool(enc.join_npc(guard_npc, Vector2i(0, -5), Combatant.TEAM_HEROES)["ok"]), "повторный вход того же NPC отклонён")
	var events_before: int = 0
	for entry_variant: Variant in enc.get_snapshot()["log"] as Array:
		if str((entry_variant as Dictionary)["kind"]) == "join":
			events_before += 1
	_check_eq(events_before, 1, "в журнале боя одна запись join")
	var join_log: Dictionary = (enc.get_snapshot()["log"] as Array).back() as Dictionary
	_check(str(join_log["text"]).contains("Стражник-союзник") and str(join_log["text"]).contains("стороне героев") and str(join_log["text"]).contains("фракция"), "текст join называет NPC, сторону и причину")
	# ИИ союзника: ставим его первым в очередь (следом — герой), ускоряем темп до 0 и шагаем.
	enc.pacing_scale = 0.0
	_force_ai_turn(enc, ally.id)
	enc.step(0.01)
	var ally_attacks: Array[Dictionary] = []
	for roll_variant: Variant in enc.get_snapshot()["rolls"] as Array:
		var roll: Dictionary = roll_variant as Dictionary
		if str(roll["kind"]) == "attack" and str(roll["actor"]) == "npc:test_ally":
			ally_attacks.append(roll)
	_check_eq(ally_attacks.size(), 1, "ИИ союзника провёл одну атаку")
	if not ally_attacks.is_empty():
		_check(bool(ally_attacks[0]["success"]), "атака союзника d20≥12 +5 попала по гоблину (ЗЩ 13)")
		_check_eq(str((ally_attacks[0]["meta"] as Dictionary).get("target", "")), "enemy:0", "союзник атаковал ближайшего гоблина (вожака)")
		_check_eq(int(ally_attacks[0]["bonus"]), 5, "бонус атаки NPC взят из стат-блока")
	# Колбэк угрозы при уроне по NPC.
	var threat_calls: Array = []
	enc.npc_damaged_callback = func(npc_id: String, team: String) -> void: threat_calls.append([npc_id, team])
	var hero_c: Combatant = enc.get_combatant("hero:1")
	enc.call("_apply_damage", ally, 1, hero_c)
	_check_eq(threat_calls.size(), 1, "колбэк угрозы вызван при уроне по NPC")
	if not threat_calls.is_empty():
		_check_eq(threat_calls[0], ["npc:test_ally", "heroes"], "колбэк угрозы передал id NPC и команду атакующего")

	# Противник героев: NPC-гоблин входит на стороне противников и бьёт героя.
	var goblin_npc: WorldNpc = WorldNpc.new()
	goblin_npc.id = "npc:test_goblin"
	goblin_npc.archetype_id = "npc_goblin_scout"
	goblin_npc.display_name = "Гоблин-разведчик"
	goblin_npc.hd = 1
	goblin_npc.hp = 4
	goblin_npc.max_hp = 4
	goblin_npc.armor_class = 12
	goblin_npc.attack_bonus = 5
	goblin_npc.damage_sides = 6
	goblin_npc.morale = 7
	goblin_npc.faction_id = "goblins"
	var roster2: HeroRoster = _helper._make_roster(6202, {1: "heavy_weapon"})
	var seed_hit2: int = _helper._find_seed([_helper._step(20, 1, func(vals: Array) -> bool: return int(vals[0]) >= 12)])
	var enc2: Encounter = Encounter.new()
	enc2.turn_order_override = ["hero:1", "enemy:0", "enemy:1", "enemy:2"]
	_check_eq(enc2.start(def, roster2, KnaveDice.new(seed_hit2), {1: GridMetrics.cell_center(Vector2i(-2, 0))}), "", "бой для NPC-противника начат")
	var enemy_join: Dictionary = enc2.join_npc(goblin_npc, Vector2i(-1, 0), Combatant.TEAM_ENEMIES, {"side": "enemies", "reason": "threat"})
	_check(bool(enemy_join["ok"]), "join_npc: NPC-гоблин входит на стороне противников")
	var enemy_ally: Combatant = enc2.get_combatant("npc:test_goblin")
	_check(enemy_ally != null and enemy_ally.team == "enemies", "NPC-гоблин — на стороне противников")
	_check_eq(enc2.get_snapshot()["turn_order"].find("npc:test_goblin"), 1, "NPC-гоблин вставлен в очередь после активного героя")
	_check_eq(enemy_ally.cell, Vector2i(-1, 0), "NPC-гоблин встал на соседнюю с героем клетку")
	if enemy_ally != null:
		enc2.pacing_scale = 0.0
		_force_ai_turn(enc2, enemy_ally.id)
		enc2.step(0.01)
		var enemy_attacks: Array[Dictionary] = []
		for roll_variant: Variant in enc2.get_snapshot()["rolls"] as Array:
			var roll: Dictionary = roll_variant as Dictionary
			if str(roll["kind"]) == "attack" and str(roll["actor"]) == "npc:test_goblin":
				enemy_attacks.append(roll)
		_check_eq(enemy_attacks.size(), 1, "ИИ NPC-гоблина провёл одну атаку")
		if not enemy_attacks.is_empty():
			_check(bool(enemy_attacks[0]["success"]), "NPC-гоблин попал по герою (d20≥12 +5)")
			_check_eq(str((enemy_attacks[0]["meta"] as Dictionary).get("target", "")), "hero:1", "NPC-гоблин атаковал ближайшего героя")
		_check_eq(enc2.get_combatant("hero:1").hp < enc2.get_combatant("hero:1").max_hp, true, "герой получил урон от NPC-гоблина")
	# Без активного боя join_npc отклоняется.
	var finished: Encounter = Encounter.new()
	_check_eq(str(finished.join_npc(guard_npc, Vector2i.ZERO, Combatant.TEAM_HEROES)["error"]), "Сейчас нет активного боя", "join_npc вне боя отклонён")
	_check_eq(str(enc.join_npc(null, Vector2i.ZERO, Combatant.TEAM_HEROES)["error"]), "NPC не найден", "join_npc с null отклонён")
	_check_eq(str(enc.join_npc(guard_npc, Vector2i.ZERO, "monsters")["error"]), "Неизвестная сторона NPC: monsters", "join_npc с неизвестной стороной отклонён")
