class_name WorldProp
extends RefCounted
## Runtime-состояние объекта в мире (M1.5): заспавненный Мастером ящик, бочка, колонна и т.п.
## Объект видят все клиенты; если blocking = true, его клетка непроходима в бою.

var id: String = ""
var prop_id: String = ""
var display_name: String = ""
var description: String = ""
var shape: String = "box"
var size: Vector3 = Vector3(0.9, 0.9, 0.9)
var color: Color = Color(0.48, 0.32, 0.19, 1.0)
var blocking: bool = true
var position: Vector3 = Vector3.ZERO
var yaw: float = 0.0
var spawned_by_gm: bool = false


func cell() -> Vector2i:
	return GridMetrics.world_to_cell(position)
