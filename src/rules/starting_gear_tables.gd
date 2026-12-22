class_name StartingGearTables
extends RefCounted
## Таблицы стартового снаряжения Knave 1e (Ben Milton, CC BY 4.0).
## Броски: броня 1d20, шлем/щит 1d20, снаряжение подземелий 1d20 дважды,
## общее снаряжение 1 1d20, общее снаряжение 2 1d20.
## Фиксированно: 2 дня пайка и одно оружие на выбор.


const RATION_ID: String = "rations"
const RATION_DAYS: int = 2

const WEAPON_IDS: Array[String] = [
	"light_weapon",
	"medium_weapon",
	"heavy_weapon",
	"sling",
	"bow",
	"crossbow",
]

const ARMOR_RANGES: Array[Dictionary] = [
	{"min": 1, "max": 3, "item_id": ""},
	{"min": 4, "max": 14, "item_id": "gambeson"},
	{"min": 15, "max": 19, "item_id": "brigandine"},
	{"min": 20, "max": 20, "item_id": "chainmail"},
]

const HELMET_SHIELD_RANGES: Array[Dictionary] = [
	{"min": 1, "max": 13, "item_ids": []},
	{"min": 14, "max": 16, "item_ids": ["helmet"]},
	{"min": 17, "max": 19, "item_ids": ["shield"]},
	{"min": 20, "max": 20, "item_ids": ["helmet", "shield"]},
]

const DUNGEONEERING_IDS: Array[String] = [
	"rope",
	"pulleys",
	"candles",
	"chain",
	"chalk",
	"crowbar",
	"tinderbox",
	"grappling_hook",
	"hammer",
	"waterskin",
	"lantern",
	"lamp_oil",
	"padlock",
	"manacles",
	"mirror",
	"pole",
	"sack",
	"tent",
	"spikes",
	"torches",
]

const GENERAL_GEAR_1_IDS: Array[String] = [
	"air_bladder",
	"bear_trap",
	"shovel",
	"bellows",
	"grease",
	"saw",
	"bucket",
	"caltrops",
	"chisel",
	"drill",
	"fishing_rod",
	"marbles",
	"glue",
	"pick",
	"hourglass",
	"net",
	"tongs",
	"lockpicks",
	"metal_file",
	"nails",
]

const GENERAL_GEAR_2_IDS: Array[String] = [
	"incense",
	"sponge",
	"lens",
	"perfume",
	"horn",
	"bottle",
	"soap",
	"spyglass",
	"tar_pot",
	"twine",
	"fake_jewels",
	"blank_book",
	"card_deck",
	"dice_set",
	"cook_pots",
	"face_paint",
	"whistle",
	"instrument",
	"quill_ink",
	"small_bell",
]

const TABLE_LABELS: Dictionary = {
	"armor": "Броня",
	"helmets_shields": "Шлем/щит",
	"dungeoneering": "Снаряжение подземелий",
	"general_1": "Общее снаряжение 1",
	"general_2": "Общее снаряжение 2",
}


static func table_label(table_key: String) -> String:
	return str(TABLE_LABELS.get(table_key, table_key))


static func resolve_armor(roll: int) -> String:
	for entry_variant: Variant in ARMOR_RANGES:
		var entry: Dictionary = entry_variant
		if roll >= int(entry["min"]) and roll <= int(entry["max"]):
			return str(entry["item_id"])
	return ""


static func resolve_helmet_shield(roll: int) -> Array[String]:
	var result: Array[String] = []
	for entry_variant: Variant in HELMET_SHIELD_RANGES:
		var entry: Dictionary = entry_variant
		if roll >= int(entry["min"]) and roll <= int(entry["max"]):
			var ids: Array = entry["item_ids"]
			for id_variant: Variant in ids:
				result.append(str(id_variant))
			return result
	return result


static func resolve_dungeoneering(roll: int) -> String:
	return _resolve_flat(roll, DUNGEONEERING_IDS)


static func resolve_general_1(roll: int) -> String:
	return _resolve_flat(roll, GENERAL_GEAR_1_IDS)


static func resolve_general_2(roll: int) -> String:
	return _resolve_flat(roll, GENERAL_GEAR_2_IDS)


static func weapon_choices() -> Array[String]:
	var result: Array[String] = []
	result.assign(WEAPON_IDS)
	return result


static func is_valid_weapon_id(item_id: String) -> bool:
	return WEAPON_IDS.has(item_id)


static func all_item_ids() -> Array[String]:
	var result: Array[String] = []
	result.append(RATION_ID)
	result.append_array(WEAPON_IDS)
	for id_variant: Variant in ["gambeson", "brigandine", "chainmail", "half_plate", "full_plate", "helmet", "shield"]:
		result.append(str(id_variant))
	result.append_array(DUNGEONEERING_IDS)
	result.append_array(GENERAL_GEAR_1_IDS)
	result.append_array(GENERAL_GEAR_2_IDS)
	return result


static func _resolve_flat(roll: int, ids: Array[String]) -> String:
	if roll < 1 or roll > ids.size():
		return ""
	return ids[roll - 1]
