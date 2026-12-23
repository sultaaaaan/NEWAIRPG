extends Node
## Headless smoke-тесты M0 + M1.1 + M1.2 + M1.3 + M1.4 (бой v0). Запуск:
##   godot --headless --path . res://tests/smoke_test.tscn
## Сцена сама завершает процесс с кодом 0 (успех) или 1 (провал).
## Юнит-тесты боя (сетка, Encounter, трюки, заклинания, мораль, ИИ) — в tests/combat_smoke_test.gd.


var _checks: int = 0
var _failures: int = 0
var _role_signal_value: StringName = &""
var _inventory_signal_count: int = 0
var _net_state_events: int = 0
var _net_started_events: int = 0
var _net_last_started: Dictionary = {}
var _net_ended_events: int = 0
var _net_last_ended: Dictionary = {}
var _net_error_events: int = 0
var _net_last_error: String = ""
var _net_world_events: int = 0
var _net_last_world: Dictionary = {}
var _net_hero_roster_events: int = 0
var _net_last_hero_roster: Dictionary = {}
var _net_encounter_events: int = 0
var _net_last_encounter: Dictionary = {}
var _bus_encounter_started: int = 0
var _bus_encounter_ended: int = 0
var _bus_last_outcome: StringName = &""
var _bus_pause_events: int = 0
var _bus_paused: bool = false


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_game_role()
	_test_grid_metrics()
	_test_content_db()
	_test_knave_rules()
	_test_knave_dice()
	_test_knave_content()
	_test_hero_inventory()
	_test_hero_creation()
	_test_hero_roster()
	_test_combat_suite()
	_test_gm_suite()
	_test_alife_suite()
	_test_save_suite()
	_test_project_settings()
	_test_event_bus_and_app()
	_test_session_service()
	_test_movement_simulation()
	_test_motion_reconciliation()
	await _test_net_session_local()
	await _test_net_session_combat()
	await _test_slice_save_load_session()
	await _test_camera_rig()
	_report_and_quit()


## Юнит-тесты боя v0 (M1.4) вынесены в CombatSmokeTest; результаты суммируются с общим счётчиком.
func _test_combat_suite() -> void:
	var suite: CombatSmokeTest = CombatSmokeTest.new()
	var result: Dictionary = suite.run_all()
	_checks += int(result.get("checks", 0))
	_failures += int(result.get("failures", 0))


## Юнит-тесты GM-консоли v0 (M1.5): NPC/объекты мира, вселение, пауза, арбитраж Knave, журнал — в GmSmokeTest.
func _test_gm_suite() -> void:
	var suite: GmSmokeTest = GmSmokeTest.new()
	var result: Dictionary = suite.run_all()
	_checks += int(result.get("checks", 0))
	_failures += int(result.get("failures", 0))


## Юнит-тесты A-Life seed v0 (M1.6): регион, часы, планировщик, расписания, smart objects,
## L2↔L1, сейв/загрузка, матрица отношений и NPC в бою — в AlifeSmokeTest.
func _test_alife_suite() -> void:
	var suite: AlifeSmokeTest = AlifeSmokeTest.new()
	var result: Dictionary = suite.run_all()
	_checks += int(result.get("checks", 0))
	_failures += int(result.get("failures", 0))


## Юнит-тесты полного сохранения/загрузки среза (M1.7) — в SaveSmokeTest.
func _test_save_suite() -> void:
	var suite: SaveSmokeTest = SaveSmokeTest.new()
	var result: Dictionary = suite.run_all()
	_checks += int(result.get("checks", 0))
	_failures += int(result.get("failures", 0))


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("[smoke] FAIL: %s" % message)


func _check_eq(actual: Variant, expected: Variant, message: String) -> void:
	_checks += 1
	if actual != expected:
		_failures += 1
		push_error("[smoke] FAIL: %s (ожидалось: %s, получено: %s)" % [message, str(expected), str(actual)])


func _test_game_role() -> void:
	_check_eq(GameRole.kind_from_cli_args(PackedStringArray()), GameRole.Kind.PLAYER, "роль по умолчанию — игрок")
	_check_eq(GameRole.kind_from_cli_args(PackedStringArray(["--role=gm"])), GameRole.Kind.GM, "--role=gm")
	_check_eq(GameRole.kind_from_cli_args(PackedStringArray(["--role=observer"])), GameRole.Kind.OBSERVER, "--role=observer")
	_check_eq(GameRole.kind_from_cli_args(PackedStringArray(["--role=server"])), GameRole.Kind.SERVER, "--role=server")
	_check_eq(GameRole.kind_from_cli_args(PackedStringArray(["--server"])), GameRole.Kind.SERVER, "--server")
	_check_eq(GameRole.key_from_kind(GameRole.Kind.GM), &"gm", "ключ роли gm")
	_check_eq(GameRole.kind_from_key(&"gm"), GameRole.Kind.GM, "роль из ключа gm")


func _test_grid_metrics() -> void:
	_check(is_equal_approx(GridMetrics.CELL_METERS, 1.524), "клетка 5 футов = 1,524 м")
	_check(is_equal_approx(GridMetrics.BASE_SPEED_METERS, 12.192), "40 футов = 12,192 м")
	_check_eq(GridMetrics.BASE_SPEED_CELLS, 8, "40 футов = 8 клеток")
	_check_eq(GridMetrics.feet_to_cells(40.0), 8, "feet_to_cells(40) = 8")
	_check_eq(GridMetrics.feet_to_cells(5.0), 1, "feet_to_cells(5) = 1")
	_check(GridMetrics.cell_center(Vector2i(2, -3)).is_equal_approx(Vector3(3.048, 0.0, -4.572)), "центр клетки (2, -3)")
	_check_eq(GridMetrics.world_to_cell(GridMetrics.cell_center(Vector2i(-4, 5))), Vector2i(-4, 5), "world_to_cell обратен cell_center")
	_check_eq(GridMetrics.manhattan_distance(Vector2i.ZERO, Vector2i(2, 3)), 5, "манхэттен-дистанция")


func _test_content_db() -> void:
	ContentDB.clear()
	var sample: Resource = Resource.new()
	_check(ContentDB.register_entry(&"test/sample", sample), "регистрация записи")
	_check(ContentDB.has_entry(&"test/sample"), "запись найдена")
	_check_eq(ContentDB.get_entry(&"test/sample"), sample, "получение записи")
	_check_eq(ContentDB.get_ids(), [&"test/sample"] as Array[StringName], "список id")
	_check_eq(ContentDB.count(), 1, "счётчик записей")
	ContentDB.clear()
	_check_eq(ContentDB.count(), 0, "clear очищает реестр")
	_check_eq(ContentDB.reload_content(), 99, "reload_content загружает 77 предметов + 3 противника + 1 встречу + 8 NPC + 3 объекта + 4 фракции + 2 отряда + 1 регион (M1.6)")
	_check_eq(ContentDB.count(), 99, "после reload_content в реестре 99 записей")
	_check_eq(ContentDB.get_all_items().size(), 77, "предметов 77 (74 Knave + 3 книги заклинаний)")
	_check(ContentDB.get_all_enemies().size() == 3, "противников 3 (data/enemies)")
	_check(ContentDB.get_all_encounters().size() == 1, "встреч 1 (data/encounters)")
	_check(ContentDB.get_all_npcs().size() == 8, "NPC мира 8 (data/actors)")
	_check(ContentDB.get_all_props().size() == 3, "объектов для спавна 3 (data/props)")
	_check(ContentDB.get_all_factions().size() == 4, "фракций 4 (data/factions)")
	_check(ContentDB.get_all_squads().size() == 2, "отрядов-токенов 2 (data/squads)")
	_check(ContentDB.get_all_regions().size() == 1, "регионов 1 (data/regions)")
	_check(ContentDB.has_item("gambeson"), "предмет gambeson доступен через ContentDB")
	_check(ContentDB.has_enemy("goblin_chief"), "противник goblin_chief доступен через ContentDB")
	_check(ContentDB.get_encounter("goblin_patrol") != null, "встреча goblin_patrol доступна через ContentDB")
	_check(ContentDB.get_item("spellbook_sleep").is_spellbook(), "spellbook_sleep — книга заклинаний")
	_check(not ContentDB.has_enemy("goblin_patrol"), "встреча не находится как противник (разные типы)")
	_check(not ContentDB.has_encounter("goblin"), "противник не находится как встреча (разные типы)")


func _test_knave_rules() -> void:
	_check_eq(KnaveRules.ABILITY_ORDER.size(), 6, "шесть характеристик Knave")
	_check_eq(KnaveRules.ABILITY_ORDER, ["str", "dex", "con", "int", "wis", "cha"] as Array[String], "порядок STR, DEX, CON, INT, WIS, CHA")
	var dice_low: Array[int] = [4, 2, 5]
	_check_eq(KnaveRules.bonus_from_dice(dice_low), 2, "бонус = меньшая кость 3d6 (2)")
	var dice_min: Array[int] = [1, 1, 1]
	_check_eq(KnaveRules.bonus_from_dice(dice_min), 1, "минимальный бонус 3d6 = 1")
	var dice_max: Array[int] = [6, 6, 6]
	_check_eq(KnaveRules.bonus_from_dice(dice_max), 6, "максимальный бонус 3d6 = 6")
	var ability: Dictionary = KnaveRules.ability_from_dice(dice_low)
	_check_eq(int(ability["bonus"]), 2, "ability_from_dice: бонус")
	_check_eq(int(ability["defense"]), 12, "ability_from_dice: защита = 10 + бонус")
	_check_eq(KnaveRules.defense_from_bonus(7), 17, "защита = 10 + бонус")
	_check_eq(KnaveRules.clamp_ability_bonus(15), 10, "бонус ограничен +10")
	_check_eq(KnaveRules.slots_from_con_defense(14), 14, "слоты = защита CON")
	_check_eq(KnaveRules.check_total(12, 3, 1), 16, "итог проверки = d20 + бонус + модификатор")
	_check(KnaveRules.is_success(16, 15), "16 > 15 — успех")
	_check(not KnaveRules.is_success(15, 15), "15 не строго больше 15 — провал")
	_check(not KnaveRules.is_success(14, 15), "14 < 15 — провал")
	_check_eq(KnaveRules.repair_cost(10, 1), 1, "ремонт 10 меди = 1 меди (10%)")
	_check_eq(KnaveRules.repair_cost(60, 1), 6, "ремонт 60 меди = 6 меди")
	_check_eq(KnaveRules.repair_cost(500, 1), 50, "ремонт 500 меди = 50 меди")
	_check_eq(KnaveRules.repair_cost(5, 1), 1, "ремонт 5 меди округляется вверх до 1")
	_check_eq(KnaveRules.repair_cost(10, 2), 2, "ремонт двух пунктов = 20%")
	_check_eq(KnaveRules.repair_cost(0, 1), 0, "у бесплатного предмета ремонт 0")
	_check_eq(KnaveRules.normalize_ability("Strength"), "str", "нормализация Strength -> str")
	_check_eq(KnaveRules.normalize_ability("unknown"), "", "неизвестная характеристика -> пусто")
	_check_eq(KnaveRules.normalize_mode("adv"), "advantage", "adv -> advantage")
	_check_eq(KnaveRules.normalize_mode("disadvantage"), "disadvantage", "disadvantage сохраняется")
	_check_eq(KnaveRules.normalize_mode("что-то"), "normal", "неизвестный режим -> normal")


func _test_knave_dice() -> void:
	var first: KnaveDice = KnaveDice.new(12345)
	var second: KnaveDice = KnaveDice.new(12345)
	var other: KnaveDice = KnaveDice.new(54321)
	var seq_first: Array[int] = []
	var seq_second: Array[int] = []
	var seq_other: Array[int] = []
	for _index: int in range(12):
		var a: Array[int] = first.roll_dice(6, 3, "test")
		var b: Array[int] = second.roll_dice(6, 3, "test")
		var c: Array[int] = other.roll_dice(6, 3, "test")
		seq_first.append_array(a)
		seq_second.append_array(b)
		seq_other.append_array(c)
	_check_eq(seq_first, seq_second, "один seed даёт одинаковую последовательность бросков")
	_check(seq_first != seq_other, "разные seed дают разные последовательности")
	_check_eq(first.log_size(), 12, "каждый вызов roll_dice пишет одну запись журнала")
	var entries: Array[Dictionary] = first.get_log()
	_check_eq(int(entries[0]["roll_id"]), 1, "roll_id начинается с 1")
	_check_eq(int(entries[0]["seed"]), 12345, "в журнале сохранён seed")
	_check(entries[0].has("state_before"), "в журнале сохранено состояние RNG до броска")
	_check_eq(int(entries[0]["sides"]), 6, "в журнале число граней кости")
	_check_eq((entries[0]["dice"] as Array).size(), 3, "3d6 в одной записи")
	_check_eq(int(entries[0]["total"]), int(entries[0]["dice"][0]) + int(entries[0]["dice"][1]) + int(entries[0]["dice"][2]), "итог обычных костей = сумма")
	entries[0]["total"] = -999
	_check(int(first.get_log()[0]["total"]) != -999, "get_log возвращает копию журнала")

	var dice: KnaveDice = KnaveDice.new(777)
	var normal: Dictionary = dice.roll_check(2, 15, "normal", "check", "peer:1", "STR", 0, {"ability": "str"})
	_check_eq(normal["mode"], "normal", "обычная проверка: mode normal")
	_check_eq((normal["dice"] as Array).size(), 1, "обычная проверка бросает 1d20")
	_check_eq(int(normal["kept"]), int(normal["dice"][0]), "обычная проверка берёт единственную d20")
	_check_eq(int(normal["bonus"]), 2, "бонус проверки сохранён")
	_check_eq(int(normal["total"]), int(normal["kept"]) + 2, "итог = d20 + бонус")
	_check_eq(bool(normal["success"]), int(normal["total"]) > 15, "успех строго больше 15")
	_check_eq(int(normal["target"]), 15, "цель проверки по умолчанию 15")
	_check(bool(normal["has_target"]), "у проверки есть цель")
	_check_eq(int(normal["seed"]), 777, "seed проверки")
	_check_eq(str(normal["actor"]), "peer:1", "actor проверки")
	_check_eq(str(normal["ability"]), "str", "характеристика проверки")
	_check_eq(int(normal["roll_id"]), 1, "roll_id проверки")
	_check_eq(dice.log_size(), 1, "roll_check пишет одну запись")

	var modified: Dictionary = dice.roll_check(1, 15, "normal", "check", "peer:1", "STR", 3)
	_check_eq(int(modified["total"]), int(modified["kept"]) + 4, "итог учитывает модификатор +3")
	_check_eq(int(modified["modifier"]), 3, "модификатор сохранён в журнале")

	var advantage_improved: bool = false
	var advantage_all_ok: bool = true
	for _index: int in range(30):
		var adv: Dictionary = dice.roll_check(0, 15, "adv", "check", "peer:1", "DEX")
		var adv_dice: Array = adv["dice"]
		var expected_kept: int = maxi(int(adv_dice[0]), int(adv_dice[1]))
		if adv_dice.size() != 2 or int(adv["kept"]) != expected_kept or str(adv["mode"]) != "advantage":
			advantage_all_ok = false
		if bool(adv["success"]) != (int(adv["total"]) > int(adv["target"])):
			advantage_all_ok = false
		if expected_kept > mini(int(adv_dice[0]), int(adv_dice[1])):
			advantage_improved = true
	_check(advantage_all_ok, "преимущество: 2d20, берётся большая, успех строго > цели")
	_check(advantage_improved, "преимущество реально выбирает большую d20")

	var disadvantage_worsened: bool = false
	var disadvantage_all_ok: bool = true
	for _index: int in range(30):
		var dis: Dictionary = dice.roll_check(0, 15, "dis", "check", "peer:1", "DEX")
		var dis_dice: Array = dis["dice"]
		var expected_low: int = mini(int(dis_dice[0]), int(dis_dice[1]))
		if dis_dice.size() != 2 or int(dis["kept"]) != expected_low or str(dis["mode"]) != "disadvantage":
			disadvantage_all_ok = false
		if bool(dis["success"]) != (int(dis["total"]) > int(dis["target"])):
			disadvantage_all_ok = false
		if expected_low < maxi(int(dis_dice[0]), int(dis_dice[1])):
			disadvantage_worsened = true
	_check(disadvantage_all_ok, "помеха: 2d20, берётся меньшая, успех строго > цели")
	_check(disadvantage_worsened, "помеха реально выбирает меньшую d20")

	var found_equal: bool = false
	var found_above: bool = false
	for _index: int in range(200):
		var boundary: Dictionary = dice.roll_check(2, 15, "normal")
		var total: int = int(boundary["total"])
		if total == 15:
			found_equal = true
			_check(not bool(boundary["success"]), "итог ровно 15 — провал (строго больше)")
		elif total == 16:
			found_above = true
			_check(bool(boundary["success"]), "итог 16 при цели 15 — успех")
		if found_equal and found_above:
			break
	_check(found_equal and found_above, "найдены граничные случаи 15 и 16")

	var invalid_mode: Dictionary = dice.roll_check(0, 15, "несуществующий")
	_check_eq(str(invalid_mode["mode"]), "normal", "неизвестный режим трактуется как обычный")
	_check_eq((invalid_mode["dice"] as Array).size(), 1, "неизвестный режим бросает 1d20")

	var last_before: Dictionary = dice.get_last_roll()
	last_before["total"] = -12345
	_check(int(dice.get_last_roll()["total"]) != -12345, "get_last_roll возвращает копию")
	var natural_twenty: bool = false
	for _index: int in range(200):
		var roll: Dictionary = dice.roll_check(0, 999, "normal")
		if int(roll["natural"]) == 20:
			natural_twenty = true
			_check(bool(roll["is_natural_20"]), "natural 20 помечается флагом")
			_check(not bool(roll["is_natural_1"]), "natural 20 не является natural 1")
			break
	_check(natural_twenty, "за 200 бросков встречается natural 20")


func _test_knave_content() -> void:
	_check_eq(ContentDB.get_all_items().size(), 77, "в ContentDB 77 предметов (74 Knave + 3 книги заклинаний M1.4)")
	_check_eq(ContentDB.count(), 99, "в ContentDB 99 записей (77 предметов + 3 противника + 1 встреча + 8 NPC + 3 объекта + 4 фракции + 2 отряда + 1 регион)")
	for item_id: String in StartingGearTables.all_item_ids():
		_check(ContentDB.has_item(item_id), "предмет из таблиц Knave загружен: %s" % item_id)
	_check_eq(StartingGearTables.WEAPON_IDS.size(), 6, "шесть категорий стартового оружия")
	_check_eq(StartingGearTables.DUNGEONEERING_IDS.size(), 20, "таблица снаряжения подземелий — 20 строк")
	_check_eq(StartingGearTables.GENERAL_GEAR_1_IDS.size(), 20, "общее снаряжение 1 — 20 строк")
	_check_eq(StartingGearTables.GENERAL_GEAR_2_IDS.size(), 20, "общее снаряжение 2 — 20 строк")

	_check_item_stats("rations", ItemData.Kind.FOOD, 1, 0, 0, 5)
	_check_item_stats("gambeson", ItemData.Kind.ARMOR, 1, 0, 3, 60, 12)
	_check_item_stats("brigandine", ItemData.Kind.ARMOR, 2, 0, 4, 500, 13)
	_check_item_stats("chainmail", ItemData.Kind.ARMOR, 3, 0, 5, 1200, 14)
	_check_item_stats("half_plate", ItemData.Kind.ARMOR, 4, 0, 6, 4000, 15)
	_check_item_stats("full_plate", ItemData.Kind.ARMOR, 5, 0, 7, 8000, 16)
	_check_item_stats("helmet", ItemData.Kind.HELMET, 1, 0, 1, 40, 0, 1)
	_check_item_stats("shield", ItemData.Kind.SHIELD, 1, 1, 1, 40, 0, 1)
	_check_item_stats("light_weapon", ItemData.Kind.WEAPON, 1, 1, 3, 5, 0, 0, 6, "melee")
	_check_item_stats("medium_weapon", ItemData.Kind.WEAPON, 2, 1, 3, 10, 0, 0, 8, "melee")
	_check_item_stats("heavy_weapon", ItemData.Kind.WEAPON, 3, 2, 3, 20, 0, 0, 10, "melee")
	_check_item_stats("sling", ItemData.Kind.WEAPON, 1, 1, 3, 5, 0, 0, 4, "ranged")
	_check_item_stats("bow", ItemData.Kind.WEAPON, 2, 2, 3, 15, 0, 0, 6, "ranged")
	_check_item_stats("crossbow", ItemData.Kind.WEAPON, 3, 2, 3, 60, 0, 0, 8, "ranged")
	_check_item_stats("rope", ItemData.Kind.GEAR, 1, 0, 0, 10)
	_check_item_stats("torches", ItemData.Kind.GEAR, 1, 0, 0, 5)
	_check_item_stats("tent", ItemData.Kind.GEAR, 1, 0, 0, 50)
	_check_item_stats("spyglass", ItemData.Kind.GEAR, 1, 0, 0, 1000)

	var gambeson: ItemData = ContentDB.get_item("gambeson")
	_check(gambeson.is_wearable() and not gambeson.is_holdable(), "доспех надевается, но не берётся в руки")
	var shield: ItemData = ContentDB.get_item("shield")
	_check(shield.is_holdable() and not shield.is_wearable(), "щит берётся в руку, но не надевается")
	var heavy: ItemData = ContentDB.get_item("heavy_weapon")
	_check(heavy.is_weapon() and heavy.is_holdable() and heavy.hands == 2, "тяжёлое оружие — двуручное")
	_check_eq(gambeson.slots_cost(3), 3, "три экземпляра однослотового предмета занимают 3 слота")
	_check_eq(heavy.slots_cost(2), 6, "два двуручных оружия занимают 6 слотов")

	# Границы таблиц стартового снаряжения (Knave 1e).
	_check_eq(StartingGearTables.resolve_armor(1), "", "броня 1 — нет брони")
	_check_eq(StartingGearTables.resolve_armor(3), "", "броня 3 — нет брони")
	_check_eq(StartingGearTables.resolve_armor(4), "gambeson", "броня 4 — стёганый доспех")
	_check_eq(StartingGearTables.resolve_armor(14), "gambeson", "броня 14 — стёганый доспех")
	_check_eq(StartingGearTables.resolve_armor(15), "brigandine", "броня 15 — бригантина")
	_check_eq(StartingGearTables.resolve_armor(19), "brigandine", "броня 19 — бригантина")
	_check_eq(StartingGearTables.resolve_armor(20), "chainmail", "броня 20 — кольчуга")
	_check_eq(StartingGearTables.resolve_armor(21), "", "броня 21 — вне таблицы")
	var no_helmet: Array[String] = []
	var one_helmet: Array[String] = ["helmet"]
	var one_shield: Array[String] = ["shield"]
	var both: Array[String] = ["helmet", "shield"]
	_check_eq(StartingGearTables.resolve_helmet_shield(13), no_helmet, "шлем/щит 13 — ничего")
	_check_eq(StartingGearTables.resolve_helmet_shield(14), one_helmet, "шлем/щит 14 — шлем")
	_check_eq(StartingGearTables.resolve_helmet_shield(16), one_helmet, "шлем/щит 16 — шлем")
	_check_eq(StartingGearTables.resolve_helmet_shield(17), one_shield, "шлем/щит 17 — щит")
	_check_eq(StartingGearTables.resolve_helmet_shield(19), one_shield, "шлем/щит 19 — щит")
	_check_eq(StartingGearTables.resolve_helmet_shield(20), both, "шлем/щит 20 — шлем и щит")
	_check_eq(StartingGearTables.resolve_helmet_shield(0), no_helmet, "шлем/щит 0 — вне таблицы")
	_check_eq(StartingGearTables.resolve_dungeoneering(1), "rope", "подземелья 1 — верёвка")
	_check_eq(StartingGearTables.resolve_dungeoneering(20), "torches", "подземелья 20 — факелы")
	_check_eq(StartingGearTables.resolve_general_1(1), "air_bladder", "общее 1: строка 1")
	_check_eq(StartingGearTables.resolve_general_1(20), "nails", "общее 1: строка 20")
	_check_eq(StartingGearTables.resolve_general_2(1), "incense", "общее 2: строка 1")
	_check_eq(StartingGearTables.resolve_general_2(20), "small_bell", "общее 2: строка 20")
	_check_eq(StartingGearTables.resolve_dungeoneering(0), "", "подземелья 0 — вне таблицы")
	_check(StartingGearTables.is_valid_weapon_id("bow"), "лук — допустимое стартовое оружие")
	_check(not StartingGearTables.is_valid_weapon_id("gambeson"), "доспех — не оружие")


func _test_hero_inventory() -> void:
	var inv: HeroInventory = HeroInventory.new(5)
	_inventory_signal_count = 0
	inv.inventory_changed.connect(_on_inventory_changed)
	var rope: ItemData = ContentDB.get_item("rope")
	var medium_weapon: ItemData = ContentDB.get_item("medium_weapon")
	var chainmail: ItemData = ContentDB.get_item("chainmail")
	var rope_entry: InventoryEntry = inv.add_item(rope)
	var medium_entry: InventoryEntry = inv.add_item(medium_weapon)
	_check(rope_entry != null and rope_entry.uid == 1, "первый предмет получает uid 1")
	_check(medium_entry != null and medium_entry.uid == 2, "второй предмет получает uid 2")
	_check_eq(inv.get_used_slots(), 3, "верёвка (1) + среднее оружие (2) = 3 слота")
	_check_eq(inv.get_free_slots(), 2, "свободно 2 слота из 5")
	_check_eq(_inventory_signal_count, 2, "inventory_changed испускается по одному разу на добавление")
	_check(inv.add_item(chainmail) == null, "кольчуга (3 слота) не помещается в оставшиеся 2")
	_check_eq(inv.get_used_slots(), 3, "неудачное добавление не меняет занятые слоты")
	_check_eq(_inventory_signal_count, 2, "неудачное добавление не испускает сигнал")
	_check_eq(inv.count_item("rope"), 1, "count_item находит верёвку")
	_check_eq(inv.find_first_uid("medium_weapon"), 2, "find_first_uid находит оружие")
	_check_eq(inv.get_armor_class(), 11, "без брони защита = 11")
	_check_eq(inv.wear_item(rope_entry.uid), "Этот предмет нельзя надеть", "верёвку нельзя надеть")
	_check_eq(inv.hold_item(rope_entry.uid), "Этот предмет нельзя взять в руки", "верёвку нельзя взять в руки")
	_check_eq(inv.stow_item(rope_entry.uid), "Предмет не в руках", "нельзя убрать предмет, который не в руках")
	_check_eq(inv.unwear_item(rope_entry.uid), "Предмет не надет", "нельзя снять ненадетый предмет")
	_check(not inv.remove_entry(9999), "нельзя удалить несуществующий uid")
	_check_eq(inv.get_entries().size(), 2, "get_entries возвращает две записи")

	# Экипировка, руки и защита брони.
	var equipped: HeroInventory = HeroInventory.new(12)
	var gambeson_entry: InventoryEntry = equipped.add_item(ContentDB.get_item("gambeson"))
	var helmet_entry: InventoryEntry = equipped.add_item(ContentDB.get_item("helmet"))
	var shield_entry: InventoryEntry = equipped.add_item(ContentDB.get_item("shield"))
	var light_entry: InventoryEntry = equipped.add_item(ContentDB.get_item("light_weapon"))
	var heavy_entry: InventoryEntry = equipped.add_item(ContentDB.get_item("heavy_weapon"))
	_check_eq(equipped.get_used_slots(), 7, "доспех 1 + шлем 1 + щит 1 + лёгкое 1 + тяжёлое 3 = 7 слотов")
	_check_eq(equipped.get_armor_class(), 11, "предметы в рюкзаке не дают защиты")
	_check_eq(equipped.wear_item(gambeson_entry.uid), "", "стёганый доспех надет")
	_check_eq(equipped.get_armor_class(), 12, "стёганый доспех даёт защиту 12")
	_check_eq(equipped.wear_item(gambeson_entry.uid), "Доспех уже надет", "повторно надеть доспех нельзя")
	_check_eq(equipped.wear_item(helmet_entry.uid), "", "шлем надет")
	_check_eq(equipped.get_armor_class(), 13, "доспех 12 + шлем +1 = 13")
	_check_eq(equipped.wear_item(shield_entry.uid), "Этот предмет нельзя надеть", "щит не надевается, а берётся в руку")
	_check_eq(equipped.hold_item(shield_entry.uid), "", "щит взят в одну руку")
	_check_eq(equipped.get_used_hands(), 1, "щит занимает 1 руку")
	_check_eq(equipped.hold_item(light_entry.uid), "", "лёгкое оружие взято во вторую руку")
	_check_eq(equipped.get_used_hands(), 2, "щит + лёгкое оружие = 2 руки")
	_check_eq(equipped.get_free_hands(), 0, "свободных рук нет")
	_check_eq(equipped.get_armor_class(), 14, "доспех 12 + шлем +1 + щит в руках +1 = 14")
	_check_eq(equipped.hold_item(heavy_entry.uid), "Недостаточно свободных рук", "двуручное оружие не берётся с занятыми руками")
	_check_eq(equipped.hold_item(light_entry.uid), "Предмет уже в руках", "повторно взять предмет нельзя")
	_check_eq(equipped.stow_item(shield_entry.uid), "", "щит убран из рук")
	_check_eq(equipped.get_armor_class(), 13, "без щита в руках защита 13")
	_check_eq(equipped.hold_item(heavy_entry.uid), "Недостаточно свободных рук", "двуручное оружие не берётся, пока лёгкое оружие в руке")
	_check_eq(equipped.stow_item(light_entry.uid), "", "лёгкое оружие убрано")
	_check_eq(equipped.get_free_hands(), 2, "свободны обе руки")
	_check_eq(equipped.hold_item(heavy_entry.uid), "", "двуручное оружие взято в обе руки")
	_check_eq(equipped.get_used_hands(), 2, "двуручное оружие занимает 2 руки")
	_check_eq(equipped.stow_item(heavy_entry.uid), "", "двуручное оружие убрано")
	_check_eq(equipped.hold_item(light_entry.uid), "", "лёгкое оружие снова в руке")
	_check_eq(equipped.hold_item(shield_entry.uid), "", "щит снова в руке")
	_check_eq(equipped.get_free_hands(), 0, "лёгкое оружие и щит занимают обе руки")
	_check_eq(equipped.get_armor_class(), 14, "доспех 12 + шлем +1 + щит +1 = 14")
	_check_eq(equipped.unwear_item(helmet_entry.uid), "", "шлем снят")
	_check_eq(equipped.get_armor_class(), 13, "доспех 12 + щит +1 = 13 без шлема")
	_check_eq(equipped.unwear_item(helmet_entry.uid), "Предмет не надет", "повторно снять шлем нельзя")
	_check_eq(equipped.wear_item(helmet_entry.uid), "", "шлем снова надет")
	_check_eq(equipped.get_armor_class(), 14, "после возврата шлема защита снова 14")
	_check_eq(equipped.get_worn_armor().uid, gambeson_entry.uid, "get_worn_armor возвращает надетый доспех")
	_check_eq(equipped.get_worn_helmet().uid, helmet_entry.uid, "get_worn_helmet возвращает надетый шлем")
	_check(equipped.get_held_uids().has(shield_entry.uid), "get_held_uids содержит щит")
	_check_eq(equipped.get_held_entries().size(), 2, "в руках две записи — лёгкое оружие и щит")

	# Без доспеха, но со шлемом и щитом.
	var light_armor: HeroInventory = HeroInventory.new(6)
	var only_helmet: InventoryEntry = light_armor.add_item(ContentDB.get_item("helmet"))
	var only_shield: InventoryEntry = light_armor.add_item(ContentDB.get_item("shield"))
	light_armor.wear_item(only_helmet.uid)
	light_armor.hold_item(only_shield.uid)
	_check_eq(light_armor.get_armor_class(), 13, "без доспеха: 11 + шлем 1 + щит 1 = 13")

	# Качество, уничтожение и ремонт.
	var quality_inv: HeroInventory = HeroInventory.new(10)
	var brigandine: ItemData = ContentDB.get_item("brigandine")
	var quality_entry: InventoryEntry = quality_inv.add_item(brigandine)
	_check_eq(quality_entry.quality, 4, "новый предмет получает максимальное качество 4")
	quality_inv.wear_item(quality_entry.uid)
	_check_eq(quality_inv.get_repair_cost(quality_entry.uid, 1), 50, "ремонт 1 качества бригантины = 50 меди")
	_check_eq(quality_inv.get_repair_cost(quality_entry.uid, 2), 100, "ремонт 2 качества бригантины = 100 меди")
	var damaged: Dictionary = quality_inv.damage_quality(quality_entry.uid, 1)
	_check(bool(damaged["ok"]), "урон качеству применён")
	_check(not bool(damaged["destroyed"]), "бригантина с качеством 3 не уничтожена")
	_check_eq(int(damaged["quality"]), 3, "качество уменьшилось 4 -> 3")
	_check_eq(quality_entry.quality, 3, "запись хранит качество 3")
	var broken: Dictionary = quality_inv.damage_quality(quality_entry.uid, 3)
	_check(bool(broken["ok"]) and bool(broken["destroyed"]), "при качестве 0 предмет уничтожается")
	_check_eq(int(broken["quality"]), 0, "качество уничтоженного предмета 0")
	_check(quality_inv.get_entry(quality_entry.uid) == null, "уничтоженный предмет удалён из инвентаря")
	_check(quality_inv.get_worn_armor() == null, "уничтоженный надетый доспех снимается")
	_check_eq(quality_inv.get_armor_class(), 11, "без доспеха защита снова 11")
	var low_quality_entry: InventoryEntry = quality_inv.add_item(brigandine, 1, 2)
	_check_eq(low_quality_entry.quality, 2, "можно добавить предмет с качеством 2")
	var rope_quality_inv: HeroInventory = HeroInventory.new(5)
	var rope_uid: int = rope_quality_inv.add_item(rope).uid
	var no_quality_damage: Dictionary = rope_quality_inv.damage_quality(rope_uid, 1)
	_check(not bool(no_quality_damage["ok"]) and not bool(no_quality_damage["destroyed"]), "у верёвки нет качества — урон не применяется")
	_check_eq(str(no_quality_damage["error"]), "У предмета нет качества", "причина отказа для предмета без качества")
	_check_eq(rope_quality_inv.get_repair_cost(rope_uid, 1), -1, "у предмета без качества нет стоимости ремонта")
	_check_eq(rope_quality_inv.damage_quality(9999, 1)["error"], "Предмет не найден", "урон качеству несуществующего предмета")
	_check_eq(rope_quality_inv.damage_quality(rope_uid, 0)["error"], "Урон качеству должен быть положительным", "нулевой урон качеству отклонён")

	# Удаление предметов из рук/экипировки.
	_inventory_signal_count = 0
	equipped.inventory_changed.connect(_on_inventory_changed)
	_check(equipped.remove_entry(shield_entry.uid), "щит удалён из инвентаря")
	_check_eq(equipped.get_free_hands(), 1, "удаление щита освобождает одну руку (лёгкое оружие остаётся в руке)")
	_check_eq(equipped.get_armor_class(), 13, "удаление щита из рук снимает его бонус к защите (остаётся 13 со шлемом)")
	_check_eq(_inventory_signal_count, 1, "удаление предмета испускает inventory_changed один раз")
	_check(equipped.remove_entry(gambeson_entry.uid), "надетый доспех удалён")
	_check(equipped.get_worn_armor() == null, "удаление надетого доспеха очищает ссылку экипировки")
	_check_eq(equipped.get_armor_class(), 12, "после удаления доспеха остаются 11 + шлем 1 = 12")

	# Сериализация и восстановление.
	equipped.stow_item(light_entry.uid)
	_check_eq(equipped.hold_item(heavy_entry.uid), "", "двуручное оружие взято перед сериализацией")
	var saved: Dictionary = equipped.to_dict()
	var restored: HeroInventory = HeroInventory.new()
	_check(restored.load_from_dict(saved), "инвентарь восстанавливается из to_dict()")
	_check_eq(restored.to_dict(), saved, "roundtrip to_dict/load_from_dict совпадает")
	_check_eq(restored.get_armor_class(), equipped.get_armor_class(), "после восстановления защита та же")
	_check_eq(restored.get_used_hands(), equipped.get_used_hands(), "после восстановления занятые руки те же")
	_check_eq(restored.get_used_slots(), equipped.get_used_slots(), "после восстановления занятые слоты те же")
	var bad_saved: Dictionary = equipped.to_dict()
	bad_saved["entries"][0]["item_id"] = "no_such_item"
	var broken_restore: HeroInventory = HeroInventory.new()
	_check(not broken_restore.load_from_dict(bad_saved), "неизвестный item_id в снапшоте отклоняется")
	_check_eq(broken_restore.get_entries().size(), 0, "при ошибке восстановления инвентарь остаётся пустым")
	var over_saved: Dictionary = equipped.to_dict()
	over_saved["capacity_slots"] = 1
	_check(not HeroInventory.new().load_from_dict(over_saved), "снапшот с превышением слотов отклоняется")
	inv.inventory_changed.disconnect(_on_inventory_changed)


func _test_hero_creation() -> void:
	var dice: KnaveDice = KnaveDice.new(2026)
	var draft: HeroCreationDraft = KnaveHeroFactory.begin(1, 1, "Аня", dice)
	_check_eq(draft.peer_id, 1, "черновик: peer_id")
	_check_eq(draft.slot, 1, "черновик: slot")
	_check_eq(draft.display_name, "Аня", "черновик: имя")
	_check_eq(draft.abilities.size(), 6, "черновик: шесть характеристик")
	for key: String in KnaveRules.ABILITY_ORDER:
		var rolls: Array[int] = draft.get_ability_roll(key)
		_check_eq(rolls.size(), 3, "3d6 для %s" % key)
		var in_range: bool = true
		for die: int in rolls:
			if die < 1 or die > 6:
				in_range = false
		_check(in_range, "кости 3d6 для %s в диапазоне 1..6" % key)
		var data: Dictionary = draft.abilities.get(key, {})
		var expected_bonus: int = KnaveRules.bonus_from_dice(rolls)
		_check_eq(int(data.get("bonus", -1)), expected_bonus, "бонус %s = меньшая кость" % key)
		_check_eq(int(data.get("defense", -1)), 10 + expected_bonus, "защита %s = 10 + бонус" % key)
	_check(draft.hp_roll >= 1 and draft.hp_roll <= 8, "стартовые HP — результат 1d8")
	_check_eq(draft.to_dict()["hp"], draft.hp_roll, "HP черновика равны броску 1d8")
	_check_eq(draft.to_dict()["max_hp"], draft.hp_roll, "максимум HP черновика равен броску 1d8")
	_check_eq(draft.weapon_item_id, "light_weapon", "оружие по умолчанию — лёгкое")
	_check_eq(draft.get_capacity_slots(), draft.get_ability_defense("con"), "слоты черновика = защита CON")

	var armor_roll: int = int((draft.gear_rolls["armor"] as Dictionary)["roll"])
	_check(armor_roll >= 1 and armor_roll <= 20, "бросок брони — d20")
	_check_eq(str((draft.gear_rolls["armor"] as Dictionary)["item_id"]), StartingGearTables.resolve_armor(armor_roll), "броня соответствует таблице")
	var hs_roll: int = int((draft.gear_rolls["helmets_shields"] as Dictionary)["roll"])
	_check(hs_roll >= 1 and hs_roll <= 20, "бросок шлема/щита — d20")
	_check_eq((draft.gear_rolls["helmets_shields"] as Dictionary)["item_ids"], StartingGearTables.resolve_helmet_shield(hs_roll), "шлем/щит соответствуют таблице")
	var dungeon_rolls: Array = draft.gear_rolls["dungeoneering"]
	_check_eq(dungeon_rolls.size(), 2, "снаряжение подземелий брошено дважды")
	_check_eq(str((dungeon_rolls[0] as Dictionary)["item_id"]), StartingGearTables.resolve_dungeoneering(int((dungeon_rolls[0] as Dictionary)["roll"])), "первый бросок подземелий по таблице")
	_check_eq(str((dungeon_rolls[1] as Dictionary)["item_id"]), StartingGearTables.resolve_dungeoneering(int((dungeon_rolls[1] as Dictionary)["roll"])), "второй бросок подземелий по таблице")
	var g1_roll: int = int((draft.gear_rolls["general_1"] as Dictionary)["roll"])
	_check_eq(str((draft.gear_rolls["general_1"] as Dictionary)["item_id"]), StartingGearTables.resolve_general_1(g1_roll), "общее снаряжение 1 по таблице")
	var g2_roll: int = int((draft.gear_rolls["general_2"] as Dictionary)["roll"])
	_check_eq(str((draft.gear_rolls["general_2"] as Dictionary)["item_id"]), StartingGearTables.resolve_general_2(g2_roll), "общее снаряжение 2 по таблице")

	_check_eq(dice.log_size(), 13, "создание hero: 6 бросков 3d6 + 1d8 HP + 6 бросков таблиц = 13 записей")
	_check_eq(_count_log_kind(dice.get_log(), "ability_roll"), 6, "в журнале 6 бросков характеристик")
	_check_eq(_count_log_kind(dice.get_log(), "hp_roll"), 1, "в журнале 1 бросок HP")
	_check_eq(_count_log_kind(dice.get_log(), "gear_roll"), 6, "в журнале 6 бросков стартового снаряжения")
	_check_eq(str(dice.get_log()[0]["actor"]), "peer:1", "броски создания подписаны peer_id")

	var expected_required: int = 2 + int(ContentDB.get_item("light_weapon").slots)
	for choice_variant: Variant in draft.get_gear_choices():
		var choice: Dictionary = choice_variant
		if not str(choice.get("key", "")).is_empty():
			expected_required += int(ContentDB.get_item(str(choice.get("item_id", ""))).slots)
	_check_eq(draft.get_required_slots(), expected_required, "требуемые слоты = 2 пайка + оружие + снаряжение по броскам")

	# Обмен характеристик — один раз.
	var str_before: Dictionary = (draft.abilities["str"] as Dictionary).duplicate(true)
	var con_before: Dictionary = (draft.abilities["con"] as Dictionary).duplicate(true)
	var str_rolls_before: Array[int] = draft.get_ability_roll("str")
	var con_rolls_before: Array[int] = draft.get_ability_roll("con")
	_check_eq(KnaveHeroFactory.swap_abilities(draft, "str", "str"), "Нужно выбрать две разные характеристики", "нельзя менять характеристику саму с собой")
	_check_eq(KnaveHeroFactory.swap_abilities(draft, "luck", "str"), "Неизвестная характеристика", "неизвестную характеристику нельзя менять")
	_check(not draft.swapped, "неудачные попытки не расходуют обмен")
	_check_eq(KnaveHeroFactory.swap_abilities(draft, "str", "con"), "", "обмен STR и CON разрешён")
	_check(draft.swapped, "обмен отмечен использованным")
	_check_eq(draft.abilities["str"], con_before, "STR получил значение CON")
	_check_eq(draft.abilities["con"], str_before, "CON получил значение STR")
	_check_eq(draft.get_ability_roll("str"), con_rolls_before, "выпавшие кости STR переехали вместе с характеристикой")
	_check_eq(draft.get_ability_roll("con"), str_rolls_before, "выпавшие кости CON переехали вместе с характеристикой")
	_check_eq(KnaveHeroFactory.swap_abilities(draft, "str", "con"), "Обмен характеристик уже использован", "второй обмен запрещён")

	# Выбрасывание снаряжения.
	var discard_key: String = ""
	var discard_item_id: String = ""
	for choice_variant: Variant in draft.get_gear_choices():
		var choice: Dictionary = choice_variant
		var key: String = str(choice.get("key", ""))
		if not key.is_empty():
			discard_key = key
			discard_item_id = str(choice.get("item_id", ""))
			break
	_check(not discard_key.is_empty(), "найдено снаряжение, которое можно выбросить")
	_check_eq(KnaveHeroFactory.set_gear_discarded(draft, "unknown", true), "Неизвестный предмет снаряжения: unknown", "неизвестный ключ снаряжения отклонён")
	var required_before_discard: int = draft.get_required_slots()
	_check_eq(KnaveHeroFactory.set_gear_discarded(draft, discard_key, true), "", "снаряжение отмечено выброшенным")
	var discard_slots: int = ContentDB.get_item(discard_item_id).slots
	_check_eq(draft.get_required_slots(), required_before_discard - discard_slots, "выброшенный предмет освобождает свои слоты")
	_check(draft.is_gear_discarded(discard_key), "is_gear_discarded видит выбор")
	_check_eq(KnaveHeroFactory.set_gear_discarded(draft, discard_key, true), "", "повторная отметка идемпотентна")
	_check_eq(KnaveHeroFactory.set_gear_discarded(draft, discard_key, false), "", "предмет можно вернуть")
	_check(not draft.is_gear_discarded(discard_key), "после возврата предмет не выброшен")

	# Выбор оружия.
	_check_eq(KnaveHeroFactory.select_weapon(draft, "excalibur"), "Это оружие недоступно для старта", "неизвестное оружие отклонено")
	_check_eq(KnaveHeroFactory.select_weapon(draft, "heavy_weapon"), "", "тяжёлое оружие выбрано")
	_check_eq(draft.get_required_slots(), required_before_discard - int(ContentDB.get_item("light_weapon").slots) + int(ContentDB.get_item("heavy_weapon").slots), "смена оружия пересчитывает слоты")
	_check_eq(KnaveHeroFactory.select_weapon(draft, "light_weapon"), "", "лёгкое оружие выбрано обратно")

	# Переполнение слотов: подтверждение отклоняется, пока игрок не выбросит лишнее.
	var original_con_defense: int = draft.get_ability_defense("con")
	(draft.abilities["con"] as Dictionary)["defense"] = 1
	_check(draft.get_over_capacity() > 0, "при нехватке слотов over_capacity положителен")
	var rejected: Dictionary = KnaveHeroFactory.confirm(draft)
	_check(not bool(rejected["ok"]), "подтверждение при переполнении слотов отклонено")
	_check(str(rejected["error"]).contains("не помещается"), "ошибка объясняет нехватку слотов")
	_check(rejected["hero"] == null, "при отказе герой не создаётся")
	(draft.abilities["con"] as Dictionary)["defense"] = original_con_defense
	_discard_draft_until_fits_raw(draft)
	_check_eq(draft.get_over_capacity(), 0, "после восстановления CON и выбрасывания лишнего снаряжение помещается")

	KnaveHeroFactory.select_weapon(draft, "heavy_weapon")
	_discard_draft_until_fits_raw(draft)
	_check_eq(draft.get_over_capacity(), 0, "с тяжёлым оружием снаряжение тоже помещается после выбросов")
	var result: Dictionary = KnaveHeroFactory.confirm(draft)
	_check(bool(result["ok"]), "подтверждение создания героя успешно")
	_check_eq(str(result["error"]), "", "у успешного подтверждения пустая ошибка")
	var hero: KnaveHero = result["hero"] as KnaveHero
	_check(hero != null, "создан объект KnaveHero")
	if hero != null:
		_check_eq(hero.peer_id, 1, "герой: peer_id")
		_check_eq(hero.slot, 1, "герой: slot")
		_check_eq(hero.display_name, "Аня", "герой: имя")
		_check_eq(hero.abilities, draft.abilities, "герой получил характеристики черновика")
		_check_eq(hero.level, 1, "герой начинает с 1 уровня")
		_check_eq(hero.xp, 0, "герой начинает с 0 XP")
		_check_eq(hero.max_hp, draft.hp_roll, "максимум HP = бросок 1d8 без CON")
		_check_eq(hero.hp, hero.max_hp, "текущие HP равны максимуму на старте")
		_check_eq(hero.get_slot_capacity(), draft.get_capacity_slots(), "ёмкость инвентаря = защита CON")
		_check_eq(hero.inventory.get_used_slots(), draft.get_required_slots(), "занятые слоты совпадают с расчётом черновика")
		_check_eq(hero.inventory.count_item("rations"), 2, "у героя 2 дня пайка")
		_check_eq(hero.inventory.count_item("heavy_weapon"), 1, "у героя выбранное тяжёлое оружие")
		var weapon_uid: int = hero.inventory.find_first_uid("heavy_weapon")
		_check(hero.inventory.is_held(weapon_uid), "стартовое оружие взято в руки")
		var kept_armor_id: String = ""
		var helmet_kept: bool = false
		var shield_kept: bool = false
		for choice_variant: Variant in draft.get_gear_choices():
			var choice: Dictionary = choice_variant
			var key: String = str(choice.get("key", ""))
			var item_id: String = str(choice.get("item_id", ""))
			if key.is_empty() or draft.is_gear_discarded(key):
				continue
			if key == "armor":
				kept_armor_id = item_id
			elif item_id == "helmet":
				helmet_kept = true
			elif item_id == "shield":
				shield_kept = true
		var expected_ac: int = KnaveRules.BASE_ARMOR_DEFENSE
		if not kept_armor_id.is_empty():
			expected_ac = ContentDB.get_item(kept_armor_id).armor_defense
			_check(hero.inventory.is_worn(hero.inventory.find_first_uid(kept_armor_id)), "броня надета на старте")
		if helmet_kept:
			expected_ac += 1
			_check(hero.inventory.is_worn(hero.inventory.find_first_uid("helmet")), "шлем надет на старте")
		if shield_kept:
			var shield_uid: int = hero.inventory.find_first_uid("shield")
			var shield_held: bool = hero.inventory.is_held(shield_uid)
			_check_eq(shield_held, false, "двуручное оружие не позволяет держать щит на старте")
			if shield_held:
				expected_ac += 1
		_check_eq(hero.get_armor_class(), expected_ac, "стартовая защита брони рассчитана по экипировке")
		var hero_dict: Dictionary = hero.to_dict()
		_check_eq(int(hero_dict["armor_class"]), expected_ac, "to_dict содержит вычисленную защиту брони")
		_check_eq(int(hero_dict["slots_used"]), draft.get_required_slots(), "to_dict содержит занятые слоты")
		_check_eq(int(hero_dict["hands_used"]), 2, "to_dict содержит занятые руки (двуручное оружие)")
		var restored: KnaveHero = KnaveHero.from_dict(hero_dict)
		_check_eq(restored.to_dict(), hero_dict, "roundtrip KnaveHero.to_dict/from_dict совпадает")
		_check_eq(restored.get_armor_class(), hero.get_armor_class(), "после восстановления героя защита та же")

	# Детерминизм: одинаковый seed — одинаковый черновик.
	var fresh_a: HeroCreationDraft = KnaveHeroFactory.begin(9, 3, "Тест", KnaveDice.new(444))
	var fresh_b: HeroCreationDraft = KnaveHeroFactory.begin(9, 3, "Тест", KnaveDice.new(444))
	_check_eq(fresh_a.to_dict(), fresh_b.to_dict(), "одинаковый seed даёт одинаковый черновик героя")
	var draft_snapshot: Dictionary = draft.to_dict()
	_check_eq(int(draft_snapshot["slots_capacity"]), draft.get_capacity_slots(), "to_dict черновика содержит slots_capacity")
	_check_eq(int(draft_snapshot["slots_required"]), draft.get_required_slots(), "to_dict черновика содержит slots_required")
	_check_eq(int(draft_snapshot["over_capacity"]), 0, "to_dict черновика содержит over_capacity")


func _test_hero_roster() -> void:
	var participants: Array = [
		{"peer_id": 1, "role": "player", "slot": 1, "name": "Аня"},
		{"peer_id": 2, "role": "gm", "slot": 0, "name": "Мастер"},
		{"peer_id": 3, "role": "player", "slot": 2, "name": "Борис"},
		{"peer_id": 4, "role": "observer", "slot": 0, "name": "Зритель"},
	]
	var roster: HeroRoster = HeroRoster.new()
	roster.configure(participants, 777)
	_check(roster.has_draft(1) and roster.has_draft(3), "черновики созданы только игрокам")
	_check(not roster.has_draft(2) and not roster.has_draft(4), "Мастер и наблюдатель не получают черновик героя")
	_check(not roster.has_hero(1), "до подтверждения героя нет")
	_check_eq(roster.get_dice().log_size(), 26, "журнал бросков ростера: 13 записей на каждого из 2 игроков")
	var snapshot: Dictionary = roster.get_snapshot()
	_check_eq((snapshot["drafts"] as Dictionary).size(), 2, "в снапшоте 2 черновика")
	_check_eq((snapshot["heroes"] as Dictionary).size(), 0, "в снапшоте пока 0 героев")
	var roster_same: HeroRoster = HeroRoster.new()
	roster_same.configure(participants, 777)
	_check_eq(roster_same.get_snapshot(), snapshot, "одинаковый seed сессии даёт одинаковый ростер")
	_check_eq(roster.swap_abilities(2, "str", "dex"), "Игрок не найден в партии", "Мастер не может менять характеристики героя")
	_check(not bool(roster.confirm_hero(2)["ok"]), "Мастер не может подтвердить героя")
	_check_eq(roster.hero_item_action(1, "hold", 1), "Сначала подтвердите создание героя", "действия с предметами до создания героя отклонены")
	_check_eq(roster.select_weapon(1, "excalibur"), "Это оружие недоступно для старта", "ростер валидирует оружие")
	_check_eq(roster.swap_abilities(1, "str", "dex"), "", "ростер принимает обмен характеристик")
	_check_eq(roster.select_weapon(1, "medium_weapon"), "", "ростер принимает выбор оружия")
	_check(roster.set_gear_discarded(1, "unknown", true) != "", "ростер отклоняет неизвестное снаряжение")
	var discarded_count: int = _discard_roster_until_fits(roster, 1)
	_check(discarded_count >= 0, "ростер: выбросы снаряжения обработаны")
	_check_eq(roster.get_draft(1).get_over_capacity(), 0, "черновик игрока 1 помещается в слоты")
	var confirm_result: Dictionary = roster.confirm_hero(1)
	_check(bool(confirm_result["ok"]), "ростер подтверждает героя игрока 1")
	_check(roster.has_hero(1) and not roster.has_draft(1), "после подтверждения черновик заменён героем")
	_check(not bool(roster.confirm_hero(1)["ok"]), "повторное подтверждение героя отклонено")
	_check_eq(str(roster.confirm_hero(1)["error"]), "Герой уже создан", "причина повторного подтверждения")
	_check_eq(roster.select_weapon(1, "light_weapon"), "Герой уже создан — оружие зафиксировано", "после создания оружие не меняется")
	_check_eq(roster.swap_abilities(1, "str", "wis"), "Герой уже создан — характеристики зафиксированы", "после создания характеристики не меняются")
	_check_eq(roster.set_gear_discarded(1, "general_1", true), "Герой уже создан — снаряжение зафиксировано", "после создания снаряжение не меняется")
	var hero: KnaveHero = roster.get_hero(1)
	_check(hero != null, "ростер возвращает созданного героя")
	if hero != null:
		_check_eq(hero.inventory.count_item("medium_weapon"), 1, "у героя есть выбранное оружие")
		var weapon_uid: int = hero.inventory.find_first_uid("medium_weapon")
		_check_eq(roster.hero_item_action(1, "drop", weapon_uid), "Неизвестное действие с предметом: drop", "неизвестное действие с предметом отклонено")
		_check_eq(roster.hero_item_action(1, "stow", weapon_uid), "", "оружие убрано из рук через ростер")
		_check(not hero.inventory.is_held(weapon_uid), "оружие действительно не в руках")
		_check_eq(roster.hero_item_action(1, "stow", weapon_uid), "Предмет не в руках", "повторно убрать оружие нельзя")
		_check_eq(roster.hero_item_action(1, "hold", weapon_uid), "", "оружие снова взято в руки через ростер")
		_check(hero.inventory.is_held(weapon_uid), "оружие действительно в руках")
		var armor_uid: int = 0
		for entry: InventoryEntry in hero.inventory.get_entries():
			if entry.item.is_wearable():
				armor_uid = entry.uid
				break
		if armor_uid != 0:
			_check_eq(roster.hero_item_action(1, "unwear", armor_uid), "", "броня снята через ростер")
			_check_eq(roster.hero_item_action(1, "wear", armor_uid), "", "броня снова надета через ростер")
	_check_eq(roster.hero_item_action(3, "hold", 1), "Сначала подтвердите создание героя", "действие до подтверждения отклонено и для второго игрока")
	_check(roster.remove_player(3), "игрок 3 удалён из ростера")
	_check(not roster.has_draft(3), "черновик удалённого игрока удалён")
	_check(not roster.remove_player(2), "не-игрок не удаляется из ростера")
	_check_eq((roster.get_snapshot()["drafts"] as Dictionary).size(), 0, "в снапшоте не осталось черновиков")
	_check_eq((roster.get_snapshot()["heroes"] as Dictionary).size(), 1, "в снапшоте остался герой игрока 1")
	_check(roster.remove_player(1), "игрок 1 удалён из ростера")
	_check_eq((roster.get_snapshot()["heroes"] as Dictionary).size(), 0, "после удаления игрока героев нет")


func _test_project_settings() -> void:
	_check_eq(int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 0)), 60, "physics ticks = 60")
	_check_eq(str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")), "forward_plus", "рендерер Forward+")
	_check_eq(str(ProjectSettings.get_setting("layer_names/3d_physics/layer_1", "")), "world_static", "слой 1 — world_static")
	_check_eq(str(ProjectSettings.get_setting("layer_names/3d_physics/layer_2", "")), "actors", "слой 2 — actors")
	var required_actions: Array[StringName] = [
		&"move_up", &"move_down", &"move_left", &"move_right",
		&"camera_toggle_free", &"camera_pan_up", &"camera_pan_down", &"camera_pan_left", &"camera_pan_right",
		&"camera_zoom_in", &"camera_zoom_out", &"camera_drag", &"toggle_hero_panel",
	]
	for action: StringName in required_actions:
		_check(InputMap.has_action(action), "действие ввода '%s' существует" % String(action))


func _test_event_bus_and_app() -> void:
	var original_role: GameRole.Kind = App.role
	var connect_error: Error = EventBus.local_role_changed.connect(_on_local_role_changed)
	_check_eq(connect_error, OK, "подписка на local_role_changed")
	App.set_role(GameRole.Kind.GM)
	_check_eq(_role_signal_value, &"gm", "сигнал роли при set_role(GM)")
	_check(App.is_gm(), "App.is_gm() после set_role(GM)")
	_check_eq(App.get_role_key(), &"gm", "App.get_role_key()")
	EventBus.local_role_changed.disconnect(_on_local_role_changed)
	App.set_role(original_role)
	_check(not App.get_version().is_empty(), "версия приложения задана")
	var boot_info: Dictionary = App.get_boot_info()
	_check(boot_info.has("role") and boot_info.has("version"), "get_boot_info содержит role/version")


func _test_session_service() -> void:
	# Сценарий 1: хост-игрок, 3 игрока, Мастер, наблюдатель, лимиты и смена ролей.
	var service: SessionService = SessionService.new()
	_check_eq(service.add_host("  Хозяин  ", &"player"), "", "хост добавлен")
	var snap: Dictionary = service.get_snapshot()
	_check_eq(str(snap["phase"]), SessionService.PHASE_LOBBY, "стартовая фаза — лобби")
	_check_eq(int(snap["player_count"]), 1, "хост-игрок занимает слот 1")
	_check_eq(int(snap["participants"][0]["slot"]), 1, "слот хоста = 1")
	_check_eq(str(snap["participants"][0]["name"]), "Хозяин", "имя хоста очищено")
	_check(bool(snap["can_start"]), "хост-игрок может стартовать один")

	var join_anya: Dictionary = service.handle_join_request(10, "Аня", &"player")
	_check(bool(join_anya["ok"]), "Аня входит игроком")
	_check_eq(int(service.get_participant(10)["slot"]), 2, "Аня получает слот 2")
	_check(not service.can_start(), "неготовый игрок блокирует старт")

	var join_boris: Dictionary = service.handle_join_request(11, "Борис", &"gm")
	_check(bool(join_boris["ok"]), "Борис входит Мастером")
	_check_eq(int(service.get_snapshot()["gm_count"]), 1, "Мастер один")
	_check_eq(int(service.get_participant(11)["slot"]), 0, "у Мастера нет слота игрока")

	var join_second_gm: Dictionary = service.handle_join_request(12, "Второй Мастер", &"gm")
	_check(not bool(join_second_gm["ok"]), "второй Мастер отклонён")
	_check_eq(int(service.get_snapshot()["connected_count"]), 3, "отклонённый не добавлен в лобби")

	_check_eq(service.set_ready(10, true), "", "Аня готова")
	_check(not service.can_start(), "неготовый Мастер блокирует старт")
	_check_eq(service.set_ready(11, true), "", "Борис готов")
	_check(service.can_start(), "все готовы — старт разрешён")
	_check_eq(service.set_ready(1, false), "", "хост всегда готов")
	_check(bool(service.get_participant(1)["ready"]), "готовность хоста не сбрасывается")

	_check_eq(service.set_role(11, &"observer"), "", "Мастер становится наблюдателем")
	_check_eq(int(service.get_snapshot()["gm_count"]), 0, "место Мастера освободилось")
	_check(service.can_start(), "наблюдатель не блокирует старт")
	_check_eq(service.set_role(11, &"gm"), "", "наблюдатель возвращается в Мастера")
	_check(not service.can_start(), "после смены роли готовность сброшена")
	_check_eq(service.set_ready(11, true), "", "Мастер снова готов")

	var join_vasya: Dictionary = service.handle_join_request(12, "Вася", &"player")
	_check(bool(join_vasya["ok"]), "Вася входит игроком")
	_check_eq(int(service.get_participant(12)["slot"]), 3, "Вася получает слот 3")
	var join_dasha: Dictionary = service.handle_join_request(13, "Даша", &"player")
	_check(bool(join_dasha["ok"]), "Даша входит игроком")
	_check_eq(int(service.get_participant(13)["slot"]), 4, "Даша получает слот 4")

	var join_over_limit: Dictionary = service.handle_join_request(14, "Лишний", &"observer")
	_check(not bool(join_over_limit["ok"]), "шестой участник отклонён")
	_check(str(join_over_limit["error"]).contains("заполнено"), "причина отказа — лобби заполнено")

	_check_eq(service.set_role(10, &"gm"), "Место Мастера уже занято другим участником", "занятое место Мастера не отдаётся")
	_check_eq(service.set_role(10, &"observer"), "", "игрок становится наблюдателем")
	_check_eq(int(service.get_participant(10)["slot"]), 0, "слот игрока освобождён")
	_check_eq(service.set_role(10, &"player"), "", "наблюдатель возвращается в игрока")
	_check_eq(int(service.get_participant(10)["slot"]), 2, "свободный слот 2 переиспользован")
	_check_eq(service.set_role(10, &"player"), "", "повторная роль — идемпотентно")

	_check(service.remove_participant(13), "Даша отключилась")
	_check(not service.remove_participant(1), "хост не удаляется как обычный участник")
	var join_replacement: Dictionary = service.handle_join_request(14, "Даша II", &"player")
	_check(bool(join_replacement["ok"]), "освободившийся слот доступен")
	_check_eq(int(service.get_participant(14)["slot"]), 4, "новый игрок занимает слот 4")
	_check_eq(service.set_ready(10, true), "", "Аня снова готова")
	_check_eq(service.set_ready(12, true), "", "Вася готов")
	_check_eq(service.set_ready(14, true), "", "Даша II готова")
	_check(service.can_start(), "лобби 4 игрока + Мастер готово к старту")

	_check_eq(service.start_session(4242), "", "сессия запускается")
	_check_eq(str(service.get_snapshot()["phase"]), SessionService.PHASE_IN_SESSION, "фаза in_session")
	_check_eq(int(service.get_snapshot()["world_seed"]), 4242, "seed сохранён в снапшоте")
	_check_eq(str(service.get_snapshot()["world_id"]), "crossroads", "world_id по умолчанию")
	_check(not service.can_start(), "в активной сессии старт недоступен")
	var late_join: Dictionary = service.handle_join_request(20, "Опоздавший", &"observer")
	_check(not bool(late_join["ok"]), "позднее подключение отклонено")
	_check_eq(service.set_role(10, &"gm"), "Роль можно менять только в лобби", "смена роли в сессии запрещена")
	_check_eq(service.start_session(1), "Сессия уже запущена", "повторный старт запрещён")

	# Сценарий 2: хост-Мастер, игроки 1–4, лимит игроков и наблюдатель.
	var gm_service: SessionService = SessionService.new()
	_check_eq(gm_service.add_host("Мастер", &"gm"), "", "хост-Мастер добавлен")
	_check(not gm_service.can_start(), "без игроков старт с хостом-Мастером запрещён")
	for peer_id: int in [20, 21, 22]:
		var result: Dictionary = gm_service.handle_join_request(peer_id, "Игрок %d" % (peer_id - 19), &"player")
		_check(bool(result["ok"]), "игрок %d входит" % peer_id)
	var observer_result: Dictionary = gm_service.handle_join_request(23, "Наблюдатель", &"observer")
	_check(bool(observer_result["ok"]), "наблюдатель входит пятым")
	_check(not bool(gm_service.handle_join_request(24, "Лишний", &"observer")["ok"]), "шестой отклонён")

	# Сценарий 3: 4 игрока без Мастера, пятый игрок отклоняется из-за занятых слотов.
	var full_players_service: SessionService = SessionService.new()
	_check_eq(full_players_service.add_host("Хост", &"player"), "", "хост-игрок для полной пати")
	for peer_id: int in [30, 31, 32]:
		_check(bool(full_players_service.handle_join_request(peer_id, "Боец", &"player")["ok"]), "боец %d входит" % peer_id)
	var fifth_player: Dictionary = full_players_service.handle_join_request(33, "Пятый", &"player")
	_check(not bool(fifth_player["ok"]), "пятый игрок отклонён")
	_check(str(fifth_player["error"]).contains("места игроков"), "причина — заняты все места игроков")
	_check(bool(full_players_service.handle_join_request(33, "Наблюдатель", &"observer")["ok"]), "тот же пир может войти наблюдателем")

	_check_eq(SessionService.sanitize_display_name("  Иван\nПетров\t", "X"), "Иван Петров", "санитизация имени")
	_check_eq(SessionService.sanitize_display_name("   \n\t ", "Странник"), "Странник", "пустое имя → fallback")
	_check_eq(SessionService.sanitize_display_name("ОченьДлинноеИмяПерсонажаБолееДвадцатиЧетырёх", "X").length(), 24, "имя обрезано до 24 символов")
	_check_eq(SessionService.role_label("gm"), "Мастер", "подпись роли gm")


func _test_movement_simulation() -> void:
	var sim: MovementSimulation = MovementSimulation.new()
	var participants: Array = [
		{"peer_id": 1, "role": "player", "slot": 1},
		{"peer_id": 2, "role": "gm", "slot": 0},
		{"peer_id": 3, "role": "player", "slot": 3},
	]
	sim.configure(participants)
	_check(sim.has_hero(1) and sim.has_hero(3), "симуляция создаёт героев только игрокам")
	_check(not sim.has_hero(2), "Мастер не получает героя в симуляции")
	var hero_one: HeroMotionState = sim.get_hero_state(1)
	_check(hero_one.position.is_equal_approx(HeroSpawnLayout.spawn_position(1)), "стартовая позиция слота 1")
	_check(is_equal_approx(hero_one.yaw, HeroSpawnLayout.spawn_yaw(1)), "стартовый поворот слота 1")
	_check(not sim.set_input(99, 1, Vector2(1.0, 0.0)), "ввод неизвестного peer отклонён")
	_check(sim.set_input(1, 1, Vector2(10.0, 0.0)), "ввод принят")
	_check(not sim.set_input(1, 1, Vector2(0.0, 1.0)), "повторный/старый seq отклонён")
	_check(not sim.set_input(1, 0, Vector2(0.0, 1.0)), "нулевой seq отклонён")
	var start_x: float = hero_one.position.x
	for _tick: int in range(10):
		sim.step(HeroMotion.FIXED_STEP)
	_check(hero_one.position.x > start_x + 0.1, "герой движется по вводу сервера")
	_check(is_equal_approx(hero_one.velocity.x, HeroMotion.MOVE_SPEED), "скорость ограничена MOVE_SPEED")
	_check(is_zero_approx(hero_one.velocity.z), "ввод длиннее 1 нормализован — нет ускорения по Z")
	_check_eq(sim.get_ack_seq(1), 1, "ack-seq подтверждает последний ввод")
	var snapshot: Dictionary = sim.build_snapshot()
	_check(snapshot.has("tick") and snapshot.has("heroes"), "снапшот содержит tick и heroes")
	_check(int(snapshot["heroes"][1]["ack"]) == 1, "снапшот содержит ack героя")
	_check(not snapshot["heroes"].has(2), "в снапшоте только герои-игроки")

	_check(sim.set_input(1, 2, Vector2.ZERO), "нулевой ввод принят")
	for _tick: int in range(10):
		sim.step(HeroMotion.FIXED_STEP)
	_check(hero_one.velocity.length() < 0.001, "после нулевого ввода герой останавливается")
	var stopped_x: float = hero_one.position.x
	for _tick: int in range(5):
		sim.step(HeroMotion.FIXED_STEP)
	_check(is_equal_approx(hero_one.position.x, stopped_x), "остановленный герой не дрейфует")

	_check(sim.set_input(1, 3, Vector2(1.0, 0.0)), "ввод для проверки границы принят")
	for _tick: int in range(400):
		sim.step(HeroMotion.FIXED_STEP)
	_check(is_equal_approx(hero_one.position.x, HeroMotion.BOUNDS_HALF_EXTENT), "позиция ограничена границей арены")

	_check(sim.remove_hero(3), "герой удаляется при отключении")
	_check(not sim.build_snapshot()["heroes"].has(3), "удалённого героя нет в снапшоте")


func _test_motion_reconciliation() -> void:
	var predicted: HeroMotionState = HeroSpawnLayout.initial_state(1)
	var history: Array[Dictionary] = []
	for seq: int in range(1, 11):
		HeroMotion.step(predicted, Vector3(1.0, 0.0, 0.0), HeroMotion.FIXED_STEP)
		history.append({
			"seq": seq,
			"direction": Vector3(1.0, 0.0, 0.0),
			"state": predicted.copy(),
		})
	var server_state: HeroMotionState = HeroSpawnLayout.initial_state(1)
	for _tick: int in range(6):
		HeroMotion.step(server_state, Vector3(1.0, 0.0, 0.0), HeroMotion.FIXED_STEP)

	var result: Dictionary = HeroMotion.reconcile_prediction(server_state, 6, history)
	var corrected_state: HeroMotionState = result["state"] as HeroMotionState
	var remaining: Array = result["history"]
	_check(bool(result["found"]), "reconcile находит подтверждённый seq")
	_check_eq(remaining.size(), 4, "reconcile оставляет 4 неподтверждённых ввода")
	_check_eq(int(remaining[0]["seq"]), 7, "replay начинается с seq 7")
	var expected_state: HeroMotionState = server_state.copy()
	for _tick: int in range(4):
		HeroMotion.step(expected_state, Vector3(1.0, 0.0, 0.0), HeroMotion.FIXED_STEP)
	_check(corrected_state.position.is_equal_approx(expected_state.position), "replay даёт ожидаемую позицию")
	_check(is_equal_approx(corrected_state.yaw, expected_state.yaw), "replay даёт ожидаемый поворот")
	_check(corrected_state.velocity.is_equal_approx(expected_state.velocity), "replay даёт ожидаемую скорость")

	var missing_result: Dictionary = HeroMotion.reconcile_prediction(server_state, 99, history)
	var missing_history: Array = missing_result["history"]
	var missing_state: HeroMotionState = missing_result["state"] as HeroMotionState
	_check(not bool(missing_result["found"]), "неизвестный ack не найден в истории")
	_check_eq(missing_history.size(), 0, "при неизвестном ack история очищается")
	_check(missing_state.position.is_equal_approx(server_state.position), "при неизвестном ack — снап к серверу")


func _test_net_session_local() -> void:
	_check_eq(NetSession.mode, NetSession.Mode.NONE, "NetSession стартует offline")
	_check_eq(NetSession.phase, NetSession.Phase.OFFLINE, "NetSession phase offline")
	_check(NetSession.state_changed.connect(_on_net_state_changed) == OK, "подписка на state_changed")
	_check(NetSession.session_started.connect(_on_net_session_started) == OK, "подписка на session_started")
	_check(NetSession.session_ended.connect(_on_net_session_ended) == OK, "подписка на session_ended")
	_check(NetSession.error_occurred.connect(_on_net_error) == OK, "подписка на error_occurred")
	_check(NetSession.world_state_changed.connect(_on_net_world_state_changed) == OK, "подписка на world_state_changed")
	_check(NetSession.hero_roster_changed.connect(_on_net_hero_roster_changed) == OK, "подписка на hero_roster_changed")
	_net_state_events = 0
	_net_started_events = 0
	_net_ended_events = 0
	_net_error_events = 0
	_net_world_events = 0
	_net_last_world = {}
	_net_hero_roster_events = 0
	_net_last_hero_roster = {}

	var host_error: Error = NetSession.host_session("  Тестовый Хост  ", &"player", 0)
	_check_eq(host_error, OK, "host_session поднимает listen-сервер на свободном порту")
	if host_error == OK:
		_check_eq(NetSession.mode, NetSession.Mode.HOST, "режим HOST")
		_check_eq(NetSession.phase, NetSession.Phase.LOBBY, "фаза LOBBY")
		_check(_net_state_events >= 1, "state_changed отправлен после host_session")
		_check_eq(int(NetSession.snapshot.get("player_count", 0)), 1, "хост-игрок в снапшоте")
		_check_eq(str(NetSession.get_local_participant().get("name", "")), "Тестовый Хост", "имя хоста в снапшоте")
		_check_eq(App.role, GameRole.Kind.PLAYER, "App.role синхронизирован с ролью игрока")

		var errors_before: int = _net_error_events
		NetSession.request_role(&"gm")
		_check_eq(int(NetSession.snapshot.get("gm_count", 0)), 1, "хост стал Мастером")
		_check_eq(int(NetSession.snapshot.get("player_count", -1)), 0, "игроков не осталось")
		_check_eq(App.role, GameRole.Kind.GM, "App.role синхронизирован с GM")
		_check(not bool(NetSession.snapshot.get("can_start", true)), "без игроков старт запрещён")
		NetSession.start_session()
		_check_eq(NetSession.phase, NetSession.Phase.LOBBY, "неудачный старт оставляет лобби")
		_check(_net_error_events > errors_before, "ошибка старта отправлена в UI")

		NetSession.request_role(&"player")
		_check_eq(App.role, GameRole.Kind.PLAYER, "хост вернулся в игроки")
		_net_started_events = 0
		NetSession.start_session()
		_check_eq(NetSession.phase, NetSession.Phase.IN_SESSION, "успешный старт сессии")
		_check_eq(_net_started_events, 1, "session_started отправлен один раз")
		_check_eq(str(_net_last_started.get("local_role", "")), "player", "в session_started роль player")
		_check(int(NetSession.snapshot.get("world_seed", 0)) != 0, "seed сессии сгенерирован")
		_check_eq(str(_net_last_started.get("world_id", "")), "crossroads", "world_id в session_started")

		errors_before = _net_error_events
		NetSession.request_role(&"gm")
		_check(_net_error_events > errors_before, "смена роли в сессии отклонена")
		_check_eq(NetSession.get_local_role_string(), "player", "роль в сессии не изменилась")

		# M1.3: сервер выдаёт черновик героя, принимает обмен/выбор/выбросы, подтверждение и действия с предметами.
		_check(_net_hero_roster_events >= 1, "hero_roster_changed приходит после старта сессии")
		var initial_roster: Dictionary = NetSession.latest_hero_roster
		_check((initial_roster.get("drafts", {}) as Dictionary).has(1), "в ростере есть черновик хоста-игрока")
		_check((initial_roster.get("heroes", {}) as Dictionary).is_empty(), "на старте сессии героев ещё нет")
		errors_before = _net_error_events
		NetSession.swap_hero_abilities("str", "str")
		_check(_net_error_events > errors_before, "некорректный обмен характеристик отклонён")
		var draft_view: Dictionary = (NetSession.latest_hero_roster["drafts"] as Dictionary)[1]
		_check(not bool(draft_view["abilities_swapped"]), "после ошибки обмен не потрачен")
		NetSession.swap_hero_abilities("str", "dex")
		draft_view = (NetSession.latest_hero_roster["drafts"] as Dictionary)[1]
		_check(bool(draft_view["abilities_swapped"]), "обмен характеристик применён через NetSession")
		_check_eq(str((draft_view["swap"] as Dictionary)["first"]), "str", "swap.first = str")
		_check_eq(str((draft_view["swap"] as Dictionary)["second"]), "dex", "swap.second = dex")
		NetSession.select_hero_weapon("heavy_weapon")
		draft_view = (NetSession.latest_hero_roster["drafts"] as Dictionary)[1]
		_check_eq(str(draft_view["weapon_item_id"]), "heavy_weapon", "выбор оружия применён через NetSession")
		errors_before = _net_error_events
		NetSession.select_hero_weapon("excalibur")
		_check(_net_error_events > errors_before, "недоступное оружие отклонено")
		draft_view = (NetSession.latest_hero_roster["drafts"] as Dictionary)[1]
		_check_eq(str(draft_view["weapon_item_id"]), "heavy_weapon", "после ошибки оружие не изменилось")
		var net_discards: int = _discard_net_draft_until_fits()
		_check(net_discards >= 0, "выбросы снаряжения через NetSession обработаны")
		draft_view = (NetSession.latest_hero_roster["drafts"] as Dictionary)[1]
		_check_eq(int(draft_view["over_capacity"]), 0, "черновик хоста помещается в слоты")
		NetSession.confirm_hero()
		var roster_after: Dictionary = NetSession.latest_hero_roster
		_check((roster_after["heroes"] as Dictionary).has(1), "подтверждённый герой появился в ростере")
		_check(not (roster_after["drafts"] as Dictionary).has(1), "черновик хоста заменён героем")
		var hero_view: Dictionary = (roster_after["heroes"] as Dictionary)[1]
		_check_eq(int(hero_view["max_hp"]), int(draft_view["hp_roll"]), "max_hp героя = броску 1d8")
		_check_eq(int(hero_view["hp"]), int(draft_view["hp_roll"]), "hp героя = броску 1d8")
		_check_eq(int(hero_view["level"]), 1, "герой из NetSession — 1 уровня")
		_check_eq(int(hero_view["slots_used"]), int(draft_view["slots_required"]), "занятые слоты героя = slots_required черновика")
		_check_eq(int(hero_view["slots_capacity"]), int(draft_view["slots_capacity"]), "ёмкость слотов героя = защита CON")
		var hero_entries: Array = (hero_view["inventory"] as Dictionary)["entries"]
		var net_ration_count: int = 0
		var net_weapon_uid: int = 0
		for entry_variant: Variant in hero_entries:
			var entry: Dictionary = entry_variant
			if str(entry.get("item_id", "")) == "rations":
				net_ration_count += int(entry.get("quantity", 0))
			elif str(entry.get("item_id", "")) == "heavy_weapon":
				net_weapon_uid = int(entry.get("uid", 0))
		_check_eq(net_ration_count, 2, "в инвентаре героя 2 пайка")
		_check(net_weapon_uid > 0, "в инвентаре героя есть выбранное оружие")
		_check(((hero_view["inventory"] as Dictionary)["held_uids"] as Array).has(net_weapon_uid), "оружие взято в руки на старте")
		_check_eq(int(hero_view["hands_used"]), 2, "двуручное оружие занимает обе руки на старте (щит не взят)")
		errors_before = _net_error_events
		NetSession.confirm_hero()
		_check(_net_error_events > errors_before, "повторное подтверждение героя отклонено")
		NetSession.hero_item_action("stow", net_weapon_uid)
		hero_view = (NetSession.latest_hero_roster["heroes"] as Dictionary)[1]
		_check(not ((hero_view["inventory"] as Dictionary)["held_uids"] as Array).has(net_weapon_uid), "оружие убрано из рук через NetSession")
		_check_eq(int(hero_view["hands_free"]), 2, "после того как двуручное оружие убрано, свободны обе руки")
		NetSession.hero_item_action("hold", net_weapon_uid)
		hero_view = (NetSession.latest_hero_roster["heroes"] as Dictionary)[1]
		_check(((hero_view["inventory"] as Dictionary)["held_uids"] as Array).has(net_weapon_uid), "оружие снова взято в руки через NetSession")
		_check_eq(int(hero_view["hands_used"]), 2, "двуручное оружие снова занимает обе руки")

		# M1.6: A-Life seed — в world_info есть секция alife, а в L2 вокруг одного героя 6 NPC из 8.
		_check((NetSession.latest_world_info.get("npcs", {}) as Dictionary).size() >= 5 and (NetSession.latest_world_info.get("npcs", {}) as Dictionary).size() <= 10, "world_info содержит 5–10 материализованных L2 NPC")
		_check(NetSession.latest_world_info.has("alife"), "world_info содержит секцию A-Life")
		var alife_info: Dictionary = NetSession.latest_world_info.get("alife", {}) as Dictionary
		_check_eq(int((alife_info.get("counts", {}) as Dictionary).get("records", 0)), 8, "A-Life: 8 постоянных записей NPC")
		_check_eq(int((alife_info.get("counts", {}) as Dictionary).get("squads", 0)), 2, "A-Life: 2 отряда-токена L1")
		_check_eq(str(alife_info.get("region_id", "")), "crossroads", "A-Life: регион crossroads")
		_check(NetSession.latest_world_info.has("paused"), "world_info содержит признак паузы")
		_check_eq((NetSession.latest_world_info.get("props", {}) as Dictionary).size(), 0, "на старте заспавненных объектов нет")
		errors_before = _net_error_events
		NetSession.gm_command("pause", {"paused": true})
		_check(_net_error_events > errors_before, "команда Мастера от игрока отклонена")
		_check_eq(_net_last_error, "Команды Мастера доступны только Мастеру", "текст ошибки: команды только Мастеру")
		_check(not NetSession.is_paused_by_gm(), "пауза Мастера не включается игроком")
		_check(NetSession.latest_gm.is_empty(), "снапшот Мастера не приходит игроку")

		# M1.2: хост-игрок шлёт ввод напрямую в серверную симуляцию; снапшоты приходят сигналом.
		_net_world_events = 0
		_net_last_world = {}
		var spawn_x: float = HeroSpawnLayout.spawn_position(1).x
		NetSession.send_move_input(1, Vector3(1.0, 0.0, 0.0))
		for _frame: int in range(12):
			await get_tree().physics_frame
		_check(_net_world_events >= 1, "world_state_changed приходят при активной сессии")
		_check(not NetSession.latest_world_snapshot.is_empty(), "latest_world_snapshot заполнен")
		var world_heroes: Dictionary = _net_last_world.get("heroes", {})
		_check(world_heroes.has(1), "в мире есть герой хоста")
		if world_heroes.has(1):
			var own_state: Dictionary = world_heroes[1]
			var own_position: Vector3 = own_state.get("p", Vector3.ZERO)
			_check(own_position.x > spawn_x + 0.05, "герой хоста сдвинулся по вводу")
			_check_eq(int(own_state.get("ack", 0)), 1, "ack героя хоста = 1")
		NetSession.send_move_input(2, Vector3.ZERO)
		for _frame: int in range(15):
			await get_tree().physics_frame
		var stopped_heroes: Dictionary = _net_last_world.get("heroes", {})
		if stopped_heroes.has(1):
			var stopped_state: Dictionary = stopped_heroes[1]
			_check_eq(int(stopped_state.get("ack", 0)), 2, "ack героя хоста = 2 после остановки")
			var stopped_velocity: Vector3 = stopped_state.get("v", Vector3.ZERO)
			_check(stopped_velocity.length() < 0.001, "герой хоста остановился в симуляции")
		_check(int(NetSession.latest_world_snapshot.get("tick", 0)) >= 1, "симуляция тикает")

		NetSession.leave_session("тест завершён")
		_check_eq(NetSession.mode, NetSession.Mode.NONE, "после выхода режим NONE")
		_check_eq(NetSession.phase, NetSession.Phase.OFFLINE, "после выхода phase OFFLINE")
		_check(NetSession.snapshot.is_empty(), "снапшот очищен")
		_check(NetSession.latest_world_snapshot.is_empty(), "снапшот мира очищен")
		_check(NetSession.latest_hero_roster.is_empty(), "снапшот партии героев очищен")
		_check(NetSession.latest_world_info.is_empty(), "надёжный снапшот мира очищен после выхода")
		_check(NetSession.latest_gm.is_empty(), "снапшот Мастера очищен после выхода")
		_check_eq(_net_ended_events, 1, "session_ended отправлен один раз")
		_check_eq(str(_net_last_ended.get("reason", "")), "тест завершён", "причина session_ended")
		_check_eq(App.role, GameRole.Kind.PLAYER, "после выхода роль сброшена в игрока")

	NetSession.state_changed.disconnect(_on_net_state_changed)
	NetSession.session_started.disconnect(_on_net_session_started)
	NetSession.session_ended.disconnect(_on_net_session_ended)
	NetSession.error_occurred.disconnect(_on_net_error)
	NetSession.world_state_changed.disconnect(_on_net_world_state_changed)
	NetSession.hero_roster_changed.disconnect(_on_net_hero_roster_changed)
	_check(not NetSession.state_changed.is_connected(_on_net_state_changed), "отписка от state_changed")
	_check(not NetSession.hero_roster_changed.is_connected(_on_net_hero_roster_changed), "отписка от hero_roster_changed")
	NetSession.clear_notice()


func _on_net_world_state_changed(world_snapshot: Dictionary) -> void:
	_net_world_events += 1
	_net_last_world = world_snapshot


func _on_net_hero_roster_changed(hero_roster: Dictionary) -> void:
	_net_hero_roster_events += 1
	_net_last_hero_roster = hero_roster


func _discard_net_draft_until_fits() -> int:
	var discarded: int = 0
	var guard: int = 0
	while guard < 40:
		guard += 1
		var drafts: Dictionary = NetSession.latest_hero_roster.get("drafts", {})
		if not drafts.has(1):
			return -1
		var draft: Dictionary = drafts[1]
		if int(draft.get("over_capacity", 0)) <= 0:
			return discarded
		var found: bool = false
		for choice_variant: Variant in draft.get("gear_choices", []):
			var choice: Dictionary = choice_variant
			var key: String = str(choice.get("key", ""))
			if key.is_empty() or bool(choice.get("discarded", false)):
				continue
			NetSession.set_hero_gear_discarded(key, true)
			discarded += 1
			found = true
			break
		if not found:
			return -1
	return -1


func _on_net_state_changed(_snapshot: Dictionary) -> void:
	_net_state_events += 1


func _on_net_session_started(info: Dictionary) -> void:
	_net_started_events += 1
	_net_last_started = info


func _on_net_session_ended(reason: String, was_error: bool) -> void:
	_net_ended_events += 1
	_net_last_ended = {"reason": reason, "was_error": was_error}


func _on_net_error(message: String) -> void:
	_net_error_events += 1
	_net_last_error = message


func _test_camera_rig() -> void:
	var packed: PackedScene = load("res://src/camera/camera_rig.tscn") as PackedScene
	_check(packed != null, "сцена CameraRig загружается")
	if packed == null:
		return
	var rig: CameraRig = packed.instantiate() as CameraRig
	_check(rig != null, "CameraRig инстанцируется")
	if rig == null:
		return
	add_child(rig)
	await get_tree().process_frame
	var cam: Camera3D = rig.get_node_or_null("%Camera") as Camera3D
	_check(cam != null, "Camera3D найдена по %Camera")
	if cam == null:
		rig.queue_free()
		return
	_check_eq(cam.projection, Camera3D.PROJECTION_ORTHOGONAL, "камера ортографическая")
	_check(cam.current, "камера активна")
	_check(not rig.is_free_mode(), "режим по умолчанию — FOLLOW")
	var basis_before: Basis = rig.get_view_basis()
	var zoom_before: float = rig.get_zoom_target()
	rig._unhandled_input(_make_mouse_button(MOUSE_BUTTON_WHEEL_UP))
	_check(is_equal_approx(rig.get_zoom_target(), zoom_before - rig.zoom_step), "колесо вверх приближает камеру")
	rig._unhandled_input(_make_mouse_button(MOUSE_BUTTON_WHEEL_DOWN))
	_check(is_equal_approx(rig.get_zoom_target(), zoom_before), "колесо вниз отдаляет камеру")
	rig._apply_zoom_step(-1000.0)
	_check(is_equal_approx(rig.get_zoom_target(), rig.min_zoom_size), "зум ограничен min_zoom_size")
	rig._apply_zoom_step(1000.0)
	_check(is_equal_approx(rig.get_zoom_target(), rig.max_zoom_size), "зум ограничен max_zoom_size")

	_input_key(rig, KEY_TAB)
	await get_tree().process_frame
	_check(rig.is_free_mode(), "Tab переключает в FREE")
	_check(rig.get_view_basis().is_equal_approx(basis_before), "угол не меняется при FREE")
	_check(cam.global_transform.basis.is_equal_approx(basis_before), "базис камеры равен фиксированному")

	var focus_before_drag: Vector3 = rig.get_focus_target()
	rig._unhandled_input(_make_mouse_button(MOUSE_BUTTON_MIDDLE, true))
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.relative = Vector2(40.0, 20.0)
	rig._unhandled_input(motion)
	rig._unhandled_input(_make_mouse_button(MOUSE_BUTTON_MIDDLE, false))
	_check(not rig.get_focus_target().is_equal_approx(focus_before_drag), "СКМ + движение мыши панорамирует в FREE")
	_check(is_equal_approx(rig.get_focus_target().y, focus_before_drag.y), "панорамирование не меняет высоту фокуса")

	_input_key(rig, KEY_TAB)
	await get_tree().process_frame
	_check(not rig.is_free_mode(), "Tab возвращает в FOLLOW")
	_check(rig.get_view_basis().is_equal_approx(basis_before), "угол не меняется при FOLLOW")
	await _test_free_roam_controller(rig)
	rig.queue_free()
	await get_tree().process_frame


func _test_free_roam_controller(rig: CameraRig) -> void:
	var hero: FreeRoamController = FreeRoamController.new()
	hero.camera_rig = rig
	add_child(hero)
	await get_tree().physics_frame
	var forward: Vector3 = rig.get_ground_forward()
	var right: Vector3 = rig.get_ground_right()

	_check(hero.compute_world_direction(Vector2(0.0, -1.0)).is_equal_approx(forward), "W — вперёд по камере")
	_check(hero.compute_world_direction(Vector2(1.0, 0.0)).is_equal_approx(right), "D — вправо по камере")
	_check(hero.compute_world_direction(Vector2(0.0, 1.0)).is_equal_approx(-forward), "S — назад по камере")
	_check(hero.compute_world_direction(Vector2(-1.0, 0.0)).is_equal_approx(-right), "A — влево по камере")
	var diagonal_forward_right: Vector3 = hero.compute_world_direction(Vector2(1.0, -1.0))
	_check(
		diagonal_forward_right.is_equal_approx((forward + right).normalized()),
		"W+D — диагональ вперёд-вправо"
	)
	_check(is_equal_approx(diagonal_forward_right.length(), 1.0), "диагональ нормализована — скорость не растёт")
	_check(
		not hero.compute_world_direction(Vector2(0.0, -1.0)).is_equal_approx(Vector3(0.0, 0.0, -1.0)),
		"W не привязано к мировой оси -Z"
	)
	_check(hero.compute_world_direction(Vector2.ZERO).is_equal_approx(Vector3.ZERO), "нет ввода — нет направления")

	# Реальное движение по Input action: W должен вести вперёд по камере и быстро разгоняться.
	var start_position: Vector3 = hero.global_position
	Input.action_press(&"move_up")
	for _frame: int in range(4):
		await get_tree().physics_frame
	Input.action_release(&"move_up")
	var displacement: Vector3 = hero.global_position - start_position
	_check(displacement.length() > 0.05, "герой движется по input action move_up")
	var flat_displacement: Vector3 = Vector3(displacement.x, 0.0, displacement.z)
	_check(
		flat_displacement.length_squared() > 0.0 and flat_displacement.normalized().dot(forward) > 0.95,
		"фактическое движение по W идёт вперёд по камере"
	)
	await get_tree().physics_frame
	hero.queue_free()
	await get_tree().process_frame


func _make_mouse_button(button_index: MouseButton, pressed: bool = true) -> InputEventMouseButton:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	return event


func _input_key(rig: CameraRig, physical_key: Key) -> void:
	var event: InputEventKey = InputEventKey.new()
	event.physical_keycode = physical_key
	event.pressed = true
	rig._unhandled_input(event)


func _on_local_role_changed(role_key: StringName) -> void:
	_role_signal_value = role_key


func _on_inventory_changed() -> void:
	_inventory_signal_count += 1


func _check_item_stats(
	item_id: String,
	kind: int,
	slots: int,
	hands: int,
	max_quality: int,
	price: int,
	armor_defense: int = 0,
	armor_bonus: int = 0,
	damage_sides: int = 0,
	attack_mode: String = "melee"
) -> void:
	var item: ItemData = ContentDB.get_item(item_id)
	_check(item != null, "предмет %s найден" % item_id)
	if item == null:
		return
	_check_eq(item.id, item_id, "%s: id" % item_id)
	_check(not item.display_name.is_empty(), "%s: есть отображаемое имя" % item_id)
	_check_eq(item.kind, kind, "%s: kind" % item_id)
	_check_eq(item.slots, slots, "%s: слоты" % item_id)
	_check_eq(item.hands, hands, "%s: руки" % item_id)
	_check_eq(item.max_quality, max_quality, "%s: максимальное качество" % item_id)
	_check_eq(item.price_copper, price, "%s: цена в меди" % item_id)
	_check_eq(item.armor_defense, armor_defense, "%s: защита брони" % item_id)
	_check_eq(item.armor_bonus, armor_bonus, "%s: бонус к защите" % item_id)
	_check_eq(item.damage_sides, damage_sides, "%s: кость урона" % item_id)
	_check_eq(item.attack_mode, attack_mode, "%s: режим атаки" % item_id)


func _count_log_kind(entries: Array[Dictionary], kind: String) -> int:
	var count: int = 0
	for entry: Dictionary in entries:
		if str(entry.get("kind", "")) == kind:
			count += 1
	return count


func _discard_draft_until_fits_raw(draft: HeroCreationDraft) -> int:
	var discarded: int = 0
	var guard: int = 0
	while draft.get_over_capacity() > 0 and guard < 40:
		guard += 1
		var discarded_any: bool = false
		for choice_variant: Variant in draft.get_gear_choices():
			var choice: Dictionary = choice_variant
			var key: String = str(choice.get("key", ""))
			if key.is_empty() or draft.is_gear_discarded(key):
				continue
			if KnaveHeroFactory.set_gear_discarded(draft, key, true) == "":
				discarded_any = true
				discarded += 1
				break
		if not discarded_any:
			break
	return discarded


func _discard_roster_until_fits(roster: HeroRoster, peer_id: int) -> int:
	var draft: HeroCreationDraft = roster.get_draft(peer_id)
	if draft == null:
		return -1
	var discarded: int = 0
	var guard: int = 0
	while draft.get_over_capacity() > 0 and guard < 40:
		guard += 1
		var discarded_any: bool = false
		for choice_variant: Variant in draft.get_gear_choices():
			var choice: Dictionary = choice_variant
			var key: String = str(choice.get("key", ""))
			if key.is_empty() or draft.is_gear_discarded(key):
				continue
			if roster.set_gear_discarded(peer_id, key, true) == "":
				discarded_any = true
				discarded += 1
				break
		if not discarded_any:
			break
	return discarded


func _on_net_encounter_changed(encounter_snapshot: Dictionary) -> void:
	_net_encounter_events += 1
	_net_last_encounter = encounter_snapshot


func _on_bus_encounter_started(_encounter_id: int) -> void:
	_bus_encounter_started += 1


func _on_bus_encounter_ended(_encounter_id: int, outcome: StringName) -> void:
	_bus_encounter_ended += 1
	_bus_last_outcome = outcome


func _on_bus_pause_changed(is_paused: bool) -> void:
	_bus_pause_events += 1
	_bus_paused = is_paused


func _hero_item_uids(hero_view: Dictionary) -> Array[int]:
	var result: Array[int] = []
	var inv: Dictionary = hero_view.get("inventory", {}) as Dictionary
	for entry_variant: Variant in inv.get("entries", []):
		var entry: Dictionary = entry_variant
		result.append(int(entry.get("uid", 0)))
	return result


func _hero_item_uid_by_item(hero_view: Dictionary, item_id: String) -> int:
	var inv: Dictionary = hero_view.get("inventory", {}) as Dictionary
	for entry_variant: Variant in inv.get("entries", []):
		var entry: Dictionary = entry_variant
		if str(entry.get("item_id", "")) == item_id:
			return int(entry.get("uid", 0))
	return -1


func _rolls_of_kind_net(snap: Dictionary, kind: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for roll_variant: Variant in snap.get("rolls", []):
		var roll: Dictionary = roll_variant
		if str(roll.get("kind", "")) == kind:
			result.append(roll)
	return result


## M1.4: бой через NetSession (хост-игрок): принудительный старт встречи, заморозка движения,
## боевые намерения и RPC-обработчик, заклинание из книги, конец боя, возврат в исследование;
## затем отдельная сессия — вход героя в зону триггера и автостарт боя.
func _test_net_session_combat() -> void:
	_check_eq(NetSession.mode, NetSession.Mode.NONE, "боевой сетевой тест стартует offline")
	NetSession.state_changed.connect(_on_net_state_changed)
	NetSession.session_started.connect(_on_net_session_started)
	NetSession.session_ended.connect(_on_net_session_ended)
	NetSession.error_occurred.connect(_on_net_error)
	NetSession.world_state_changed.connect(_on_net_world_state_changed)
	NetSession.hero_roster_changed.connect(_on_net_hero_roster_changed)
	NetSession.encounter_changed.connect(_on_net_encounter_changed)
	EventBus.encounter_started.connect(_on_bus_encounter_started)
	EventBus.encounter_ended.connect(_on_bus_encounter_ended)
	EventBus.simulation_pause_changed.connect(_on_bus_pause_changed)
	_net_error_events = 0
	_net_last_error = ""
	_net_encounter_events = 0
	_net_last_encounter = {}
	_net_world_events = 0
	_bus_encounter_started = 0
	_bus_encounter_ended = 0
	_bus_last_outcome = &""
	_bus_pause_events = 0
	_bus_paused = false

	var host_error: Error = NetSession.host_session("Боец", &"player", 0)
	_check_eq(host_error, OK, "боевой тест: listen-сервер поднят")
	if host_error == OK:
		NetSession.start_session()
		# Вне боя боевые намерения отклоняются.
		var errors_before: int = _net_error_events
		NetSession.combat_attack("enemy:0")
		_check(_net_error_events > errors_before, "атака вне боя доставляет ошибку в error_occurred")
		_check_eq(_net_last_error, "Сейчас нет активного боя", "текст ошибки: нет активного боя")
		_check_eq(_net_encounter_events, 0, "вне боя encounter_changed не приходит")
		_check(not NetSession.is_in_combat(), "is_in_combat() = false вне боя")
		# Герой: тяжёлое оружие; освобождаем минимум 1 слот под книгу заклинаний.
		NetSession.select_hero_weapon("heavy_weapon")
		_discard_net_draft_until_fits()
		var draft_for_slot: Dictionary = (NetSession.latest_hero_roster["drafts"] as Dictionary)[1] as Dictionary
		for choice_variant: Variant in draft_for_slot.get("gear_choices", []):
			var choice: Dictionary = choice_variant
			var choice_key: String = str(choice.get("key", ""))
			if choice_key.is_empty() or bool(choice.get("discarded", false)) or str(choice.get("item_id", "")).is_empty():
				continue
			NetSession.set_hero_gear_discarded(choice_key, true)
		NetSession.confirm_hero()
		var roster_view: Dictionary = NetSession.latest_hero_roster
		_check((roster_view["heroes"] as Dictionary).has(1), "герой подтверждён перед боем")
		var hero_before: Dictionary = (roster_view["heroes"] as Dictionary)[1] as Dictionary
		_check(int(hero_before["slots_used"]) < int(hero_before["slots_capacity"]), "у героя есть свободный слот под книгу заклинаний")
		# Запас HP, чтобы случайный крит врага не оборвал проверку API.
		var roster: HeroRoster = NetSession.get("_hero_roster") as HeroRoster
		roster.get_hero(1).max_hp = 80
		roster.get_hero(1).hp = 80
		errors_before = _net_error_events
		_check(not NetSession.start_encounter("unknown_encounter"), "start_encounter с неизвестным id отклонён")
		_check(_net_error_events > errors_before, "ошибка неизвестной встречи доставлена в error_occurred")
		# --- Принудительный старт встречи хостом.
		_check(NetSession.start_encounter("goblin_patrol"), "start_encounter('goblin_patrol') запускает бой")
		_check(NetSession.is_in_combat(), "is_in_combat() = true во время боя")
		_check_eq(_net_encounter_events, 1, "encounter_changed пришёл после старта боя")
		_check_eq(_bus_encounter_started, 1, "EventBus.encounter_started испущен")
		_check_eq(_bus_pause_events, 1, "EventBus.simulation_pause_changed испущен при старте боя")
		_check(_bus_paused, "симуляция мира на паузе во время боя")
		var snap: Dictionary = NetSession.latest_encounter
		_check_eq(str(snap.get("status", "")), "active", "снапшот боя активен")
		_check_eq((snap.get("turn_order", []) as Array).size(), 4, "порядок ходов раунда включает героя и трёх противников")
		_check(not NetSession.start_encounter("goblin_patrol"), "повторный старт боя во время боя отклонён")
		# Ходы противников идут в реальном времени; для теста ускоряем их темп и ждём очередь героя.
		var encounter_obj: Variant = NetSession.get("_encounter")
		if encounter_obj != null:
			encounter_obj.call("set_pacing_scale", 0.05)
		_check(await _wait_net_hero_turn(), "очередь хода дошла до героя")
		snap = NetSession.latest_encounter
		_check_eq(str(snap.get("active_combatant_id", "")), "hero:1", "снапшот: активный участник — герой")
		_check_eq(str(snap.get("active_side", "")), "heroes", "снапшот: активная сторона — герои")
		_check_eq(str(snap.get("status", "")), "active", "бой ещё активен к ходу героя")
		var hero_c: Dictionary = (snap["combatants"] as Dictionary)["hero:1"] as Dictionary
		var combat_cell: Vector2i = hero_c["cell"] as Vector2i
		_check_eq(combat_cell, Vector2i(-2, 0), "герой встал на боевую клетку своего спавна")
		var world_hero: Dictionary = (NetSession.latest_world_snapshot["heroes"] as Dictionary)[1] as Dictionary
		_check((world_hero.get("p", Vector3.ZERO) as Vector3).is_equal_approx(GridMetrics.cell_center(combat_cell)), "снапшот мира сразу переставил героя в центр боевой клетки")
		_check((world_hero.get("v", Vector3.ONE) as Vector3).length() < 0.001, "скорость героя в бою обнулена")
		# Книга заклинаний — находка у места встречи (появляется в инвентаре и в снапшоте ростера).
		var spell_view: Dictionary = hero_c.get("spell", {}) as Dictionary
		_check_eq(str(spell_view.get("spell_id", "")), "sleep", "в бою герой получил книгу «Сон»")
		_check_eq(bool(spell_view.get("in_hands", true)), false, "книга лежит в рюкзаке, а не в руках")
		var spell_uid: int = int(spell_view.get("uid", 0))
		_check(spell_uid > 0, "uid книги известен из снапшота боя")
		var hero_view_now: Dictionary = (NetSession.latest_hero_roster["heroes"] as Dictionary)[1] as Dictionary
		_check(_hero_item_uids(hero_view_now).has(spell_uid), "книга заклинаний появилась в инвентаре героя (ростер обновлён)")
		# Свободное движение в бою заморожено, но seq подтверждается.
		NetSession.send_move_input(1, Vector3(1.0, 0.0, 0.0))
		for _frame: int in range(10):
			await get_tree().physics_frame
		var frozen_hero: Dictionary = (NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
		_check((frozen_hero.get("p", Vector3.ONE) as Vector3).is_equal_approx(GridMetrics.cell_center(combat_cell)), "в бою ввод движения не сдвигает героя")
		_check(int(frozen_hero.get("ack", 0)) >= 1, "в бою ack движения продолжает обновляться")
		_check_eq(((NetSession.latest_encounter["combatants"] as Dictionary)["hero:1"] as Dictionary)["cell"], combat_cell, "боевая клетка героя не изменилась от ввода движения")
		# --- Экипировка в свой ход: книга требует обе руки.
		var weapon_uid: int = _hero_item_uid_by_item(hero_view_now, "heavy_weapon")
		_check(weapon_uid > 0, "в инвентаре героя есть тяжёлое оружие")
		errors_before = _net_error_events
		NetSession.hero_item_action("hold", spell_uid)
		_check_eq(_net_last_error, "Недостаточно свободных рук", "в бою книга не берётся, пока руки заняты двуручным оружием")
		NetSession.hero_item_action("stow", weapon_uid)
		NetSession.hero_item_action("hold", spell_uid)
		_check_eq(_net_error_events, errors_before + 1, "убрать оружие и взять книгу в бою в свой ход можно без ошибок")
		snap = NetSession.latest_encounter
		var armed_view: Dictionary = ((snap["combatants"] as Dictionary)["hero:1"] as Dictionary)["weapon"] as Dictionary
		_check_eq(bool(armed_view["armed"]), false, "с книгой в руках герой безоружен (снапшот обновлён после смены экипировки)")
		# --- Заклинание: дальность проверяет сервер, затем «Сон» по гоблину.
		errors_before = _net_error_events
		NetSession.combat_cast(spell_uid, "enemy:2")
		_check(_net_error_events > errors_before, "«Сон» по лучнику в 9 клетках отклонён")
		_check_eq(_net_last_error, "Цель слишком далеко (дальность 8 клеток)", "текст ошибки дальности заклинания")
		_check_eq(bool(((NetSession.latest_encounter["combatants"] as Dictionary)["hero:1"] as Dictionary)["action_used"]), false, "отклонённое заклинание не тратит действие")
		var events_before: int = _net_encounter_events
		errors_before = _net_error_events
		NetSession.combat_cast(spell_uid, "enemy:1")
		_check_eq(_net_error_events, errors_before, "«Сон» по гоблину принят сервером без ошибки")
		_check_eq(_net_encounter_events, events_before + 1, "успешное заклинание присылает encounter_changed")
		snap = NetSession.latest_encounter
		var hero_after_cast: Dictionary = (snap["combatants"] as Dictionary)["hero:1"] as Dictionary
		_check_eq(bool(hero_after_cast["action_used"]), true, "заклинание потратило действие")
		_check_eq(bool((hero_after_cast["spell"] as Dictionary)["used"]), true, "книга помечена использованной")
		var spell_log_found: bool = false
		for entry_variant: Variant in snap.get("log", []):
			var entry: Dictionary = entry_variant
			if str(entry.get("actor", "")) == "hero:1" and ["spell", "spell_resist"].has(str(entry.get("kind", ""))):
				spell_log_found = true
		_check(spell_log_found, "в журнале боя есть запись о заклинании героя")
		_check_eq(_rolls_of_kind_net(snap, "spell_save").size(), 1, "в журнале бросков есть спасбросок от «Сна»")
		# После действия экипировку менять нельзя.
		errors_before = _net_error_events
		NetSession.hero_item_action("stow", spell_uid)
		_check(_net_error_events > errors_before, "после действия экипировку менять нельзя")
		_check_eq(_net_last_error, "После действия экипировку менять нельзя", "текст ошибки смены экипировки после действия")
		# --- Завершение хода: ход переходит противникам (в реальном времени), затем новый раунд и снова ход героя.
		var round_before_end: int = int(snap.get("round", 0))
		NetSession.combat_end_turn()
		snap = NetSession.latest_encounter
		var next_id: String = str(snap.get("active_combatant_id", ""))
		var next_c: Dictionary = (snap.get("combatants", {}) as Dictionary).get(next_id, {}) as Dictionary
		var new_round_started: bool = next_id == "hero:1" and int(snap.get("round", 0)) > round_before_end
		# Если герой был последним в порядке инициативы, после конца хода сразу начинается новый раунд
		# и герой может снова ходить первым (броски d6 случайны) — это тоже корректный переход хода.
		_check(next_id != "hero:1" or new_round_started, "после конца хода героя ход перешёл другому участнику (или начался новый раунд)")
		_check(
			new_round_started
			or str(snap.get("active_side", "")) == "enemies" or str(next_c.get("kind", "")) == "npc",
			"следующий участник — противник или втянутый в ауру NPC (M1.6)"
		)
		_check(await _wait_net_hero_turn(), "после ходов противников/союзников очередь снова дошла до героя")
		snap = NetSession.latest_encounter
		_check(int(snap.get("round", 0)) >= round_before_end + 1, "после хода героя и ходов противников начинается новый раунд")
		if str(snap.get("status", "")) == "active":
			_check_eq(str(snap.get("active_combatant_id", "")), "hero:1", "в новом раунде снова ходит герой")
			NetSession.hero_item_action("stow", spell_uid)
			NetSession.hero_item_action("hold", weapon_uid)
			snap = NetSession.latest_encounter
			var hero_rearmed: Dictionary = (snap["combatants"] as Dictionary)["hero:1"] as Dictionary
			_check_eq(str((hero_rearmed["weapon"] as Dictionary)["item_id"]), "heavy_weapon", "в новом раунде герой снова взял оружие в руки")
			_check_eq(bool(hero_rearmed["action_used"]), false, "в новом раунде действие доступно")
			errors_before = _net_error_events
			NetSession.combat_second_move()
			_check_eq(_net_error_events, errors_before, "второе перемещение через NetSession принято без ошибки")
			hero_rearmed = (NetSession.latest_encounter["combatants"] as Dictionary)["hero:1"] as Dictionary
			_check_eq(bool(hero_rearmed["action_used"]), true, "второе перемещение потратило действие")
			_check(int(hero_rearmed["movement_left"]) > 8, "второе перемещение добавило клетки (остаток > 8)")
			errors_before = _net_error_events
			NetSession.combat_attack("enemy:0")
			_check(_net_error_events > errors_before, "атака после второго перемещения отклонена")
			_check_eq(_net_last_error, "Действие уже использовано", "текст ошибки: действие уже использовано")
			NetSession.combat_end_turn()
		# --- Доводим бой до исхода: герой пропускает ходы, противники действуют сами (ИИ + мораль)
		#     в реальном времени — ждём физические кадры, пока бой не завершится.
		var guard: int = 0
		while str(NetSession.latest_encounter.get("status", "")) == "active" and guard < 8000:
			guard += 1
			if str(NetSession.latest_encounter.get("active_combatant_id", "")) == "hero:1":
				NetSession.combat_end_turn()
			await get_tree().physics_frame
		snap = NetSession.latest_encounter
		_check_eq(str(snap.get("status", "")), "ended", "бой доходит до исхода за конечное число раундов")
		_check([Encounter.OUTCOME_VICTORY, Encounter.OUTCOME_DEFEAT].has(str(snap.get("outcome", ""))), "исход боя — победа или поражение героев")
		_check_eq(_bus_encounter_ended, 1, "EventBus.encounter_ended испущен один раз")
		_check_eq(String(_bus_last_outcome), str(snap.get("outcome", "")), "EventBus.encounter_ended передал тот же исход")
		_check_eq(_bus_pause_events, 2, "пауза мира снята после боя")
		_check(not _bus_paused, "симуляция мира снова идёт после боя")
		_check(not NetSession.is_in_combat(), "is_in_combat() = false после боя")
		_check(FileAccess.file_exists(SliceSave.slot_path(NetSession.AUTOSAVE_SLOT)), "M1.7+: автосохранение после боя записало слот autosave")
		_check_eq(NetSession.last_autosave_error, "", "M1.7+: автосохранение после боя без ошибки")
		var final_hero: Dictionary = (snap["combatants"] as Dictionary)["hero:1"] as Dictionary
		var final_cell: Vector2i = final_hero["cell"] as Vector2i
		var roster_hero: Dictionary = (NetSession.latest_hero_roster["heroes"] as Dictionary)[1] as Dictionary
		_check_eq(int(roster_hero["hp"]), int(final_hero["hp"]), "HP героя в ростере = HP в снапшоте боя после окончания")
		var world_after_combat: Dictionary = (NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
		_check((world_after_combat.get("p", Vector3.ONE) as Vector3).is_equal_approx(GridMetrics.cell_center(final_cell)), "после боя герой возвращён в исследование на свою боевую клетку")
		_check((world_after_combat.get("v", Vector3.ONE) as Vector3).length() < 0.001, "после боя скорость героя обнулена")
		errors_before = _net_error_events
		NetSession.combat_end_turn()
		_check(_net_error_events > errors_before, "после конца боя боевые намерения снова отклоняются")
		# --- Возврат в исследование: сознательный герой снова ходит, выведенный из строя — нет.
		var start_pos: Vector3 = world_after_combat.get("p", Vector3.ZERO) as Vector3
		for seq_index: int in range(1, 46):
			NetSession.send_move_input(seq_index, Vector3(1.0, 0.0, 0.0))
			await get_tree().physics_frame
		var world_moved: Dictionary = (NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
		var moved_p: Vector3 = world_moved.get("p", Vector3.ZERO) as Vector3
		var moved_distance: float = Vector2(moved_p.x - start_pos.x, moved_p.z - start_pos.z).length()
		if int(roster_hero["hp"]) > 0:
			_check(moved_distance > 0.3, "после боя сознательный герой снова двигается в исследовании")
		else:
			_check(moved_distance < 0.05, "герой без сознания/погибший не двигается в исследовании")
		NetSession.leave_session("боевой тест завершён")
		_check_eq(NetSession.mode, NetSession.Mode.NONE, "после боевого теста режим NONE")
		_check(NetSession.latest_encounter.is_empty(), "снапшот боя очищен после выхода")
		_check(not NetSession.is_in_combat(), "is_in_combat() = false после выхода")

	# --- Вторая сессия: встреча запускается входом героя в зону триггера (без принудительного старта).
	var host_error2: Error = NetSession.host_session("Путник", &"player", 0)
	_check_eq(host_error2, OK, "тест триггера: listen-сервер поднят")
	if host_error2 == OK:
		NetSession.start_session()
		NetSession.select_hero_weapon("light_weapon")
		_discard_net_draft_until_fits()
		NetSession.confirm_hero()
		_check((NetSession.latest_hero_roster["heroes"] as Dictionary).has(1), "тест триггера: герой подтверждён")
		# Запас HP, чтобы случайный первый раунд противников не завершил бой до проверок.
		var trigger_roster: HeroRoster = NetSession.get("_hero_roster") as HeroRoster
		trigger_roster.get_hero(1).max_hp = 80
		trigger_roster.get_hero(1).hp = 80
		var trigger_def: EncounterData = ContentDB.get_encounter("goblin_patrol")
		var target_center: Vector3 = GridMetrics.cell_center(trigger_def.trigger_cell)
		var seq: int = 0
		var triggered: bool = false
		for _frame: int in range(360):
			var heroes_now: Dictionary = NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary
			if not heroes_now.has(1):
				await get_tree().physics_frame
				continue
			var pos: Vector3 = (heroes_now[1] as Dictionary).get("p", Vector3.ZERO) as Vector3
			var dir: Vector3 = Vector3(target_center.x - pos.x, 0.0, target_center.z - pos.z)
			if dir.length() > 0.05:
				dir = dir.normalized()
			seq += 1
			NetSession.send_move_input(seq, dir)
			await get_tree().physics_frame
			# Сервер мог начать (и в теории даже завершить) встречу в этом же тике — ориентируемся на событие старта.
			if _bus_encounter_started >= 2 or str(NetSession.latest_encounter.get("status", "")) == "active":
				triggered = true
				break
		_check(triggered, "герой дошёл до красной зоны — встреча началась автоматически")
		if triggered:
			_check(NetSession.is_in_combat(), "после триггера is_in_combat() = true")
			_check_eq(_bus_encounter_started, 2, "EventBus.encounter_started испущен и для триггерной встречи")
			_check_eq(_bus_pause_events, 3, "пауза мира включена при триггерной встрече")
			var trig_snap: Dictionary = NetSession.latest_encounter
			var trig_hero: Dictionary = (trig_snap["combatants"] as Dictionary)["hero:1"] as Dictionary
			var trig_cell: Vector2i = trig_hero["cell"] as Vector2i
			_check(trigger_def.is_cell_in_trigger(trig_cell), "герой вошёл в бой в клетке зоны триггера")
			_check(trig_cell != Vector2i(-2, 0), "клетка героя в бою — не стартовая клетка спавна, а клетка у зоны триггера")
			var trig_world: Dictionary = (NetSession.latest_world_snapshot["heroes"] as Dictionary)[1] as Dictionary
			_check((trig_world.get("p", Vector3.ZERO) as Vector3).is_equal_approx(GridMetrics.cell_center(trig_cell)), "при автостарте герой переставлен в центр боевой клетки")
		NetSession.leave_session("тест триггера завершён")
		_check_eq(NetSession.mode, NetSession.Mode.NONE, "тест триггера: после выхода режим NONE")


## M1.7: живой полный цикл save/load через NetSession (хост-игрок, без ENet-клиентов):
## сохранение вне боя и в активном бою → загрузка в новой сессии → бой, герой, инвентарь, позиция,
## A-Life и пауза восстановлены; загрузка небоевого среза посреди боя снимает бой; пауза сохраняется.
func _test_slice_save_load_session() -> void:
	_check_eq(NetSession.mode, NetSession.Mode.NONE, "тест save/load стартует offline")
	var slot_combat: String = "smoke_m1_7"
	var slot_out: String = "smoke_m1_7_out"
	var slot_paused: String = "smoke_m1_7_paused"
	var all_slots: Array[String] = [slot_combat, slot_out, slot_paused, NetSession.AUTOSAVE_SLOT]
	for slot_name: String in all_slots:
		var old_path: String = SliceSave.slot_path(slot_name)
		if FileAccess.file_exists(old_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(old_path))

	# --- Сессия A: герой, движение, сохранение вне боя, бой, сохранение в бою.
	var host_error: Error = NetSession.host_session("Хранитель", &"player", 0)
	_check_eq(host_error, OK, "save/load: listen-сервер сессии A поднят")
	if host_error != OK:
		return
	NetSession.start_session()
	NetSession.select_hero_weapon("heavy_weapon")
	_discard_net_draft_until_fits()
	NetSession.confirm_hero()
	var roster_a: HeroRoster = NetSession.get("_hero_roster") as HeroRoster
	var hero_a: KnaveHero = roster_a.get_hero(1)
	_check(hero_a != null, "save/load: герой сессии A создан")
	if hero_a == null:
		NetSession.leave_session("тест save/load: нет героя")
		return
	hero_a.max_hp = 60
	hero_a.hp = 60
	# Двигаем героя вправо, чтобы позиция отличалась от точки спавна.
	for frame_index: int in range(1, 31):
		NetSession.send_move_input(frame_index, Vector3(1.0, 0.0, 0.0))
		await get_tree().physics_frame
	var pos_before_combat: Vector3 = ((NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary).get("p", Vector3.ZERO) as Vector3
	_check(pos_before_combat.distance_to(HeroSpawnLayout.initial_state(1).position) > 0.25, "save/load: герой сдвинулся из точки спавна")
	var alife_a: AlifeSimulation = NetSession.get("_alife") as AlifeSimulation
	var alife_clock_before: String = alife_a.clock.full_text()
	var alife_records_before: int = int((alife_a.get_snapshot()["counts"] as Dictionary).get("records", 0))
	# Сохранение вне боя (герой, позиция, A-Life, без боя).
	_check_eq(NetSession.save_game(slot_out), "", "save/load: сохранение вне боя без ошибки")
	_check(FileAccess.file_exists(SliceSave.slot_path(slot_out)), "save/load: файл небоевого сохранения создан")
	# M1.7+: автосохранение в отдельный слот и переключатель автосохранения.
	var autosave_path: String = SliceSave.slot_path(NetSession.AUTOSAVE_SLOT)
	_check_eq(NetSession.autosave_now(), "", "save/load: автосохранение записывает слот autosave")
	_check(FileAccess.file_exists(autosave_path), "save/load: файл автосохранения создан")
	_check(NetSession.last_autosave_msec > 0, "save/load: время успешного автосохранения зафиксировано")
	var gm_auto: GmService = NetSession.get("_gm") as GmService
	gm_auto.autosave_enabled = false
	if FileAccess.file_exists(autosave_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(autosave_path))
	_check_eq(NetSession.autosave_now(), "", "save/load: выключенное автосохранение не пишет файл")
	_check(not FileAccess.file_exists(autosave_path), "save/load: при выключенном автосохранении файл не создаётся")
	gm_auto.autosave_enabled = true
	# Принудительный бой, ждём ход героя, меняем экипировку и тратим действие.
	_check(NetSession.start_encounter("goblin_patrol"), "save/load: бой начат")
	var encounter_a: Encounter = NetSession.get("_encounter") as Encounter
	if encounter_a != null:
		encounter_a.set_pacing_scale(0.05)
	_check(await _wait_net_hero_turn(), "save/load: очередь хода дошла до героя")
	if str(NetSession.latest_encounter.get("status", "")) != "active":
		_check(false, "save/load: бой активен на ходу героя")
		NetSession.leave_session("тест save/load прерван")
		return
	var hero_view_before: Dictionary = (NetSession.latest_hero_roster["heroes"] as Dictionary)[1] as Dictionary
	var weapon_uid: int = _hero_item_uid_by_item(hero_view_before, "heavy_weapon")
	_check(weapon_uid > 0, "save/load: у героя есть тяжёлое оружие")
	NetSession.hero_item_action("stow", weapon_uid)
	NetSession.combat_second_move()
	var roster_at_save: Dictionary = NetSession.latest_hero_roster.duplicate(true)
	var encounter_at_save: Dictionary = NetSession.latest_encounter.duplicate(true)
	var hero_combat_before: Dictionary = (encounter_at_save["combatants"] as Dictionary)["hero:1"] as Dictionary
	_check_eq(bool(hero_combat_before.get("action_used", false)), true, "save/load: перед сохранением действие потрачено")
	_check_eq(bool((hero_combat_before.get("weapon", {}) as Dictionary).get("armed", true)), false, "save/load: перед сохранением оружие убрано")
	_check_eq(NetSession.save_game(slot_combat), "", "save/load: сохранение во время активного боя без ошибки")
	_check(FileAccess.file_exists(SliceSave.slot_path(slot_combat)), "save/load: файл боевого сохранения создан")
	# Порти́м живое состояние после сохранения (конец хода, ходы противников) — загрузка должна это откатить.
	NetSession.combat_end_turn()
	for _frame: int in range(20):
		await get_tree().physics_frame
	NetSession.leave_session("тест save/load: сессия A завершена")
	_check_eq(NetSession.mode, NetSession.Mode.NONE, "save/load: сессия A закрыта")

	# --- Сессия B (новая): до загрузки — свежий черновик без героя и без боя.
	host_error = NetSession.host_session("Хранитель", &"player", 0)
	_check_eq(host_error, OK, "save/load: listen-сервер сессии B поднят")
	if host_error != OK:
		return
	NetSession.start_session()
	_check(not (NetSession.latest_hero_roster.get("heroes", {}) as Dictionary).has(1), "save/load: в новой сессии героя ещё нет")
	_check(not NetSession.is_in_combat(), "save/load: в новой сессии боя нет")
	# Загрузка боевого сохранения.
	_check_eq(NetSession.load_game(slot_combat), "", "save/load: загрузка боевого сохранения в новой сессии без ошибки")
	_check(NetSession.is_in_combat(), "save/load: после загрузки бой снова активен")
	_check(not NetSession.is_paused_by_gm(), "save/load: пауза Мастера не установлена (сохранено без паузы)")
	var enc_after: Dictionary = NetSession.latest_encounter
	_check_eq(str(enc_after.get("status", "")), "active", "save/load: статус загруженного боя — active")
	_check_eq(int(enc_after.get("round", 0)), int(encounter_at_save.get("round", 0)), "save/load: раунд боя восстановлен")
	_check_eq(str(enc_after.get("active_combatant_id", "")), str(encounter_at_save.get("active_combatant_id", "")), "save/load: активный боец восстановлен")
	_check_eq(enc_after.get("turn_order", []), encounter_at_save.get("turn_order", []), "save/load: очередь ходов восстановлена")
	_check_eq((enc_after.get("combatants", {}) as Dictionary).size(), (encounter_at_save.get("combatants", {}) as Dictionary).size(), "save/load: число участников боя совпадает")
	for key: String in ["hp", "cell", "movement_left", "action_used", "finished", "asleep", "prone", "disarmed", "hasted", "ward_bonus", "armor_class"]:
		_check_eq(hero_combat_before.get(key), ((enc_after["combatants"] as Dictionary)["hero:1"] as Dictionary).get(key), "save/load: у героя-бойца восстановлено поле %s" % key)
	_check_eq(((enc_after["combatants"] as Dictionary)["hero:1"] as Dictionary).get("weapon"), hero_combat_before.get("weapon"), "save/load: профиль оружия героя-бойца восстановлен")
	_check_eq((enc_after.get("log", []) as Array).size(), (encounter_at_save.get("log", []) as Array).size(), "save/load: журнал боя восстановлен по размеру")
	if not (encounter_at_save.get("log", []) as Array).is_empty():
		_check_eq(((enc_after.get("log", []) as Array).back() as Dictionary).get("text", ""), ((encounter_at_save.get("log", []) as Array).back() as Dictionary).get("text", ""), "save/load: последняя запись журнала боя совпадает")
	_check_eq((enc_after.get("rolls", []) as Array).size(), (encounter_at_save.get("rolls", []) as Array).size(), "save/load: журнал бросков боя восстановлен")
	# Герой и инвентарь.
	var hero_after_load: Dictionary = (NetSession.latest_hero_roster.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
	_check(not hero_after_load.is_empty(), "save/load: герой восстановлен из боевого сохранения")
	var hero_before_dict: Dictionary = (roster_at_save["heroes"] as Dictionary)[1] as Dictionary
	if not hero_after_load.is_empty():
		_check_eq(int(hero_after_load.get("hp", 0)), int(hero_before_dict.get("hp", 0)), "save/load: HP героя восстановлен")
		_check_eq(int(hero_after_load.get("max_hp", 0)), 60, "save/load: максимум HP героя восстановлен")
		_check_eq(hero_after_load.get("inventory", {}), hero_before_dict.get("inventory", {}), "save/load: инвентарь и экипировка героя восстановлены")
		_check_eq(int(hero_after_load.get("armor_class", 0)), int(hero_before_dict.get("armor_class", 0)), "save/load: защита брони героя восстановлена")
		_check_eq(hero_after_load.get("abilities", {}), hero_before_dict.get("abilities", {}), "save/load: характеристики героя восстановлены")
	# Позиция героя в мире = центр его боевой клетки.
	var hero_world_after: Dictionary = (NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
	var combat_cell: Vector2i = ((enc_after["combatants"] as Dictionary)["hero:1"] as Dictionary).get("cell", Vector2i.ZERO) as Vector2i
	_check((hero_world_after.get("p", Vector3.ONE) as Vector3).is_equal_approx(GridMetrics.cell_center(combat_cell)), "save/load: герой в мире стоит в центре своей боевой клетки")
	# A-Life и метаданные сессии.
	var alife_after: AlifeSimulation = NetSession.get("_alife") as AlifeSimulation
	_check_eq(alife_after.clock.full_text(), alife_clock_before, "save/load: игровые часы A-Life восстановлены")
	_check_eq(int((alife_after.get_snapshot()["counts"] as Dictionary).get("records", 0)), alife_records_before, "save/load: число записей NPC в A-Life восстановлено")
	_check_eq(str(alife_after.region.id), "crossroads", "save/load: регион A-Life восстановлен")
	# Бой после загрузки продолжается: ждём ход героя и завершаем его.
	_check(await _wait_net_hero_turn(), "save/load: после загрузки бой доходит до хода героя")
	var before_end: Dictionary = NetSession.latest_encounter
	var before_round: int = int(before_end.get("round", 0))
	NetSession.combat_end_turn()
	var after_end: Dictionary = NetSession.latest_encounter
	var ended_active: String = str(after_end.get("active_combatant_id", ""))
	_check(ended_active != "hero:1" or int(after_end.get("round", 0)) > before_round, "save/load: после загрузки ход героя завершается и очередь идёт дальше")
	# Загрузка небоевого среза посреди активного боя: бой снимается, герой — на сохранённой позиции.
	_check_eq(NetSession.load_game(slot_out), "", "save/load: загрузка небоевого сохранения посреди боя без ошибки")
	_check(not NetSession.is_in_combat(), "save/load: после загрузки небоевого среза бой снят")
	_check_eq(NetSession.latest_encounter, {}, "save/load: снапшот боя очищен пустым снапшотом")
	var hero_out_view: Dictionary = (NetSession.latest_hero_roster.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
	_check(not hero_out_view.is_empty(), "save/load: герой восстановлен из небоевого сохранения")
	_check_eq(int(hero_out_view.get("hp", 0)), 60, "save/load: HP героя из небоевого сохранения")
	_check_eq(((hero_out_view.get("inventory", {}) as Dictionary).get("held_uids", []) as Array).size() > 0, true, "save/load: оружие снова в руках (небоевой срез)")
	var hero_world_out: Dictionary = (NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
	var pos_out_loaded: Vector3 = hero_world_out.get("p", Vector3.ZERO) as Vector3
	_check(pos_out_loaded.distance_to(pos_before_combat) < 0.05, "save/load: позиция героя из небоевого сохранения восстановлена")
	var alife_out: AlifeSimulation = NetSession.get("_alife") as AlifeSimulation
	_check_eq(alife_out.clock.full_text(), alife_clock_before, "save/load: часы A-Life из небоевого сохранения")
	# Герой снова ходит в реальном времени после загрузки небоевого среза.
	for frame_index: int in range(1, 31):
		NetSession.send_move_input(frame_index, Vector3(0.0, 0.0, 1.0))
		await get_tree().physics_frame
	var hero_world_moved: Dictionary = (NetSession.latest_world_snapshot.get("heroes", {}) as Dictionary).get(1, {}) as Dictionary
	var pos_moved: Vector3 = hero_world_moved.get("p", Vector3.ZERO) as Vector3
	_check(pos_moved.distance_to(pos_out_loaded) > 0.2, "save/load: после загрузки небоевого среза герой снова двигается")
	# --- Пауза Мастера сохраняется и восстанавливается.
	var gm_b: GmService = NetSession.get("_gm") as GmService
	gm_b.paused = true
	_check_eq(NetSession.save_game(slot_paused), "", "save/load: сохранение с паузой Мастера без ошибки")
	NetSession.leave_session("тест save/load: сессия B завершена")
	host_error = NetSession.host_session("Хранитель", &"player", 0)
	_check_eq(host_error, OK, "save/load: listen-сервер сессии C поднят")
	if host_error == OK:
		NetSession.start_session()
		_check(not NetSession.is_paused_by_gm(), "save/load: в сессии C паузы нет до загрузки")
		_check_eq(NetSession.load_game(slot_paused), "", "save/load: загрузка сохранения с паузой без ошибки")
		_check(NetSession.is_paused_by_gm(), "save/load: пауза Мастера восстановлена")
		var gm_c: GmService = NetSession.get("_gm") as GmService
		_check(gm_c != null and gm_c.paused, "save/load: серверная пауза Мастера активна")
		NetSession.leave_session("тест save/load завершён")
		_check_eq(NetSession.mode, NetSession.Mode.NONE, "save/load: после теста режим NONE")
	# Ошибки загрузки через NetSession: отсутствующий слот не меняет состояние.
	host_error = NetSession.host_session("Хранитель", &"player", 0)
	if host_error == OK:
		NetSession.start_session()
		var missing_error: String = NetSession.load_game("smoke_m1_7_no_such_slot")
		_check(not missing_error.is_empty(), "save/load: загрузка отсутствующего слота — ошибка")
		_check(not (NetSession.latest_hero_roster.get("heroes", {}) as Dictionary).has(1), "save/load: после ошибки загрузки состояние сессии не изменилось")
		NetSession.leave_session("тест save/load завершён")
	for slot_name: String in all_slots:
		var path: String = SliceSave.slot_path(slot_name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Дождаться очереди хода героя hero:1 в бою NetSession (или конца боя): ходы противников идут в реальном времени.
func _wait_net_hero_turn(max_frames: int = 1500) -> bool:
	for _frame: int in range(max_frames):
		var snap: Dictionary = NetSession.latest_encounter
		if str(snap.get("status", "")) != "active":
			return true
		if str(snap.get("active_combatant_id", "")) == "hero:1":
			return true
		await get_tree().physics_frame
	return str(NetSession.latest_encounter.get("active_combatant_id", "")) == "hero:1"

	NetSession.state_changed.disconnect(_on_net_state_changed)
	NetSession.session_started.disconnect(_on_net_session_started)
	NetSession.session_ended.disconnect(_on_net_session_ended)
	NetSession.error_occurred.disconnect(_on_net_error)
	NetSession.world_state_changed.disconnect(_on_net_world_state_changed)
	NetSession.hero_roster_changed.disconnect(_on_net_hero_roster_changed)
	NetSession.encounter_changed.disconnect(_on_net_encounter_changed)
	EventBus.encounter_started.disconnect(_on_bus_encounter_started)
	EventBus.encounter_ended.disconnect(_on_bus_encounter_ended)
	EventBus.simulation_pause_changed.disconnect(_on_bus_pause_changed)
	_check(not NetSession.encounter_changed.is_connected(_on_net_encounter_changed), "отписка от encounter_changed")
	NetSession.clear_notice()


func _report_and_quit() -> void:
	if _failures > 0:
		push_error("[smoke] ПРОВАЛ: %d из %d проверок" % [_failures, _checks])
		get_tree().quit(1)
		return
	print("[smoke] OK — %d проверок" % _checks)
	get_tree().quit(0)
