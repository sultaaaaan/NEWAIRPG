class_name FreeRoamController
extends Node3D
## Свободное перемещение вне боя: 8 направлений относительно камеры, без привязки к сетке.
## Камера не меняется: используются только её горизонтальные оси (ground_right/ground_forward).
## В бою этот контроллер не используется — там пошаговое перемещение по сетке 5 футов.


@export_group("Movement")
@export var move_speed: float = HeroMotion.MOVE_SPEED
@export var acceleration: float = HeroMotion.ACCELERATION
@export var deceleration: float = HeroMotion.DECELERATION
@export var movement_bounds_half_extent: float = HeroMotion.BOUNDS_HALF_EXTENT
@export var input_enabled: bool = true

@export_group("Facing")
## Скорость доворота модели к направлению движения. 1080°/с = 90° примерно за 0,083 с.
@export var turn_speed_degrees: float = HeroMotion.TURN_SPEED_DEGREES

@export_group("Input Actions")
@export var move_left_action: StringName = &"move_left"
@export var move_right_action: StringName = &"move_right"
@export var move_up_action: StringName = &"move_up"
@export var move_down_action: StringName = &"move_down"

## Камера, относительно экранных осей которой считается движение.
var camera_rig: CameraRig
## Текущая скорость на плоскости XZ (м/с).
var velocity: Vector3 = Vector3.ZERO
## Направление ввода, переведённое в мировые координаты (единичный вектор или ноль).
var move_direction: Vector3 = Vector3.ZERO


func _physics_process(delta: float) -> void:
	if camera_rig == null:
		return
	var input_vector: Vector2 = Vector2.ZERO
	if input_enabled and not camera_rig.is_free_mode():
		input_vector = Input.get_vector(
			move_left_action, move_right_action, move_up_action, move_down_action
		)
	move_direction = compute_world_direction(input_vector)
	var target_velocity: Vector3 = move_direction * move_speed
	var rate: float = acceleration if move_direction.length_squared() > 0.0 else deceleration
	velocity = velocity.move_toward(target_velocity, rate * maxf(delta, 0.0))
	if velocity.length_squared() < 0.000001:
		velocity = Vector3.ZERO
	if velocity.length_squared() > 0.0:
		var next_position: Vector3 = global_position + velocity * delta
		next_position.x = clampf(next_position.x, -movement_bounds_half_extent, movement_bounds_half_extent)
		next_position.z = clampf(next_position.z, -movement_bounds_half_extent, movement_bounds_half_extent)
		global_position = next_position
	if move_direction.length_squared() > 0.0:
		_turn_towards(move_direction, delta)


## Перевод экранного ввода (x — вправо, y — вниз) в горизонтальное мировое направление.
## W = вперёд по камере, D = вправо по экрану; диагонали нормализуются (скорость не растёт).
func compute_world_direction(input_vector: Vector2) -> Vector3:
	return HeroInput.camera_relative_direction(camera_rig, input_vector)


## Мгновенно повернуть модель «лицом» в заданную горизонтальную сторону (локальный -Z — вперёд).
func set_facing_direction(direction: Vector3) -> void:
	var flat_direction: Vector3 = Vector3(direction.x, 0.0, direction.z)
	if flat_direction.length_squared() <= 0.000001:
		return
	flat_direction = flat_direction.normalized()
	rotation = Vector3(0.0, atan2(-flat_direction.x, -flat_direction.z), 0.0)


func is_moving() -> bool:
	return velocity.length_squared() > 0.0001


func _turn_towards(direction: Vector3, delta: float) -> void:
	var target_yaw: float = atan2(-direction.x, -direction.z)
	var max_step: float = deg_to_rad(turn_speed_degrees) * delta
	rotation.y = rotate_toward(rotation.y, target_yaw, max_step)
