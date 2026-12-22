class_name KnaveHero
extends RefCounted
## Герой Knave: шесть характеристик (бонус + защита), HP, уровень/XP и инвентарь со слотами/руками.
## Runtime-объект сервера; снапшот для клиента/сохранения — to_dict()/from_dict().

var peer_id: int = 0
var slot: int = 0
var display_name: String = ""
var abilities: Dictionary = {}  # ability key -> {"bonus": int, "defense": int}
var hp: int = 0
var max_hp: int = 0
var level: int = 1
var xp: int = 0
var inventory: HeroInventory = null


func _init() -> void:
	inventory = HeroInventory.new()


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


func get_armor_class() -> int:
	return inventory.get_armor_class()


func get_slot_capacity() -> int:
	return inventory.get_capacity_slots()


func to_dict() -> Dictionary:
	return {
		"peer_id": peer_id,
		"slot": slot,
		"display_name": display_name,
		"abilities": abilities.duplicate(true),
		"hp": hp,
		"max_hp": max_hp,
		"level": level,
		"xp": xp,
		"armor_class": get_armor_class(),
		"slots_used": inventory.get_used_slots(),
		"slots_capacity": inventory.get_capacity_slots(),
		"hands_used": inventory.get_used_hands(),
		"hands_free": inventory.get_free_hands(),
		"inventory": inventory.to_dict(),
	}


static func from_dict(data: Dictionary) -> KnaveHero:
	var hero: KnaveHero = KnaveHero.new()
	hero.peer_id = int(data.get("peer_id", 0))
	hero.slot = int(data.get("slot", 0))
	hero.display_name = str(data.get("display_name", ""))
	hero.abilities = {}
	var raw_abilities: Variant = data.get("abilities", {})
	if raw_abilities is Dictionary:
		var abilities_dict: Dictionary = raw_abilities
		for key: String in KnaveRules.ABILITY_ORDER:
			var raw_value: Variant = abilities_dict.get(key, {})
			if raw_value is Dictionary:
				var entry: Dictionary = raw_value
				var bonus: int = int(entry.get("bonus", 0))
				hero.abilities[key] = {
					"bonus": bonus,
					"defense": int(entry.get("defense", KnaveRules.defense_from_bonus(bonus))),
				}
			else:
				hero.abilities[key] = {"bonus": 0, "defense": 10}
	hero.max_hp = maxi(0, int(data.get("max_hp", 0)))
	hero.hp = clampi(int(data.get("hp", hero.max_hp)), 0, maxi(hero.max_hp, 0))
	hero.level = maxi(1, int(data.get("level", 1)))
	hero.xp = maxi(0, int(data.get("xp", 0)))
	hero.inventory = HeroInventory.new(hero.get_ability_defense(KnaveRules.ABILITY_CON))
	var raw_inventory: Variant = data.get("inventory", {})
	if raw_inventory is Dictionary and not hero.inventory.load_from_dict(raw_inventory):
		hero.inventory = HeroInventory.new(hero.get_ability_defense(KnaveRules.ABILITY_CON))
	return hero
