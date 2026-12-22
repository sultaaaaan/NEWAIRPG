class_name EnemyData
extends Resource
## Архетип противника (read-only контент из data/enemies/*.tres).
## По Knave: HP = HD×4 (или иное), защита брони = AC, бонус атаки = HD (если не указан иной),
## спасброски = +HD (защита 10 + HD), мораль 5–9. Runtime-состояние боя живёт в Combatant.

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
## Кости хитов (HD): бонус атаки и спасброски по умолчанию.
@export_range(1, 20, 1) var hd: int = 1
@export_range(1, 300, 1) var hp: int = 4
@export_range(5, 40, 1) var armor_class: int = 11
## Качество брони для критических эффектов natural 20 (0 — брони нет, ломать нечего).
@export_range(0, 10, 1) var armor_quality: int = 0
## Бонус атаки; 0 — равен HD.
@export_range(0, 20, 1) var attack_bonus: int = 0
@export_range(1, 20, 1) var damage_sides: int = 6
## "melee" или "ranged".
@export var attack_mode: String = "melee"
## Дальность для ranged-оружия в клетках (5 футов = 1 клетка).
@export_range(0, 40, 1) var range_cells: int = 0
@export_range(1, 20, 1) var speed_cells: int = 8
## Боевой дух: 2d6 строго выше рейтинга — противник бежит.
@export_range(2, 12, 1) var morale: int = 7
@export var is_leader: bool = false
@export var weapon_name: String = "оружие"
## Качество оружия для natural 1 (0 — оружие не ломается).
@export_range(0, 10, 1) var weapon_quality: int = 0
@export var tags: Array[String] = []


func effective_attack_bonus() -> int:
	return attack_bonus if attack_bonus > 0 else hd


func save_bonus() -> int:
	return hd


func save_defense() -> int:
	return 10 + hd


func effective_range_cells() -> int:
	if attack_mode == "ranged":
		return maxi(1, range_cells)
	return 1
