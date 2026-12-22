class_name HeroMotionState
extends RefCounted
## Состояние движения героя в исследовании (общее для серверной симуляции и предсказания клиента).

var position: Vector3 = Vector3.ZERO
var velocity: Vector3 = Vector3.ZERO
var yaw: float = 0.0


func copy() -> HeroMotionState:
	var result: HeroMotionState = HeroMotionState.new()
	result.position = position
	result.velocity = velocity
	result.yaw = yaw
	return result


static func from_snapshot_entry(entry: Dictionary) -> HeroMotionState:
	var state: HeroMotionState = HeroMotionState.new()
	var position_value: Variant = entry.get("p", Vector3.ZERO)
	if position_value is Vector3:
		state.position = position_value
	var velocity_value: Variant = entry.get("v", Vector3.ZERO)
	if velocity_value is Vector3:
		state.velocity = velocity_value
	state.yaw = float(entry.get("yaw", 0.0))
	return state
