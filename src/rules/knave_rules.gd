class_name KnaveRules
extends RefCounted
## Чистые формулы Knave (без RNG, сети и сцен).
## M1.3: характеристики, защита, проверки, качество и ремонт.
## Броски и журнал — в KnaveDice; создание героя — в KnaveHeroFactory.


const ABILITY_STR: String = "str"
const ABILITY_DEX: String = "dex"
const ABILITY_CON: String = "con"
const ABILITY_INT: String = "int"
const ABILITY_WIS: String = "wis"
const ABILITY_CHA: String = "cha"

const ABILITY_ORDER: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
const ABILITY_LABELS: Dictionary = {
	"str": "Сила",
	"dex": "Ловкость",
	"con": "Телосложение",
	"int": "Интеллект",
	"wis": "Мудрость",
	"cha": "Харизма",
}

## Обычная проверка/спасбросок: d20 + бонус строго больше 15.
const CHECK_TARGET: int = 15
## Без брони защита брони = 11 (бонус брони +1).
const BASE_ARMOR_DEFENSE: int = 11
## Стартовые характеристики: 3d6, бонус = меньшая кость (1..6).
const MIN_ABILITY_BONUS: int = 1
## Максимум при развитии: бонус +10, защита 20.
const MAX_ABILITY_BONUS: int = 10
const MAX_ABILITY_DEFENSE: int = 20

const MODE_NORMAL: String = "normal"
const MODE_ADVANTAGE: String = "advantage"
const MODE_DISADVANTAGE: String = "disadvantage"
const CHECK_MODES: Array[String] = ["normal", "advantage", "disadvantage"]
const MODE_LABELS: Dictionary = {
	"normal": "обычный",
	"advantage": "преимущество",
	"disadvantage": "помеха",
}

## Один пункт ремонта стоит 10% цены предмета.
const REPAIR_PERCENT: int = 10


static func normalize_ability(ability: String) -> String:
	var key: String = ability.strip_edges().to_lower()
	match key:
		"strength":
			return ABILITY_STR
		"dexterity":
			return ABILITY_DEX
		"constitution":
			return ABILITY_CON
		"intelligence":
			return ABILITY_INT
		"wisdom":
			return ABILITY_WIS
		"charisma":
			return ABILITY_CHA
		_:
			return key if ABILITY_ORDER.has(key) else ""


static func is_valid_ability(ability: String) -> bool:
	return not normalize_ability(ability).is_empty()


static func ability_label(ability: String) -> String:
	var key: String = normalize_ability(ability)
	if key.is_empty():
		return "?"
	return str(ABILITY_LABELS.get(key, key))


## Каноническое имя режима броска. Неизвестное значение трактуется как обычный бросок.
static func normalize_mode(mode: String) -> String:
	match mode.strip_edges().to_lower():
		"adv", "advantage", "преимущество":
			return MODE_ADVANTAGE
		"dis", "disadv", "disadvantage", "помеха":
			return MODE_DISADVANTAGE
		_:
			return MODE_NORMAL


static func mode_label(mode: String) -> String:
	return str(MODE_LABELS.get(normalize_mode(mode), MODE_NORMAL))


## Бонус характеристики из костей 3d6: меньшая кость.
static func bonus_from_dice(dice: Array[int]) -> int:
	if dice.is_empty():
		return 0
	var lowest: int = dice[0]
	for die: int in dice:
		lowest = mini(lowest, die)
	return lowest


static func defense_from_bonus(bonus: int) -> int:
	return 10 + bonus


static func ability_from_dice(dice: Array[int]) -> Dictionary:
	var bonus: int = bonus_from_dice(dice)
	return {"bonus": bonus, "defense": defense_from_bonus(bonus)}


static func clamp_ability_bonus(bonus: int) -> int:
	return clampi(bonus, MIN_ABILITY_BONUS, MAX_ABILITY_BONUS)


## Слоты предметов равны защите Constitution.
static func slots_from_con_defense(con_defense: int) -> int:
	return maxi(0, con_defense)


## Итог проверки: выбранная d20 + бонус + ситуативный модификатор.
static func check_total(kept_die: int, bonus: int, modifier: int = 0) -> int:
	return kept_die + bonus + modifier


## Успех строго больше цели (для обычной проверки цель = 15).
static func is_success(total: int, target: int) -> bool:
	return total > target


## Стоимость ремонта: 10% цены за каждый пункт качества, с округлением вверх до меди.
static func repair_cost(price_copper: int, points: int = 1) -> int:
	if price_copper <= 0 or points <= 0:
		return 0
	return (price_copper * points + REPAIR_PERCENT - 1) / REPAIR_PERCENT


static func quality_after_damage(quality: int, damage: int = 1) -> int:
	return maxi(0, quality - maxi(0, damage))
