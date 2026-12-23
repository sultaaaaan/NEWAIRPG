class_name SaveSmokeTest
extends RefCounted
## Юнит-тесты M1.7 (полное сохранение/загрузка среза): состояние KnaveDice, черновика и ростера
## героев (инвентари/экипировка), позиции MovementSimulation, состояние GmService, конверт SliceSave,
## legacy-файл M1.6, а также полный round-trip активного/завершённого Encounter (включая NPC-бойца)
## через JSON. Живой цикл save/load через NetSession — в tests/smoke_test.gd.
## Запускаются из tests/smoke_test.gd: SaveSmokeTest.new().run_all().

const TEST_DIR: String = "user://saves"
const TEST_LEGACY_PATH: String = "user://saves/_slice_smoke_legacy.json"
const TEST_BAD_PATH: String = "user://saves/_slice_smoke_bad.json"
const TEST_FULL_PATH: String = "user://saves/_slice_smoke_full.json"

var checks: int = 0
var failures: int = 0
var _helper: CombatSmokeTest = null


func run_all() -> Dictionary:
	_helper = CombatSmokeTest.new()
	_test_dice_state_roundtrip()
	_test_draft_and_roster_roundtrip()
	_test_movement_roundtrip()
	_test_gm_state_roundtrip()
	_test_envelope_legacy_and_errors()
	_test_encounter_roundtrip()
	_test_encounter_npc_combatant_roundtrip()
	_cleanup_temp_files()
	return {"checks": checks, "failures": failures}


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error("[save-smoke] FAIL: %s" % message)


func _check_eq(actual: Variant, expected: Variant, message: String) -> void:
	checks += 1
	if actual != expected:
		failures += 1
		push_error("[save-smoke] FAIL: %s (ожидалось: %s, получено: %s)" % [message, str(expected), str(actual)])


func _cleanup_temp_files() -> void:
	for path: String in [TEST_LEGACY_PATH, TEST_BAD_PATH, TEST_FULL_PATH]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Прогнать значение через JSON (как при записи/чтении файла сохранения).
static func _json_roundtrip(value: Variant) -> Variant:
	return JSON.parse_string(JSON.stringify(value, "", true, true))


func _players(peers: Array) -> Array:
	var participants: Array = []
	for index: int in range(peers.size()):
		participants.append({
			"peer_id": int(peers[index]),
			"role": "player",
			"slot": index + 1,
			"name": "Игрок %d" % int(peers[index]),
		})
	return participants


# --- 1. KnaveDice ---

func _test_dice_state_roundtrip() -> void:
	var dice: KnaveDice = KnaveDice.new(424242)
	dice.roll_dice(6, 1, "initiative", "peer:1", "Инициатива")
	dice.roll_check(3, 13, KnaveRules.MODE_ADVANTAGE, "attack", "peer:1", "Атака", 0, {"target": "enemy:0", "ability": "str"})
	dice.roll_dice(8, 2, "damage", "peer:1", "Урон")
	var exported: Dictionary = dice.export_state()
	var parsed: Variant = _json_roundtrip(exported)
	_check(parsed is Dictionary, "состояние KnaveDice проходит через JSON")
	if not (parsed is Dictionary):
		return
	var restored: KnaveDice = KnaveDice.new(1)
	restored.import_state(parsed as Dictionary)
	_check_eq(restored.initial_seed, 424242, "seed генератора восстановлен")
	_check_eq(restored.log_size(), dice.log_size(), "размер журнала бросков восстановлен")
	_check_eq(restored.get_log(), dice.get_log(), "журнал бросков восстановлен без потерь (целые поля, state_before)")
	# Следующие броски детерминированно продолжаются с того же места.
	var a: Dictionary = dice.roll_check(2, 12, KnaveRules.MODE_NORMAL, "stunt", "peer:1", "Трюк")
	var b: Dictionary = restored.roll_check(2, 12, KnaveRules.MODE_NORMAL, "stunt", "peer:1", "Трюк")
	_check_eq(int(a.get("total", 0)), int(b.get("total", 0)), "следующий бросок после загрузки совпадает")
	_check_eq(int(a.get("roll_id", 0)), int(b.get("roll_id", 0)), "roll_id продолжается после загрузки")
	_check_eq(int(a.get("state_before", 0)), int(b.get("state_before", 0)), "64-битное состояние RNG дошло через JSON точно")
	var third: KnaveDice = KnaveDice.new(1)
	third.import_state(_json_roundtrip(restored.export_state()) as Dictionary)
	_check_eq(third.get_log(), restored.get_log(), "повторный экспорт/импорт стабилен")
	_check_eq(third.roll_dice(6, 1), restored.roll_dice(6, 1), "повторный импорт сохраняет продолжение RNG")


# --- 2. Черновик и ростер героев ---

func _test_draft_and_roster_roundtrip() -> void:
	var participants: Array = _players([1, 2])
	participants.append({"peer_id": 9, "role": "gm", "slot": 0, "name": "Мастер"})
	var roster: HeroRoster = HeroRoster.new()
	roster.configure(participants, 777)
	# Игрок 1 — подтверждённый герой с изменёнными HP/опытом и качеством оружия.
	roster.select_weapon(1, "heavy_weapon")
	var draft1: HeroCreationDraft = roster.get_draft(1)
	var guard: int = 0
	while draft1.get_over_capacity() > 0 and guard < 60:
		guard += 1
		for choice_variant: Variant in draft1.get_gear_choices():
			var choice: Dictionary = choice_variant
			var key: String = str(choice.get("key", ""))
			if not key.is_empty() and not draft1.is_gear_discarded(key):
				roster.set_gear_discarded(1, key, true)
				break
	var confirm: Dictionary = roster.confirm_hero(1)
	_check(bool(confirm.get("ok", false)), "герой 1 подтверждён")
	var hero1: KnaveHero = roster.get_hero(1)
	hero1.hp = 3
	hero1.xp = 120
	hero1.level = 2
	var weapon_uid: int = 0
	for entry: InventoryEntry in hero1.inventory.get_entries():
		if entry.item != null and entry.item.id == "heavy_weapon":
			weapon_uid = entry.uid
			break
	_check(weapon_uid > 0, "у героя 1 есть тяжёлое оружие")
	if weapon_uid > 0:
		hero1.inventory.damage_quality(weapon_uid, 1)
	# Игрок 2 — незавершённый черновик с выбором оружия и выброшенным снаряжением.
	roster.select_weapon(2, "light_weapon")
	var draft2: HeroCreationDraft = roster.get_draft(2)
	var discarded_key: String = ""
	for choice_variant: Variant in draft2.get_gear_choices():
		var choice: Dictionary = choice_variant
		if not str(choice.get("key", "")).is_empty():
			discarded_key = str(choice.get("key", ""))
			break
	if not discarded_key.is_empty():
		roster.set_gear_discarded(2, discarded_key, true)
	var saved_state: Dictionary = _json_roundtrip(roster.export_state()) as Dictionary
	var expected_hero: Dictionary = hero1.to_dict()
	# Импорт в новую сессию: игроки 1, 2 на месте, новый игрок 3 получает свежий черновик.
	var restored: HeroRoster = HeroRoster.new()
	var import_participants: Array = _players([1, 2, 3])
	import_participants.append({"peer_id": 9, "role": "gm", "slot": 0, "name": "Мастер"})
	var error: String = restored.import_state(saved_state, import_participants, 5)
	_check_eq(error, "", "ростер импортируется без ошибки")
	_check(restored.has_hero(1), "подтверждённый герой восстановлен как герой")
	_check(restored.has_draft(2) and not restored.has_hero(2), "незавершённый черновик остался черновиком")
	_check(restored.has_draft(3) and not restored.has_hero(3), "новый игрок получил свежий черновик")
	var restored_hero: KnaveHero = restored.get_hero(1)
	_check(restored_hero != null, "герой 1 доступен после импорта")
	if restored_hero != null:
		var restored_dict: Dictionary = restored_hero.to_dict()
		_check_eq(int(restored_dict["hp"]), 3, "HP героя восстановлен")
		_check_eq(int(restored_dict["xp"]), 120, "XP героя восстановлен")
		_check_eq(int(restored_dict["level"]), 2, "уровень героя восстановлен")
		_check_eq(restored_dict["abilities"], expected_hero["abilities"], "характеристики героя восстановлены")
		_check_eq(restored_dict["inventory"], expected_hero["inventory"], "инвентарь героя восстановлен (uid, качество, экипировка)")
		_check_eq(int(restored_dict["armor_class"]), int(expected_hero["armor_class"]), "защита брони героя восстановлена")
	var restored_draft2: HeroCreationDraft = restored.get_draft(2)
	if restored_draft2 != null:
		_check_eq(restored_draft2.weapon_item_id, "light_weapon", "выбранное оружие черновика восстановлено")
		if not discarded_key.is_empty():
			_check(restored_draft2.is_gear_discarded(discarded_key), "выброшенное снаряжение черновика восстановлено")
		_check_eq(restored_draft2.get_gear_choices().size(), draft2.get_gear_choices().size(), "таблица снаряжения черновика восстановлена")
	else:
		_check(false, "черновик игрока 2 доступен после импорта")
	# RNG ростера продолжается детерминированно.
	var roll_a: Array = roster.get_dice().roll_dice(6, 1, "dice", "test", "Проверка RNG")
	var roll_b: Array = restored.get_dice().roll_dice(6, 1, "dice", "test", "Проверка RNG")
	_check_eq(roll_b, roll_a, "RNG ростера продолжается с сохранённого состояния")
	# Отсутствующий игрок отбрасывается, его герой не попадает в партию.
	var smaller: HeroRoster = HeroRoster.new()
	_check_eq(smaller.import_state(saved_state, _players([1]), 5), "", "импорт ростера с подмножеством игроков")
	_check(smaller.has_hero(1) and not smaller.has_hero(2) and not smaller.has_draft(2), "герой отсутствующего игрока отброшен")
	_check_eq(smaller.get_snapshot()["drafts"], {}, "для отсутствующего игрока черновик не создаётся")
	# Повреждённый инвентарь — ошибка, ростер не меняется.
	var broken: Dictionary = (saved_state as Dictionary).duplicate(true)
	var broken_heroes: Array = broken["heroes"] as Array
	var broken_hero: Dictionary = broken_heroes[0] as Dictionary
	var broken_inventory: Dictionary = broken_hero["inventory"] as Dictionary
	var broken_entries: Array = broken_inventory["entries"] as Array
	(broken_entries[0] as Dictionary)["item_id"] = "no_such_item_xyz"
	var target: HeroRoster = HeroRoster.new()
	target.configure(_players([1]), 11)
	var before: Dictionary = target.get_snapshot()
	var broken_error: String = target.import_state(broken, _players([1]), 5)
	_check(not broken_error.is_empty(), "повреждённый предмет в инвентаре — ошибка импорта")
	_check_eq(target.get_snapshot(), before, "при ошибке импорта ростер не изменился")
	# Пустые данные (legacy-сейв без героев) — свежие черновики для всех игроков.
	var fresh: HeroRoster = HeroRoster.new()
	_check_eq(fresh.import_state({}, _players([1, 2]), 99), "", "импорт ростера из пустых данных")
	_check(fresh.has_draft(1) and fresh.has_draft(2) and not fresh.has_hero(1), "из пустых данных создаются черновики")


# --- 3. Позиции героев ---

func _test_movement_roundtrip() -> void:
	var sim: MovementSimulation = MovementSimulation.new()
	sim.configure(_players([1, 2]))
	sim.place_hero(1, Vector3(3.2, 0.0, -4.1), 1.25)
	sim.place_hero(2, Vector3(-5.0, 0.0, 2.5), -0.5)
	sim.set_input(1, 17, Vector2(1.0, 0.0))
	var saved: Dictionary = _json_roundtrip({"movement": sim.export_state()}) as Dictionary
	var restored: MovementSimulation = MovementSimulation.new()
	var participants: Array = _players([1, 2, 3])
	participants.append({"peer_id": 9, "role": "gm", "slot": 0, "name": "Мастер"})
	restored.import_state(saved["movement"] as Dictionary, participants)
	var state1: HeroMotionState = restored.get_hero_state(1)
	var state2: HeroMotionState = restored.get_hero_state(2)
	var state3: HeroMotionState = restored.get_hero_state(3)
	_check(state1 != null and state1.position.is_equal_approx(Vector3(3.2, 0.0, -4.1)), "позиция героя 1 восстановлена")
	_check(state1 != null and is_equal_approx(state1.yaw, 1.25), "поворот героя 1 восстановлен")
	_check(state2 != null and state2.position.is_equal_approx(Vector3(-5.0, 0.0, 2.5)), "позиция героя 2 восстановлена")
	_check(restored.get_hero_state(9) == null, "GM не получает героя движения")
	_check(state3 != null and state3.position.is_equal_approx(HeroSpawnLayout.initial_state(3).position), "новый игрок 3 стоит на точке спавна своего слота")
	_check_eq(restored.get_ack_seq(1), 0, "ack после загрузки сброшен (ввод клиента снова принимается)")
	_check(restored.set_input(1, 1, Vector2(0.0, 1.0)), "после загрузки принимается ввод с малым seq")
	_check(not restored.set_input(2, 0, Vector2(0.0, 1.0)), "нулевой seq по-прежнему отклоняется")


# --- 4. Состояние Мастера ---

func _test_gm_state_roundtrip() -> void:
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	var sim: AlifeSimulation = AlifeSimulation.new()
	sim.configure(registry, null, 321)
	var roster: HeroRoster = _helper._make_roster(55, {1: "medium_weapon"})
	var gm: GmService = GmService.new()
	gm.configure(registry, roster, sim)
	gm.execute("pause", {"paused": true}, null)
	gm.execute("message", {"text": "Проверка сохранения"}, null)
	gm.execute("arbiter_reaction", {}, null)
	var saved: Dictionary = _json_roundtrip({"gm": gm.export_state()}) as Dictionary
	var restored: GmService = GmService.new()
	restored.configure(registry, roster, sim)
	restored.import_state(saved["gm"] as Dictionary)
	_check_eq(restored.paused, true, "пауза Мастера восстановлена")
	_check_eq(restored.gm_log.size(), gm.gm_log.size(), "журнал действий Мастера восстановлен")
	_check_eq(restored.gm_log.back()["text"], gm.gm_log.back()["text"], "последняя запись журнала Мастера совпадает")
	_check_eq(str(restored.last_reaction.get("label", "")), str(gm.last_reaction.get("label", "")), "реакция NPC восстановлена")
	_check_eq(restored.autosave_enabled, true, "автосохранение включено по умолчанию и восстановлено")
	restored.execute("message", {"text": "После загрузки"}, null)
	_check(int(restored.gm_log.back()["seq"]) > int(gm.gm_log.back()["seq"]), "счётчик журнала Мастера продолжается")
	# M1.7+: переключатель автосохранения Мастером и его сохранение в срезе.
	var toggle_off: Dictionary = restored.execute("set_autosave", {"enabled": false}, null)
	_check(bool(toggle_off.get("ok", false)), "GM-команда set_autosave выполнена")
	_check_eq(restored.autosave_enabled, false, "автосохранение выключено командой Мастера")
	_check(str(restored.gm_log.back()["text"]).contains("выключил автосохранение"), "переключение автосохранения пишется в журнал Мастера")
	var disabled_state: Dictionary = _json_roundtrip(restored.export_state()) as Dictionary
	var third_gm: GmService = GmService.new()
	third_gm.configure(registry, roster, sim)
	third_gm.import_state(disabled_state)
	_check_eq(third_gm.autosave_enabled, false, "выключенное автосохранение сохраняется и восстанавливается")
	third_gm.execute("set_autosave", {"enabled": true}, null)
	_check_eq(third_gm.autosave_enabled, true, "автосохранение снова включается командой Мастера")


# --- 5. Конверт SliceSave, legacy и ошибки ---

func _test_envelope_legacy_and_errors() -> void:
	_cleanup_temp_files()
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	var sim: AlifeSimulation = AlifeSimulation.new()
	sim.configure(registry, null, 777)
	var spawn: Dictionary = registry.spawn_prop("crate", Vector2i(1, 2), true)
	_check(bool(spawn.get("ok", false)), "ящик создан для legacy-сейва")
	sim.clock.advance_minutes(45)
	var legacy_error: String = sim.save_to_file(TEST_LEGACY_PATH)
	_check_eq(legacy_error, "", "legacy-файл M1.6 записан")
	var read: Dictionary = SliceSave.read_file(TEST_LEGACY_PATH)
	_check_eq(str(read.get("error", "")), "", "legacy-файл M1.6 читается SliceSave")
	var data: Dictionary = read.get("data", {}) as Dictionary
	var meta: Dictionary = data.get("meta", {}) as Dictionary
	_check_eq(bool(meta.get("legacy", false)), true, "legacy-файл помечен как legacy")
	_check_eq(str(meta.get("world_id", "")), "crossroads", "legacy-файл: мир из region_id")
	var alife_data: Dictionary = data.get("alife", {}) as Dictionary
	_check_eq(int(alife_data.get("version", 0)), AlifeSimulation.SAVE_VERSION, "секция A-Life сохраняет свою версию")
	var registry2: WorldEntityRegistry = WorldEntityRegistry.new()
	var sim2: AlifeSimulation = AlifeSimulation.new()
	sim2.configure(registry2, null, 1)
	_check_eq(sim2.import_state(alife_data), "", "A-Life-секция legacy-файла импортируется")
	_check_eq(sim2.clock.time_text(), sim.clock.time_text(), "время из legacy-сейва восстановлено")
	_check(registry2.get_prop("prop:1") != null, "объект Мастера из legacy-сейва восстановлен")
	_check_eq((data.get("roster", {}) as Dictionary), {}, "legacy-сейв: секция ростера пуста")
	_check_eq((data.get("encounter", {}) as Dictionary), {}, "legacy-сейв: боя нет")
	# Ошибки чтения/формата.
	_check(SliceSave.normalize({"format": SliceSave.FORMAT, "version": 999}).get("error", "") != "", "неподдерживаемая версия конверта — ошибка")
	_check(SliceSave.normalize({"version": 77}).get("error", "") != "", "неизвестный формат — ошибка")
	_check(SliceSave.read_file("user://saves/_no_such_slice_file.json").get("error", "") != "", "отсутствующий файл — ошибка")
	var bad_file: FileAccess = FileAccess.open(TEST_BAD_PATH, FileAccess.WRITE)
	bad_file.store_string("{not a json")
	bad_file.close()
	_check(SliceSave.read_file(TEST_BAD_PATH).get("error", "") != "", "битый JSON — ошибка")
	# Полный конверт пишется и читается файлом.
	var envelope: Dictionary = SliceSave.make_envelope(
		{"world_id": "crossroads", "world_seed": 777, "saved_at": 1.0, "trigger_consumed": true},
		sim.export_state(), {"order": [], "drafts": [], "heroes": [], "dice": {}},
		sim_registry_dummy_movement(), {"status": "idle"}, {"paused": true}
	)
	_check_eq(SliceSave.write_file(TEST_FULL_PATH, envelope), "", "конверт записан в файл")
	var full_read: Dictionary = SliceSave.read_file(TEST_FULL_PATH)
	_check_eq(str(full_read.get("error", "")), "", "конверт прочитан из файла")
	var full_data: Dictionary = full_read.get("data", {}) as Dictionary
	_check_eq(bool((full_data.get("meta", {}) as Dictionary).get("trigger_consumed", false)), true, "meta.trigger_consumed сохранён")
	_check_eq(bool((full_data.get("gm", {}) as Dictionary).get("paused", false)), true, "секция gm сохранена")
	_check_eq(SliceSave.slot_path("quick"), AlifeSimulation.slot_path("quick"), "путь слота совпадает с M1.6 (user://saves/quick.json)")


func sim_registry_dummy_movement() -> Dictionary:
	var movement: MovementSimulation = MovementSimulation.new()
	movement.configure(_players([1]))
	movement.place_hero(1, Vector3(1.5, 0.0, -2.5), 0.3)
	return movement.export_state()


# --- 6. Encounter: активный и завершённый бой через JSON ---

func _test_encounter_roundtrip() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	_check(def != null, "встреча goblin_patrol доступна")
	if def == null:
		return
	var participants: Array = _players([1, 2])
	var roster: HeroRoster = _helper._make_roster(6100, {1: "medium_weapon", 2: "long_bow"})
	for hero: KnaveHero in roster.get_heroes():
		hero.max_hp = 30
		hero.hp = 30
	var positions: Dictionary = {1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(-4, 0))}
	var encounter: Encounter = Encounter.new()
	encounter.turn_order_override = _helper._fixed_order(roster, def)
	_check_eq(encounter.start(def, roster, roster.get_dice(), positions), "", "бой для round-trip стартовал")
	_check_eq(encounter.get_active_combatant().id, "hero:1", "первым ходит герой 1 (фиксированный порядок)")
	# Реальные действия: движение, смена экипировки, второе перемещение, конец ходов до хода противника.
	_check_eq(encounter.request_move(1, Vector2i(-1, 0)), "", "герой 1 переместился")
	_check_eq(encounter.request_end_turn(1), "", "ход передан герою 2")
	_check_eq(encounter.get_active_combatant().id, "hero:2", "активен герой 2")
	_check_eq(encounter.request_second_move(2), "", "герой 2 взял второе перемещение")
	_check_eq(encounter.request_end_turn(2), "", "ход передан противнику")
	var active_before: String = encounter.get_active_combatant().id if encounter.get_active_combatant() != null else ""
	_check(active_before.begins_with("enemy:"), "активен противник (реальное время)")
	encounter.gm_grant_arbiter("enemy:0", "disadvantage", "A")
	# Продвигаем машину состояний противника на чуть-чуть (think-пауза ещё идёт).
	encounter.step(0.05)
	# Точечные состояния для проверки сериализации всех полей.
	var hero1_c: Combatant = encounter.get_hero_combatant(1)
	var enemy0: Combatant = encounter.get_combatant("enemy:0")
	hero1_c.hp = 17
	(roster.get_hero(1) as KnaveHero).hp = 17
	hero1_c.ward_bonus = 2
	hero1_c.hasted = true
	hero1_c.prone = true
	hero1_c.arbiter_mode = KnaveRules.MODE_ADVANTAGE
	hero1_c.arbiter_combo = true
	enemy0.hp = 3
	enemy0.base_armor_class = 11
	enemy0.armor_quality = 1
	enemy0.weapon_quality = 2
	enemy0.asleep = true
	enemy0.disarmed = true
	enemy0.morale_half_checked = true
	enemy0.spell_used_uids.append(77)
	encounter.set("_morale_half_triggered", true)
	encounter.set("_leader_death_checked", true)
	encounter.set("pacing_scale", 0.25)
	var snapshot_before: Dictionary = encounter.get_snapshot()
	var json_state: Dictionary = _json_roundtrip(encounter.export_state()) as Dictionary
	_check(json_state.has("combatants") and (json_state["combatants"] as Array).size() == 5, "в сохранении боя 5 участников")
	# Ростер — из того же сохранения (герои с HP 17 у героя 1).
	var json_roster: Dictionary = _json_roundtrip(roster.export_state()) as Dictionary
	var roster2: HeroRoster = HeroRoster.new()
	_check_eq(roster2.import_state(json_roster, participants, 1), "", "ростер для загрузки боя импортирован")
	var encounter2: Encounter = Encounter.new()
	var import_error: String = encounter2.import_state(json_state, roster2, roster2.get_dice())
	_check_eq(import_error, "", "активный бой импортирован без ошибки")
	var snapshot_after: Dictionary = encounter2.get_snapshot()
	# Сравниваем все значимые поля снапшота (кроме вычисляемого reachable у активного героя — он тоже должен совпасть).
	for key: String in [
		"status", "outcome", "encounter_id", "display_name", "round", "initiative_roll", "active_side",
		"active_combatant_id", "turn_order", "blocked_cells", "aura_cells", "order", "combatants", "log", "log_total", "rolls"
	]:
		_check_eq(snapshot_after.get(key), snapshot_before.get(key), "после загрузки совпадает поле снапшота боя: %s" % key)
	_check(is_equal_approx(float(snapshot_after.get("turn_time_left", -1.0)), float(snapshot_before.get("turn_time_left", -2.0))), "таймер хода восстановлен")
	_check(is_equal_approx(float(encounter2.get("_enemy_timer")), float(encounter.get("_enemy_timer"))), "таймер фазы противника восстановлен")
	_check_eq(str(encounter2.get("_enemy_phase")), str(encounter.get("_enemy_phase")), "фаза хода противника восстановлена")
	_check_eq(str(encounter2.get("_enemy_target_id")), str(encounter.get("_enemy_target_id")), "цель противника восстановлена")
	_check_eq(encounter2.get("_enemy_move_path"), encounter.get("_enemy_move_path"), "маршрут противника восстановлен")
	_check(is_equal_approx(encounter2.pacing_scale, 0.25), "pacing_scale восстановлен")
	_check_eq(bool(encounter2.get("_morale_half_triggered")), true, "флаг морали «половина отряда» восстановлен")
	_check_eq(bool(encounter2.get("_leader_death_checked")), true, "флаг «лидер погиб» восстановлен")
	var restored_enemy: Combatant = encounter2.get_combatant("enemy:0")
	_check(restored_enemy != null and restored_enemy.asleep and restored_enemy.disarmed, "состояния сна/обезоруживания противника восстановлены")
	_check(restored_enemy != null and restored_enemy.hp == 3 and restored_enemy.base_armor_class == 11, "HP и защита брони противника восстановлены")
	_check(restored_enemy != null and restored_enemy.spell_used_uids.has(77), "использованные книги бойца восстановлены")
	var restored_hero1: Combatant = encounter2.get_hero_combatant(1)
	_check(restored_hero1 != null and restored_hero1.hp == 17 and restored_hero1.ward_bonus == 2, "HP и «Оберег» героя восстановлены")
	_check(restored_hero1 != null and restored_hero1.arbiter_mode == KnaveRules.MODE_ADVANTAGE and restored_hero1.arbiter_combo, "арбитражные эффекты героя восстановлены")
	# Восстановленный бой продолжает жить: шаг приближает удар противника, а ход героя 2 завершён.
	encounter2.step(0.05)
	_check_eq(str(encounter2.status_key()), "active", "восстановленный бой остаётся активным")
	# Завершённый бой тоже сохраняется/восстанавливается.
	for c_variant: Variant in encounter.get_combatants():
		var c_entry: Combatant = c_variant as Combatant
		if c_entry.team == Combatant.TEAM_ENEMIES:
			c_entry.hp = -1
			c_entry.alive = false
			c_entry.conscious = false
	encounter.call("_check_end_conditions")
	_check_eq(encounter.status_key(), "ended", "бой завершён после обнуления противников")
	_check_eq(encounter.outcome, Encounter.OUTCOME_VICTORY, "исход боя — победа героев")
	var ended_state: Dictionary = _json_roundtrip(encounter.export_state()) as Dictionary
	var ended_encounter: Encounter = Encounter.new()
	_check_eq(ended_encounter.import_state(ended_state, roster, roster.get_dice()), "", "завершённый бой импортирован")
	_check_eq(ended_encounter.status_key(), "ended", "статус завершённого боя восстановлен")
	_check_eq(ended_encounter.outcome, Encounter.OUTCOME_VICTORY, "исход завершённого боя восстановлен")
	_check_eq(ended_encounter.get_snapshot()["log"], encounter.get_snapshot()["log"], "журнал завершённого боя восстановлен")
	# Ошибки импорта.
	var bad_state: Dictionary = json_state.duplicate(true)
	(bad_state["combatants"] as Array).pop_back()
	(bad_state["order"] as Array).append("enemy:99")
	var bad_encounter: Encounter = Encounter.new()
	_check(bad_encounter.import_state(bad_state, roster2, roster2.get_dice()) != "", "повреждённый порядок боя — ошибка импорта")
	# Другой состав участников: герой, которого нет в текущей партии, помечается сбежавшим,
	# бой продолжается с оставшимся героем (как при отключении игрока).
	var roster_absent: HeroRoster = HeroRoster.new()
	_check_eq(roster_absent.import_state(json_roster, _players([1]), 1), "", "ростер без игрока 2 импортирован")
	var missing_encounter: Encounter = Encounter.new()
	_check_eq(missing_encounter.import_state(json_state, roster_absent, roster_absent.get_dice()), "", "бой с героем не из партии импортируется")
	_check_eq(missing_encounter.status_key(), "active", "бой продолжается, пока в строю есть герой из партии")
	var absent_hero: Combatant = missing_encounter.get_combatant("hero:2")
	_check(absent_hero != null and absent_hero.fled and absent_hero.finished, "отсутствующий герой помечен сбежавшим")
	_check(absent_hero != null and not (missing_encounter.get_combatant("hero:1") as Combatant).fled, "герой из текущей партии остался в бою")
	# Если в бою не осталось ни одного героя из партии — загрузка даёт поражение, а не ошибку.
	var single_roster: HeroRoster = _helper._make_roster(6101, {2: "long_bow"})
	var single_encounter: Encounter = Encounter.new()
	single_encounter.turn_order_override = _helper._fixed_order(single_roster, def)
	_check_eq(single_encounter.start(def, single_roster, single_roster.get_dice(), {2: GridMetrics.cell_center(Vector2i(-3, 0))}), "", "бой одного героя (peer 2) стартовал")
	var single_state: Dictionary = _json_roundtrip(single_encounter.export_state()) as Dictionary
	var other_roster: HeroRoster = HeroRoster.new()
	_check_eq(other_roster.import_state(_json_roundtrip(single_roster.export_state()) as Dictionary, _players([1]), 1), "", "ростер с другим игроком импортирован")
	_check_eq(other_roster.get_heroes().size(), 0, "герой отсутствующего игрока не попал в новый ростер")
	var orphan_encounter: Encounter = Encounter.new()
	_check_eq(orphan_encounter.import_state(single_state, other_roster, other_roster.get_dice()), "", "бой без героев из партии импортируется без ошибки")
	_check_eq(orphan_encounter.status_key(), "ended", "без героев из партии бой завершается")
	_check_eq(orphan_encounter.outcome, Encounter.OUTCOME_DEFEAT, "исход — поражение героев")


# --- 7. NPC-боец в Encounter ---

func _test_encounter_npc_combatant_roundtrip() -> void:
	var registry: WorldEntityRegistry = WorldEntityRegistry.new()
	var sim: AlifeSimulation = AlifeSimulation.new()
	sim.configure(registry, null, 4242)
	var npc: WorldNpc = registry.get_npc("npc:1")
	_check(npc != null, "NPC npc:1 материализован для боя")
	if npc == null:
		return
	npc.hp = 4
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var roster: HeroRoster = _helper._make_roster(7300, {1: "medium_weapon"})
	var encounter: Encounter = Encounter.new()
	encounter.turn_order_override = _helper._fixed_order(roster, def)
	_check_eq(encounter.start(def, roster, roster.get_dice(), {1: GridMetrics.cell_center(Vector2i(-2, 0))}), "", "бой с NPC стартовал")
	# Ставим NPC в очередь (как при втягивании в ауру), освобождаем claim в A-Life.
	var side_info: Dictionary = {"side": "heroes", "reason": "faction", "heroes": 50, "enemies": -90}
	var join_res: Dictionary = encounter.join_npc(npc, npc.cell(), Combatant.TEAM_HEROES, side_info)
	_check(bool(join_res.get("ok", false)), "союзный NPC вступил в бой")
	sim.on_npc_joined_combat(npc.id, Combatant.TEAM_HEROES, side_info)
	var saved: Dictionary = _json_roundtrip(encounter.export_state()) as Dictionary
	var roster2: HeroRoster = HeroRoster.new()
	_check_eq(roster2.import_state(_json_roundtrip(roster.export_state()) as Dictionary, _players([1]), 1), "", "ростер NPC-боя импортирован")
	var restored: Encounter = Encounter.new()
	_check_eq(restored.import_state(saved, roster2, roster2.get_dice()), "", "бой с NPC-бойцом импортирован")
	var npc_c: Combatant = restored.get_combatant(npc.id)
	_check(npc_c != null and npc_c.is_npc(), "NPC-боец восстановлен в бою")
	if npc_c != null:
		_check_eq(npc_c.team, Combatant.TEAM_HEROES, "сторона NPC-бойца восстановлена")
		_check_eq(npc_c.world_npc_id, npc.id, "world_npc_id NPC-бойца восстановлен")
		_check_eq(npc_c.side_reason, "faction", "причина стороны NPC-бойца восстановлена")
		_check_eq(int(npc_c.side_detail.get("heroes", 0)), 50, "детали стороны NPC-бойца восстановлены")
		_check_eq(npc_c.hp, 4, "HP NPC-бойца восстановлен")
	# После загрузки A-Life: запись снова помечается «в бою» без дублирующего события.
	var registry2: WorldEntityRegistry = WorldEntityRegistry.new()
	var sim2: AlifeSimulation = AlifeSimulation.new()
	sim2.configure(registry2, null, 1)
	_check_eq(sim2.import_state(_json_roundtrip(sim.export_state()) as Dictionary), "", "A-Life перед восстановлением NPC-боя импортирован")
	_check_eq(bool(sim2.get_record(npc.id).get("in_combat", false)), false, "после импорта A-Life NPC ещё не в бою")
	sim2.restore_npc_in_combat(npc.id, Combatant.TEAM_HEROES, side_info)
	_check_eq(bool(sim2.get_record(npc.id).get("in_combat", false)), true, "restore_npc_in_combat возвращает NPC в бой")
	var npc2: WorldNpc = registry2.get_npc(npc.id)
	_check(npc2 != null and npc2.in_combat and npc2.activity == "combat", "материализованный NPC снова в занятии «бой»")
