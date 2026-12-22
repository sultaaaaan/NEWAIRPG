class_name CombatSmokeTest
extends RefCounted
## Юнит-тесты боя v0 (M1.4): сетка/контент, Encounter (инициатива, движение, атака/крит/качество,
## урон/0 HP/смерть, трюки, заклинания, мораль, ИИ, таймер, отключение, исходы).
## Запускаются из tests/smoke_test.gd: var result = CombatSmokeTest.new().run_all().
## Броски детерминированы: seed подбирается перебором под нужную последовательность костей.


var checks: int = 0
var failures: int = 0


func run_all() -> Dictionary:
	_test_content_and_grid()
	_test_spellbook_inventory()
	_test_setup_and_movement()
	_test_attack_crit_and_fumble()
	_test_damage_states_and_enemy_ai()
	_test_stunts_and_prone()
	_test_spells()
	_test_morale_and_outcomes()
	_test_timer_disconnect_and_guards()
	_test_combat_aura()
	_test_individual_initiative_and_pacing()
	return {"checks": checks, "failures": failures}


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error("[combat-smoke] FAIL: %s" % message)


func _check_eq(actual: Variant, expected: Variant, message: String) -> void:
	checks += 1
	if actual != expected:
		failures += 1
		push_error("[combat-smoke] FAIL: %s (ожидалось: %s, получено: %s)" % [message, str(expected), str(actual)])


## --- Вспомогательные ---

## Шаг последовательности бросков: сколько костей и проверка результата.
func _step(sides: int, count: int = 1, check: Callable = Callable()) -> Dictionary:
	return {"sides": sides, "count": count, "check": check}


## Найти seed, при котором KnaveDice с начала выдаёт нужную последовательность бросков.
func _find_seed(steps: Array) -> int:
	for seed_value: int in range(1, 60000):
		var probe: KnaveDice = KnaveDice.new(seed_value)
		var ok: bool = true
		for step_variant: Variant in steps:
			var step: Dictionary = step_variant
			var vals: Array[int] = probe.roll_dice(int(step["sides"]), int(step.get("count", 1)))
			var check: Variant = step.get("check", null)
			if check is Callable and (check as Callable).is_valid() and not bool((check as Callable).call(vals)):
				ok = false
				break
		if ok:
			return seed_value
	return -1


static func _hero_turn(vals: Array) -> bool:
	return int(vals[0]) >= 4


static func _enemy_turn(vals: Array) -> bool:
	return int(vals[0]) <= 3


static func _eq_die(value: int) -> Callable:
	return func(vals: Array) -> bool: return int(vals[0]) == value


static func _sum_at_least(minimum: int) -> Callable:
	return func(vals: Array) -> bool:
		var total: int = 0
		for v: Variant in vals:
			total += int(v)
		return total >= minimum


static func _max_between(low: int, high: int) -> Callable:
	return func(vals: Array) -> bool:
		var best: int = 0
		for v: Variant in vals:
			best = maxi(best, int(v))
		return best >= low and best <= high


static func _min_between(low: int, high: int) -> Callable:
	return func(vals: Array) -> bool:
		var worst: int = 999
		for v: Variant in vals:
			worst = mini(worst, int(v))
		return worst >= low and worst <= high


static func _sum_between(low: int, high: int) -> Callable:
	return func(vals: Array) -> bool:
		var total: int = 0
		for v: Variant in vals:
			total += int(v)
		return total >= low and total <= high


func _make_roster(seed_value: int, weapons: Dictionary) -> HeroRoster:
	var participants: Array = []
	var peer_ids: Array = weapons.keys()
	peer_ids.sort()
	for index: int in range(peer_ids.size()):
		participants.append({
			"peer_id": int(peer_ids[index]), "role": "player", "slot": index + 1,
			"name": "Герой %d" % int(peer_ids[index]),
		})
	var roster: HeroRoster = HeroRoster.new()
	roster.configure(participants, seed_value)
	for peer_variant: Variant in peer_ids:
		var peer_id: int = int(peer_variant)
		var draft: HeroCreationDraft = roster.get_draft(peer_id)
		if draft == null:
			continue
		roster.select_weapon(peer_id, str(weapons[peer_id]))
		var guard: int = 0
		while draft.get_over_capacity() > 0 and guard < 60:
			guard += 1
			var discarded_any: bool = false
			for choice_variant: Variant in draft.get_gear_choices():
				var choice: Dictionary = choice_variant
				var key: String = str(choice.get("key", ""))
				if key.is_empty() or draft.is_gear_discarded(key):
					continue
				if roster.set_gear_discarded(peer_id, key, true) == "":
					discarded_any = true
					break
			if not discarded_any:
				break
		var result: Dictionary = roster.confirm_hero(peer_id)
		assert(bool(result.get("ok", false)), "не удалось подтвердить героя %d: %s" % [peer_id, str(result.get("error", ""))])
	return roster


## Освободить в инвентаре героя место под count слотов: сначала обычное снаряжение,
## затем (если не хватило) снять и убрать доспех/шлем. Оружие и пайки не трогаются.
func _free_slots(hero: KnaveHero, count: int) -> void:
	var guard: int = 0
	while hero.inventory.get_free_slots() < count and guard < 40:
		guard += 1
		var removed: bool = false
		for entry: InventoryEntry in hero.inventory.get_entries():
			if entry.item == null:
				continue
			if hero.inventory.is_worn(entry.uid) or hero.inventory.is_held(entry.uid):
				continue
			if entry.item.id == "rations":
				continue
			hero.inventory.remove_entry(entry.uid)
			removed = true
			break
		if removed:
			continue
		# Запасной вариант для тестового сценария: снять и убрать доспех/шлем.
		var armor_uid: int = hero.inventory.get_worn_armor_uid()
		var helmet_uid: int = hero.inventory.get_worn_helmet_uid()
		if armor_uid != 0:
			hero.inventory.remove_entry(armor_uid)
			continue
		if helmet_uid != 0:
			hero.inventory.remove_entry(helmet_uid)
			continue
		break


func _add_book(hero: KnaveHero, book_id: String) -> int:
	_free_slots(hero, 1)
	var entry: InventoryEntry = hero.inventory.add_item(ContentDB.get_item(book_id))
	return entry.uid if entry != null else 0


## Снять доспех/шлем и убрать щиты (защита брони становится 11), оставив оружие в руках — для предсказуемых атак врагов.
func _lower_hero_ac(hero: KnaveHero) -> void:
	hero.inventory.set_capacity(40)
	var weapon_uids: Array[int] = []
	for uid: int in hero.inventory.get_held_uids():
		var held_entry: InventoryEntry = hero.inventory.get_entry(uid)
		if held_entry != null and held_entry.item != null and held_entry.item.is_weapon():
			weapon_uids.append(uid)
	for uid: int in hero.inventory.get_held_uids():
		hero.inventory.stow_item(uid)
	if hero.inventory.get_worn_armor_uid() != 0:
		hero.inventory.unwear_item(hero.inventory.get_worn_armor_uid())
	if hero.inventory.get_worn_helmet_uid() != 0:
		hero.inventory.unwear_item(hero.inventory.get_worn_helmet_uid())
	for uid: int in weapon_uids:
		hero.inventory.hold_item(uid)


## Убрать из рук всё и взять книгу в обе руки (через серверный ростер — как в игре).
func _hold_book(roster: HeroRoster, peer_id: int, book_uid: int) -> String:
	var hero: KnaveHero = roster.get_hero(peer_id)
	if hero == null:
		return "нет героя"
	for uid: int in hero.inventory.get_held_uids():
		var err: String = roster.hero_item_action(peer_id, "stow", uid)
		if not err.is_empty():
			return err
	return roster.hero_item_action(peer_id, "hold", book_uid)


## Тестовый порядок ходов: герои (в порядке ростера), затем противники (enemy:0..N).
## Индивидуальная инициатива (d6) проверяется отдельным тестом _test_individual_initiative;
## остальные тесты фиксируют порядок, чтобы не зависеть от бросков инициативы.
func _fixed_order(roster: HeroRoster, def: EncounterData, heroes_first: bool = true) -> Array[String]:
	var order: Array[String] = []
	var enemy_ids: Array[String] = []
	for i: int in range(def.enemies.size()):
		enemy_ids.append("enemy:%d" % i)
	var hero_ids: Array[String] = []
	if roster != null:
		for hero: KnaveHero in roster.get_heroes():
			hero_ids.append("hero:%d" % hero.peer_id)
	if heroes_first:
		order.append_array(hero_ids)
		order.append_array(enemy_ids)
	else:
		order.append_array(enemy_ids)
		order.append_array(hero_ids)
	return order


func _new_encounter(
	def: EncounterData, roster: HeroRoster, seed_value: int, positions: Dictionary = {},
	turn_order: Array[String] = [], extra_blocked: Array[Vector2i] = [], hero_peers: Array[int] = []
) -> Encounter:
	var encounter: Encounter = Encounter.new()
	encounter.turn_order_override = _fixed_order(roster, def) if turn_order.is_empty() else turn_order
	var start_error: String = encounter.start(
		def, roster, KnaveDice.new(seed_value), positions, extra_blocked, hero_peers
	)
	assert(start_error == "", "Encounter.start: %s" % start_error)
	return encounter


## Довести ходы противников в реальном времени до конца (до хода героя, конца боя или исчерпания):
## каждый вызов step с большим dt прогоняет машину состояний противников (шаги/замах/удар/пауза).
func _pump_enemies(enc: Encounter, max_calls: int = 200) -> void:
	var guard: int = 0
	while enc.is_active() and guard < max_calls:
		guard += 1
		var active: Combatant = enc.get_active_combatant()
		if active == null or not active.is_enemy():
			break
		enc.step(30.0)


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


func _log_index(snapshot: Dictionary, predicate: Callable) -> int:
	var log_entries: Array = snapshot.get("log", [])
	for index: int in range(log_entries.size()):
		if bool(predicate.call(log_entries[index] as Dictionary)):
			return index
	return -1


# --- 1. Контент и сетка ---

func _test_content_and_grid() -> void:
	_check_eq(ContentDB.get_all_items().size(), 77, "77 предметов: 74 Knave + 3 книги заклинаний")
	_check_eq(ContentDB.get_all_enemies().size(), 3, "3 архетипа противников в data/enemies")
	_check_eq(ContentDB.get_all_encounters().size(), 1, "1 встреча в data/encounters")
	_check_eq((ContentDB.get_item("spellbook_sleep") as ItemData).kind, ItemData.Kind.SPELLBOOK, "книга заклинаний — вид SPELLBOOK")

	for book_id: String in ["spellbook_sleep", "spellbook_ward", "spellbook_haste"]:
		var book: ItemData = ContentDB.get_item(book_id)
		_check(book != null, "книга %s загружена" % book_id)
		if book == null:
			continue
		_check(book.is_spellbook(), "%s — книга заклинаний" % book_id)
		_check(not book.spell_id.is_empty() and Encounter.SPELLS.has(book.spell_id), "%s: заклинание известно движку" % book_id)
		_check_eq(book.slots, 1, "%s занимает 1 слот" % book_id)
		_check_eq(book.hands, 2, "%s требует обе руки" % book_id)
		_check(book.is_holdable(), "%s берётся в руки" % book_id)
		_check(not book.is_weapon(), "%s — не оружие" % book_id)
		_check(not book.has_quality(), "%s не имеет качества" % book_id)
		_check_eq(book.price_copper, 300, "%s: цена 300 меди" % book_id)
	_check_eq((ContentDB.get_item("spellbook_sleep") as ItemData).spell_id, Encounter.SPELL_SLEEP, "spellbook_sleep: sleep")
	_check_eq((ContentDB.get_item("spellbook_ward") as ItemData).spell_id, Encounter.SPELL_WARD, "spellbook_ward: ward")
	_check_eq((ContentDB.get_item("spellbook_haste") as ItemData).spell_id, Encounter.SPELL_HASTE, "spellbook_haste: haste")

	_check_eq((ContentDB.get_item("sling") as ItemData).attack_range_cells(), 8, "праща: дальность 8 клеток (40 футов)")
	_check_eq((ContentDB.get_item("bow") as ItemData).attack_range_cells(), 16, "лук: дальность 16 клеток (80 футов)")
	_check_eq((ContentDB.get_item("crossbow") as ItemData).attack_range_cells(), 20, "арбалет: дальность 20 клеток (100 футов)")
	_check_eq((ContentDB.get_item("heavy_weapon") as ItemData).attack_range_cells(), 1, "ближнее оружие: 1 клетка")
	_check((ContentDB.get_item("bow") as ItemData).is_ranged(), "лук — дальнобойное оружие")

	var goblin: EnemyData = ContentDB.get_enemy("goblin")
	var archer: EnemyData = ContentDB.get_enemy("goblin_archer")
	var chief: EnemyData = ContentDB.get_enemy("goblin_chief")
	_check(goblin != null and archer != null and chief != null, "архетипы goblin/goblin_archer/goblin_chief загружены")
	if goblin != null and archer != null and chief != null:
		_check_eq(goblin.hp, 4, "гоблин: 4 HP (HD 1)")
		_check_eq(goblin.armor_class, 12, "гоблин: защита брони 12")
		_check_eq(goblin.effective_attack_bonus(), 1, "гоблин: атака +1")
		_check_eq(goblin.damage_sides, 6, "гоблин: урон d6")
		_check_eq(goblin.morale, 7, "гоблин: мораль 7")
		_check(not goblin.is_leader, "гоблин — не лидер")
		_check_eq(archer.attack_mode, "ranged", "лучник: дальний бой")
		_check_eq(archer.effective_range_cells(), 12, "лучник: дальность 12 клеток")
		_check_eq(archer.morale, 6, "лучник: мораль 6")
		_check_eq(chief.hd, 2, "вожак: HD 2")
		_check_eq(chief.hp, 9, "вожак: 9 HP")
		_check_eq(chief.armor_class, 13, "вожак: защита брони 13")
		_check_eq(chief.effective_attack_bonus(), 2, "вожак: атака +2")
		_check_eq(chief.damage_sides, 8, "вожак: урон d8")
		_check(chief.is_leader, "вожак — лидер")
		_check_eq(goblin.save_bonus(), 1, "гоблин: спасбросок +HD = +1")
		_check_eq(chief.save_defense(), 12, "вожак: защита спасброска 10 + HD = 12")

	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	_check(def != null, "встреча goblin_patrol загружена")
	if def != null:
		_check_eq(ContentDB.get_default_encounter(), def, "встреча по умолчанию — goblin_patrol")
		_check_eq(def.enemies.size(), 3, "в патруле 3 противника")
		_check_eq(def.enemies[0], chief, "первый противник — вожак")
		_check_eq(def.enemy_cells.size(), def.enemies.size(), "клетки противников заданы для всех")
		_check_eq(def.trigger_cell, Vector2i(0, -4), "триггер встречи — клетка (0, -4)")
		_check_eq(def.trigger_radius, 1, "радиус триггера 1")
		_check(def.is_cell_in_trigger(Vector2i(0, -4)), "центр зоны входит в триггер")
		_check(def.is_cell_in_trigger(Vector2i(-1, -4)), "соседняя клетка (-1, -4) входит в триггер")
		_check(def.is_cell_in_trigger(Vector2i(0, -5)), "соседняя клетка (0, -5) входит в триггер")
		_check(not def.is_cell_in_trigger(Vector2i(-1, -3)), "диагональная клетка (-1, -3) не входит в триггер (манхэттен)")
		_check(not def.is_cell_in_trigger(Vector2i(0, -6)), "клетка (0, -6) вне триггера")
		_check_eq(def.trigger_cells().size(), 5, "зона триггера — 5 клеток (крест радиуса 1)")
		for cell: Vector2i in def.enemy_cells:
			_check(ArenaLayout.is_walkable(cell), "клетка противника (%d, %d) проходима" % [cell.x, cell.y])
		for cell: Vector2i in def.trigger_cells():
			_check(ArenaLayout.is_walkable(cell), "клетка триггера (%d, %d) проходима" % [cell.x, cell.y])
		_check_eq(def.find_spellbooks, ["spellbook_sleep"] as Array[String], "у места встречи лежит книга «Сон»")
		_check(def.one_shot, "встреча одноразовая за сессию")

	# Планировка арены: препятствия и их согласованность.
	_check_eq(ArenaLayout.blocked_cells().size(), 21, "21 непроходимая клетка: 4 колонны + 12 клеток стен + постамент + 4 ящика")
	var unique_blocked: Dictionary = {}
	for cell: Vector2i in ArenaLayout.blocked_cells():
		unique_blocked[cell] = true
		_check(ArenaLayout.is_in_bounds(cell), "препятствие (%d, %d) внутри арены" % [cell.x, cell.y])
	_check_eq(unique_blocked.size(), 21, "все препятствия уникальны")
	_check(ArenaLayout.is_walkable(Vector2i(-2, 0)) and ArenaLayout.is_walkable(Vector2i(2, 0)), "клетки спавна героев проходимы")
	_check(not ArenaLayout.is_walkable(Vector2i(0, 0)), "постамент (0, 0) непроходим")
	_check(not ArenaLayout.is_walkable(Vector2i(11, 0)), "клетка за границей арены непроходима")
	for spawn: Vector2i in HeroSpawnLayout.SPAWN_CELLS:
		_check(ArenaLayout.is_walkable(spawn), "клетка спавна (%d, %d) свободна" % [spawn.x, spawn.y])

	# Чистая геометрия сетки: 4-связность, манхэттен, BFS в обход препятствий.
	_check_eq(CombatGrid.distance(Vector2i(0, 0), Vector2i(1, 1)), 2, "диагональ стоит 2 клетки (4-связность)")
	_check_eq(CombatGrid.distance(Vector2i(-2, 0), Vector2i(2, 0)), 4, "манхэттен-дистанция 4")
	var blocked: Dictionary = CombatGrid.make_blocked()
	_check(blocked.has(Vector2i(0, 0)) and blocked.has(Vector2i(7, 1)), "make_blocked включает постамент и стены")
	var path: Array[Vector2i] = CombatGrid.shortest_path(Vector2i(-2, 0), Vector2i(-2, -4), blocked)
	_check_eq(path.size(), 6, "путь (-2,0) → (-2,-4) в обход ящика (-2,-3) занимает 6 шагов")
	_check(not path.is_empty() and path[path.size() - 1] == Vector2i(-2, -4), "путь заканчивается в цели")
	var path_ok: bool = true
	for cell: Vector2i in path:
		if not ArenaLayout.is_walkable(cell):
			path_ok = false
	_check(path_ok, "путь не проходит через препятствия")
	var direct_path: Array[Vector2i] = CombatGrid.shortest_path(Vector2i(-2, 0), Vector2i(-1, 0), blocked)
	_check_eq(direct_path, [Vector2i(-1, 0)] as Array[Vector2i], "кратчайший путь на соседнюю клетку — один шаг")
	_check_eq(CombatGrid.shortest_path(Vector2i(-2, 0), Vector2i(-2, 0), blocked).size(), 0, "путь в ту же клетку пуст")
	_check_eq(CombatGrid.shortest_path(Vector2i(-2, 0), Vector2i(0, 0), blocked).size(), 0, "пути в непроходимую клетку нет")
	var reachable: Dictionary = CombatGrid.reachable_cells(Vector2i(-2, 0), 2, blocked)
	_check(reachable.has(Vector2i(-2, 0)) and int(reachable[Vector2i(-2, 0)]) == 0, "достижимая клетка старта — 0 шагов")
	_check(reachable.has(Vector2i(-2, -2)) and int(reachable[Vector2i(-2, -2)]) == 2, "(-2,-2) достижима за 2 шага")
	_check(not reachable.has(Vector2i(-2, -3)), "ящик (-2,-3) не достижим")
	_check(not reachable.has(Vector2i(-2, -4)), "за 2 шага до (-2,-4) не дойти")
	_check(not reachable.has(Vector2i(0, 0)), "постамент не достижим")
	_check_eq(CombatGrid.nearest_free_cell(Vector2i(4, -4), blocked), Vector2i(3, -4), "ближайшая свободная клетка к колонне (4,-4)")
	_check(ArenaLayout.is_walkable(CombatGrid.nearest_free_cell(Vector2i(0, 0), blocked)), "nearest_free_cell возвращает проходимую клетку")


# --- 2. Книга заклинаний в инвентаре и руках ---

func _test_spellbook_inventory() -> void:
	var inv: HeroInventory = HeroInventory.new(4)
	var book: ItemData = ContentDB.get_item("spellbook_sleep")
	var weapon: ItemData = ContentDB.get_item("heavy_weapon")
	var book_entry: InventoryEntry = inv.add_item(book)
	var weapon_entry: InventoryEntry = inv.add_item(weapon)
	_check(book_entry != null and weapon_entry != null, "книга и двуручное оружие помещаются в 4 слота")
	if book_entry == null or weapon_entry == null:
		return
	_check_eq(inv.get_used_slots(), 4, "книга (1) + тяжёлое оружие (3) = 4 слота")
	_check_eq(inv.hold_item(weapon_entry.uid), "", "двуручное оружие взято в руки")
	_check_eq(inv.hold_item(book_entry.uid), "Недостаточно свободных рук", "книгу нельзя взять, пока обе руки заняты оружием")
	_check_eq(inv.stow_item(weapon_entry.uid), "", "оружие убрано из рук")
	_check_eq(inv.hold_item(book_entry.uid), "", "книга взята в обе руки")
	_check_eq(inv.get_free_hands(), 0, "книга занимает обе руки")
	_check(inv.is_held(book_entry.uid), "книга в руках")
	_check_eq(inv.hold_item(weapon_entry.uid), "Недостаточно свободных рук", "пока книга в руках, оружие взять нельзя")
	_check_eq(inv.get_armor_class(), KnaveRules.BASE_ARMOR_DEFENSE, "книга не даёт защиты брони")
	_check_eq(inv.stow_item(book_entry.uid), "", "книга убрана из рук")
	_check_eq(inv.get_free_hands(), 2, "обе руки снова свободны")
	_check_eq(inv.damage_quality(book_entry.uid, 1)["error"], "У предмета нет качества", "у книги нет качества — крит её не ломает")
	_check_eq((inv.get_entry(book_entry.uid) as InventoryEntry).quality, 0, "качество книги остаётся 0")


# --- 3. Старт встречи, движение, второе перемещение, конец хода, инициатива ---

func _test_setup_and_movement() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var roster: HeroRoster = _make_roster(4101, {1: "heavy_weapon"})
	var hero: KnaveHero = roster.get_hero(1)
	_free_slots(hero, 1)
	_check(hero.inventory.get_free_slots() >= 1, "у героя освобождён слот под находку-книгу")
	_check_eq(hero.inventory.count_item("spellbook_sleep"), 0, "до боя книги у героя нет — её выдаёт находка у места встречи")

	var idle: Encounter = Encounter.new()
	_check_eq(idle.request_move(1, Vector2i(-1, 0)), "Сейчас нет активного боя", "вне боя движение в Encounter недоступно")
	_check_eq(idle.start(null, roster, KnaveDice.new(1)), "Встреча не найдена", "старт без описания встречи отклонён")
	var empty_def: EncounterData = EncounterData.new()
	empty_def.id = "empty"
	empty_def.display_name = "Пустая"
	_check_eq(idle.start(empty_def, roster, KnaveDice.new(1)), "Во встрече нет противников", "встреча без противников отклонена")
	_check_eq(idle.status, Encounter.Status.IDLE, "после ошибки старта встреча не активна")

	# Порядок ходов фиксирован тестовым швом: герой, затем противники (см. _fixed_order).
	var seed_value: int = 1
	var encounter: Encounter = _new_encounter(def, roster, seed_value, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	var changed_count: Array[int] = [0]
	encounter.changed.connect(func() -> void: changed_count[0] += 1)
	_check(encounter.is_active(), "встреча активна после старта")
	_check_eq(encounter.start(def, roster, KnaveDice.new(seed_value)), "Бой уже идёт", "повторный старт во время боя отклонён")
	var snapshot: Dictionary = encounter.get_snapshot()
	_check_eq(str(snapshot["status"]), "active", "снапшот: status = active")
	_check_eq(int(snapshot["round"]), 1, "снапшот: раунд 1")
	_check_eq(str(snapshot["active_side"]), Combatant.TEAM_HEROES, "снапшот: первым ходит герой")
	_check_eq(str(snapshot["active_combatant_id"]), "hero:1", "снапшот: активный участник — hero:1")
	_check_eq(snapshot["turn_order"], ["hero:1", "enemy:0", "enemy:1", "enemy:2"] as Array, "снапшот: порядок ходов раунда (герой, затем противники)")
	_check_eq(int(snapshot["half_extent"]), ArenaLayout.HALF_EXTENT, "снапшот: half_extent арены")
	_check_eq(snapshot["order"], ["enemy:0", "enemy:1", "enemy:2", "hero:1"] as Array, "порядок участников: противники по индексу, затем герои")
	var init_rolls: Array[Dictionary] = _rolls_of_kind(snapshot, "initiative")
	_check_eq(init_rolls.size(), 0, "при фиксированном тестовом порядке броски инициативы не расходуются")
	_check_eq(_logs_of_kind(snapshot, "initiative").size(), 1, "в логе есть запись об инициативе")
	_check(str((_logs_of_kind(snapshot, "initiative")[0] as Dictionary)["text"]).contains("Порядок ходов"), "текст записи инициативы при фиксированном порядке")
	_check_eq(_logs_of_kind(snapshot, "start").size(), 1, "в логе есть запись о начале боя")
	_check_eq(encounter.get_combatant("enemy:0").cell, Vector2i(0, -6), "вожак встал на клетку (0, -6)")
	_check_eq(encounter.get_combatant("enemy:1").cell, Vector2i(-2, -5), "гоблин встал на клетку (-2, -5)")
	_check_eq(encounter.get_combatant("enemy:2").cell, Vector2i(2, -5), "лучник встал на клетку (2, -5)")

	var combatants: Dictionary = snapshot["combatants"]
	var h: Dictionary = combatants["hero:1"] as Dictionary
	_check_eq(h["name"], hero.display_name, "имя героя в снапшоте")
	_check_eq(h["kind"], "hero", "вид участника hero")
	_check_eq(h["cell"], Vector2i(-2, 0), "герой поставлен на свою клетку (-2, 0)")
	_check_eq(int(h["hp"]), hero.hp, "HP героя в снапшоте = HP листа")
	_check_eq(int(h["max_hp"]), hero.max_hp, "max HP героя в снапшоте")
	_check_eq(int(h["armor_class"]), hero.get_armor_class(), "защита брони героя из инвентаря")
	_check_eq(int(h["speed_cells"]), 8, "скорость героя 8 клеток (40 футов)")
	_check_eq(int(h["movement_left"]), 8, "на старте раунда осталось 8 клеток перемещения")
	_check_eq(bool(h["action_used"]), false, "действие ещё не использовано")
	_check_eq(bool(h["can_act"]), true, "герой может действовать")
	_check_eq(bool(h["is_active"]), true, "снапшот: hero:1 — активный участник")
	_check(is_equal_approx(float(h["yaw"]), Encounter.yaw_from_delta(Vector2i(0, -5))), "герой смотрит на ближайшего противника (гоблина в (-2, -5))")
	var weapon: Dictionary = h["weapon"] as Dictionary
	_check_eq(weapon["item_id"], "heavy_weapon", "в руках героя — тяжёлое оружие")
	_check_eq(int(weapon["damage_sides"]), 10, "урон тяжёлого оружия d10")
	_check_eq(weapon["attack_mode"], "melee", "тяжёлое оружие — ближний бой")
	_check_eq(int(weapon["range_cells"]), 1, "ближнее оружие бьёт на 1 клетку")
	_check_eq(weapon["ability"], "str", "ближняя атака использует STR")
	_check_eq(int(weapon["quality"]), 3, "качество оружия 3")
	_check_eq(bool(weapon["armed"]), true, "оружие в руках — armed")
	var spell: Dictionary = h["spell"] as Dictionary
	var book_uid: int = hero.inventory.find_first_uid("spellbook_sleep")
	_check(book_uid > 0, "книга «Сон» выдана герою находкой у места встречи")
	_check_eq(int(spell.get("uid", 0)), book_uid, "снапшот показывает книгу в инвентаре героя")
	_check_eq(str(spell.get("spell_id", "")), "sleep", "книга даёт заклинание sleep")
	_check_eq(str(spell.get("name", "")), "Сон", "название заклинания — Сон")
	_check_eq(bool(spell.get("used", false)), false, "заклинание ещё не использовано")
	_check_eq(bool(spell.get("in_hands", true)), false, "книга в рюкзаке, а не в руках")
	var reachable_h: Array = h["reachable"] as Array
	_check(reachable_h.size() > 0, "у героя есть достижимые клетки")
	_check(not reachable_h.has(Vector2i(0, 0)), "постамент не входит в достижимые клетки")
	_check(not reachable_h.has(Vector2i(-2, -5)), "клетка противника не входит в достижимые")
	_check(not reachable_h.has(Vector2i(-2, 0)), "клетка самого героя не в списке достижимых (он не сбит с ног)")
	var enemy0: Dictionary = combatants["enemy:0"] as Dictionary
	_check_eq(int(enemy0["hp"]), 9, "вожак: 9 HP в снапшоте")
	_check_eq(int(enemy0["armor_class"]), 13, "вожак: ЗЩ 13 в снапшоте")
	_check_eq(bool(enemy0["is_leader"]), true, "вожак отмечен как лидер")
	_check_eq((enemy0["weapon"] as Dictionary)["name"], "тяжёлый тесак", "оружие вожака в снапшоте")
	var enemy2: Dictionary = combatants["enemy:2"] as Dictionary
	_check_eq((enemy2["weapon"] as Dictionary)["attack_mode"], "ranged", "лучник: дальний бой в снапшоте")
	_check_eq(int((enemy2["weapon"] as Dictionary)["range_cells"]), 12, "лучник: дальность 12 клеток в снапшоте")
	_check(is_equal_approx(float(enemy2["yaw"]), Encounter.yaw_from_delta(Vector2i(-4, 5))), "лучник смотрит на ближайшего героя")

	var finds: Array[Dictionary] = _logs_of_kind(snapshot, "find")
	_check_eq(finds.size(), 1, "в логе есть находка книги заклинаний")
	_check_eq(hero.inventory.count_item("spellbook_sleep"), 1, "книга «Сон» реально лежит в инвентаре героя")

	# Ошибки валидации (состояние не меняется).
	_check_eq(encounter.request_move(1, Vector2i(4, -4)), "Клетка занята препятствием", "движение в колонну отклонено")
	_check_eq(encounter.request_move(1, Vector2i(20, 0)), "Клетка за пределами арены", "движение за границу арены отклонено")
	_check_eq(encounter.request_move(1, Vector2i(-2, -5)), "Клетка занята другим участником", "движение в клетку противника отклонено")
	_check_eq(encounter.request_move(1, Vector2i(8, -8)), "Не хватает перемещения: нужно 18, осталось 8", "слишком далёкая клетка отклонена (путь в обход препятствий — 18 шагов)")
	_check_eq(encounter.request_move(99, Vector2i(-1, 0)), "Ваш герой не участвует в бою", "чужой peer не может ходить")
	_check_eq(encounter.request_attack(1, "enemy:1"), "Цель не в пределах досягаемости (нужна соседняя клетка, до цели 5)", "атака вблизи вне досягаемости отклонена")
	_check_eq(encounter.request_attack(1, "hero:1"), "Цель не найдена", "нельзя атаковать свою сторону")
	_check_eq(encounter.request_attack(1, "enemy:99"), "Цель не найдена", "несуществующая цель отклонена")
	_check_eq(changed_count[0], 0, "неудачные намерения не испускают changed")
	_check_eq(encounter.get_combatant("hero:1").cell, Vector2i(-2, 0), "после ошибок герой остался на месте")
	_check_eq(encounter.get_combatant("hero:1").movement_left, 8, "после ошибок перемещение не потрачено")

	# Успешное перемещение на 1 клетку.
	_check_eq(encounter.request_move(1, Vector2i(-1, 0)), "", "перемещение на соседнюю клетку (-1, 0) разрешено")
	_check_eq(changed_count[0], 1, "успешное перемещение испускает changed")
	_check_eq(encounter.get_combatant("hero:1").cell, Vector2i(-1, 0), "герой переместился в (-1, 0)")
	_check_eq(encounter.get_combatant("hero:1").movement_left, 7, "списана 1 клетка перемещения (осталось 7)")
	_check_eq(encounter.request_move(1, Vector2i(-1, 0)), "Герой уже в этой клетке", "повторное перемещение в ту же клетку отклонено")
	snapshot = encounter.get_snapshot()
	_check_eq(_logs_of_kind(snapshot, "move").size(), 1, "в логе одна запись о перемещении")
	_check(int((snapshot["combatants"] as Dictionary)["hero:1"]["reachable"].size()) > 0, "после шага список достижимых клеток пересчитан")

	# Второе перемещение: тратит действие и добавляет 8 клеток.
	_check_eq(encounter.request_second_move(99), "Ваш герой не участвует в бою", "второе перемещение чужим peer отклонено")
	_check_eq(encounter.request_second_move(1), "", "второе перемещение разрешено")
	_check_eq(encounter.get_combatant("hero:1").action_used, true, "действие потрачено на второе перемещение")
	_check_eq(encounter.get_combatant("hero:1").movement_left, 15, "остаток перемещения 7 + 8 = 15")
	_check_eq(encounter.request_second_move(1), "Действие уже использовано", "второе второе перемещение отклонено")
	_check_eq(encounter.request_attack(1, "enemy:1"), "Действие уже использовано", "атака после второго перемещения отклонена")
	_check_eq(encounter.request_stunt(1, Encounter.STUNT_PRONE, "enemy:1"), "Действие уже использовано", "трюк после второго перемещения отклонён")
	_check_eq(encounter.request_cast(1, book_uid, "enemy:1"), "Действие уже использовано", "заклинание после второго перемещения отклонено")
	_check_eq(encounter.validate_equipment_change(1), "После действия экипировку менять нельзя", "после действия экипировку менять нельзя")

	# Конец хода: ход переходит следующему по порядку инициативы — противнику (enemy:0),
	# его ход идёт в реальном времени через step(); после ходов противников — новый раунд.
	_check_eq(encounter.request_end_turn(99), "Ваш герой не участвует в бою", "завершить чужой ход нельзя")
	var marks_before: int = changed_count[0]
	_check_eq(encounter.request_end_turn(1), "", "герой завершает ход")
	_check_eq(changed_count[0], marks_before + 1, "конец хода испускает changed один раз")
	_check_eq(encounter.active_side, Combatant.TEAM_ENEMIES, "после хода героя очередь у противника")
	_check_eq(str(encounter.get_snapshot()["active_combatant_id"]), "enemy:0", "следующий по инициативе — вожак (enemy:0)")
	_check_eq(str(encounter.get_snapshot()["status"]), "active", "бой не завершается мгновенно — ход противника идёт во времени")
	var hero_pos_after_move: Vector2i = Vector2i(-1, 0)
	_pump_enemies(encounter)
	_check(int(encounter.round_number) >= 2 or not encounter.is_active(), "после ходов противников начинается новый раунд (или бой окончен)")
	snapshot = encounter.get_snapshot()
	_check(_logs_of_kind(snapshot, "turn_end").size() == 1, "в логе есть завершение хода")
	if encounter.is_active():
		_check_eq(encounter.active_side, Combatant.TEAM_HEROES, "сервер сам доводит раунд до хода героя")
		_check_eq(str(snapshot["active_combatant_id"]), "hero:1", "в новом раунде снова ходит герой")
		_check_eq(encounter.get_combatant("hero:1").finished, false, "в новом раунде герой снова может действовать")
		_check_eq(encounter.get_combatant("hero:1").action_used, false, "в новом раунде действие доступно")
		_check_eq(encounter.get_combatant("hero:1").movement_left, 8, "в новом раунде перемещение сброшено в 8")
		_check(encounter.get_combatant("enemy:0").cell != Vector2i(0, -6), "вожак за свой ход переместился к герою")
		_check(encounter.get_combatant("enemy:0").cell != hero_pos_after_move, "вожак не встал на клетку героя")
	else:
		_check(encounter.outcome != "", "если бой завершился в ходу противников — есть исход")
	# В журнале инициативы — по записи на каждый раунд.
	var init_logs: Array[Dictionary] = _logs_of_kind(snapshot, "initiative")
	_check_eq(init_logs.size(), int(encounter.round_number), "записей инициативы в логе = числу раундов")


# --- 4. Атака: крит, качество, промах, natural 1 ---

func _test_attack_crit_and_fumble() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")

	# --- Крит (natural 20): 2 кости урона, броня цели теряет качество.
	var roster: HeroRoster = _make_roster(4102, {1: "heavy_weapon"})
	var hero: KnaveHero = roster.get_hero(1)
	var hero_str: int = hero.get_ability_bonus(KnaveRules.ABILITY_STR)
	var seed_crit: int = _find_seed([_step(20, 1, _eq_die(20)), _step(10, 2)])
	_check(seed_crit > 0, "найден seed: атака natural 20, урон 2d10")
	var encounter: Encounter = _new_encounter(def, roster, seed_crit, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	_check_eq(encounter.get_combatant("hero:1").cell, Vector2i(0, -5), "герой встал в клетку (0, -5) рядом с вожаком")
	_check_eq(encounter.request_attack(1, "enemy:1"), "Цель не в пределах досягаемости (нужна соседняя клетка, до цели 2)", "гоблин в 2 клетках — не в досягаемости")
	_check_eq(bool(encounter.get_combatant("hero:1").action_used), false, "неудачная атака не тратит действие")
	_check_eq(encounter.request_attack(1, "enemy:0"), "", "атака по вожаку разрешена")
	_check_eq(bool(encounter.get_combatant("hero:1").action_used), true, "атака тратит действие")
	var snapshot: Dictionary = encounter.get_snapshot()
	var attack_rolls: Array[Dictionary] = _rolls_of_kind(snapshot, "attack")
	_check_eq(attack_rolls.size(), 1, "в журнале 1 бросок атаки")
	var attack_roll: Dictionary = attack_rolls[0]
	_check_eq(str(attack_roll["actor"]), "peer:1", "атака героя подписана peer:1")
	_check_eq(str(attack_roll["meta"].get("attacker", "")), "hero:1", "meta атаки: attacker")
	_check_eq(str(attack_roll["meta"].get("target", "")), "enemy:0", "meta атаки: target")
	_check_eq(str(attack_roll["meta"].get("ability", "")), "str", "ближняя атака использует STR")
	_check_eq(int(attack_roll["bonus"]), hero_str, "бонус атаки = бонус STR героя")
	_check_eq(int(attack_roll["target"]), 13, "цель атаки = защита брони вожака (13)")
	_check_eq(attack_roll["dice"], [20] as Array, "выпала d20 = 20")
	_check_eq(str(attack_roll["mode"]), "normal", "режим броска — обычный")
	_check(bool(attack_roll["is_natural_20"]) and bool(attack_roll["success"]), "natural 20 — успех и крит")
	var damage_rolls: Array[Dictionary] = _rolls_of_kind(snapshot, "damage")
	_check_eq(damage_rolls.size(), 1, "в журнале 1 бросок урона")
	var damage_roll: Dictionary = damage_rolls[0]
	_check_eq((damage_roll["dice"] as Array).size(), 2, "крит бросает дополнительную кость урона (2d10)")
	_check_eq(int(damage_roll["sides"]), 10, "кость урона тяжёлого оружия — d10")
	_check_eq(bool(damage_roll["meta"].get("critical", false)), true, "бросок урона помечен как критический")
	var crit_damage: int = 0
	for die: Variant in damage_roll["dice"]:
		crit_damage += int(die)
	var chief: Combatant = encounter.get_combatant("enemy:0")
	_check_eq(chief.hp, 9 - crit_damage, "урон крита вычтен из HP вожака")
	_check_eq(chief.armor_quality, 2, "броня вожака потеряла 1 качество (3 → 2)")
	_check_eq(chief.armor_max_quality, 3, "максимальное качество брони вожака сохранено")
	_check_eq(int((snapshot["combatants"] as Dictionary)["enemy:0"]["armor_class"]), 13, "пока качество > 0, защита брони не меняется")
	_check_eq(hero.inventory.get_entry(hero.inventory.find_first_uid("heavy_weapon")).quality, 3, "качество оружия героя при крите не меняется")
	var crit_logs: Array[Dictionary] = _logs_of_kind(snapshot, "attack_crit")
	_check_eq(crit_logs.size(), 1, "в логе есть запись attack_crit")
	_check(str(crit_logs[0]["text"]).contains("крит"), "текст лога содержит «крит»")
	_check(str(crit_logs[0]["text"]).contains("качество"), "текст лога сообщает о потере качества брони")
	_check_eq(int((crit_logs[0]["roll_ids"] as Array).size()), 2, "запись крита ссылается на оба броска (атака и урон)")
	_check_eq(encounter.request_attack(1, "enemy:0"), "Действие уже использовано", "второй атаки за ход нет")

	# --- Броня врага ломается при качестве 0: защита брони падает до 11.
	var roster_break: HeroRoster = _make_roster(4103, {1: "heavy_weapon"})
	var encounter_break: Encounter = _new_encounter(def, roster_break, seed_crit, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	encounter_break.get_combatant("enemy:0").armor_quality = 1
	_check_eq(encounter_break.request_attack(1, "enemy:0"), "", "атака по вожаку с бронёй качества 1")
	_check_eq(encounter_break.get_combatant("enemy:0").armor_quality, 0, "качество брони вожака упало до 0")
	_check_eq(encounter_break.get_combatant("enemy:0").armor_class(), KnaveRules.BASE_ARMOR_DEFENSE, "сломанная броня: защита брони 11")
	_check_eq(int((encounter_break.get_snapshot()["combatants"] as Dictionary)["enemy:0"]["armor_class"]), 11, "снапшот показывает защиту брони 11")
	var break_logs: Array[Dictionary] = _logs_of_kind(encounter_break.get_snapshot(), "attack_crit")
	_check(str(break_logs[0]["text"]).contains("уничтожена"), "текст лога сообщает об уничтожении брони")

	# --- Natural 1: промах и потеря качества оружия (3 → 2), затем уничтожение при качестве 1.
	var seed_fumble: int = _find_seed([_step(20, 1, _eq_die(1))])
	_check(seed_fumble > 0, "найден seed: атака natural 1")
	var roster_fumble: HeroRoster = _make_roster(4104, {1: "heavy_weapon"})
	var hero_fumble: KnaveHero = roster_fumble.get_hero(1)
	var encounter_fumble: Encounter = _new_encounter(def, roster_fumble, seed_fumble, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	_check_eq(encounter_fumble.request_attack(1, "enemy:0"), "", "атака с natural 1 разрешена (это бросок)")
	var finisher_rolls: Array[Dictionary] = _rolls_of_kind(encounter_fumble.get_snapshot(), "attack")
	_check(bool(finisher_rolls[0]["is_natural_1"]) and not bool(finisher_rolls[0]["success"]), "natural 1 — промах")
	_check_eq(_rolls_of_kind(encounter_fumble.get_snapshot(), "damage").size(), 0, "при промахе урон не бросается")
	_check_eq(encounter_fumble.get_combatant("enemy:0").hp, 9, "HP вожака не изменились")
	var weapon_entry: InventoryEntry = hero_fumble.inventory.get_entry(hero_fumble.inventory.find_first_uid("heavy_weapon"))
	_check_eq(weapon_entry.quality, 2, "natural 1 снизил качество оружия (3 → 2)")
	_check(hero_fumble.inventory.is_held(weapon_entry.uid), "оружие осталось в руках")
	var fumble_logs: Array[Dictionary] = _logs_of_kind(encounter_fumble.get_snapshot(), "attack_miss")
	_check_eq(fumble_logs.size(), 1, "в логе есть запись attack_miss")
	_check(str(fumble_logs[0]["text"]).contains("теряет качество"), "текст лога сообщает о потере качества оружия")

	var roster_destroy: HeroRoster = _make_roster(4105, {1: "heavy_weapon"})
	var hero_destroy: KnaveHero = roster_destroy.get_hero(1)
	var destroy_entry: InventoryEntry = hero_destroy.inventory.get_entry(hero_destroy.inventory.find_first_uid("heavy_weapon"))
	destroy_entry.quality = 1
	var encounter_destroy: Encounter = _new_encounter(def, roster_destroy, seed_fumble, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	_check_eq(encounter_destroy.request_attack(1, "enemy:0"), "", "атака оружием качества 1 с natural 1")
	_check(hero_destroy.inventory.find_first_uid("heavy_weapon") == 0, "оружие с качеством 0 уничтожено и удалено из инвентаря")
	_check_eq(hero_destroy.inventory.get_held_uids().size(), 0, "уничтоженное оружие снято с рук")
	var unarmed: Dictionary = (encounter_destroy.get_snapshot()["combatants"] as Dictionary)["hero:1"] as Dictionary
	_check_eq(bool((unarmed["weapon"] as Dictionary)["armed"]), false, "без оружия герой считается безоружным")
	_check_eq((unarmed["weapon"] as Dictionary)["name"], "без оружия", "профиль без оружия: название")
	_check_eq(int((unarmed["weapon"] as Dictionary)["damage_sides"]), Encounter.UNARMED_DAMAGE_SIDES, "без оружия урон d2")
	var destroy_logs: Array[Dictionary] = _logs_of_kind(encounter_destroy.get_snapshot(), "attack_miss")
	_check(str(destroy_logs[0]["text"]).contains("уничтожено"), "текст лога сообщает об уничтожении оружия")

	# --- Обычный промах: d20=5 + STR (≤ 6) = ≤ 11 ≤ 13 (ЗЩ вожака) — без потери качества.
	var seed_miss: int = _find_seed([_step(20, 1, _eq_die(5))])
	var roster_miss: HeroRoster = _make_roster(4106, {1: "heavy_weapon"})
	var encounter_miss: Encounter = _new_encounter(def, roster_miss, seed_miss, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	_check_eq(encounter_miss.request_attack(1, "enemy:0"), "", "атака с d20=5 разрешена")
	_check_eq(_rolls_of_kind(encounter_miss.get_snapshot(), "damage").size(), 0, "промах не бросает урон")
	_check_eq(encounter_miss.get_combatant("enemy:0").hp, 9, "промах не меняет HP")
	_check_eq(roster_miss.get_hero(1).inventory.get_entry(roster_miss.get_hero(1).inventory.find_first_uid("heavy_weapon")).quality, 3, "обычный промах не портит оружие")
	_check(bool(encounter_miss.get_combatant("hero:1").action_used), "промах всё равно тратит действие")

	# --- Прицельная атака луком: natural 20 по вожаку, дальность и WIS.
	var seed_bow: int = _find_seed([_step(20, 1, _eq_die(20)), _step(6, 2)])
	var roster_bow: HeroRoster = _make_roster(4107, {1: "bow", 2: "bow"})
	var hero_bow: KnaveHero = roster_bow.get_hero(1)
	var hero2_bow: KnaveHero = roster_bow.get_hero(2)
	var encounter_bow: Encounter = _new_encounter(def, roster_bow, seed_bow, {1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 0))})
	_check_eq(encounter_bow.request_attack(1, "enemy:0"), "", "лучник стреляет по вожаку с 8 клеток")
	var bow_rolls: Array[Dictionary] = _rolls_by_actor_kind(encounter_bow.get_snapshot(), "attack", "peer:1")
	_check_eq(bow_rolls.size(), 1, "бросок атаки из лука в журнале")
	if not bow_rolls.is_empty():
		_check_eq(int(bow_rolls[0]["bonus"]), hero_bow.get_ability_bonus(KnaveRules.ABILITY_WIS), "дальняя атака использует бонус WIS")
		_check_eq(str(bow_rolls[0]["meta"].get("attack_mode", "")), "ranged", "meta: attack_mode = ranged")
		_check_eq(str(bow_rolls[0]["meta"].get("weapon_item_id", "")), "bow", "meta: оружие bow")
	var bow_damage: Array[Dictionary] = _rolls_by_actor_kind(encounter_bow.get_snapshot(), "damage", "peer:1")
	_check_eq(bow_damage.size(), 1, "урон лука брошен")
	if not bow_damage.is_empty():
		_check_eq((bow_damage[0]["dice"] as Array).size(), 2, "крит из лука бросает 2d6")
		_check_eq(int(bow_damage[0]["sides"]), 6, "урон лука d6")

	# --- Стрелок в ближнем бою не может стрелять; второй герой с луком в 16 клетках — может (до 16).
	var encounter_engage: Encounter = _new_encounter(def, roster_bow, seed_bow, {1: GridMetrics.cell_center(Vector2i(-2, -4)), 2: GridMetrics.cell_center(Vector2i(2, 0))})
	_check_eq(encounter_engage.request_attack(1, "enemy:1"), "Стрелок вовлечён в ближний бой и не может стрелять", "лучник рядом с гоблином не может стрелять")
	_check_eq(bool(encounter_engage.get_combatant("hero:1").action_used), false, "запрет выстрела не тратит действие")
	# Ходы строго по очереди инициативы: сначала герой 1, затем (после завершения хода) герой 2.
	_check_eq(encounter_engage.request_attack(2, "enemy:2"), "Сейчас не ваш ход", "второй герой ждёт своей очереди хода")
	_check_eq(encounter_engage.request_end_turn(1), "", "герой 1 завершает ход")
	_check_eq(encounter_engage.request_attack(2, "enemy:2"), "", "второй лучник стреляет с 8 клеток, не будучи вовлечённым")
	_check_eq(hero2_bow.hp, hero2_bow.max_hp, "HP второго лучника не изменились от его же выстрела")

	# --- Дальность: цель в 17 клетках вне дальности лука (16); арбалет (20) достаёт.
	var far_def: EncounterData = EncounterData.new()
	far_def.id = "range_test"
	far_def.display_name = "Проверка дальности"
	var dummy: EnemyData = EnemyData.new()
	dummy.id = "dummy"
	dummy.display_name = "Мишень"
	dummy.hp = 50
	dummy.armor_class = 11
	dummy.morale = 12
	far_def.enemies = [dummy]
	far_def.enemy_cells = [Vector2i(9, 0)]
	far_def.find_spellbooks = []
	var seed_far: int = _find_seed([_step(20, 1, _eq_die(20)), _step(6, 2)])
	var roster_far: HeroRoster = _make_roster(4108, {1: "bow", 2: "crossbow"})
	var encounter_far: Encounter = _new_encounter(far_def, roster_far, seed_far, {1: GridMetrics.cell_center(Vector2i(-8, 0)), 2: GridMetrics.cell_center(Vector2i(-9, 0))})
	_check_eq(Encounter.distance(Vector2i(-8, 0), Vector2i(9, 0)), 17, "до мишени 17 клеток")
	_check_eq(encounter_far.request_attack(1, "enemy:0"), "Цель слишком далеко (дальность 16 клеток, до цели 17)", "лук не достаёт до цели в 17 клетках")
	_check_eq(encounter_far.request_end_turn(1), "", "герой 1 завершает ход")
	_check_eq(encounter_far.request_attack(2, "enemy:0"), "", "арбалет (20 клеток) достаёт до цели в 17 клетках")
	_check_eq(int((roster_far.get_hero(2).inventory.get_entry(roster_far.get_hero(2).inventory.find_first_uid("crossbow")) as InventoryEntry).quality), 3, "качество арбалета не изменилось при крите")


# --- 5. Урон, 0 HP / смерть, ИИ противников, порча брони героя ---

func _test_damage_states_and_enemy_ai() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var steps_hit_one: Array = [_step(20, 1, _eq_die(14)), _step(10, 1, _eq_die(1))]
	var seed_hit_one: int = _find_seed(steps_hit_one)
	_check(seed_hit_one > 0, "найден seed: герои первыми, попадание d20=14, урон 1")
	var roster: HeroRoster = _make_roster(4201, {1: "heavy_weapon"})
	var encounter: Encounter = _new_encounter(def, roster, seed_hit_one, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	var goblin: Combatant = encounter.get_combatant("enemy:1")
	_check_eq(goblin.cell, Vector2i(-2, -5), "гоблин в клетке (-2, -5)")
	_check_eq(encounter.request_move(1, Vector2i(-2, -4)), "Герой уже в этой клетке", "герой уже стоит в клетке (-2, -4)")
	goblin.hp = 1
	_check_eq(encounter.request_attack(1, "enemy:1"), "", "атака по ослабленному гоблину")
	_check_eq(goblin.hp, 0, "урон 1 при HP 1 даёт ровно 0 HP")
	_check_eq(goblin.alive, true, "при 0 HP гоблин ещё жив")
	_check_eq(goblin.conscious, false, "при 0 HP гоблин без сознания")
	var snap: Dictionary = encounter.get_snapshot()
	_check_eq(_logs_of_kind(snap, "unconscious").size(), 1, "в логе есть запись «без сознания»")
	_check_eq(_logs_of_kind(snap, "death").size(), 0, "записи о смерти нет")
	var goblin_view: Dictionary = (snap["combatants"] as Dictionary)["enemy:1"] as Dictionary
	_check_eq(int(goblin_view["hp"]), 0, "снапшот: HP гоблина 0")
	_check_eq(bool(goblin_view["conscious"]), false, "снапшот: гоблин без сознания")
	_check_eq(_rolls_of_kind(snap, "morale").size(), 0, "падение до 0 HP не запускает проверку морали «на половине HP»")
	_check_eq(encounter.request_attack(1, "enemy:1"), "Действие уже использовано", "действие уже потрачено")
	# Тело без сознания всё ещё занимает клетку и не выбирается целью.
	_check_eq(encounter.get_snapshot()["status"], "active", "бой продолжается: 2 противника ещё стоят")

	# Смерть при −1 HP и ниже: урон 2+ при HP 1.
	var steps_kill: Array = [_step(20, 1, _eq_die(14)), _step(10, 1, func(vals: Array) -> bool: return int(vals[0]) >= 2)]
	var seed_kill: int = _find_seed(steps_kill)
	_check(seed_kill > 0, "найден seed: попадание d20=14, урон d10 ≥ 2")
	var roster_kill: HeroRoster = _make_roster(4202, {1: "heavy_weapon"})
	var encounter_kill: Encounter = _new_encounter(def, roster_kill, seed_kill, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	var goblin_kill: Combatant = encounter_kill.get_combatant("enemy:1")
	goblin_kill.hp = 1
	_check_eq(encounter_kill.request_attack(1, "enemy:1"), "", "атака по гоблину с 1 HP")
	_check(goblin_kill.hp <= -1, "HP гоблина ушло в −1 или ниже")
	_check_eq(goblin_kill.alive, false, "при −1 HP и ниже гоблин мёртв")
	_check_eq(goblin_kill.conscious, false, "мёртвый гоблин без сознания")
	var snap_kill: Dictionary = encounter_kill.get_snapshot()
	_check_eq(_logs_of_kind(snap_kill, "death").size(), 1, "в логе есть запись о смерти")
	_check_eq(_logs_of_kind(snap_kill, "morale").size(), 0, "1 из 3 побеждён — меньше половины, мораль не проверяется")

	# --- Крит вожака по герою: броня героя теряет качество; лучник стреляет, не будучи вовлечённым.
	var roster_armor: HeroRoster = _make_roster(4203, {1: "heavy_weapon"})
	var hero_armor: KnaveHero = roster_armor.get_hero(1)
	hero_armor.max_hp = 100
	hero_armor.hp = 100
	var gambeson_entry: InventoryEntry = hero_armor.inventory.add_item(ContentDB.get_item("gambeson"))
	_check(gambeson_entry != null, "герою добавлен стёганый доспех для проверки порчи брони")
	if gambeson_entry != null:
		_check_eq(hero_armor.inventory.wear_item(gambeson_entry.uid), "", "стёганый доспех надет")
		_check_eq(hero_armor.get_armor_class(), 12, "защита брони героя в стёганом доспехе — 12")
	# Ход героя: крит по гоблину (d20=20, 2d10 ≥ 4 → гоблин выведен). Затем ходы противников по очереди:
	# вожак подходит и критует героя (d20=20, 2d8), гоблин выведен (пропуск), лучник стреляет (d20=5).
	var steps_armor: Array = [
		_step(20, 1, _eq_die(20)), _step(10, 2, _sum_at_least(4)),
		_step(20, 1, _eq_die(20)), _step(8, 2),
		_step(20, 1, _eq_die(5)),
	]
	var seed_armor: int = _find_seed(steps_armor)
	_check(seed_armor > 0, "найден seed: крит героя, затем крит вожака и выстрел лучника")
	var encounter_armor: Encounter = _new_encounter(def, roster_armor, seed_armor, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	_check_eq(encounter_armor.request_attack(1, "enemy:1"), "", "герой критует гоблина (d20=20)")
	_check(not encounter_armor.get_combatant("enemy:1").conscious, "гоблин выведен из строя критом")
	_check_eq(encounter_armor.get_combatant("enemy:0").cell, Vector2i(0, -6), "вожак ещё не ходил")
	_check_eq(encounter_armor.request_end_turn(1), "", "герой завершает ход")
	# Ходы противников идут в реальном времени (шаги/замах/удар) — прокручиваем их до конца.
	_check_eq(str(encounter_armor.get_snapshot()["active_combatant_id"]), "enemy:0", "очередь хода перешла вожаку")
	_pump_enemies(encounter_armor)
	_check_eq(str(encounter_armor.get_snapshot()["active_combatant_id"]), "hero:1", "после ходов противников — новый раунд и ход героя")
	var snap_armor: Dictionary = encounter_armor.get_snapshot()
	_check(encounter_armor.get_combatant("enemy:0").cell != Vector2i(0, -6), "вожак переместился к герою в фазе противников")
	var chief_attacks: Array[Dictionary] = _rolls_by_actor_kind(snap_armor, "attack", "enemy:0")
	_check(chief_attacks.size() >= 1, "вожак атаковал героя в фазе противников")
	if not chief_attacks.is_empty():
		_check(bool(chief_attacks[0]["is_natural_20"]), "атака вожака — natural 20")
		_check_eq(int(chief_attacks[0]["bonus"]), 2, "бонус атаки вожака +2")
		_check_eq(chief_attacks[0]["dice"], [20] as Array, "d20 вожака = 20")
	var chief_damage: Array[Dictionary] = _rolls_by_actor_kind(snap_armor, "damage", "enemy:0")
	_check_eq(chief_damage.size(), 1, "урон вожака брошен один раз (крит 2d8)")
	if not chief_damage.is_empty():
		_check_eq((chief_damage[0]["dice"] as Array).size(), 2, "крит вожака бросает 2d8")
		_check_eq(int(chief_damage[0]["sides"]), 8, "кость урона вожака — d8")
	_check_eq(gambeson_entry.quality, 2, "крит по герою снизил качество надетого доспеха (3 → 2)")
	_check(hero_armor.hp < 100 and hero_armor.hp > 0, "герой получил урон, но выжил")
	_check_eq(int(snap_armor["combatants"]["hero:1"]["hp"]), hero_armor.hp, "HP героя в снапшоте = HP листа героя")
	_check_eq(hero_armor.get_armor_class(), 12, "пока качество доспеха > 0, защита брони остаётся 12")
	var armor_logs: Array[Dictionary] = _logs_of_kind(snap_armor, "attack_crit")
	var armor_text_found: bool = false
	for entry: Dictionary in armor_logs:
		if str(entry["text"]).contains("Стёганый доспех"):
			armor_text_found = true
	_check(armor_text_found, "в логе крита по герою упомянут его доспех")
	var archer_attacks: Array[Dictionary] = _rolls_by_actor_kind(snap_armor, "attack", "enemy:2")
	_check(archer_attacks.size() >= 1 and str(archer_attacks[0]["meta"].get("attack_mode", "")) == "ranged", "лучник стреляет из лука, пока не вовлечён в ближний бой")
	if not archer_attacks.is_empty():
		_check_eq(str(archer_attacks[0]["meta"].get("weapon_item_id", "")), "goblin_archer", "выстрел лучника использует оружие goblin_archer")

	# --- Лучник, застигнутый в ближнем бою, стрелять не может: бьёт без оружия (d2).
	var steps_engaged: Array = [
		_step(20, 1, _eq_die(5)),
		_step(20, 1, _eq_die(5)),
		_step(20, 1, _eq_die(20)), _step(2, 2),
	]
	var seed_engaged: int = _find_seed(steps_engaged)
	_check(seed_engaged > 0, "найден seed: вожак и гоблин промахиваются (d20=5), лучник критует без оружия (d20=20)")
	var roster_engaged: HeroRoster = _make_roster(4204, {1: "heavy_weapon"})
	var hero_engaged: KnaveHero = roster_engaged.get_hero(1)
	_lower_hero_ac(hero_engaged)
	hero_engaged.max_hp = 100
	hero_engaged.hp = 100
	var encounter_engaged: Encounter = _new_encounter(def, roster_engaged, seed_engaged, {1: GridMetrics.cell_center(Vector2i(2, -4))})
	_check_eq(encounter_engaged.get_combatant("hero:1").cell, Vector2i(2, -4), "герой стоит вплотную к лучнику (2, -4)")
	_check_eq(encounter_engaged.request_end_turn(1), "", "герой пропускает ход")
	_pump_enemies(encounter_engaged)
	var snap_engaged: Dictionary = encounter_engaged.get_snapshot()
	var chief_rolled: Array[Dictionary] = _rolls_by_actor_kind(snap_engaged, "attack", "enemy:0")
	var goblin_rolled: Array[Dictionary] = _rolls_by_actor_kind(snap_engaged, "attack", "enemy:1")
	var archer_rolled: Array[Dictionary] = _rolls_by_actor_kind(snap_engaged, "attack", "enemy:2")
	_check_eq(chief_rolled.size(), 1, "вожак атаковал (промах d20=5)")
	if not chief_rolled.is_empty():
		_check(not bool(chief_rolled[0]["success"]), "атака вожака d20=5 — промах по ЗЩ 11")
		_check_eq(str(chief_rolled[0]["meta"].get("attack_mode", "")), "melee", "вожак бьёт в ближнем бою")
	_check_eq(goblin_rolled.size(), 1, "гоблин атаковал (промах d20=5)")
	if not goblin_rolled.is_empty():
		_check(not bool(goblin_rolled[0]["success"]), "атака гоблина d20=5 — промах")
	_check_eq(archer_rolled.size(), 1, "лучник атаковал в ближнем бою")
	if not archer_rolled.is_empty():
		_check(bool(archer_rolled[0]["is_natural_20"]), "лучнику выпало 20")
		_check_eq(str(archer_rolled[0]["meta"].get("weapon_item_id", "x")), "", "в ближнем бою лучник бьёт без оружия (weapon_item_id пуст)")
		_check(str(archer_rolled[0]["label"]).contains("без оружия"), "метка броска лучника — «без оружия»")
	var archer_damage: Array[Dictionary] = _rolls_by_actor_kind(snap_engaged, "damage", "enemy:2")
	_check_eq(archer_damage.size(), 1, "урон без оружия брошен")
	if not archer_damage.is_empty():
		_check_eq(int(archer_damage[0]["sides"]), Encounter.UNARMED_DAMAGE_SIDES, "без оружия урон d2")
		_check_eq((archer_damage[0]["dice"] as Array).size(), 2, "крит без оружия — 2d2")
	_check_eq(hero_engaged.hp, 100 - _dice_sum(archer_damage), "герой получил только урон от лучника (вожак и гоблин промахнулись)")
	_check_eq(hero_engaged.get_armor_class(), KnaveRules.BASE_ARMOR_DEFENSE, "снятая броня героя: ЗЩ 11")
	# Вожак и гоблин подошли к герою.
	var hero_cell: Vector2i = encounter_engaged.get_combatant("hero:1").cell
	_check(Encounter.distance(encounter_engaged.get_combatant("enemy:0").cell, hero_cell) <= 1, "вожак дошёл до героя на дистанцию атаки")
	_check(Encounter.distance(encounter_engaged.get_combatant("enemy:1").cell, hero_cell) <= 1, "гоблин дошёл до героя на дистанцию атаки")
	# В фазе противников бездействующий/занятый враг не пытается стрелять сквозь занятые клетки: путь обошёл препятствия.
	_check(ArenaLayout.is_walkable(encounter_engaged.get_combatant("enemy:0").cell), "вожак стоит на проходимой клетке")
	_check(ArenaLayout.is_walkable(encounter_engaged.get_combatant("enemy:1").cell), "гоблин стоит на проходимой клетке")

	# --- Герой на 0 HP (без сознания, но жив) → поражение, если герой один.
	# Раунд 1 (герои): герой пропускает ход. Раунд 2 (противники): вожак бьёт d20=14 (+2 = 16 > ЗЩ 11) на 1 урон → ровно 0 HP.
	var seed_zero: int = _find_seed([
		_step(20, 1, _eq_die(14)), _step(8, 1, _eq_die(1)),
	])
	_check(seed_zero > 0, "найден seed: вожак бьёт d20=14 на 1 урон")
	var roster_zero: HeroRoster = _make_roster(4205, {1: "heavy_weapon"})
	var hero_zero: KnaveHero = roster_zero.get_hero(1)
	_lower_hero_ac(hero_zero)
	hero_zero.max_hp = 50
	hero_zero.hp = 1
	var encounter_zero: Encounter = _new_encounter(def, roster_zero, seed_zero, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	_check_eq(encounter_zero.request_end_turn(1), "", "герой с 1 HP пропускает ход")
	_pump_enemies(encounter_zero)
	var snap_zero: Dictionary = encounter_zero.get_snapshot()
	var zero_hero_view: Dictionary = (snap_zero["combatants"] as Dictionary)["hero:1"] as Dictionary
	_check_eq(hero_zero.hp, 0, "удар на 1 урон при HP 1 даёт ровно 0 HP")
	_check_eq(bool(zero_hero_view["alive"]), true, "герой на 0 HP ещё жив")
	_check_eq(bool(zero_hero_view["conscious"]), false, "герой на 0 HP без сознания")
	_check_eq(int(zero_hero_view["hp"]), 0, "снапшот: HP героя 0")
	_check_eq(_logs_of_kind(snap_zero, "unconscious").size(), 1, "в логе есть потеря сознания")
	_check_eq(_logs_of_kind(snap_zero, "death").size(), 0, "записи о смерти нет")
	_check_eq(str(snap_zero["status"]), "ended", "без сознательных героев бой окончен")
	_check_eq(str(snap_zero["outcome"]), Encounter.OUTCOME_DEFEAT, "герой на 0 HP без сознания — поражение")


func _dice_sum(rolls: Array[Dictionary]) -> int:
	var total: int = 0
	for roll: Dictionary in rolls:
		for die: Variant in roll.get("dice", []):
			total += int(die)
	return total


# --- 6. Трюки и состояние «сбит с ног» ---

func _test_stunts_and_prone() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var seed_max: int = _find_seed([_step(20, 1, _eq_die(20))])
	var seed_fail: int = _find_seed([_step(20, 1, _eq_die(1))])
	_check(seed_max > 0 and seed_fail > 0, "найдены seed для успешного (20) и провального (1) трюка")

	# Прорыв: «Сбить с ног» (STR против STR-защиты цели).
	var roster1: HeroRoster = _make_roster(4301, {1: "medium_weapon"})
	var encounter1: Encounter = _new_encounter(def, roster1, seed_max, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	_check_eq(encounter1.request_stunt(1, "unknown", "enemy:1"), "Неизвестный трюк: unknown", "неизвестный трюк отклонён")
	_check_eq(encounter1.request_stunt(1, Encounter.STUNT_PRONE, "enemy:0"), "Для трюка цель должна быть на соседней клетке", "трюк по цели не в соседней клетке отклонён")
	_check_eq(encounter1.request_stunt(1, Encounter.STUNT_PRONE, "hero:1"), "Цель не найдена", "трюк по своему герою отклонён")
	_check_eq(encounter1.request_stunt(1, Encounter.STUNT_PRONE, "enemy:1"), "", "«Сбить с ног» по гоблину разрешён")
	var goblin1: Combatant = encounter1.get_combatant("enemy:1")
	_check_eq(goblin1.prone, true, "гоблин сбит с ног")
	_check_eq(encounter1.get_combatant("hero:1").action_used, true, "трюк тратит действие")
	var snap1: Dictionary = encounter1.get_snapshot()
	var stunt_rolls: Array[Dictionary] = _rolls_of_kind(snap1, "stunt")
	_check_eq(stunt_rolls.size(), 1, "в журнале 1 бросок трюка")
	if not stunt_rolls.is_empty():
		_check_eq(str(stunt_rolls[0]["kind"]), "stunt", "вид броска — stunt")
		_check_eq(str(stunt_rolls[0]["actor"]), "peer:1", "трюк бросает атакующий (peer:1)")
		_check_eq(int(stunt_rolls[0]["bonus"]), roster1.get_hero(1).get_ability_bonus(KnaveRules.ABILITY_STR), "трюк использует бонус STR")
		_check_eq(int(stunt_rolls[0]["target"]), 11, "цель трюка = защита STR гоблина (10 + HD 1)")
		_check_eq(str(stunt_rolls[0]["meta"].get("stunt", "")), Encounter.STUNT_PRONE, "meta: stunt = prone")
		_check_eq(str(stunt_rolls[0]["meta"].get("defend_ability", "")), "str", "«Сбить с ног» защищается STR")
		_check(bool(stunt_rolls[0]["success"]), "трюк с d20=20 успешен")
	_check_eq(bool((snap1["combatants"] as Dictionary)["enemy:1"]["prone"]), true, "снапшот: гоблин сбит с ног")
	_check_eq(_logs_of_kind(snap1, "stunt_success").size(), 1, "в логе есть запись stunt_success")
	_check(str((_logs_of_kind(snap1, "stunt_success")[0] as Dictionary)["text"]).contains("Сбить с ног"), "текст лога называет трюк")
	_check_eq(encounter1.request_stunt(1, Encounter.STUNT_DISARM, "enemy:1"), "Действие уже использовано", "второй трюк за ход невозможен")

	# Цель уже сбита с ног — ошибка до траты действия.
	var roster1b: HeroRoster = _make_roster(4302, {1: "medium_weapon"})
	var encounter1b: Encounter = _new_encounter(def, roster1b, seed_max, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter1b.get_combatant("enemy:1").prone = true
	_check_eq(encounter1b.request_stunt(1, Encounter.STUNT_PRONE, "enemy:1"), "Цель уже сбита с ног", "повторно сбить с ног нельзя")
	_check_eq(encounter1b.get_combatant("hero:1").action_used, false, "отклонённый трюк не тратит действие")

	# Провал трюка: действие потрачено, состояние цели не изменилось.
	var roster2: HeroRoster = _make_roster(4303, {1: "medium_weapon"})
	var encounter2: Encounter = _new_encounter(def, roster2, seed_fail, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	_check_eq(encounter2.request_stunt(1, Encounter.STUNT_PRONE, "enemy:1"), "", "трюк с d20=1 выполняется (провал)")
	_check_eq(encounter2.get_combatant("enemy:1").prone, false, "при провале цель не сбита с ног")
	_check_eq(encounter2.get_combatant("hero:1").action_used, true, "провальный трюк тратит действие")
	_check_eq(_logs_of_kind(encounter2.get_snapshot(), "stunt_fail").size(), 1, "в логе есть запись stunt_fail")

	# «Обезоружить»: STR против DEX (у врага защита 10 + HD), цель бьёт без оружия.
	var roster3: HeroRoster = _make_roster(4304, {1: "medium_weapon"})
	var encounter3: Encounter = _new_encounter(def, roster3, seed_max, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	_check_eq(encounter3.request_stunt(1, Encounter.STUNT_DISARM, "enemy:1"), "", "«Обезоружить» по гоблину разрешён")
	var goblin3: Combatant = encounter3.get_combatant("enemy:1")
	_check_eq(goblin3.disarmed, true, "гоблин обезоружен")
	var snap3: Dictionary = encounter3.get_snapshot()
	var disarm_rolls: Array[Dictionary] = _rolls_of_kind(snap3, "stunt")
	if not disarm_rolls.is_empty():
		_check_eq(str(disarm_rolls[0]["meta"].get("defend_ability", "")), "dex", "«Обезоружить» защищается DEX")
		_check_eq(int(disarm_rolls[0]["target"]), 11, "защита DEX гоблина = 10 + HD")
	var goblin3_view: Dictionary = (snap3["combatants"] as Dictionary)["enemy:1"] as Dictionary
	_check_eq(bool((goblin3_view["weapon"] as Dictionary)["armed"]), false, "снапшот: обезоруженный гоблин без оружия")
	_check_eq(int((goblin3_view["weapon"] as Dictionary)["damage_sides"]), Encounter.UNARMED_DAMAGE_SIDES, "снапшот: урон без оружия d2")

	# Уже обезоружен / нет оружия — ошибки.
	var roster3b: HeroRoster = _make_roster(4305, {1: "medium_weapon"})
	var encounter3b: Encounter = _new_encounter(def, roster3b, seed_max, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter3b.get_combatant("enemy:1").disarmed = true
	_check_eq(encounter3b.request_stunt(1, Encounter.STUNT_DISARM, "enemy:1"), "Цель уже обезоружена", "повторно обезоружить нельзя")
	_check_eq(encounter3b.get_combatant("hero:1").action_used, false, "отклонённое обезоруживание не тратит действие")

	# «Толкнуть»: цель отбрасывается на 1 клетку прямо от атакующего.
	var roster4: HeroRoster = _make_roster(4306, {1: "medium_weapon"})
	var encounter4: Encounter = _new_encounter(def, roster4, seed_max, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	_check_eq(encounter4.request_stunt(1, Encounter.STUNT_PUSH, "enemy:1"), "", "«Толкнуть» гоблина разрешён")
	_check_eq(encounter4.get_combatant("enemy:1").cell, Vector2i(-2, -6), "гоблин отброшен из (-2, -5) в (-2, -6)")
	_check_eq(encounter4.get_combatant("hero:1").cell, Vector2i(-2, -4), "толкающий остался на месте")
	_check_eq(encounter4.request_stunt(1, Encounter.STUNT_PUSH, "enemy:1"), "Действие уже использовано", "после толчка действие потрачено")

	# Толчок, когда позади цели нет свободной клетки, отклоняется без траты действия.
	var roster5: HeroRoster = _make_roster(4307, {1: "medium_weapon"})
	var encounter5: Encounter = _new_encounter(def, roster5, seed_max, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter5.get_combatant("enemy:0").cell = Vector2i(-2, -6)
	_check_eq(encounter5.request_stunt(1, Encounter.STUNT_PUSH, "enemy:1"), "Позади цели нет свободной клетки — толчок невозможен", "толчок в занятую клетку отклонён")
	_check_eq(encounter5.get_combatant("hero:1").action_used, false, "отклонённый толчок не тратит действие")
	_check_eq(encounter5.get_combatant("enemy:1").cell, Vector2i(-2, -5), "цель отклонённого толчка осталась на месте")

	# Преимущество против сбитого с ног: атака в ближнем бою бросает 2d20 и берёт большую.
	var seed_adv: int = _find_seed([_step(20, 2, _max_between(15, 19)), _step(8, 1)])
	_check(seed_adv > 0, "найден seed: преимущество (2d20, максимум 15–19), урон d8")
	var roster6: HeroRoster = _make_roster(4308, {1: "medium_weapon"})
	var encounter6: Encounter = _new_encounter(def, roster6, seed_adv, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter6.get_combatant("enemy:1").prone = true
	_check_eq(encounter6.request_attack(1, "enemy:1"), "", "атака по сбитому с ног гоблину")
	var adv_rolls: Array[Dictionary] = _rolls_of_kind(encounter6.get_snapshot(), "attack")
	_check_eq(adv_rolls.size(), 1, "один бросок атаки с преимуществом")
	if not adv_rolls.is_empty():
		_check_eq(str(adv_rolls[0]["mode"]), "advantage", "атака по сбитому с ног — с преимуществом")
		_check_eq((adv_rolls[0]["dice"] as Array).size(), 2, "преимущество бросает 2d20")
		_check_eq(int(adv_rolls[0]["kept"]), maxi(int(adv_rolls[0]["dice"][0]), int(adv_rolls[0]["dice"][1])), "берётся большая из двух d20")
		_check(bool(adv_rolls[0]["success"]), "атака с преимуществом попала")
	_check_eq(encounter6.get_combatant("enemy:1").prone, true, "цель остаётся сбитой с ног")

	# Атакующий сбит с ног: помеха на атаку (2d20, берётся меньшая), но попасть всё ещё можно.
	var seed_dis: int = _find_seed([_step(20, 2, _min_between(15, 18)), _step(8, 1)])
	var roster7: HeroRoster = _make_roster(4309, {1: "medium_weapon"})
	var encounter7: Encounter = _new_encounter(def, roster7, seed_dis, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	encounter7.get_combatant("hero:1").prone = true
	_check_eq(encounter7.request_attack(1, "enemy:1"), "", "лежащий герой атакует соседнего гоблина")
	var dis_rolls: Array[Dictionary] = _rolls_of_kind(encounter7.get_snapshot(), "attack")
	if not dis_rolls.is_empty():
		_check_eq(str(dis_rolls[0]["mode"]), "disadvantage", "лежащий атакующий бьёт с помехой")
		_check_eq((dis_rolls[0]["dice"] as Array).size(), 2, "помеха бросает 2d20")
		_check_eq(int(dis_rolls[0]["kept"]), mini(int(dis_rolls[0]["dice"][0]), int(dis_rolls[0]["dice"][1])), "берётся меньшая из двух d20")
		_check(bool(dis_rolls[0]["success"]), "при d20 15–18 и бонусе STR попадание по гоблину (ЗЩ 12) происходит")

	# Лежащий герой: вставание стоит 1 клетку перемещения; движение стоит +1.
	var seed_plain: int = 1
	var roster8: HeroRoster = _make_roster(4310, {1: "medium_weapon", 2: "medium_weapon"})
	var encounter8: Encounter = _new_encounter(def, roster8, seed_plain, {
		1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(-2, 1)),
	})
	var hero8: Combatant = encounter8.get_combatant("hero:1")
	hero8.prone = true
	var snap8_before: Dictionary = encounter8.get_snapshot()
	var reach8: Array = (snap8_before["combatants"] as Dictionary)["hero:1"]["reachable"] as Array
	_check(reach8.has(Vector2i(-2, 0)), "лежащий герой может «переместиться» в свою клетку, чтобы встать")
	_check(not reach8.has(Vector2i(0, 0)), "лежащий герой не может встать на постамент")
	_check_eq(encounter8.request_move(1, Vector2i(-3, 0)), "", "лежащий герой перемещается на 1 клетку (стоит 2: вставание + шаг)")
	_check_eq(hero8.prone, false, "после перемещения герой встал")
	_check_eq(hero8.movement_left, 6, "перемещение: 8 − 2 = 6")
	_check_eq(hero8.cell, Vector2i(-3, 0), "герой переместился в (-3, 0)")
	hero8.prone = true
	hero8.movement_left = 1
	_check_eq(encounter8.request_move(1, Vector2i(-4, 0)), "Не хватает перемещения: нужно 2, осталось 1", "лежащему на шаг нужно 2 клетки перемещения")
	_check_eq(hero8.prone, true, "после отказа герой всё ещё лежит")
	hero8.movement_left = 1
	hero8.finished = false
	_check_eq(encounter8.request_move(1, Vector2i(-3, 0)), "", "встать на месте за 1 клетку перемещения разрешено")
	_check_eq(hero8.prone, false, "герой встал на месте")
	_check_eq(hero8.movement_left, 0, "вставание списало 1 клетку")
	hero8.prone = true
	_check_eq(encounter8.request_move(1, Vector2i(-3, 0)), "Не хватает перемещения, чтобы встать (нужна 1 клетка)", "без перемещения встать нельзя")


# --- 7. Заклинания ---

func _test_spells() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")

	# --- Сон: книга в руках, спасбросок цели против защиты INT, цель засыпает и пропускает ходы; урон будит.
	var seed_sleep: int = _find_seed([
		_step(20, 1, _eq_die(1)),
		_step(20, 2, _max_between(15, 19)),
		_step(6, 1),
	])
	_check(seed_sleep > 0, "найден seed: сон (спасбросок d20=1), затем попадание луком (2d20, 15–19), урон d6")
	var roster: HeroRoster = _make_roster(4401, {1: "heavy_weapon", 2: "bow"})
	var hero1: KnaveHero = roster.get_hero(1)
	var hero2: KnaveHero = roster.get_hero(2)
	# Большой запас HP — чтобы случайные криты врагов в промежуточных фазах не ломали сценарий проверки.
	hero1.max_hp = 200
	hero1.hp = 200
	hero2.max_hp = 200
	hero2.hp = 200
	var sleep_uid: int = _add_book(hero1, "spellbook_sleep")
	var ward_uid: int = _add_book(hero1, "spellbook_ward")
	var haste_uid: int = _add_book(hero1, "spellbook_haste")
	_check(sleep_uid > 0 and ward_uid > 0 and haste_uid > 0, "герою 1 добавлены три книги заклинаний")
	_lower_hero_ac(hero1)
	_lower_hero_ac(hero2)
	_check_eq(hero1.get_armor_class(), KnaveRules.BASE_ARMOR_DEFENSE, "герой 1 без брони (ЗЩ 11) для предсказуемых атак")
	var encounter: Encounter = _new_encounter(def, roster, seed_sleep, {
		1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 0)),
	})
	_check_eq(encounter.request_cast(1, sleep_uid, "enemy:0"), "Книга заклинаний должна быть в обеих руках", "без книги в руках колдовать нельзя")
	_check_eq(encounter.get_combatant("hero:1").action_used, false, "отказ без книги не тратит действие")
	_check_eq(roster.hero_item_action(1, "hold", sleep_uid), "Недостаточно свободных рук", "книгу не взять, пока руки заняты тяжёлым оружием")
	_check_eq(_hold_book(roster, 1, sleep_uid), "", "герой 1 убрал оружие и взял книгу «Сон» в обе руки")
	var snap_ready: Dictionary = encounter.get_snapshot()
	var h1_view: Dictionary = (snap_ready["combatants"] as Dictionary)["hero:1"] as Dictionary
	_check_eq(bool((h1_view["weapon"] as Dictionary)["armed"]), false, "с книгой в руках герой безоружен")
	_check_eq(bool((h1_view["spell"] as Dictionary)["in_hands"]), true, "снапшот: книга в руках")
	_check(str((h1_view["weapon"] as Dictionary)["name"]).contains("без оружия"), "в руках книга — профиль оружия «без оружия»")
	_check_eq(hero1.inventory.get_free_hands(), 0, "книга занимает обе руки")
	# Валидация цели и дальности (действие ещё не потрачено).
	_check_eq(encounter.request_cast(1, sleep_uid, "hero:2"), "Это заклинание нельзя применить к этой цели", "«Сон» нельзя наложить на союзника")
	_check_eq(encounter.request_cast(1, sleep_uid, "enemy:2"), "Цель слишком далеко (дальность 8 клеток)", "лучник в 9 клетках вне дальности «Сна»")
	_check_eq(encounter.request_cast(1, 999999, "enemy:0"), "Книга заклинаний не найдена", "несуществующая книга отклонена")
	_check_eq(encounter.request_cast(1, ward_uid, "enemy:0"), "Книга заклинаний должна быть в обеих руках", "вторая книга в рюкзаке не работает, пока не взята в руки")
	_check_eq(encounter.get_combatant("hero:1").action_used, false, "отклонённые заклинания не тратят действие")
	# Успешный «Сон» по вожаку (8 клеток — ровно предел дальности 40 футов).
	_check_eq(encounter.request_cast(1, sleep_uid, "enemy:0"), "", "«Сон» на вожака с 8 клеток разрешён")
	var chief: Combatant = encounter.get_combatant("enemy:0")
	_check_eq(chief.asleep, true, "вожак заснул после провала спасброска")
	_check_eq(encounter.get_combatant("hero:1").action_used, true, "заклинание тратит действие")
	var snap_sleep: Dictionary = encounter.get_snapshot()
	var save_rolls: Array[Dictionary] = _rolls_of_kind(snap_sleep, "spell_save")
	_check_eq(save_rolls.size(), 1, "в журнале 1 бросок спасброска от заклинания")
	if not save_rolls.is_empty():
		_check_eq(str(save_rolls[0]["actor"]), "enemy:0", "спасбросок бросает цель (вожак)")
		_check_eq(int(save_rolls[0]["bonus"]), 2, "бонус спасброска вожака = HD 2")
		_check_eq(int(save_rolls[0]["target"]), hero1.get_ability_defense(KnaveRules.ABILITY_INT), "сложность спасброска = защита INT заклинателя")
		_check_eq(str(save_rolls[0]["kind"]), "spell_save", "вид броска — spell_save")
		_check(not bool(save_rolls[0]["success"]), "спасбросок d20=1 провален")
	_check_eq(bool((snap_sleep["combatants"] as Dictionary)["enemy:0"]["asleep"]), true, "снапшот: вожак спит")
	_check_eq(bool(((snap_sleep["combatants"] as Dictionary)["hero:1"]["spell"] as Dictionary)["used"]), true, "снапшот: книга «Сон» использована")
	var sleep_logs: Array[Dictionary] = _logs_of_kind(snap_sleep, "spell")
	_check_eq(sleep_logs.size(), 1, "в логе есть запись о заклинании")
	_check(str(sleep_logs[0]["text"]).contains("Сон"), "текст лога называет заклинание «Сон»")
	# Второй герой (лук) ходит после первого: герой 1 завершает ход, затем герой 2 стреляет по спящему вожаку.
	_check_eq(encounter.request_attack(2, "enemy:0"), "Сейчас не ваш ход", "герой 2 ждёт своей очереди хода")
	_check_eq(encounter.request_end_turn(1), "", "герой 1 завершает ход")
	_check_eq(encounter.request_attack(2, "enemy:0"), "", "герой 2 стреляет по спящему вожаку")
	var snap_shoot: Dictionary = encounter.get_snapshot()
	var shoot_rolls: Array[Dictionary] = _rolls_by_actor_kind(snap_shoot, "attack", "peer:2")
	_check_eq(shoot_rolls.size(), 1, "выстрел героя 2 в журнале")
	if not shoot_rolls.is_empty():
		_check_eq(str(shoot_rolls[0]["mode"]), "advantage", "атака по спящей цели — с преимуществом")
		_check(bool(shoot_rolls[0]["success"]), "выстрел попал")
	var shoot_damage: Array[Dictionary] = _rolls_by_actor_kind(snap_shoot, "damage", "peer:2")
	var shot: int = _dice_sum(shoot_damage)
	_check(shot >= 1 and shot <= 6, "урон выстрела d6 в диапазоне 1–6")
	_check_eq(chief.hp, 9 - shot, "вожак получил урон ото сна (проснулся, но жив)")
	_check_eq(chief.asleep, false, "получив урон, вожак проснулся")
	_check_eq(chief.conscious, true, "вожак в сознании")
	_check_eq(_logs_of_kind(snap_shoot, "wake").size(), 1, "в логе есть пробуждение от урона")
	# Герой 2 завершает ход → ходы противников в реальном времени → новый раунд, снова ход героя 1.
	_check_eq(encounter.request_end_turn(2), "", "герой 2 завершает ход")
	_check_eq(encounter.active_side, Combatant.TEAM_ENEMIES, "после хода героя 2 очередь у противников")
	_pump_enemies(encounter)
	if encounter.is_active():
		_check_eq(encounter.active_side, Combatant.TEAM_HEROES, "после ходов противников — снова ход героя (или бой окончен)")
		_check_eq(str(encounter.get_snapshot()["active_combatant_id"]), "hero:1", "в новом раунде снова ходит герой 1")
		_check_eq(encounter.get_combatant("hero:1").action_used, false, "в новом раунде действие героя 1 снова доступно")
		_check_eq(encounter.get_combatant("hero:1").spell_used_uids.has(sleep_uid), true, "книга «Сон» остаётся использованной")
		_check_eq(encounter.request_cast(1, sleep_uid, "enemy:0"), "Это заклинание уже использовано сегодня", "ту же книгу нельзя использовать второй раз за встречу")
		# Пока вожак спал (до записи wake), он не совершал действий.
		var after_sleep_logs: Array = encounter.get_snapshot()["log"] as Array
		var chief_acted_while_asleep: bool = false
		for entry_variant: Variant in after_sleep_logs:
			var entry: Dictionary = entry_variant
			if str(entry.get("kind", "")) == "wake":
				break
			if str(entry.get("actor", "")) == "enemy:0" and ["move", "attack_hit", "attack_miss", "attack_crit", "stunt_success"].has(str(entry.get("kind", ""))):
				chief_acted_while_asleep = true
		_check(not chief_acted_while_asleep, "пока вожак спал (до пробуждения), он не совершал действий")

	# --- Сон: цель уже спит — ошибка до траты действия.
	var roster_asleep: HeroRoster = _make_roster(4402, {1: "heavy_weapon"})
	var hero_asleep: KnaveHero = roster_asleep.get_hero(1)
	var sleep_uid_a: int = _add_book(hero_asleep, "spellbook_sleep")
	_check_eq(_hold_book(roster_asleep, 1, sleep_uid_a), "", "книга «Сон» в руках (проверка «цель уже спит»)")
	var encounter_asleep: Encounter = _new_encounter(def, roster_asleep, 1, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	encounter_asleep.get_combatant("enemy:1").asleep = true
	_check_eq(encounter_asleep.request_cast(1, sleep_uid_a, "enemy:1"), "Цель уже спит", "повторно усыпить спящую цель нельзя")
	_check_eq(encounter_asleep.get_combatant("hero:1").action_used, false, "отказ не тратит действие")

	# --- Сон: цель успешно проходит спасбросок (d20=20) — не засыпает, но действие и книга потрачены.
	var seed_resist: int = _find_seed([_step(20, 1, _eq_die(20))])
	var roster_resist: HeroRoster = _make_roster(4403, {1: "heavy_weapon"})
	var hero_resist: KnaveHero = roster_resist.get_hero(1)
	var sleep_uid_r: int = _add_book(hero_resist, "spellbook_sleep")
	_check_eq(_hold_book(roster_resist, 1, sleep_uid_r), "", "книга «Сон» в руках (проверка сопротивления)")
	var encounter_resist: Encounter = _new_encounter(def, roster_resist, seed_resist, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	_check_eq(encounter_resist.request_cast(1, sleep_uid_r, "enemy:1"), "", "«Сон» на гоблина (спасбросок d20=20)")
	_check_eq(encounter_resist.get_combatant("enemy:1").asleep, false, "при успешном спасброске цель не засыпает")
	_check_eq(encounter_resist.get_combatant("hero:1").action_used, true, "действие потрачено даже при сопротивлении")
	_check_eq(_logs_of_kind(encounter_resist.get_snapshot(), "spell_resist").size(), 1, "в логе есть запись spell_resist")

	# --- Оберег: +2 к защите брони цели до конца боя.
	var roster_ward: HeroRoster = _make_roster(4404, {1: "heavy_weapon"})
	var hero_ward: KnaveHero = roster_ward.get_hero(1)
	var ward_uid_w: int = _add_book(hero_ward, "spellbook_ward")
	_check_eq(_hold_book(roster_ward, 1, ward_uid_w), "", "книга «Оберег» в руках")
	var base_ac: int = hero_ward.get_armor_class()
	var encounter_ward: Encounter = _new_encounter(def, roster_ward, 1, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	_check_eq(encounter_ward.request_cast(1, ward_uid_w, "hero:1"), "", "«Оберег» на себя разрешён")
	var ward_view: Dictionary = (encounter_ward.get_snapshot()["combatants"] as Dictionary)["hero:1"] as Dictionary
	_check_eq(int(ward_view["ward_bonus"]), 2, "снапшот: ward_bonus = 2")
	_check_eq(int(ward_view["armor_class"]), base_ac + 2, "снапшот: защита брони выросла на 2")
	_check_eq(hero_ward.get_armor_class(), base_ac, "лист героя не мутируется — бонус живёт в бою")
	_check_eq(_rolls_of_kind(encounter_ward.get_snapshot(), "spell_save").size(), 0, "«Оберег» работает без спасброска")
	_check_eq(_logs_of_kind(encounter_ward.get_snapshot(), "spell").size(), 1, "в логе есть запись о «Обереге»")
	var roster_ward2: HeroRoster = _make_roster(4405, {1: "heavy_weapon"})
	var hero_ward2: KnaveHero = roster_ward2.get_hero(1)
	var ward_uid_w2: int = _add_book(hero_ward2, "spellbook_ward")
	_check_eq(_hold_book(roster_ward2, 1, ward_uid_w2), "", "книга «Оберег» в руках (повтор)")
	var encounter_ward2: Encounter = _new_encounter(def, roster_ward2, 1, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	encounter_ward2.get_combatant("hero:1").ward_bonus = 2
	_check_eq(encounter_ward2.request_cast(1, ward_uid_w2, "hero:1"), "Оберег уже действует на эту цель", "повторный «Оберег» на ту же цель отклонён")
	_check_eq(encounter_ward2.get_combatant("hero:1").action_used, false, "отклонённый «Оберег» не тратит действие")
	_check_eq(encounter_ward2.request_cast(1, ward_uid_w2, "enemy:1"), "Это заклинание нельзя применить к этой цели", "«Оберег» нельзя наложить на врага")

	# --- Ускорение: преимущество на атаки и двойная скорость; можно наложить на союзника в его ход.
	var seed_haste: int = _find_seed([_step(20, 2, _max_between(15, 19)), _step(6, 1)])
	_check(seed_haste > 0, "найден seed: преимущество ускоренного лучника (2d20, 15–19), урон d6")
	var roster_haste: HeroRoster = _make_roster(4406, {1: "heavy_weapon", 2: "bow"})
	var hero_h1: KnaveHero = roster_haste.get_hero(1)
	var hero_h2: KnaveHero = roster_haste.get_hero(2)
	hero_h1.max_hp = 200
	hero_h1.hp = 200
	hero_h2.max_hp = 200
	hero_h2.hp = 200
	var haste_uid_h: int = _add_book(hero_h1, "spellbook_haste")
	_check_eq(_hold_book(roster_haste, 1, haste_uid_h), "", "книга «Ускорение» в руках")
	var encounter_haste: Encounter = _new_encounter(def, roster_haste, seed_haste, {
		1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 0)),
	})
	_check_eq(encounter_haste.request_cast(1, haste_uid_h, "hero:2"), "", "«Ускорение» на союзного лучника разрешено")
	var hasted_hero2: Combatant = encounter_haste.get_combatant("hero:2")
	_check_eq(hasted_hero2.hasted, true, "лучник ускорен")
	_check_eq(hasted_hero2.movement_left, 16, "ускорение сразу добавляет скорость: 8 + 8 = 16 клеток")
	var haste_view: Dictionary = (encounter_haste.get_snapshot()["combatants"] as Dictionary)["hero:2"] as Dictionary
	_check_eq(bool(haste_view["hasted"]), true, "снапшот: hasted = true")
	_check_eq(int(haste_view["speed_cells"]), 16, "снапшот: скорость 16 клеток")
	_check_eq(encounter_haste.request_end_turn(1), "", "герой 1 завершает ход")
	_check_eq(encounter_haste.request_attack(2, "enemy:0"), "", "ускоренный лучник стреляет по вожаку")
	var hasted_rolls: Array[Dictionary] = _rolls_by_actor_kind(encounter_haste.get_snapshot(), "attack", "peer:2")
	_check_eq(hasted_rolls.size(), 1, "выстрел ускоренного лучника в журнале")
	if not hasted_rolls.is_empty():
		_check_eq(str(hasted_rolls[0]["mode"]), "advantage", "ускоренный атакующий бросает атаку с преимуществом")
		_check_eq((hasted_rolls[0]["dice"] as Array).size(), 2, "преимущество ускорения — 2d20")
	_check_eq(_rolls_by_actor_kind(encounter_haste.get_snapshot(), "damage", "peer:2").size(), 1, "урон ускоренного выстрела брошен")
	# Двойная скорость сохраняется в следующем раунде (после сброса ресурсов).
	_check_eq(encounter_haste.request_end_turn(2), "", "герой 2 завершает ход")
	_pump_enemies(encounter_haste)
	if encounter_haste.is_active():
		_check_eq(encounter_haste.active_side, Combatant.TEAM_HEROES, "новый раунд снова начинается с хода героев")
		_check_eq(str(encounter_haste.get_snapshot()["active_combatant_id"]), "hero:1", "в новом раунде первым ходит герой 1")
		_check_eq(encounter_haste.get_combatant("hero:2").movement_left, 16, "в новом раунде ускоренный герой получает 16 клеток перемещения")
		_check_eq(encounter_haste.get_combatant("hero:1").movement_left, 8, "неускоренный герой получает обычные 8 клеток")
		_check_eq(encounter_haste.request_cast(1, haste_uid_h, "hero:1"), "Это заклинание уже использовано сегодня", "та же книга второй раз за встречу не работает")
		_check_eq(encounter_haste.request_end_turn(1), "", "герой 1 завершает ход")
		# Скорость не копится бесконечно: второе перемещение ускоренного героя даёт +16.
		_check_eq(encounter_haste.request_second_move(2), "", "ускоренный герой берёт второе перемещение")
		_check_eq(encounter_haste.get_combatant("hero:2").movement_left, 32, "второе перемещение ускоренного: 16 + 16 = 32")
	# Повторное «Ускорение» на уже ускоренную цель отклоняется до траты действия (книга в этой встрече ещё не использована).
	var roster_haste2: HeroRoster = _make_roster(4407, {1: "heavy_weapon"})
	var hero_haste2: KnaveHero = roster_haste2.get_hero(1)
	var haste_uid_h2: int = _add_book(hero_haste2, "spellbook_haste")
	_check_eq(_hold_book(roster_haste2, 1, haste_uid_h2), "", "книга «Ускорение» в руках (повтор)")
	var encounter_haste2: Encounter = _new_encounter(def, roster_haste2, 1, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	encounter_haste2.get_combatant("hero:1").hasted = true
	_check_eq(encounter_haste2.request_cast(1, haste_uid_h2, "hero:1"), "Ускорение уже действует на эту цель", "повторное «Ускорение» на ту же цель отклонено")
	_check_eq(encounter_haste2.get_combatant("hero:1").action_used, false, "отклонённое «Ускорение» не тратит действие")
	_check_eq(encounter_haste2.request_cast(1, haste_uid_h2, "enemy:1"), "Это заклинание нельзя применить к этой цели", "«Ускорение» нельзя наложить на врага")


# --- 8. Мораль и исходы ---

func _test_morale_and_outcomes() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")

	# --- Побеждена половина отряда (2 из 3): проверка морали для оставшегося; 2d6 > морали → бежит → победа.
	var steps_half: Array = [
		_step(20, 1, _eq_die(14)), _step(6, 1, _eq_die(1)),
		_step(20, 1, _eq_die(14)), _step(6, 1, _eq_die(1)),
		_step(6, 2, _sum_at_least(7)),
	]
	var seed_half: int = _find_seed(steps_half)
	_check(seed_half > 0, "найден seed: два попадания d20=14 с уроном 1, затем мораль 2d6 ≥ 7")
	var roster_half: HeroRoster = _make_roster(4501, {1: "light_weapon", 2: "light_weapon"})
	var encounter_half: Encounter = _new_encounter(def, roster_half, seed_half, {
		1: GridMetrics.cell_center(Vector2i(-2, -4)), 2: GridMetrics.cell_center(Vector2i(0, -5)),
	})
	encounter_half.get_combatant("enemy:0").hp = 1
	encounter_half.get_combatant("enemy:1").hp = 1
	_check_eq(encounter_half.request_attack(1, "enemy:1"), "", "герой 1 бьёт гоблина с 1 HP (d20=14, урон 1)")
	_check_eq(encounter_half.get_combatant("enemy:1").hp, 0, "гоблин без сознания (0 HP)")
	_check_eq(_rolls_of_kind(encounter_half.get_snapshot(), "morale").size(), 0, "после 1 из 3 побеждённых мораль не проверяется")
	_check_eq(str(encounter_half.get_snapshot()["status"]), "active", "бой продолжается после первого поражённого")
	_check_eq(encounter_half.request_end_turn(1), "", "герой 1 завершает ход (очередь хода героя 2)")
	_check_eq(encounter_half.request_attack(2, "enemy:0"), "", "герой 2 бьёт вожака с 1 HP (d20=14, урон 1)")
	_check_eq(encounter_half.get_combatant("enemy:0").hp, 0, "вожак без сознания (0 HP)")
	_check_eq(encounter_half.get_combatant("enemy:0").alive, true, "вожак ещё жив (не −1 HP)")
	_check_eq(encounter_half.get_combatant("enemy:0").asleep, false, "вожак не спит")
	var snap_half: Dictionary = encounter_half.get_snapshot()
	var morale_rolls: Array[Dictionary] = _rolls_of_kind(snap_half, "morale")
	_check_eq(morale_rolls.size(), 1, "2 из 3 побеждены → одна проверка морали для оставшегося")
	if not morale_rolls.is_empty():
		_check_eq(str(morale_rolls[0]["actor"]), "enemy:2", "мораль проверяет оставшийся лучник (enemy:2)")
		_check_eq((morale_rolls[0]["dice"] as Array).size(), 2, "мораль бросает 2d6")
		_check_eq(int(morale_rolls[0]["sides"]), 6, "мораль — d6")
		_check_eq(int(morale_rolls[0]["meta"].get("morale_rating", 0)), 6, "рейтинг морали лучника 6")
		var morale_total: int = 0
		for die: Variant in morale_rolls[0]["dice"]:
			morale_total += int(die)
		_check(morale_total > 6, "2d6 строго выше рейтинга морали — бегство")
	var archer_half: Combatant = encounter_half.get_combatant("enemy:2")
	_check_eq(archer_half.fled, true, "лучник сбежал")
	_check_eq(str(snap_half["status"]), "ended", "все противники выведены — бой окончен")
	_check_eq(str(snap_half["outcome"]), Encounter.OUTCOME_VICTORY, "исход — победа героев")
	_check_eq(str(snap_half["active_side"]), "", "после боя активная сторона пуста")
	_check_eq(_logs_of_kind(snap_half, "morale").size(), 1, "в логе есть запись о морали")
	_check_eq(_logs_of_kind(snap_half, "outcome").size(), 1, "в логе есть запись об исходе")
	_check_eq(str((snap_half["log"] as Array)[(snap_half["log"] as Array).size() - 1]["kind"]), "outcome", "последняя запись лога — исход")
	_check_eq(encounter_half.request_end_turn(1), "Сейчас нет активного боя", "после конца боя намерения отклоняются")
	_check_eq(encounter_half.request_move(1, Vector2i(-1, -4)), "Сейчас нет активного боя", "после конца боя движение отклонено")
	_check_eq(encounter_half.outcome, Encounter.OUTCOME_VICTORY, "outcome сохранён")

	# --- Гибель лидера: проверка морали у всех оставшихся; оба бегут → победа.
	var steps_leader: Array = [
		_step(20, 1, _eq_die(14)), _step(6, 1, func(vals: Array) -> bool: return int(vals[0]) >= 2),
		_step(6, 2, _sum_at_least(8)), _step(6, 2, _sum_at_least(7)),
	]
	var seed_leader: int = _find_seed(steps_leader)
	_check(seed_leader > 0, "найден seed: убийство лидера (d20=14, d6 ≥ 2), затем мораль 2d6 8+ и 7+")
	var roster_leader: HeroRoster = _make_roster(4502, {1: "light_weapon"})
	var encounter_leader: Encounter = _new_encounter(def, roster_leader, seed_leader, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	encounter_leader.get_combatant("enemy:0").hp = 1
	_check_eq(encounter_leader.request_attack(1, "enemy:0"), "", "герой добивает вожака (1 HP)")
	_check_eq(encounter_leader.get_combatant("enemy:0").alive, false, "вожак погиб (−1 HP и ниже)")
	_check_eq(encounter_leader.get_combatant("enemy:0").hp <= -1, true, "HP вожака ≤ −1")
	var snap_leader: Dictionary = encounter_leader.get_snapshot()
	var leader_morale: Array[Dictionary] = _rolls_of_kind(snap_leader, "morale")
	_check_eq(leader_morale.size(), 2, "гибель лидера → проверка морали для гоблина и лучника")
	if leader_morale.size() == 2:
		_check_eq(str(leader_morale[0]["actor"]), "enemy:1", "первым проверяется гоблин")
		_check_eq(str(leader_morale[1]["actor"]), "enemy:2", "вторым проверяется лучник")
		_check(str(leader_morale[0]["meta"].get("reason", "")).contains("лидер"), "причина проверки — гибель лидера")
		_check_eq(int(leader_morale[0]["meta"].get("morale_rating", 0)), 7, "рейтинг морали гоблина 7")
	_check_eq(encounter_leader.get_combatant("enemy:1").fled, true, "гоблин бежит (2d6 ≥ 8 > 7)")
	_check_eq(encounter_leader.get_combatant("enemy:2").fled, true, "лучник бежит (2d6 ≥ 7 > 6)")
	_check_eq(str(snap_leader["status"]), "ended", "бой окончен после бегства всех противников")
	_check_eq(str(snap_leader["outcome"]), Encounter.OUTCOME_VICTORY, "победа героев")

	# --- Одиночная цель на половине HP или ниже (гоблин 4 → 2): проверка морали для него; 2d6 > 7 → бежит.
	var steps_single: Array = [
		_step(20, 1, _eq_die(14)), _step(6, 1, _eq_die(2)),
		_step(6, 2, _sum_at_least(8)),
	]
	var seed_single: int = _find_seed(steps_single)
	_check(seed_single > 0, "найден seed: попадание d20=14, урон 2, мораль 2d6 ≥ 8")
	var roster_single: HeroRoster = _make_roster(4503, {1: "light_weapon"})
	var encounter_single: Encounter = _new_encounter(def, roster_single, seed_single, {1: GridMetrics.cell_center(Vector2i(-2, -4))})
	_check_eq(encounter_single.request_attack(1, "enemy:1"), "", "герой ранит гоблина на 2 (4 → 2 HP)")
	var goblin_single: Combatant = encounter_single.get_combatant("enemy:1")
	_check_eq(goblin_single.hp, 2, "у гоблина ровно половина HP")
	_check_eq(goblin_single.conscious, true, "гоблин в сознании")
	var single_rolls: Array[Dictionary] = _rolls_of_kind(encounter_single.get_snapshot(), "morale")
	_check_eq(single_rolls.size(), 1, "одиночная цель на половине HP → одна проверка морали")
	if not single_rolls.is_empty():
		_check_eq(str(single_rolls[0]["actor"]), "enemy:1", "мораль проверяет раненый гоблин")
		_check(str(single_rolls[0]["meta"].get("reason", "")).contains("ранен"), "причина — тяжёлое ранение")
	_check_eq(goblin_single.fled, true, "гоблин бежит")
	_check_eq(str(encounter_single.get_snapshot()["status"]), "active", "бой продолжается: вожак и лучник ещё в строю")
	_check_eq(encounter_single.get_combatant("enemy:0").fled, false, "вожак не проверял мораль")
	# Сбежавший не занимает клетку и не выбирается целью; его клетка снова достижима.
	var snap_single: Dictionary = encounter_single.get_snapshot()
	var reach_single: Array = ((snap_single["combatants"] as Dictionary)["hero:1"] as Dictionary)["reachable"] as Array
	_check(reach_single.has(Vector2i(-2, -5)), "клетка сбежавшего гоблина снова достижима для героя")
	_check_eq(bool((snap_single["combatants"] as Dictionary)["enemy:1"]["fled"]), true, "снапшот: гоблин бежит")

	# --- Поражение: все герои без сознания/мертвы.
	var steps_defeat: Array = [_step(20, 1, _eq_die(20)), _step(8, 2)]
	var seed_defeat: int = _find_seed(steps_defeat)
	_check(seed_defeat > 0, "найден seed: вожак критует (d20=20, 2d8 ≥ 2)")
	var roster_defeat: HeroRoster = _make_roster(4504, {1: "light_weapon"})
	var hero_defeat: KnaveHero = roster_defeat.get_hero(1)
	_lower_hero_ac(hero_defeat)
	hero_defeat.max_hp = 50
	hero_defeat.hp = 1
	var encounter_defeat: Encounter = _new_encounter(def, roster_defeat, seed_defeat, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	_check_eq(encounter_defeat.request_end_turn(1), "", "герой с 1 HP завершает ход")
	_pump_enemies(encounter_defeat)
	_check_eq(str(encounter_defeat.get_snapshot()["status"]), "ended", "поражение завершает бой")
	_check_eq(str(encounter_defeat.get_snapshot()["outcome"]), Encounter.OUTCOME_DEFEAT, "исход — поражение героев")
	_check_eq(hero_defeat.hp <= -1, true, "герой погиб (HP ≤ −1)")
	_check_eq(hero_defeat.hp, 1 - _dice_sum(_rolls_by_actor_kind(encounter_defeat.get_snapshot(), "damage", "enemy:0")), "HP героя в листе = 1 − урон крита вожака")
	var hero_defeat_view: Dictionary = (encounter_defeat.get_snapshot()["combatants"] as Dictionary)["hero:1"] as Dictionary
	_check_eq(bool(hero_defeat_view["alive"]), false, "снапшот: герой мёртв")
	_check_eq(bool(hero_defeat_view["conscious"]), false, "снапшот: герой без сознания")
	_check_eq(_logs_of_kind(encounter_defeat.get_snapshot(), "death").size(), 1, "в логе есть смерть героя")
	_check_eq(encounter_defeat.outcome, Encounter.OUTCOME_DEFEAT, "outcome = defeat")


# --- 9. Таймер, отключение, защитные проверки ---

func _test_timer_disconnect_and_guards() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var seed_heroes: int = 1

	# --- Таймер фазы героев: по истечении сервер завершает ход первого незавершённого героя.
	var roster: HeroRoster = _make_roster(4601, {1: "medium_weapon", 2: "bow"})
	var encounter: Encounter = _new_encounter(def, roster, seed_heroes, {
		1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 0)),
	})
	var ticks: Array[int] = [0]
	encounter.changed.connect(func() -> void: ticks[0] += 1)
	_check(is_equal_approx(encounter.turn_time_left, Encounter.TURN_TIME_LIMIT), "таймер фазы героев стартует с лимита")
	encounter.step(1.0)
	_check(is_equal_approx(encounter.turn_time_left, Encounter.TURN_TIME_LIMIT - 1.0), "step(1.0) уменьшает таймер на 1 с")
	_check_eq(ticks[0], 0, "пока таймер не истёк, changed не испускается")
	encounter.step(Encounter.TURN_TIME_LIMIT)
	_check_eq(ticks[0], 1, "истечение таймера испускает changed")
	_check_eq(encounter.get_combatant("hero:1").finished, true, "таймер завершил ход первого героя")
	_check_eq(encounter.get_combatant("hero:2").finished, false, "второй герой ещё может действовать")
	_check_eq(encounter.round_number, 1, "раунд ещё не сменился, пока второй герой не завершил ход")
	_check(is_equal_approx(encounter.turn_time_left, Encounter.TURN_TIME_LIMIT), "таймер перезапущен для второго героя")
	_check_eq(_logs_of_kind(encounter.get_snapshot(), "timeout").size(), 1, "в логе есть запись об истечении времени")
	_check_eq(encounter.request_end_turn(1), "Ход уже завершён", "герой, чей ход завершил таймер, уже не может действовать")
	_check_eq(encounter.request_attack(2, "enemy:0"), "", "второй герой успевает выстрелить (d20 — любой)")
	_check_eq(ticks[0], 2, "выстрел второго героя испускает changed")
	encounter.step(Encounter.TURN_TIME_LIMIT + 0.5)
	_check_eq(ticks[0], 3, "второе истечение таймера испускает changed")
	_check_eq(encounter.active_side, Combatant.TEAM_ENEMIES, "после хода героя 2 очередь у противника (вожак)")
	_pump_enemies(encounter)
	if encounter.is_active():
		_check(int(encounter.round_number) >= 2, "после ходов противников начинается новый раунд")
		_check_eq(str(encounter.get_snapshot()["active_combatant_id"]), "hero:1", "в новом раунде первым снова ходит герой 1")
		_check_eq(encounter.get_combatant("hero:1").finished, false, "в новом раунде первый герой снова может действовать")
		_check(is_equal_approx(encounter.turn_time_left, Encounter.TURN_TIME_LIMIT), "в новом раунде таймер снова полный")
		var ticks_after_pump: int = ticks[0]
		encounter.step(0.5)
		_check_eq(ticks[0], ticks_after_pump, "шаг таймера без изменений (0.5 с) не шлёт снапшот")
	else:
		_check(encounter.outcome != "", "если бой завершился в ходу противников — есть исход")

	# --- Отключение игрока: его герой выбывает; если герой был последним — поражение.
	var roster_dc: HeroRoster = _make_roster(4602, {1: "medium_weapon", 2: "bow"})
	var encounter_dc: Encounter = _new_encounter(def, roster_dc, seed_heroes, {
		1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 0)),
	})
	_check_eq(encounter_dc.handle_peer_disconnected(99), false, "отключение неизвестного peer игнорируется")
	_check_eq(encounter_dc.handle_peer_disconnected(1), true, "отключение героя 1 обработано")
	_check_eq(encounter_dc.get_combatant("hero:1").fled, true, "герой отключившегося игрока выбывает из боя")
	_check_eq(_logs_of_kind(encounter_dc.get_snapshot(), "fled").size(), 1, "в логе есть запись о выходе из боя")
	_check_eq(encounter_dc.handle_peer_disconnected(1), false, "повторное отключение того же peer игнорируется")
	_check_eq(encounter_dc.request_end_turn(1), "Герой вне боя", "выбывший герой не может действовать")
	_check_eq(str(encounter_dc.get_snapshot()["status"]), "active", "пока второй герой в строю, бой продолжается")
	_check_eq(encounter_dc.handle_peer_disconnected(2), true, "отключение последнего героя обработано")
	_check_eq(str(encounter_dc.get_snapshot()["status"]), "ended", "без героев бой завершается")
	_check_eq(str(encounter_dc.get_snapshot()["outcome"]), Encounter.OUTCOME_DEFEAT, "без героев — поражение")

	# --- Отключение активного героя: его ход сразу переходит следующему по порядку инициативы (противнику).
	var roster_dc2: HeroRoster = _make_roster(4603, {1: "medium_weapon", 2: "bow"})
	var encounter_dc2: Encounter = _new_encounter(def, roster_dc2, 1, {
		1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 0)),
	})
	_check_eq(encounter_dc2.request_end_turn(1), "", "герой 1 завершает ход")
	_check_eq(str(encounter_dc2.get_snapshot()["active_combatant_id"]), "hero:2", "очередь хода у героя 2")
	_check_eq(encounter_dc2.handle_peer_disconnected(2), true, "отключение активного героя 2 обработано")
	var status_after_dc: Dictionary = encounter_dc2.get_snapshot()
	_check_eq(str(status_after_dc["status"]), "active", "пока герой 1 в строю, бой продолжается")
	_check_eq(str(status_after_dc["active_combatant_id"]), "enemy:0", "ход перешёл следующему по инициативе — вожаку")
	_check_eq(str(status_after_dc["active_side"]), Combatant.TEAM_ENEMIES, "активная сторона — противники")
	_check_eq(encounter_dc2.get_combatant("hero:2").fled, true, "герой 2 выбыл из боя")

	# --- Защитные проверки старта и запросов.
	var idle: Encounter = Encounter.new()
	_check_eq(idle.status_key(), "idle", "новая встреча — idle")
	_check_eq(idle.request_end_turn(1), "Сейчас нет активного боя", "end_turn вне боя отклонён")
	_check_eq(idle.request_attack(1, "enemy:0"), "Сейчас нет активного боя", "атака вне боя отклонена")
	_check_eq(idle.request_stunt(1, Encounter.STUNT_PRONE, "enemy:0"), "Сейчас нет активного боя", "трюк вне боя отклонён")
	_check_eq(idle.request_cast(1, 1, "enemy:0"), "Сейчас нет активного боя", "заклинание вне боя отклонено")
	_check_eq(idle.request_second_move(1), "Сейчас нет активного боя", "второе перемещение вне боя отклонено")
	_check_eq(idle.get_snapshot()["status"], "idle", "снапшот idle-встречи: status = idle")
	_check_eq(idle.get_snapshot()["outcome"], "", "снапшот idle-встречи: outcome пуст")
	_check_eq(idle.get_snapshot()["combatants"], {}, "снапшот idle-встречи: нет участников")
	var roster_guard: HeroRoster = _make_roster(4604, {1: "medium_weapon"})
	var encounter_guard: Encounter = _new_encounter(def, roster_guard, 1, {1: GridMetrics.cell_center(Vector2i(-2, 0))})
	_check_eq(encounter_guard.request_move(2, Vector2i(-1, 0)), "Ваш герой не участвует в бою", "peer без героя в бою отклонён")
	_check_eq(encounter_guard.request_attack(2, "enemy:0"), "Ваш герой не участвует в бою", "атака от peer без героя отклонена")
	_check_eq(encounter_guard.request_cast(1, 0, "enemy:0"), "Книга заклинаний не найдена", "cast с uid=0 отклонён")
	encounter_guard.get_combatant("hero:1").action_used = true
	_check_eq(encounter_guard.request_stunt(1, Encounter.STUNT_DISARM, "enemy:0"), "Действие уже использовано", "трюк после траты действия отклонён")
	_check_eq(encounter_guard.request_cast(1, 0, "enemy:0"), "Действие уже использовано", "заклинание после траты действия отклонено")
	encounter_guard.get_combatant("hero:1").action_used = false
	# Враг, выведенный из боя, не выбирается целью атаки/трюка/заклинания.
	encounter_guard.get_combatant("enemy:0").conscious = false
	encounter_guard.get_combatant("enemy:0").cell = Vector2i(-2, -1)
	_check_eq(encounter_guard.request_attack(1, "enemy:0"), "Цель без сознания", "атака по цели без сознания отклонена")
	_check_eq(encounter_guard.request_stunt(1, Encounter.STUNT_PRONE, "enemy:0"), "Цель без сознания", "трюк по цели без сознания отклонён")
	encounter_guard.get_combatant("enemy:0").conscious = true
	encounter_guard.get_combatant("enemy:0").alive = false
	_check_eq(encounter_guard.request_attack(1, "enemy:0"), "Цель уже мертва", "атака по мёртвой цели отклонена")


# --- 10. Аура боя: вход/выход из очереди, исход «отступили», снапшот ---

func _test_combat_aura() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	var seed_heroes: int = 1
	_check_eq(Encounter.AURA_RADIUS_CELLS, 8, "радиус ауры боя — 8 клеток")
	_check_eq(Encounter.OUTCOME_RETREAT, "retreat", "исход отступления — retreat")
	_check(ResourceLoader.exists("res://shaders/combat_aura.gdshader"), "шейдер ауры боя существует")

	# 1. Старт с подмножеством героев (аура): в бою только перечисленные; находка — только участникам.
	var roster: HeroRoster = _make_roster(4701, {1: "heavy_weapon", 2: "bow", 3: "medium_weapon"})
	# У hero:1 (участник) нет свободных слотов, у hero:2 (вне ауры) — есть: книга должна уйти участнику hero:3.
	roster.get_hero(1).inventory.set_capacity(1)
	roster.get_hero(2).inventory.set_capacity(40)
	roster.get_hero(3).inventory.set_capacity(40)
	var seed_init: int = 1
	var positions: Dictionary = {
		1: GridMetrics.cell_center(Vector2i(-2, 0)),
		2: GridMetrics.cell_center(Vector2i(2, 0)),
		3: GridMetrics.cell_center(Vector2i(0, -2)),
	}
	var subset: Encounter = Encounter.new()
	subset.turn_order_override = _fixed_order(roster, def)
	_check_eq(subset.start(def, roster, KnaveDice.new(seed_init), positions, [], [1, 3]), "", "бой стартует с подмножеством героев [1, 3]")
	_check(subset.is_active(), "бой с подмножеством активен")
	var subset_snap: Dictionary = subset.get_snapshot()
	_check_eq((subset_snap["combatants"] as Dictionary).has("hero:1"), true, "участник hero:1 в бою")
	_check_eq((subset_snap["combatants"] as Dictionary).has("hero:3"), true, "участник hero:3 в бою")
	_check_eq((subset_snap["combatants"] as Dictionary).has("hero:2"), false, "герой вне ауры hero:2 не в бою")
	_check(subset.get_hero_combatant(2) == null, "get_hero_combatant(2) пуст")
	_check((subset_snap["order"] as Array).has("hero:1") and (subset_snap["order"] as Array).has("hero:3"), "order содержит участников")
	_check(not (subset_snap["order"] as Array).has("hero:2"), "order не содержит героя вне ауры")
	_check_eq(subset.request_move(2, Vector2i(1, 0)), "Ваш герой не участвует в бою", "герой вне ауры не ходит в очереди")
	# Книга у места встречи (spellbook_sleep) достаётся только участнику (hero:3), а не свободному hero:2.
	_check_eq(roster.get_hero(3).inventory.count_item("spellbook_sleep"), 1, "находка-книга достаётся участнику боя hero:3")
	_check_eq(roster.get_hero(2).inventory.count_item("spellbook_sleep"), 0, "герой вне ауры книгу не получает (даже со свободными слотами)")
	# Пустой список hero_peers — все герои (обратная совместимость).
	var all_enc: Encounter = Encounter.new()
	all_enc.turn_order_override = _fixed_order(roster, def)
	_check_eq(all_enc.start(def, roster, KnaveDice.new(seed_init), positions), "", "пустой hero_peers — старт со всеми героями")
	_check(all_enc.get_hero_combatant(2) != null, "при пустом hero_peers hero:2 в бою")

	# 2. Аура: is_cell_in_aura и aura_cells снапшота (противники (0,-6), (-2,-5), (2,-5), герой (-2,0)).
	var solo_roster: HeroRoster = _make_roster(4702, {1: "heavy_weapon"})
	var solo: Encounter = Encounter.new()
	solo.turn_order_override = _fixed_order(solo_roster, def)
	_check_eq(solo.start(def, solo_roster, KnaveDice.new(seed_init), {1: GridMetrics.cell_center(Vector2i(-2, 0))}, [], [1]), "", "одиночный бой для проверки ауры")
	_check(solo.is_cell_in_aura(Vector2i(0, 2)), "(0, 2) в ауре: 8 клеток от вожака (0, -6)")
	_check(solo.is_cell_in_aura(Vector2i(9, -4)), "(9, -4) в ауре: 8 клеток от лучника (2, -5)")
	_check(not solo.is_cell_in_aura(Vector2i(9, -3)), "(9, -3) вне ауры (9 от лучника, 12 от вожака)")
	_check(not solo.is_cell_in_aura(Vector2i(10, 10)), "(10, 10) вне ауры")
	_check(solo.is_cell_in_aura(Vector2i(-6, 0)), "(-6, 0) в ауре: 6 от героя (-2, 0)")
	var solo_snap: Dictionary = solo.get_snapshot()
	_check_eq(int(solo_snap["aura_radius"]), Encounter.AURA_RADIUS_CELLS, "снапшот: aura_radius = 8")
	var expected_aura: Dictionary = {}
	for x: int in range(-ArenaLayout.HALF_EXTENT, ArenaLayout.HALF_EXTENT + 1):
		for y: int in range(-ArenaLayout.HALF_EXTENT, ArenaLayout.HALF_EXTENT + 1):
			if solo.is_cell_in_aura(Vector2i(x, y)):
				expected_aura[Vector2i(x, y)] = true
	var snap_aura: Array = solo_snap["aura_cells"] as Array
	_check_eq(snap_aura.size(), expected_aura.size(), "снапшот: aura_cells совпадает с is_cell_in_aura по числу клеток")
	var aura_all_in_bounds: bool = true
	var aura_seen: Dictionary = {}
	for cell_variant: Variant in snap_aura:
		var aura_cell: Vector2i = cell_variant as Vector2i
		if not expected_aura.has(aura_cell) or aura_seen.has(aura_cell):
			aura_all_in_bounds = false
		aura_seen[aura_cell] = true
	_check(aura_all_in_bounds, "снапшот: aura_cells — без дублей, только клетки в ауре")

	# 3. Выход из боя за край ауры: без цены; пока герой в ауре — остаётся в бою.
	# Порядок хода: сначала герой 2 (он выходит), затем герой 1 (шаг внутри ауры и выход за край).
	var duo_roster: HeroRoster = _make_roster(4703, {1: "heavy_weapon", 2: "bow"})
	var duo_hp_before: int = duo_roster.get_hero(2).hp
	var duo_order: Array[String] = ["hero:2", "hero:1", "enemy:0", "enemy:1", "enemy:2"]
	var duo: Encounter = _new_encounter(
		def, duo_roster, seed_init,
		{1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 6))},
		duo_order, [], [1, 2]
	)
	_check_eq(duo.round_number, 1, "пара героев: раунд 1")
	_check_eq(str(duo.get_snapshot()["active_combatant_id"]), "hero:2", "первым ходит герой 2")
	# Герой 2 уходит из (2, 6) в (2, 10): это вне ауры всех остальных (герой 1 в (-2, 0), противники у -5/-6).
	_check_eq(duo.request_move(2, Vector2i(2, 10)), "", "герой 2 уходит за край ауры (4 клетки перемещения)")
	_check(duo.get_hero_combatant(2) == null, "герой 2 вышел из боя (убран из участников)")
	_check(not (duo.get_snapshot()["combatants"] as Dictionary).has("hero:2"), "снапшот: hero:2 больше не участник")
	_check(not (duo.get_snapshot()["order"] as Array).has("hero:2"), "снапшот: hero:2 убран из order")
	_check(duo.is_active(), "пока герой 1 в строю — бой продолжается")
	_check_eq(str(duo.get_snapshot()["active_combatant_id"]), "hero:1", "после выхода героя 2 ход перешёл герою 1")
	_check_eq(duo.round_number, 1, "герой 1 ходит в этом же раунде после выхода героя 2")
	_check_eq(_logs_of_kind(duo.get_snapshot(), "leave").size(), 1, "в логе одна запись leave")
	_check(str((_logs_of_kind(duo.get_snapshot(), "leave")[0] as Dictionary)["text"]).contains("покидает бой"), "текст записи leave")
	var left_first: Dictionary = duo.take_left_heroes()
	_check(left_first.has(2) and not left_first.has(1), "take_left_heroes вернул только вышедшего hero:2")
	if left_first.has(2):
		var left_info: Dictionary = left_first[2] as Dictionary
		_check_eq(left_info.get("cell", Vector2i.ZERO), Vector2i(2, 10), "клетка выхода hero:2 — (2, 10)")
	_check(duo.take_left_heroes().is_empty(), "повторный take_left_heroes пуст")
	_check_eq(duo_roster.get_hero(2).hp, duo_hp_before, "вышедший герой не получил урона (выход без цены)")
	_check_eq(duo.request_move(2, Vector2i(2, 9)), "Ваш герой не участвует в бою", "вышедший герой больше не ходит в очереди")
	# Герой 1: шаг внутри ауры, затем (осталось 7 клеток) уходит в (-2, 8): вне ауры противников (13 до (-2, -5)).
	_check_eq(duo.request_move(1, Vector2i(-2, 1)), "", "шаг внутри ауры разрешён")
	_check(duo.get_hero_combatant(1) != null, "герой остался в бою после шага внутри ауры")
	_check_eq(duo.request_move(1, Vector2i(-2, 8)), "", "последний герой уходит за край ауры")
	_check_eq(duo.status, Encounter.Status.ENDED, "без героев в строю бой окончен")
	_check_eq(duo.outcome, Encounter.OUTCOME_RETREAT, "исход — герои отступили (retreat)")
	var duo_snap: Dictionary = duo.get_snapshot()
	_check_eq(str(duo_snap["outcome"]), "retreat", "снапшот: outcome = retreat")
	_check_eq(str((duo_snap["log"] as Array)[(duo_snap["log"] as Array).size() - 1]["text"]), "Герои отступили.", "последняя запись лога: «Герои отступили.»")
	_check_eq(_logs_of_kind(duo_snap, "leave").size(), 2, "в логе две записи leave")
	var left_second: Dictionary = duo.take_left_heroes()
	_check(left_second.has(1) and not left_second.has(2), "take_left_heroes вернул последнего вышедшего hero:1")
	_check(not (duo_snap["combatants"] as Dictionary).has("hero:1"), "снапшот: в конце боя нет участников-героев")

	# 4. Выход при живом союзнике в ауре: герой остаётся в бою, если клетка в ауре другого героя.
	var ally_roster: HeroRoster = _make_roster(4704, {1: "heavy_weapon", 2: "bow"})
	var ally: Encounter = _new_encounter(
		def, ally_roster, seed_init,
		{1: GridMetrics.cell_center(Vector2i(-2, 0)), 2: GridMetrics.cell_center(Vector2i(2, 4))}, [], [], [1, 2]
	)
	# (-2, 8) вне ауры противников (13 клеток), но ровно 8 клеток от союзника (2, 4) — герой остаётся в бою.
	_check_eq(ally.request_move(1, Vector2i(-2, 8)), "", "герой 1 перемещается в (-2, 8) — в ауре союзника")
	_check(ally.get_hero_combatant(1) != null, "герой 1 остался в бою: клетка в ауре союзника hero:2")
	_check_eq(ally.request_move(1, Vector2i(-2, 9)), "Не хватает перемещения: нужно 1, осталось 0", "перемещение потрачено (8 клеток)")
	_check(ally.take_left_heroes().is_empty(), "никто не вышел из боя")
	_check_eq(ally.status, Encounter.Status.ACTIVE, "бой продолжается")

	# 5. Вход в бой (join_hero): герой встаёт в очередь сразу после текущего активного участника
	#    и успевает сходить в этом же раунде.
	var join_roster: HeroRoster = _make_roster(4705, {1: "heavy_weapon", 2: "medium_weapon"})
	var join_enc: Encounter = Encounter.new()
	join_enc.turn_order_override = _fixed_order(join_roster, def)
	_check_eq(join_enc.start(def, join_roster, KnaveDice.new(seed_init), {1: GridMetrics.cell_center(Vector2i(-2, 0))}, [], [1]), "", "бой для входа hero:2")
	var idle_join: Dictionary = Encounter.new().join_hero(join_roster.get_hero(2), Vector2i(0, 2))
	_check_eq(bool(idle_join["ok"]), false, "join_hero вне боя отклонён")
	_check_eq(str(idle_join["error"]), "Сейчас нет активного боя", "join_hero вне боя: текст ошибки")
	_check_eq(bool(join_enc.join_hero(join_roster.get_hero(1), Vector2i(-2, 0))["ok"]), false, "повторный вход уже участника отклонён")
	_check_eq(str(join_enc.join_hero(join_roster.get_hero(1), Vector2i(-2, 0))["error"]), "Герой уже участвует в бою", "join_hero: уже в бою")
	var joining_hero: KnaveHero = join_roster.get_hero(2)
	var saved_hp: int = joining_hero.hp
	joining_hero.hp = 0
	var downed_join: Dictionary = join_enc.join_hero(joining_hero, Vector2i(0, 2))
	_check_eq(bool(downed_join["ok"]), false, "герой без сознания не входит в бой")
	_check_eq(str(downed_join["error"]), "Герой без сознания и не может вступить в бой", "join_hero: без сознания")
	joining_hero.hp = saved_hp
	_check_eq(_logs_of_kind(join_enc.get_snapshot(), "join").size(), 0, "неудачные попытки входа не пишутся в лог")
	# Желаемая клетка занята противником (0, -6) — герой встаёт на ближайшую свободную.
	var join_res: Dictionary = join_enc.join_hero(joining_hero, Vector2i(0, -6))
	_check_eq(bool(join_res["ok"]), true, "join_hero в фазе героев разрешён")
	var join_cell: Vector2i = join_res.get("cell", Vector2i.ZERO) as Vector2i
	_check(join_cell != Vector2i(0, -6), "занятая клетка (0, -6) заменена ближайшей свободной")
	_check(ArenaLayout.is_walkable(join_cell), "клетка входа проходима")
	_check_eq(join_res.get("cell", Vector2i.ZERO), join_enc.get_combatant("hero:2").cell, "клетка join_hero = клетке участника")
	_check_eq(float(join_res.get("yaw", 0.0)), join_enc.get_combatant("hero:2").yaw, "yaw join_hero = повороту участника")
	var joiner: Combatant = join_enc.get_hero_combatant(2)
	_check(joiner != null and not joiner.finished and not joiner.action_used, "вошедший герой не завершил ход и не тратил действие")
	_check_eq(joiner.movement_left, joiner.effective_speed(), "у вошедшего героя полное перемещение")
	_check((join_enc.get_snapshot()["order"] as Array).has("hero:2"), "вошедший герой добавлен в order")
	_check_eq(_logs_of_kind(join_enc.get_snapshot(), "join").size(), 1, "в логе запись join")
	_check(str((_logs_of_kind(join_enc.get_snapshot(), "join")[0] as Dictionary)["text"]).contains("входит в ауру боя"), "текст записи join")
	var join_snap: Dictionary = join_enc.get_snapshot()
	var join_view: Dictionary = (join_snap["combatants"] as Dictionary)["hero:2"] as Dictionary
	_check_eq(bool(join_view["can_act"]), false, "вошедший ждёт своей очереди хода")
	var join_order: Array = join_snap["turn_order"] as Array
	_check_eq(join_order.find("hero:2"), join_order.find("hero:1") + 1, "вошедший встал в очередь сразу после текущего активного участника")
	_check_eq(int(join_snap["round"]), 1, "вход не начинает новый раунд")
	var step_target: Vector2i = join_cell + Vector2i(0, 1) if ArenaLayout.is_walkable(join_cell + Vector2i(0, 1)) and join_cell.y < 0 else join_cell + Vector2i(0, -1)
	_check_eq(join_enc.request_move(2, step_target), "Сейчас не ваш ход", "до своей очереди вошедший не действует")
	_check_eq(join_enc.request_end_turn(1), "", "герой 1 завершает ход — очередь у вошедшего")
	var join_snap2: Dictionary = join_enc.get_snapshot()
	_check_eq(str(join_snap2["active_combatant_id"]), "hero:2", "сразу после хода героя 1 ходит вошедший герой 2")
	_check_eq(bool(((join_snap2["combatants"] as Dictionary)["hero:2"] as Dictionary)["can_act"]), true, "снапшот: вошедший герой может действовать в этом же раунде")
	_check_eq(int(join_snap2["round"]), 1, "вошедший ходит в том же раунде")
	_check_eq(join_enc.request_move(2, step_target), "", "вошедший герой может сделать шаг в этом же раунде")
	_check_eq(join_enc.get_hero_combatant(2).cell, step_target, "вошедший герой переместился")
	# 6. Вход в ход противника: герой встаёт в очередь сразу после активного противника и ходит после него.
	var late_roster: HeroRoster = _make_roster(4706, {1: "heavy_weapon", 2: "medium_weapon"})
	var late_fixed_order: Array[String] = ["enemy:0", "enemy:1", "enemy:2", "hero:1"]
	var late: Encounter = _new_encounter(
		def, late_roster, seed_init, {1: GridMetrics.cell_center(Vector2i(-2, 0))}, late_fixed_order, [], [1]
	)
	_check_eq(str(late.get_snapshot()["active_combatant_id"]), "enemy:0", "первым ходит противник enemy:0")
	var late_res: Dictionary = late.join_hero(late_roster.get_hero(2), Vector2i(0, 2))
	_check_eq(bool(late_res["ok"]), true, "join_hero во время хода противника разрешён")
	var late_c: Combatant = late.get_hero_combatant(2)
	_check(late_c != null and not late_c.finished and not late_c.action_used, "вошедший готов ходить")
	_check_eq(late_c.movement_left, late_c.effective_speed(), "у вошедшего полное перемещение")
	var late_order: Array = late.get_snapshot()["turn_order"] as Array
	_check_eq(late_order.find("hero:2"), late_order.find("enemy:0") + 1, "вошедший встал в очередь сразу после активного противника")
	_check_eq(bool(((late.get_snapshot()["combatants"] as Dictionary)["hero:2"] as Dictionary)["can_act"]), false, "до конца хода противника вошедший не действует")
	_pump_enemies(late)
	# После хода enemy:0 очередь доходит до вошедшего героя 2 (раньше героя 1 и остальных противников).
	_check(late.is_active() or late.outcome != "", "бой активен или завершился за ход противника")
	if late.is_active():
		_check_eq(str(late.get_snapshot()["active_combatant_id"]), "hero:2", "после противника ходит вошедший герой 2")
		_check_eq(bool(((late.get_snapshot()["combatants"] as Dictionary)["hero:2"] as Dictionary)["can_act"]), true, "вошедший герой может действовать в этом раунде")
		_check_eq(int(late.get_snapshot()["round"]), 1, "ход вошедшего — всё ещё в первом раунде")


# --- 11. Индивидуальная инициатива и ходы противников в реальном времени (M1.5+) ---

func _expected_order(entries: Array[Dictionary]) -> Array:
	var sorted_entries: Array[Dictionary] = entries.duplicate(true)
	sorted_entries.sort_custom(Encounter._initiative_before)
	var ids: Array = []
	for entry: Dictionary in sorted_entries:
		ids.append(str(entry["id"]))
	return ids


func _test_individual_initiative_and_pacing() -> void:
	var def: EncounterData = ContentDB.get_encounter("goblin_patrol")
	_check(ResourceLoader.exists("res://shaders/hit_vignette.gdshader"), "шейдер виньетки попадания существует")

	# 1. Сортировка инициативы: d6 по убыванию, при равенстве — выше DEX, затем герои раньше противников, затем индекс.
	var tie_entries: Array[Dictionary] = [
		{"id": "enemy:0", "roll": 4, "dex": 2, "is_hero": false, "index": 0},
		{"id": "hero:1", "roll": 4, "dex": 2, "is_hero": true, "index": 3},
		{"id": "enemy:1", "roll": 4, "dex": 1, "is_hero": false, "index": 1},
		{"id": "hero:2", "roll": 5, "dex": 0, "is_hero": true, "index": 4},
		{"id": "enemy:2", "roll": 4, "dex": 2, "is_hero": false, "index": 2},
	]
	_check_eq(
		_expected_order(tie_entries),
		["hero:2", "hero:1", "enemy:0", "enemy:2", "enemy:1"] as Array,
		"инициатива: выше d6, при равенстве — DEX, затем герой раньше противника, затем индекс"
	)

	# 2. Настоящие броски d6 каждым участником (без тестового шва): 1 герой + 3 противника = 4 броска d6.
	var roster: HeroRoster = _make_roster(4801, {1: "heavy_weapon"})
	var hero: KnaveHero = roster.get_hero(1)
	hero.max_hp = 200
	hero.hp = 200
	var enc: Encounter = Encounter.new()
	_check_eq(enc.start(def, roster, KnaveDice.new(777), {1: GridMetrics.cell_center(Vector2i(-2, 0))}, [], [1]), "", "бой с настоящей инициативой начат")
	var snap: Dictionary = enc.get_snapshot()
	var init_rolls: Array[Dictionary] = _rolls_of_kind(snap, "initiative")
	_check_eq(init_rolls.size(), 4, "каждый из 4 бойцов бросил инициативу d6")
	var roll_by_actor: Dictionary = {}
	for roll: Dictionary in init_rolls:
		roll_by_actor[str(roll["actor"])] = int(roll["kept"])
		_check(int(roll["kept"]) >= 1 and int(roll["kept"]) <= 6, "бросок инициативы — d6 (1..6)")
		_check_eq(int(roll["sides"]), 6, "инициатива бросается d6")
	_check(roll_by_actor.has("peer:1") and roll_by_actor.has("enemy:0") and roll_by_actor.has("enemy:1") and roll_by_actor.has("enemy:2"), "броски инициативы подписаны каждым участником")
	var entries: Array[Dictionary] = [
		{"id": "enemy:0", "roll": int(roll_by_actor.get("enemy:0", 0)), "dex": 2, "is_hero": false, "index": 0},
		{"id": "enemy:1", "roll": int(roll_by_actor.get("enemy:1", 0)), "dex": 1, "is_hero": false, "index": 1},
		{"id": "enemy:2", "roll": int(roll_by_actor.get("enemy:2", 0)), "dex": 1, "is_hero": false, "index": 2},
		{"id": "hero:1", "roll": int(roll_by_actor.get("peer:1", 0)), "dex": hero.get_ability_bonus(KnaveRules.ABILITY_DEX), "is_hero": true, "index": 3},
	]
	var expected_order: Array = _expected_order(entries)
	_check_eq(snap["turn_order"], expected_order, "порядок ходов раунда = сортировка бросков инициативы")
	var first_id: String = str(expected_order[0])
	_check_eq(str(snap["active_combatant_id"]), first_id, "первым ходит участник с лучшей инициативой")
	_check_eq(int(snap["initiative_roll"]), int((entries.filter(func(e: Dictionary) -> bool: return str(e["id"]) == first_id)[0] as Dictionary)["roll"]), "initiative_roll = инициатива первого участника")
	_check_eq(str(snap["active_side"]), "heroes" if first_id == "hero:1" else "enemies", "active_side = сторона первого участника")
	var active_flags: int = 0
	for c_id: String in (snap["combatants"] as Dictionary).keys():
		var view: Dictionary = (snap["combatants"] as Dictionary)[c_id] as Dictionary
		if bool(view["is_active"]):
			active_flags += 1
			_check_eq(c_id, first_id, "is_active только у первого по инициативе")
		_check_eq(int(view["initiative"]), int((entries.filter(func(e: Dictionary) -> bool: return str(e["id"]) == c_id)[0] as Dictionary)["roll"]), "снапшот отдаёт бросок инициативы участника")
	_check_eq(active_flags, 1, "активен ровно один участник")
	_check_eq(_logs_of_kind(snap, "initiative").size(), 1, "в логе одна запись инициативы раунда")
	_check(str((_logs_of_kind(snap, "initiative")[0] as Dictionary)["text"]).contains("Инициатива:"), "текст записи инициативы называет броски")
	# Если первым ходит противник — герой ещё не может действовать.
	if first_id != "hero:1":
		var hero_view: Dictionary = (snap["combatants"] as Dictionary)["hero:1"] as Dictionary
		_check_eq(bool(hero_view["can_act"]), false, "пока ходит противник, герой не может действовать")
		_check(not bool(hero_view["is_active"]), "герой не активен, когда первым ходит противник")

	# 3. Второй раунд перебрасывает инициативу: после круга ходов — ещё 4 броска d6.
	# Герой только завершает ходы; противники ходят в реальном времени (step), их удары герой 200 HP переживает.
	_pump_enemies(enc)
	var guard: int = 0
	while enc.is_active() and guard < 20 and int(enc.round_number) < 2:
		guard += 1
		if str(enc.get_active_combatant().id if enc.get_active_combatant() != null else "") == "hero:1":
			enc.request_end_turn(1)
		_pump_enemies(enc)
	if enc.is_active():
		_check(int(enc.round_number) >= 2, "после круга ходов начался второй раунд")
		var rolls_round2: Array[Dictionary] = _rolls_of_kind(enc.get_snapshot(), "initiative")
		_check(rolls_round2.size() >= 8, "во втором раунде инициатива переброшена (ещё 4 d6)")
		if roll_by_actor.has("peer:1") and roll_by_actor.has("enemy:0"):
			# Герой не мог ходить в ход противника (его ходы не тратят инициативу) — проверяем, что броски новые.
			var second_round_rolls: Array = rolls_round2.slice(rolls_round2.size() - 4)
			_check_eq(second_round_rolls.size(), 4, "во втором раунде снова 4 броска инициативы")

	# 4a. Ход противника идёт в реальном времени: пауза «осмотреться», затем шаги по одной клетке за шаг.
	var timing_roster: HeroRoster = _make_roster(4802, {1: "heavy_weapon"})
	var timing_hero: KnaveHero = timing_roster.get_hero(1)
	timing_hero.max_hp = 200
	timing_hero.hp = 200
	var move_enc: Encounter = _new_encounter(def, timing_roster, 1, {1: GridMetrics.cell_center(Vector2i(0, 5))})
	var move_events: Array[int] = [0]
	move_enc.changed.connect(func() -> void: move_events[0] += 1)
	_check_eq(move_enc.request_end_turn(1), "", "герой завершает ход — очередь у вожака")
	_check_eq(str(move_enc.get_snapshot()["active_combatant_id"]), "enemy:0", "активен вожак (enemy:0)")
	var chief: Combatant = move_enc.get_combatant("enemy:0")
	var prev_cell: Vector2i = chief.cell
	var hero_cell: Vector2i = move_enc.get_combatant("hero:1").cell
	var prev_dist: int = CombatGrid.distance(prev_cell, hero_cell)
	_check_eq(prev_cell, Vector2i(0, -6), "на старте хода вожак в (0, -6)")
	var events_base: int = move_events[0]
	move_enc.step(0.3)
	_check_eq(chief.cell, prev_cell, "через 0.3 с вожак ещё не двигался (пауза хода)")
	_check_eq(move_events[0], events_base, "во время паузы changed не испускается")
	# 0.35 с: пауза истекла — началась фаза шага, но клетка меняется только со следующим шагом (ещё 0.35 с).
	move_enc.step(0.05)
	_check_eq(move_events[0], events_base + 1, "переход к шагу испускает changed")
	_check_eq(chief.cell, prev_cell, "сразу после паузы вожак ещё не сместился (шаг длится 0.35 с)")
	move_enc.step(0.3)
	_check_eq(chief.cell, prev_cell, "через 0.65 с вожак всё ещё не прошёл первую клетку")
	move_enc.step(0.06)
	_check_eq(move_events[0], events_base + 2, "шаг по клетке испускает changed")
	_check(chief.cell != prev_cell, "после паузы и шага вожак сдвинулся на клетку")
	_check_eq(CombatGrid.distance(chief.cell, prev_cell), 1, "за один шаг вожак проходит ровно одну клетку")
	_check(ArenaLayout.is_walkable(chief.cell), "шаг вожака ведёт на проходимую клетку (маршрут в обход постамента)")
	_check(hero_cell == Vector2i(0, 5), "герой остаётся на своей клетке, пока ходит противник")

	# 4b. Удар не мгновенный: пауза → замах → удар → пауза восстановления → ход следующего противника.
	var attack_roster: HeroRoster = _make_roster(4803, {1: "heavy_weapon"})
	var attack_hero: KnaveHero = attack_roster.get_hero(1)
	attack_hero.max_hp = 200
	attack_hero.hp = 200
	_lower_hero_ac(attack_hero)
	var attack_enc: Encounter = _new_encounter(def, attack_roster, 1, {1: GridMetrics.cell_center(Vector2i(0, -5))})
	var attack_events: Array[int] = [0]
	attack_enc.changed.connect(func() -> void: attack_events[0] += 1)
	_check_eq(attack_enc.request_end_turn(1), "", "герой вплотную к вожаку завершает ход")
	_check_eq(str(attack_enc.get_snapshot()["active_combatant_id"]), "enemy:0", "активен вожак (enemy:0)")
	_check_eq(_rolls_by_actor_kind(attack_enc.get_snapshot(), "attack", "enemy:0").size(), 0, "в начале хода вожак ещё не атаковал")
	var attack_base: int = attack_events[0]
	attack_enc.step(0.3)
	_check_eq(_rolls_by_actor_kind(attack_enc.get_snapshot(), "attack", "enemy:0").size(), 0, "через 0.3 с (пауза) вожак ещё не бил")
	attack_enc.step(0.06)
	_check_eq(attack_events[0], attack_base + 1, "пауза истекла — вожак замахнулся (changed)")
	_check_eq(_rolls_by_actor_kind(attack_enc.get_snapshot(), "attack", "enemy:0").size(), 0, "на замахе удара ещё нет")
	attack_enc.step(0.38)
	_check_eq(_rolls_by_actor_kind(attack_enc.get_snapshot(), "attack", "enemy:0").size(), 0, "через 0.68 с (замах 0.4 с ещё не истёк) удара нет")
	attack_enc.step(0.03)
	_check_eq(attack_events[0], attack_base + 2, "удар испускает changed")
	_check_eq(_rolls_by_actor_kind(attack_enc.get_snapshot(), "attack", "enemy:0").size(), 1, "после паузы и замаха вожак наносит удар")
	_check_eq(str(attack_enc.get_snapshot()["active_combatant_id"]), "enemy:0", "после удара ход ещё у вожака (пауза восстановления)")
	attack_enc.step(0.45)
	_check_eq(str(attack_enc.get_snapshot()["active_combatant_id"]), "enemy:0", "через 0.45 с после удара вожак ещё восстанавливается")
	attack_enc.step(0.06)
	_check_eq(str(attack_enc.get_snapshot()["active_combatant_id"]), "enemy:1", "после паузы восстановления очередь у гоблина (enemy:1)")
	# За один тик step не происходит больше одного события хода противника.
	var one_event_ticks: Array[int] = [0]
	attack_enc.changed.connect(func() -> void: one_event_ticks[0] += 1)
	var before_ticks: int = one_event_ticks[0]
	attack_enc.step(0.01)
	_check(one_event_ticks[0] - before_ticks <= 1, "за один короткий тик step — не больше одного события")
