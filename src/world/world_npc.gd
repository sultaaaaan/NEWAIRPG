class_name WorldNpc
extends RefCounted
## Runtime-состояние локального NPC мира (M1.5). Владелец — WorldEntityRegistry (сервер).
## Поведение v0: патруль по точкам маршрута (туда-обратно) или стояние на месте;
## вселённый Мастером NPC (possessed) идёт по ручному вводу и не патрулирует.
## Полноценный A-Life (расписания, потребности, smart objects) — M1.6+.

const ARRIVE_EPSILON: float = 0.04
## Множитель скорости вселённого NPC (ручное ведение Мастера чуть быстрее патруля).
const MANUAL_SPEED_MULTIPLIER: float = 1.4

var id: String = ""
var archetype_id: String = ""
var display_name: String = ""
var description: String = ""
var hd: int = 1
var hp: int = 4
var max_hp: int = 4
var armor_class: int = 12
var attack_bonus: int = 1
var damage_sides: int = 6
var morale: int = 7
var move_speed: float = 3.0
var color: Color = Color(0.45, 0.62, 0.9, 1.0)
var tags: Array[String] = []

var position: Vector3 = Vector3.ZERO
var velocity: Vector3 = Vector3.ZERO
var yaw: float = 0.0
var patrol_points: Array[Vector3] = []
var patrol_index: int = 0
var patrol_direction: int = 1
var possessed: bool = false
var manual_input: Vector3 = Vector3.ZERO
var spawned_by_gm: bool = false


func step(delta: float, ai_enabled: bool) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	if safe_delta <= 0.0:
		return
	var desired_velocity: Vector3 = Vector3.ZERO
	if possessed:
		# Ручное управление Мастера работает и на паузе симуляции.
		desired_velocity = manual_input * move_speed * MANUAL_SPEED_MULTIPLIER
	elif ai_enabled:
		desired_velocity = _patrol_velocity()
	velocity = desired_velocity
	if velocity.length_squared() > 0.000001:
		var next_position: Vector3 = position + velocity * safe_delta
		next_position.x = clampf(next_position.x, -HeroMotion.BOUNDS_HALF_EXTENT, HeroMotion.BOUNDS_HALF_EXTENT)
		next_position.z = clampf(next_position.z, -HeroMotion.BOUNDS_HALF_EXTENT, HeroMotion.BOUNDS_HALF_EXTENT)
		next_position.y = 0.0
		position = next_position
		yaw = atan2(-velocity.x, -velocity.z)


func _patrol_velocity() -> Vector3:
	if patrol_points.size() < 2:
		return Vector3.ZERO
	var target: Vector3 = patrol_points[clampi(patrol_index, 0, patrol_points.size() - 1)]
	var to_target: Vector3 = Vector3(target.x - position.x, 0.0, target.z - position.z)
	if to_target.length() <= ARRIVE_EPSILON:
		_advance_patrol_point()
		target = patrol_points[clampi(patrol_index, 0, patrol_points.size() - 1)]
		to_target = Vector3(target.x - position.x, 0.0, target.z - position.z)
	if to_target.length_squared() <= 0.000001:
		return Vector3.ZERO
	return to_target.normalized() * move_speed


func _advance_patrol_point() -> void:
	if patrol_points.size() < 2:
		return
	# Если точек ровно две — идём «туда-обратно»; для большего маршрута — по кругу.
	if patrol_points.size() == 2:
		patrol_index = 1 - clampi(patrol_index, 0, 1)
		return
	patrol_index = (patrol_index + patrol_direction + patrol_points.size()) % patrol_points.size()


## После освобождения NPC возвращается к ближайшей точке маршрута.
func resume_patrol_from_nearest() -> void:
	if patrol_points.size() < 2:
		return
	var best_index: int = 0
	var best_distance: float = 1e20
	for index: int in range(patrol_points.size()):
		var point: Vector3 = patrol_points[index]
		var dist: float = Vector2(point.x - position.x, point.z - position.z).length_squared()
		if dist < best_distance:
			best_distance = dist
			best_index = index
	patrol_index = best_index


func cell() -> Vector2i:
	return GridMetrics.world_to_cell(position)
