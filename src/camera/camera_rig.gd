class_name CameraRig
extends Node3D
## 3D-камера с фиксированным углом обзора (yaw/pitch не меняются вводом).
## Режимы: FOLLOW — плавно следует за целью; FREE — панорамирование клавишами/мышью.
## Зум — только ограниченное изменение ортографического размера, угол остаётся прежним.
## Требует дочерний Camera3D с уникальным именем %Camera (см. camera_rig.tscn).


signal mode_changed(is_free: bool)
signal zoom_changed(ortho_size: float)

enum Mode { FOLLOW, FREE }

@export_group("Fixed View")
## Фиксированный поворот камеры вокруг вертикальной оси. Не изменяется вводом.
@export_range(-180.0, 180.0, 1.0) var yaw_degrees: float = 45.0
## Фиксированный наклон вниз. Не изменяется вводом.
@export_range(-85.0, -20.0, 1.0) var pitch_degrees: float = -45.0
@export var camera_distance: float = 40.0

@export_group("Follow")
@export var follow_enabled: bool = true
@export var follow_focus_offset: Vector3 = Vector3(0.0, 0.8, 0.0)
@export var follow_smoothing: float = 10.0

@export_group("Zoom")
@export var default_zoom_size: float = 14.0
@export var min_zoom_size: float = 9.0
@export var max_zoom_size: float = 20.0
@export var zoom_step: float = 1.0
@export var zoom_smoothing: float = 12.0

@export_group("Free Pan")
## Панорамирование клавишами (WASD/стрелки). Мастер может отключить его, пока ведёт вселённого NPC.
@export var pan_input_enabled: bool = true
@export var pan_speed: float = 18.0
@export var pan_smoothing: float = 12.0
@export var pan_bounds_min: Vector2 = Vector2(-20.0, -20.0)
@export var pan_bounds_max: Vector2 = Vector2(20.0, 20.0)

@export_group("Input Actions")
@export var input_enabled: bool = true
@export var toggle_free_action: StringName = &"camera_toggle_free"
@export var pan_left_action: StringName = &"camera_pan_left"
@export var pan_right_action: StringName = &"camera_pan_right"
@export var pan_up_action: StringName = &"camera_pan_up"
@export var pan_down_action: StringName = &"camera_pan_down"
@export var zoom_in_action: StringName = &"camera_zoom_in"
@export var zoom_out_action: StringName = &"camera_zoom_out"
@export var drag_action: StringName = &"camera_drag"

@onready var _camera: Camera3D = %Camera

var _mode: Mode = Mode.FOLLOW
var _follow_target: Node3D
var _focus_target: Vector3 = Vector3.ZERO
var _focus_current: Vector3 = Vector3.ZERO
var _zoom_target: float = 14.0
var _zoom_current: float = 14.0
var _view_basis: Basis = Basis.IDENTITY
var _ground_right: Vector3 = Vector3.RIGHT
var _ground_forward: Vector3 = Vector3.FORWARD
var _dragging: bool = false
var _shake_time_left: float = 0.0
var _shake_duration: float = 0.0
var _shake_strength: float = 0.0
var _shake_rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	min_zoom_size = minf(min_zoom_size, max_zoom_size)
	_zoom_target = clampf(default_zoom_size, min_zoom_size, max_zoom_size)
	_zoom_current = _zoom_target
	_view_basis = _build_fixed_view_basis()
	_ground_right = _project_on_ground(_view_basis.x).normalized()
	_ground_forward = _project_on_ground(-_view_basis.z).normalized()
	var start_y: float = follow_focus_offset.y
	_focus_target = _clamp_focus(Vector3(global_position.x, start_y, global_position.z))
	_focus_current = _focus_target
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.near = 0.05
	_camera.far = camera_distance * 4.0 + 50.0
	_camera.size = _zoom_current
	_camera.current = true
	_apply_camera_transform()


func _process(delta: float) -> void:
	var safe_delta: float = minf(delta, 0.1)
	if _mode == Mode.FOLLOW:
		if is_instance_valid(_follow_target):
			_focus_target = _compute_follow_focus()
	else:
		_apply_keyboard_pan(safe_delta)
		_focus_target = _clamp_focus(_focus_target)
	var current_smoothing: float = follow_smoothing if _mode == Mode.FOLLOW else pan_smoothing
	var focus_weight: float = 1.0 - exp(-maxf(current_smoothing, 0.001) * safe_delta)
	_focus_current = _focus_current.lerp(_focus_target, focus_weight)
	_focus_current = _clamp_focus(_focus_current)
	var zoom_weight: float = 1.0 - exp(-maxf(zoom_smoothing, 0.001) * safe_delta)
	_zoom_current = lerpf(_zoom_current, _zoom_target, zoom_weight)
	if _camera.size != _zoom_current:
		_camera.size = _zoom_current
	if _shake_time_left > 0.0:
		_shake_time_left = maxf(0.0, _shake_time_left - safe_delta)
	_apply_camera_transform()


## Короткая тряска камеры (попадание по герою игрока): strength — амплитуда в метрах, duration — секунды.
func add_shake(strength: float = 0.3, duration: float = 0.35) -> void:
	_shake_strength = maxf(_shake_strength * (_shake_time_left / maxf(_shake_duration, 0.001)), 0.0)
	_shake_strength = maxf(strength, _shake_strength)
	_shake_duration = maxf(duration, 0.01)
	_shake_time_left = _shake_duration


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event.is_action_pressed(toggle_free_action):
		if _mode == Mode.FREE or follow_enabled:
			set_free_mode(_mode != Mode.FREE)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(zoom_in_action):
		_apply_zoom_step(-zoom_step)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(zoom_out_action):
		_apply_zoom_step(zoom_step)
		get_viewport().set_input_as_handled()
		return
	if _mode != Mode.FREE:
		return
	if event.is_action_pressed(drag_action):
		_dragging = true
		get_viewport().set_input_as_handled()
		return
	if event.is_action_released(drag_action):
		_dragging = false
		return
	if _dragging and event is InputEventMouseMotion:
		var motion: InputEventMouseMotion = event
		var viewport_height: float = maxf(get_viewport().get_visible_rect().size.y, 1.0)
		var world_per_pixel: float = _zoom_target / viewport_height
		_focus_target -= _ground_right * motion.relative.x * world_per_pixel
		_focus_target += _ground_forward * motion.relative.y * world_per_pixel
		_focus_target = _clamp_focus(_focus_target)
		get_viewport().set_input_as_handled()


## Установить цель слежения. При snap=true камера сразу переносится к цели (только в FOLLOW).
func set_follow_target(target: Node3D, snap: bool = false) -> void:
	_follow_target = target
	if snap and _mode == Mode.FOLLOW and is_instance_valid(_follow_target):
		_focus_target = _compute_follow_focus()
		_focus_current = _focus_target
		_apply_camera_transform()


func set_free_mode(is_free: bool) -> void:
	if is_free and _mode == Mode.FREE:
		return
	if not is_free and _mode == Mode.FOLLOW:
		return
	if not is_free and not follow_enabled:
		return
	if is_free:
		_focus_target = _focus_current
		_dragging = false
	_mode = Mode.FREE if is_free else Mode.FOLLOW
	mode_changed.emit(_mode == Mode.FREE)


func is_free_mode() -> bool:
	return _mode == Mode.FREE


func get_mode() -> Mode:
	return _mode


func get_focus_target() -> Vector3:
	return _focus_target


func get_focus_current() -> Vector3:
	return _focus_current


func get_zoom_size() -> float:
	return _zoom_current


func get_zoom_target() -> float:
	return _zoom_target


func get_view_basis() -> Basis:
	return _view_basis


func get_ground_right() -> Vector3:
	return _ground_right


func get_ground_forward() -> Vector3:
	return _ground_forward


func _build_fixed_view_basis() -> Basis:
	var safe_pitch: float = clampf(pitch_degrees, -85.0, -20.0)
	return Basis.from_euler(
		Vector3(deg_to_rad(safe_pitch), deg_to_rad(yaw_degrees), 0.0),
		EULER_ORDER_YXZ
	)


func _project_on_ground(vector: Vector3) -> Vector3:
	return Vector3(vector.x, 0.0, vector.z)


func _compute_follow_focus() -> Vector3:
	var point: Vector3 = _follow_target.global_position + follow_focus_offset
	return _clamp_focus(point)


func _clamp_focus(point: Vector3) -> Vector3:
	return Vector3(
		clampf(point.x, pan_bounds_min.x, pan_bounds_max.x),
		point.y,
		clampf(point.z, pan_bounds_min.y, pan_bounds_max.y)
	)


func _apply_keyboard_pan(delta: float) -> void:
	if not pan_input_enabled:
		return
	var pan_input: Vector2 = Input.get_vector(
		pan_left_action, pan_right_action, pan_up_action, pan_down_action
	)
	if pan_input.length_squared() <= 0.0:
		return
	var pan_direction: Vector3 = _ground_right * pan_input.x - _ground_forward * pan_input.y
	_focus_target += pan_direction * pan_speed * delta


func _apply_zoom_step(amount: float) -> void:
	var next_zoom: float = clampf(_zoom_target + amount, min_zoom_size, max_zoom_size)
	if is_equal_approx(next_zoom, _zoom_target):
		return
	_zoom_target = next_zoom
	zoom_changed.emit(_zoom_target)


func _apply_camera_transform() -> void:
	var offset: Vector3 = Vector3.ZERO
	if _shake_time_left > 0.0 and _shake_duration > 0.0:
		var envelope: float = _shake_time_left / _shake_duration
		var amplitude: float = _shake_strength * envelope * envelope
		offset = (
			_view_basis.x * _shake_rng.randf_range(-1.0, 1.0)
			+ _view_basis.y * _shake_rng.randf_range(-1.0, 1.0)
		) * amplitude
	_camera.global_transform = Transform3D(_view_basis, _focus_current + _view_basis.z * camera_distance + offset)
