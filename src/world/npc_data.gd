class_name NpcData
extends Resource
## Архетип локального NPC мира (read-only контент из data/actors/*.tres).
## M1.5: лёгкий NPC для исследования — может патрулировать по маршруту, Мастер может вселиться
## и вести его вручную. Полноценный A-Life (расписания, smart objects, L0/L1/L2) — M1.6+.
## Боевой стат-блок дан в духе Knave (HD, HP, защита брони, атака, урон, мораль).

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export_range(1, 20, 1) var hd: int = 1
@export_range(1, 300, 1) var hp: int = 4
@export_range(5, 40, 1) var armor_class: int = 12
## Бонус атаки; 0 — равен HD.
@export_range(0, 20, 1) var attack_bonus: int = 0
@export_range(1, 20, 1) var damage_sides: int = 6
@export_range(2, 12, 1) var morale: int = 7
## Скорость перемещения в исследовании, м/с.
@export_range(0.5, 10.0, 0.1) var move_speed: float = 3.0
## Цвет капсулы-плейсхолдера в мире.
@export var color: Color = Color(0.45, 0.62, 0.9, 1.0)
## Стартовая клетка в мире (для патрульных обычно первая точка маршрута).
@export var spawn_cell: Vector2i = Vector2i.ZERO
## Маршрут патруля по клеткам (туда-обратно); пусто — NPC стоит на месте.
@export var patrol_cells: Array[Vector2i] = []
@export var tags: Array[String] = []


func effective_attack_bonus() -> int:
	return attack_bonus if attack_bonus > 0 else hd
