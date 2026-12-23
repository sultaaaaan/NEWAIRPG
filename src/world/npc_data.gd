class_name NpcData
extends Resource
## Архетип локального NPC мира (read-only контент из data/actors/*.tres).
## M1.5: лёгкий NPC для исследования — может патрулировать по маршруту, Мастер может вселиться
## и вести его вручную. M1.6: A-Life seed — фракция, отряд, расписание (патруль/smart objects)
## и отношения для матрицы сторон в ауре боя. Боевой стат-блок дан в духе Knave.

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
## --- M1.6: A-Life seed ---
## Фракция из data/factions (влияет на сторону в ауре боя и отображение).
@export var faction_id: String = ""
## Отряд-токен L1 из data/squads ("" — вне отряда).
@export var squad_id: String = ""
## Расписание суток: массив словарей {start, end, activity, object_kind, label}.
## start/end — минуты суток [0, 1440); интервал [start, end), поддерживается переход через полночь.
## activity: "patrol" (маршрут patrol_cells), "object" (smart object типа object_kind), "idle" (стоять).
## Пусто — NPC стоит на месте (поведение M1.5).
@export var schedule: Array[Dictionary] = []
## Репутация для матрицы сторон: ключ ("faction:<id>"/"team:heroes"/"hero:1") -> -100..100.
@export var reputation: Dictionary = {}
## Личные симпатии/вражды для матрицы сторон (наивысший приоритет).
@export var personal_relations: Dictionary = {}


func effective_attack_bonus() -> int:
	return attack_bonus if attack_bonus > 0 else hd


## Запись расписания, активная в минуту суток minute_of_day (или {} если расписания нет).
func schedule_entry_at(minute_of_day: int) -> Dictionary:
	for entry_variant: Variant in schedule:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var start_minute: int = int(entry.get("start", 0))
		var end_minute: int = int(entry.get("end", WorldClock.MINUTES_PER_DAY))
		if WorldClock.is_time_in_range(minute_of_day, start_minute, end_minute):
			return entry
	if schedule.is_empty():
		return {}
	# Если расписание с дырой — считаем активной первую запись (предсказуемый fallback).
	return schedule[0] as Dictionary
