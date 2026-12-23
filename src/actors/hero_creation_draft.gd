class_name HeroCreationDraft
extends RefCounted
## Черновик создания героя: результаты бросков 3d6/1d8/таблиц снаряжения и выборы игрока
## (один обмен характеристик, выбранное оружие, выброшенное снаряжение).
## Сервер держит черновик у себя и присылает клиенту только to_dict().


var peer_id: int = 0
var slot: int = 0
var display_name: String = ""
var ability_rolls: Dictionary = {}  # ability key -> Array[int] (3d6)
var abilities: Dictionary = {}      # ability key -> {"bonus": int, "defense": int}
var hp_roll: int = 0                # 1d8, без бонуса CON
var swapped: bool = false
var swap_first: String = ""
var swap_second: String = ""
var gear_rolls: Dictionary = {}
var discarded_gear_keys: Array[String] = []
var weapon_item_id: String = ""


func get_capacity_slots() -> int:
	return KnaveRules.slots_from_con_defense(get_ability_defense(KnaveRules.ABILITY_CON))


func get_ability_bonus(ability: String) -> int:
	var key: String = KnaveRules.normalize_ability(ability)
	if key.is_empty():
		return 0
	var data: Dictionary = abilities.get(key, {})
	return int(data.get("bonus", 0))


func get_ability_defense(ability: String) -> int:
	var key: String = KnaveRules.normalize_ability(ability)
	if key.is_empty():
		return 0
	var data: Dictionary = abilities.get(key, {})
	return int(data.get("defense", 0))


func get_ability_roll(ability: String) -> Array[int]:
	var key: String = KnaveRules.normalize_ability(ability)
	var result: Array[int] = []
	if key.is_empty():
		return result
	var raw: Variant = ability_rolls.get(key, [])
	if raw is Array:
		for die_variant: Variant in raw:
			result.append(int(die_variant))
	return result


func get_selected_weapon() -> ItemData:
	if weapon_item_id.is_empty():
		return null
	return ContentDB.get_item(weapon_item_id)


## Плоский список бросков снаряжения для UI и серверной валидации.
## Каждый элемент: {key, table, roll, item_id, discarded}. Пустой key — информационная строка без предмета.
func get_gear_choices() -> Array[Dictionary]:
	var choices: Array[Dictionary] = []

	var armor: Dictionary = gear_rolls.get("armor", {})
	var armor_id: String = str(armor.get("item_id", ""))
	choices.append({
		"key": "armor" if not armor_id.is_empty() else "",
		"table": "armor",
		"roll": int(armor.get("roll", 0)),
		"item_id": armor_id,
		"discarded": false,
	})

	var helmets: Dictionary = gear_rolls.get("helmets_shields", {})
	var helmet_ids: Array = helmets.get("item_ids", [])
	if helmet_ids.is_empty():
		choices.append({
			"key": "",
			"table": "helmets_shields",
			"roll": int(helmets.get("roll", 0)),
			"item_id": "",
			"discarded": false,
		})
	else:
		for index: int in range(helmet_ids.size()):
			var key: String = "helmets_shields:%d" % index
			var item_id: String = str(helmet_ids[index])
			choices.append({
				"key": key,
				"table": "helmets_shields",
				"roll": int(helmets.get("roll", 0)),
				"item_id": item_id,
				"discarded": discarded_gear_keys.has(key),
			})

	var dungeon_raw: Variant = gear_rolls.get("dungeoneering", [])
	if dungeon_raw is Array:
		var dungeon_list: Array = dungeon_raw
		for index: int in range(dungeon_list.size()):
			var entry: Dictionary = dungeon_list[index]
			var key: String = "dungeoneering:%d" % index
			choices.append({
				"key": key,
				"table": "dungeoneering",
				"roll": int(entry.get("roll", 0)),
				"item_id": str(entry.get("item_id", "")),
				"discarded": discarded_gear_keys.has(key),
			})

	for table_key: String in ["general_1", "general_2"]:
		var general: Dictionary = gear_rolls.get(table_key, {})
		var general_id: String = str(general.get("item_id", ""))
		choices.append({
			"key": table_key if not general_id.is_empty() else "",
			"table": table_key,
			"roll": int(general.get("roll", 0)),
			"item_id": general_id,
			"discarded": discarded_gear_keys.has(table_key),
		})
	return choices


## Ключи, которые игрок реально может выбросить (только строки с предметом).
func get_discardable_keys() -> Array[String]:
	var result: Array[String] = []
	for choice: Dictionary in get_gear_choices():
		var key: String = str(choice.get("key", ""))
		if not key.is_empty():
			result.append(key)
	return result


## Отметить предмет из таблиц как выброшенный (true) или оставленный (false).
func set_gear_discarded(key: String, discarded: bool) -> String:
	if key.is_empty():
		return "Этот предмет нельзя выбросить"
	if not get_discardable_keys().has(key):
		return "Неизвестный предмет снаряжения: %s" % key
	var present: bool = discarded_gear_keys.has(key)
	if discarded and not present:
		discarded_gear_keys.append(key)
	elif not discarded and present:
		discarded_gear_keys.erase(key)
	return ""


func is_gear_discarded(key: String) -> bool:
	return discarded_gear_keys.has(key)


## Сколько слотов займут: 2 пайка, выбранное оружие и всё невыброшенное снаряжение из таблиц.
func get_required_slots() -> int:
	var total: int = 0
	var ration: ItemData = ContentDB.get_item(StartingGearTables.RATION_ID)
	if ration != null:
		total += ration.slots * StartingGearTables.RATION_DAYS
	var weapon: ItemData = get_selected_weapon()
	if weapon != null:
		total += weapon.slots
	for choice: Dictionary in get_gear_choices():
		var key: String = str(choice.get("key", ""))
		if key.is_empty() or discarded_gear_keys.has(key):
			continue
		var item: ItemData = ContentDB.get_item(str(choice.get("item_id", "")))
		if item != null:
			total += item.slots
	return total


func get_over_capacity() -> int:
	return maxi(0, get_required_slots() - get_capacity_slots())


## --- M1.7: сохранение/восстановление черновика (JSON-совместимо) ---

func export_state() -> Dictionary:
	var discarded_out: Array = []
	discarded_out.assign(discarded_gear_keys)
	return {
		"peer_id": peer_id,
		"slot": slot,
		"display_name": display_name,
		"ability_rolls": ability_rolls.duplicate(true),
		"abilities": abilities.duplicate(true),
		"hp_roll": hp_roll,
		"swapped": swapped,
		"swap_first": swap_first,
		"swap_second": swap_second,
		"gear_rolls": gear_rolls.duplicate(true),
		"discarded_gear_keys": discarded_out,
		"weapon_item_id": weapon_item_id,
	}


static func import_state(data: Dictionary) -> HeroCreationDraft:
	var draft: HeroCreationDraft = HeroCreationDraft.new()
	draft.peer_id = int(data.get("peer_id", 0))
	draft.slot = int(data.get("slot", 0))
	draft.display_name = str(data.get("display_name", ""))
	draft.ability_rolls = {}
	var raw_rolls: Variant = data.get("ability_rolls", {})
	if raw_rolls is Dictionary:
		for key: String in KnaveRules.ABILITY_ORDER:
			var raw_roll: Variant = (raw_rolls as Dictionary).get(key, [])
			var rolls: Array[int] = []
			if raw_roll is Array:
				for die_variant: Variant in raw_roll as Array:
					rolls.append(int(die_variant))
			draft.ability_rolls[key] = rolls
	var raw_abilities: Variant = data.get("abilities", {})
	for key: String in KnaveRules.ABILITY_ORDER:
		var entry: Dictionary = {}
		if raw_abilities is Dictionary and (raw_abilities as Dictionary).get(key, null) is Dictionary:
			entry = (raw_abilities as Dictionary)[key] as Dictionary
		var bonus: int = int(entry.get("bonus", 0))
		draft.abilities[key] = {
			"bonus": bonus,
			"defense": int(entry.get("defense", KnaveRules.defense_from_bonus(bonus))),
		}
	draft.hp_roll = maxi(1, int(data.get("hp_roll", 1)))
	draft.swapped = bool(data.get("swapped", false))
	draft.swap_first = str(data.get("swap_first", ""))
	draft.swap_second = str(data.get("swap_second", ""))
	draft.gear_rolls = {}
	var raw_gear: Variant = data.get("gear_rolls", {})
	if raw_gear is Dictionary:
		draft.gear_rolls = (raw_gear as Dictionary).duplicate(true)
	draft.discarded_gear_keys = []
	var raw_discarded: Variant = data.get("discarded_gear_keys", [])
	if raw_discarded is Array:
		for key_variant: Variant in raw_discarded as Array:
			var key_text: String = str(key_variant)
			if not key_text.is_empty() and not draft.discarded_gear_keys.has(key_text):
				draft.discarded_gear_keys.append(key_text)
	draft.weapon_item_id = str(data.get("weapon_item_id", ""))
	return draft


func to_dict() -> Dictionary:
	var rolls_out: Dictionary = {}
	for key: String in KnaveRules.ABILITY_ORDER:
		var rolls: Array = []
		rolls.assign(get_ability_roll(key))
		rolls_out[key] = rolls
	var weapon_choices: Array = []
	weapon_choices.assign(StartingGearTables.WEAPON_IDS)
	var discarded_out: Array = []
	discarded_out.assign(discarded_gear_keys)
	var required: int = get_required_slots()
	return {
		"peer_id": peer_id,
		"slot": slot,
		"display_name": display_name,
		"ability_rolls": rolls_out,
		"abilities": abilities.duplicate(true),
		"hp_roll": hp_roll,
		"max_hp": hp_roll,
		"hp": hp_roll,
		"level": 1,
		"xp": 0,
		"abilities_swapped": swapped,
		"swap": {"first": swap_first, "second": swap_second},
		"gear_rolls": gear_rolls.duplicate(true),
		"gear_choices": get_gear_choices(),
		"discarded_gear_keys": discarded_out,
		"weapon_item_id": weapon_item_id,
		"weapon_choices": weapon_choices,
		"slots_capacity": get_capacity_slots(),
		"slots_required": required,
		"over_capacity": maxi(0, required - get_capacity_slots()),
	}
