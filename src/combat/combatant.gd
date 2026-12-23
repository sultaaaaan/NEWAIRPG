class_name Combatant
extends RefCounted
## Runtime-состояние участника боя (герой или противник) на сервере.
## Живёт только внутри Encounter; в снапшот попадает через Encounter.get_snapshot().
## Герой связан с KnaveHero (HP, инвентарь, защита брони), противник — с EnemyData.

const KIND_HERO: String = "hero"
const KIND_ENEMY: String = "enemy"
const KIND_NPC: String = "npc"
const TEAM_HEROES: String = "heroes"
const TEAM_ENEMIES: String = "enemies"


var id: String = ""
var kind: String = KIND_ENEMY
var team: String = TEAM_ENEMIES
var peer_id: int = 0
var index: int = -1
## --- M1.6: NPC из мира, втянутый в бой по матрице отношений ---
## id постоянной записи мира ("npc:1"); пусто для героев и противников встречи.
var world_npc_id: String = ""
var faction_id: String = ""
## Почему NPC на этой стороне: personal/threat/faction/reputation (см. RelationshipMatrix).
var side_reason: String = ""
var side_detail: Dictionary = {}
var display_name: String = ""
var cell: Vector2i = Vector2i.ZERO
var yaw: float = 0.0

var hp: int = 1
var max_hp: int = 1
## Защита брони без учёта ward_bonus (у героев — из инвентаря, у противников — из EnemyData).
var base_armor_class: int = KnaveRules.BASE_ARMOR_DEFENSE
var armor_quality: int = 0
var armor_max_quality: int = 0

var hd: int = 1
var attack_bonus: int = 1
var str_bonus: int = 1
var dex_bonus: int = 1
var con_bonus: int = 1
var int_bonus: int = 1
var wis_bonus: int = 1

var speed_cells: int = GridMetrics.BASE_SPEED_CELLS
var movement_left: int = 0
var action_used: bool = false
var finished: bool = false

var alive: bool = true
var conscious: bool = true
var fled: bool = false
var asleep: bool = false
var prone: bool = false
var disarmed: bool = false
var hasted: bool = false
var ward_bonus: int = 0

var morale: int = 7
var is_leader: bool = false
## Проверка морали «одиночная цель на половине HP или ниже» уже выполнялась.
var morale_half_checked: bool = false

## Профиль оружия. У противников задаётся из EnemyData; у героев пересчитывается из инвентаря.
var weapon_item_id: String = ""
var weapon_name: String = ""
var weapon_damage_sides: int = 0
var weapon_attack_mode: String = "melee"
var weapon_range_cells: int = 0
var weapon_quality: int = 0
var weapon_max_quality: int = 0

## uid книг заклинаний, использованных за эту встречу (раз в день).
var spell_used_uids: Array[int] = []

## --- Арбитраж Мастера (M1.5) ---
## Принудительный режим следующего броска d20 (атака/трюк): "" | "advantage" | "disadvantage".
var arbiter_mode: String = ""
## Преимущество по режиму B: атака в этом ходу не тратит действие, если после неё разрешён трюк.
var arbiter_combo: bool = false
## После атаки по режиму B: в этом ходу доступен только трюк (он и тратит действие).
var arbiter_free_stunt: bool = false


func is_hero() -> bool:
	return kind == KIND_HERO


func is_enemy() -> bool:
	return kind == KIND_ENEMY


func is_npc() -> bool:
	return kind == KIND_NPC


## Ходит под серверным ИИ (противники встречи и втянутые в бой NPC); герои ходят по вводу игрока.
func uses_ai() -> bool:
	return not is_hero()


## Выведен из боя: мёртв, без сознания или сбежал.
func is_out() -> bool:
	return not alive or not conscious or fled


func effective_attack_bonus() -> int:
	return attack_bonus


func save_bonus(ability: String) -> int:
	if is_hero():
		match KnaveRules.normalize_ability(ability):
			KnaveRules.ABILITY_STR:
				return str_bonus
			KnaveRules.ABILITY_DEX:
				return dex_bonus
			KnaveRules.ABILITY_CON:
				return con_bonus
			KnaveRules.ABILITY_INT:
				return int_bonus
			KnaveRules.ABILITY_WIS:
				return wis_bonus
			KnaveRules.ABILITY_CHA:
				return 0
			_:
				return 0
	return hd


func save_defense(ability: String) -> int:
	return 10 + save_bonus(ability)


func effective_speed() -> int:
	return speed_cells * (2 if hasted else 1)


## Защита брони с учётом «Оберега» (+2).
func armor_class() -> int:
	return base_armor_class + ward_bonus


## Ключ бросков в журнале KnaveDice: герой — peer:N, противник — enemy:i.
func actor_key() -> String:
	if is_hero():
		return "peer:%d" % peer_id
	return id
