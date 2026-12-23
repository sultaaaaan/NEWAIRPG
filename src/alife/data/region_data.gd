class_name RegionData
extends Resource
## Регион мира (M1.6, data/regions/*.tres). В v0 — один регион Crossroads.
## Содержит состав населения (npc_ids в порядке id), отряды-токены (squad_ids), smart objects,
## стартовое время и параметры пузыря L2 (гистерезис радиусов).

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
## Архетипы NPC из data/actors в порядке создания (npc:1, npc:2, ...).
@export var npc_ids: Array[String] = []
## Отряды-токены L1 из data/squads.
@export var squad_ids: Array[String] = []
## Smart objects региона (встроенные ресурсы SmartObjectData).
@export var smart_objects: Array[SmartObjectData] = []
## Стартовое игровое время.
@export_range(0, 23, 1) var start_hour: int = 8
@export_range(0, 59, 1) var start_minute: int = 0
## Радиус пузыря L2 (клетки): внутри inner NPC живёт в L2, снаружи outer — уходит в L1.
@export_range(1, 64, 1) var l2_inner_radius_cells: int = 14
@export_range(1, 64, 1) var l2_outer_radius_cells: int = 17
@export_range(0.1, 120.0, 0.1) var game_minutes_per_real_second: float = 5.0
