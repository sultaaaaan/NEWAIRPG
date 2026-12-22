class_name ItemData
extends Resource
## Описание предмета (read-only контент из data/items/*.tres).
## Runtime-состояние (качество, надетость, руки, uid) хранится в InventoryEntry / HeroInventory.

## SPELLBOOK добавлен в конец (M1.4), чтобы не менять численные значения прежних видов в .tres.
enum Kind { WEAPON, ARMOR, HELMET, SHIELD, GEAR, FOOD, AMMO, SPELLBOOK }

const KIND_KEYS: Dictionary = {
	Kind.WEAPON: "weapon",
	Kind.ARMOR: "armor",
	Kind.HELMET: "helmet",
	Kind.SHIELD: "shield",
	Kind.GEAR: "gear",
	Kind.FOOD: "food",
	Kind.AMMO: "ammo",
	Kind.SPELLBOOK: "spellbook",
}
const KIND_LABELS: Dictionary = {
	Kind.WEAPON: "Оружие",
	Kind.ARMOR: "Доспех",
	Kind.HELMET: "Шлем",
	Kind.SHIELD: "Щит",
	Kind.GEAR: "Снаряжение",
	Kind.FOOD: "Еда",
	Kind.AMMO: "Боеприпасы",
	Kind.SPELLBOOK: "Книга заклинаний",
}

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var kind: Kind = Kind.GEAR
@export_range(1, 10, 1) var slots: int = 1
## Сколько рук занимает предмет, когда взят в руки (0 — не берётся в руки).
@export_range(0, 2, 1) var hands: int = 0
## Максимальное качество; 0 — предмет не имеет качества и не ломается от критических эффектов.
@export_range(0, 10, 1) var max_quality: int = 0
## Цена в медных монетах (медный стандарт Knave).
@export_range(0, 1000000, 1) var price_copper: int = 0
## Защита брони для KIND_ARMOR (0 — не доспех).
@export_range(0, 20, 1) var armor_defense: int = 0
## Бонус к защите брони для шлема/щита.
@export_range(0, 5, 1) var armor_bonus: int = 0
## Кость урона оружия (d4/d6/d8/d10); 0 — не оружие.
@export_range(0, 100, 1) var damage_sides: int = 0
## "melee" или "ranged" для оружия.
@export var attack_mode: String = "melee"
## Дальность дальнобойного оружия в клетках (5 футов); 0 — не задана (ближний бой — всегда 1 клетка).
@export_range(0, 64, 1) var range_cells: int = 0
## id заклинания для книги заклинаний (KIND_SPELLBOOK); пусто — не книга.
@export var spell_id: String = ""


func kind_key() -> String:
	return str(KIND_KEYS.get(kind, "gear"))


func kind_label() -> String:
	return str(KIND_LABELS.get(kind, "Предмет"))


func is_weapon() -> bool:
	return kind == Kind.WEAPON


func is_wearable() -> bool:
	return kind == Kind.ARMOR or kind == Kind.HELMET


func is_holdable() -> bool:
	return hands > 0 and (kind == Kind.WEAPON or kind == Kind.SHIELD or kind == Kind.SPELLBOOK)


func is_spellbook() -> bool:
	return kind == Kind.SPELLBOOK and not spell_id.is_empty()


func is_ranged() -> bool:
	return kind == Kind.WEAPON and attack_mode == "ranged"


## Дистанция атаки в клетках: ближний бой — 1 клетка (5 футов), дальний — range_cells (не меньше 1).
func attack_range_cells() -> int:
	if is_ranged():
		return maxi(1, range_cells)
	return 1


func has_quality() -> bool:
	return max_quality > 0


func slots_cost(quantity: int = 1) -> int:
	return slots * maxi(1, quantity)
