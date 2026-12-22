class_name LocalHeroPredictor
extends Node
## Локальное предсказание движения героя (клиентская отзывчивость) + сверка со снапшотами сервера.
## Каждый физический тик: читает 8-way ввод относительно камеры, применяет HeroMotion,
## сохраняет историю предсказаний и отправляет (seq, направление) через NetSession.
## При снапшоте сервера: берёт авторитетное состояние для своего ack-seq и переигрывает
## ещё не подтверждённые локальные вводы. Сервер остаётся единственным источником скорости/границ.

const MAX_HISTORY_ENTRIES: int = 180

@export var input_enabled: bool = true
@export var move_left_action: StringName = &"move_left"
@export var move_right_action: StringName = &"move_right"
@export var move_up_action: StringName = &"move_up"
@export var move_down_action: StringName = &"move_down"

var peer_id: int = 0

var _hero: HeroPlaceholder = null
var _camera_rig: CameraRig = null
var _predicted_state: HeroMotionState = HeroMotionState.new()
var _input_seq: int = 0
var _history: Array[Dictionary] = []
var _pending_server_entry: Dictionary = {}
var _active: bool = false


func configure(
	hero: HeroPlaceholder, camera_rig: CameraRig, local_peer_id: int, spawn_slot: int
) -> void:
	_hero = hero
	_camera_rig = camera_rig
	peer_id = local_peer_id
	_predicted_state = HeroSpawnLayout.initial_state(spawn_slot)
	_input_seq = 0
	_history.clear()
	_pending_server_entry = {}
	_active = true
	_apply_state_to_hero()
	if not NetSession.world_state_changed.is_connected(_on_world_state_changed):
		NetSession.world_state_changed.connect(_on_world_state_changed)


func _exit_tree() -> void:
	if NetSession.world_state_changed.is_connected(_on_world_state_changed):
		NetSession.world_state_changed.disconnect(_on_world_state_changed)


func _physics_process(delta: float) -> void:
	if not _active or _hero == null or not is_instance_valid(_hero):
		return
	if not _pending_server_entry.is_empty():
		_reconcile(_pending_server_entry)
		_pending_server_entry = {}

	var input_vector: Vector2 = Vector2.ZERO
	if input_enabled and _camera_rig != null and not _camera_rig.is_free_mode():
		input_vector = Input.get_vector(
			move_left_action, move_right_action, move_up_action, move_down_action
		)
	var desired_direction: Vector3 = HeroInput.camera_relative_direction(_camera_rig, input_vector)

	_input_seq += 1
	HeroMotion.step(_predicted_state, desired_direction, delta)
	_history.append({
		"seq": _input_seq,
		"direction": desired_direction,
		"state": _predicted_state.copy(),
	})
	if _history.size() > MAX_HISTORY_ENTRIES:
		_history.pop_front()
	_apply_state_to_hero()
	NetSession.send_move_input(_input_seq, desired_direction)


## Пауза/возобновление предсказания (на время пошагового боя ввод свободного движения не идёт).
func set_active(active: bool) -> void:
	_active = active
	if not _active:
		_pending_server_entry = {}


func is_active() -> bool:
	return _active


## Синхронизировать предсказание с авторитетным состоянием из снапшота мира (после боя):
## история вводов очищается, позиция/поворот берутся у сервера.
func resync_from_snapshot(server_entry: Dictionary) -> void:
	_pending_server_entry = {}
	_history.clear()
	_predicted_state = HeroMotionState.from_snapshot_entry(server_entry)
	_apply_state_to_hero()


func get_predicted_state() -> HeroMotionState:
	return _predicted_state


func get_input_seq() -> int:
	return _input_seq


func get_history_size() -> int:
	return _history.size()


func _on_world_state_changed(world_snapshot: Dictionary) -> void:
	if not _active:
		return
	if _hero == null or not is_instance_valid(_hero):
		return
	var heroes: Dictionary = world_snapshot.get("heroes", {})
	if not heroes.has(peer_id):
		return
	var entry_variant: Variant = heroes[peer_id]
	if entry_variant is Dictionary:
		_pending_server_entry = entry_variant


func _reconcile(server_entry: Dictionary) -> void:
	var ack_seq: int = int(server_entry.get("ack", 0))
	if ack_seq <= 0 or ack_seq > _input_seq:
		return
	var server_state: HeroMotionState = HeroMotionState.from_snapshot_entry(server_entry)
	var result: Dictionary = HeroMotion.reconcile_prediction(server_state, ack_seq, _history)
	var corrected_state: Variant = result.get("state", server_state)
	if corrected_state is HeroMotionState:
		_predicted_state = corrected_state
	var corrected_history: Variant = result.get("history", [])
	if corrected_history is Array:
		var typed_history: Array[Dictionary] = []
		for entry_variant: Variant in corrected_history:
			if entry_variant is Dictionary:
				typed_history.append(entry_variant)
		_history = typed_history
	_apply_state_to_hero()


func _apply_state_to_hero() -> void:
	if _hero == null or not is_instance_valid(_hero):
		return
	_hero.global_position = _predicted_state.position
	_hero.rotation.y = _predicted_state.yaw
