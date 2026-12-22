class_name PropData
extends Resource
## Описание объекта-декора, который Мастер может заспавнить в мире (data/props/*.tres).
## Объект виден всем клиентам; если blocking = true, его клетка непроходима в бою
## (и учитывается при расстановке участников встречи).

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
## "box" — параллелепипед size, "cylinder" — цилиндр (радиус = size.x, высота = size.y).
@export_enum("box", "cylinder") var shape: String = "box"
@export var size: Vector3 = Vector3(0.9, 0.9, 0.9)
@export var color: Color = Color(0.48, 0.32, 0.19, 1.0)
## Занятая клетка непроходима в бою.
@export var blocking: bool = true
