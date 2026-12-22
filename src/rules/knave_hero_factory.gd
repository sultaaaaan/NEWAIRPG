class_name KnaveHeroFactory
extends RefCounted
## Создание героя Knave v0: 3d6 по характеристикам (бонус = меньшая кость, защита = 10 + бонус),
## 1d8 HP без CON, слоты = защита CON, 2 пайка, оружие на выбор и стартовое снаряжение по таблицам.
## Один обмен характеристик; если снаряжение не влезает в слоты, игрок отмечает, что выбросить.


## Начать создание: бросить всё и вернуть черновик с выбором по умолчанию (лёгкое оружие).
static func begin(peer_id: int, slot: int, display_name: String, dice: KnaveDice) -> HeroCreationDraft:
	var draft: HeroCreationDraft = HeroCreationDraft.new()
	draft.peer_id = peer_id
	draft.slot = slot
	draft.display_name = display_name
	var actor: String = actor_key(peer_id)

	for ability: String in KnaveRules.ABILITY_ORDER:
		var rolls: Array[int] = dice.roll_dice(6, 3, "ability_roll", actor, ability, {"ability": ability})
		draft.ability_rolls[ability] = rolls
		draft.abilities[ability] = KnaveRules.ability_from_dice(rolls)

	# Стартовые HP: 1d8, бонус CON не прибавляется.
	var hp_rolls: Array[int] = dice.roll_dice(8, 1, "hp_roll", actor, "hp")
	draft.hp_roll = hp_rolls[0] if not hp_rolls.is_empty() else 1

	_roll_starting_gear(draft, dice, actor)
	draft.weapon_item_id = StartingGearTables.WEAPON_IDS[0]
	return draft


## Один раз поменять местами две характеристики (вместе с выпавшими костями для отображения).
## Возвращает "" при успехе или текст ошибки.
static func swap_abilities(draft: HeroCreationDraft, first: String, second: String) -> String:
	if draft == null:
		return "Черновик героя не найден"
	if draft.swapped:
		return "Обмен характеристик уже использован"
	var first_key: String = KnaveRules.normalize_ability(first)
	var second_key: String = KnaveRules.normalize_ability(second)
	if first_key.is_empty() or second_key.is_empty():
		return "Неизвестная характеристика"
	if first_key == second_key:
		return "Нужно выбрать две разные характеристики"
	var first_ability: Variant = draft.abilities[first_key]
	draft.abilities[first_key] = draft.abilities[second_key]
	draft.abilities[second_key] = first_ability
	var first_rolls: Variant = draft.ability_rolls[first_key]
	draft.ability_rolls[first_key] = draft.ability_rolls[second_key]
	draft.ability_rolls[second_key] = first_rolls
	draft.swapped = true
	draft.swap_first = first_key
	draft.swap_second = second_key
	return ""


static func set_gear_discarded(draft: HeroCreationDraft, key: String, discarded: bool) -> String:
	if draft == null:
		return "Черновик героя не найден"
	return draft.set_gear_discarded(key, discarded)


static func select_weapon(draft: HeroCreationDraft, item_id: String) -> String:
	if draft == null:
		return "Черновик героя не найден"
	if not StartingGearTables.is_valid_weapon_id(item_id):
		return "Это оружие недоступно для старта"
	if ContentDB.get_item(item_id) == null:
		return "Оружие не найдено в контенте: %s" % item_id
	draft.weapon_item_id = item_id
	return ""


## Завершить создание. Возвращает {ok, error, hero, unplaced}.
## Если снаряжение не помещается в слоты, герой не создаётся — игрок должен отметить выброшенное.
static func confirm(draft: HeroCreationDraft) -> Dictionary:
	if draft == null:
		return {"ok": false, "error": "Черновик героя не найден", "hero": null, "unplaced": []}
	if not StartingGearTables.is_valid_weapon_id(draft.weapon_item_id):
		return {"ok": false, "error": "Не выбрано стартовое оружие", "hero": null, "unplaced": []}
	var over: int = draft.get_over_capacity()
	if over > 0:
		return {
			"ok": false,
			"error": "Снаряжение не помещается в слоты: нужно на %d больше. Отметьте, что выбросить." % over,
			"hero": null,
			"unplaced": [],
		}
	var weapon: ItemData = ContentDB.get_item(draft.weapon_item_id)
	if weapon == null:
		return {"ok": false, "error": "Оружие не найдено в контенте: %s" % draft.weapon_item_id, "hero": null, "unplaced": []}

	var hero: KnaveHero = KnaveHero.new()
	hero.peer_id = draft.peer_id
	hero.slot = draft.slot
	hero.display_name = draft.display_name
	hero.abilities = draft.abilities.duplicate(true)
	hero.max_hp = draft.hp_roll
	hero.hp = draft.hp_roll
	hero.level = 1
	hero.xp = 0
	hero.inventory = HeroInventory.new(draft.get_capacity_slots())

	# Сначала оружие, броня и шлем/щит: при достаточной ёмкости они всегда попадают в набор.
	var weapon_uid: int = _add_uid(hero.inventory, weapon)
	var armor_uid: int = 0
	var helmet_uid: int = 0
	var shield_uid: int = 0
	if draft.is_gear_discarded("armor") == false and not str((draft.gear_rolls.get("armor", {}) as Dictionary).get("item_id", "")).is_empty():
		var armor_id: String = str((draft.gear_rolls.get("armor", {}) as Dictionary).get("item_id", ""))
		armor_uid = _add_uid_by_id(hero.inventory, armor_id)
	var helmets: Dictionary = draft.gear_rolls.get("helmets_shields", {})
	var helmet_ids: Array = helmets.get("item_ids", [])
	for index: int in range(helmet_ids.size()):
		var key: String = "helmets_shields:%d" % index
		if draft.is_gear_discarded(key):
			continue
		var equip_item: ItemData = ContentDB.get_item(str(helmet_ids[index]))
		if equip_item == null:
			return {"ok": false, "error": "Предмет не найден в контенте: %s" % str(helmet_ids[index]), "hero": null, "unplaced": []}
		var equip_uid: int = _add_uid(hero.inventory, equip_item)
		if equip_uid == 0:
			return {"ok": false, "error": "Снаряжение не помещается в слоты", "hero": null, "unplaced": []}
		if equip_item.kind == ItemData.Kind.HELMET:
			helmet_uid = equip_uid
		elif equip_item.kind == ItemData.Kind.SHIELD:
			shield_uid = equip_uid
	if weapon_uid == 0:
		return {"ok": false, "error": "Снаряжение не помещается в слоты", "hero": null, "unplaced": []}

	# Фиксированные 2 дня пайка.
	var ration: ItemData = ContentDB.get_item(StartingGearTables.RATION_ID)
	if ration == null:
		return {"ok": false, "error": "Не найден предмет: %s" % StartingGearTables.RATION_ID, "hero": null, "unplaced": []}
	for _day: int in range(StartingGearTables.RATION_DAYS):
		if _add_uid(hero.inventory, ration) == 0:
			return {"ok": false, "error": "Снаряжение не помещается в слоты", "hero": null, "unplaced": []}

	# Остальное снаряжение из таблиц (кроме уже добавленных брони/шлема/щита).
	for choice: Dictionary in draft.get_gear_choices():
		var key: String = str(choice.get("key", ""))
		var item_id: String = str(choice.get("item_id", ""))
		if key.is_empty() or item_id.is_empty() or draft.is_gear_discarded(key):
			continue
		if key == "armor" or key.begins_with("helmets_shields:"):
			continue
		var gear_item: ItemData = ContentDB.get_item(item_id)
		if gear_item == null:
			return {"ok": false, "error": "Предмет не найден в контенте: %s" % item_id, "hero": null, "unplaced": []}
		if _add_uid(hero.inventory, gear_item) == 0:
			return {"ok": false, "error": "Снаряжение не помещается в слоты", "hero": null, "unplaced": []}

	# Разумная стартовая экипировка: надеть броню и шлем, взять оружие; щит — если вторая рука свободна.
	if armor_uid != 0:
		hero.inventory.wear_item(armor_uid)
	if helmet_uid != 0:
		hero.inventory.wear_item(helmet_uid)
	hero.inventory.hold_item(weapon_uid)
	if shield_uid != 0 and hero.inventory.get_free_hands() >= 1:
		hero.inventory.hold_item(shield_uid)

	return {"ok": true, "error": "", "hero": hero, "unplaced": []}


static func actor_key(peer_id: int) -> String:
	return "peer:%d" % peer_id


static func _roll_starting_gear(draft: HeroCreationDraft, dice: KnaveDice, actor: String) -> void:
	var armor_roll: int = _roll_d20(dice, actor, "armor")
	draft.gear_rolls["armor"] = {"roll": armor_roll, "item_id": StartingGearTables.resolve_armor(armor_roll)}

	var helmets_roll: int = _roll_d20(dice, actor, "helmets_shields")
	var helmet_items: Array = []
	var resolved_helmets: Array[String] = StartingGearTables.resolve_helmet_shield(helmets_roll)
	for id: String in resolved_helmets:
		helmet_items.append(id)
	draft.gear_rolls["helmets_shields"] = {"roll": helmets_roll, "item_ids": helmet_items}

	var dungeon_rolls: Array = []
	var dungeon_1: int = _roll_d20(dice, actor, "dungeoneering_1")
	dungeon_rolls.append({"roll": dungeon_1, "item_id": StartingGearTables.resolve_dungeoneering(dungeon_1)})
	var dungeon_2: int = _roll_d20(dice, actor, "dungeoneering_2")
	dungeon_rolls.append({"roll": dungeon_2, "item_id": StartingGearTables.resolve_dungeoneering(dungeon_2)})
	draft.gear_rolls["dungeoneering"] = dungeon_rolls

	var general_1: int = _roll_d20(dice, actor, "general_1")
	draft.gear_rolls["general_1"] = {"roll": general_1, "item_id": StartingGearTables.resolve_general_1(general_1)}
	var general_2: int = _roll_d20(dice, actor, "general_2")
	draft.gear_rolls["general_2"] = {"roll": general_2, "item_id": StartingGearTables.resolve_general_2(general_2)}


static func _roll_d20(dice: KnaveDice, actor: String, table_key: String) -> int:
	var results: Array[int] = dice.roll_dice(20, 1, "gear_roll", actor, table_key, {"table": table_key})
	return results[0] if not results.is_empty() else 1


static func _add_uid_by_id(inventory: HeroInventory, item_id: String) -> int:
	var item: ItemData = ContentDB.get_item(item_id)
	if item == null:
		return 0
	return _add_uid(inventory, item)


static func _add_uid(inventory: HeroInventory, item: ItemData) -> int:
	var entry: InventoryEntry = inventory.add_item(item)
	if entry == null:
		return 0
	return entry.uid
