class_name SmartObjectData
extends Resource
## Описание smart object региона (M1.6): койка, костёр, верстак, торговое место и т.п.
## NPC по расписанию бронирует объект (claim), идёт к его клетке и использует, пока активна смена.

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
## Тип объекта: bed, campfire, workbench, market_stall, patrol_point, ...
@export var kind: String = ""
@export var cell: Vector2i = Vector2i.ZERO
## Сколько NPC могут одновременно использовать объект.
@export_range(1, 16, 1) var capacity: int = 1
@export var tags: Array[String] = []
