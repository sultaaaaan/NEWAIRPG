extends Node3D
## M1.2–M1.4: общий мир после старта лобби с синхронизируемым движением героев и пошаговым боем.
## Спавнит placeholder-героев для игроков из авторитетного снапшота NetSession.
## Локальный игрок: 8-way ввод относительно камеры + предсказание (LocalHeroPredictor),
## сервер (NetSession + MovementSimulation) — источник правды. Удалённые герои плавно
## интерполируются к последним снапшотам (≈20 Гц). Мастер и наблюдатель получают свободную камеру.
## M1.3: панель HeroPanel показывает создание героя/лист героя/партию (клавиша C).
## M1.4: бой v0 — отмеченная зона триггера, фигурки противников, панель CombatPanel (справа),
## клик по подсвеченной клетке — перемещение; на время боя свободное движение и предсказание на паузе.
## M1.5: GM-консоль — фигурки NPC (патруль/вселение Мастера), заспавненные объекты, пауза симуляции
## (индикатор + пауза предсказания), баннер сообщений Мастера, ручное ведение вселённого NPC с камерой-слежением.
## M1.5+: аура боя — только участники боя ходят по очереди; герои вне ауры двигаются в реальном времени,
## аура нарисована на земле шейдером (shaders/combat_aura.gdshader), вход в ауру вводит в очередь.

const WORLD_HALF_CELLS: int = ArenaLayout.HALF_EXTENT
const GROUND_LEVEL: float = 0.0
const AURA_MARKER_Y: float = 0.012
const GRID_LINE_Y: float = 0.02
const TRIGGER_MARKER_Y: float = 0.035
const MAX_AURA_SOURCES: int = 24
const COMBAT_AURA_SHADER_PATH: String = "res://shaders/combat_aura.gdshader"
const HIT_VIGNETTE_SHADER_PATH: String = "res://shaders/hit_vignette.gdshader"
## Скорость анимации перемещения героя по маршруту в бою: секунд на клетку.
const COMBAT_HERO_STEP_SECONDS: float = 0.12
const CAMERA_HERO_FOCUS_HEIGHT: float = 0.85
const REMOTE_SMOOTHING: float = 14.0
const COLOR_NOTICE_NORMAL: Color = Color(0.8, 0.86, 0.95, 1.0)
const COLOR_NOTICE_ERROR: Color = Color(0.96, 0.57, 0.5, 1.0)

@export_file("*.tscn") var main_menu_scene_path: String = ""
@export var hero_scene: PackedScene

@onready var _camera_rig: CameraRig = %CameraRig
@onready var _heroes_root: Node3D = %Heroes
@onready var _enemies_root: Node3D = %Enemies
@onready var _npcs_root: Node3D = %Npcs
@onready var _spawned_props_root: Node3D = %SpawnedProps
@onready var _hud: CanvasLayer = %HUD
@onready var _session_label: Label = %SessionLabel
@onready var _role_label: Label = %RoleLabel
@onready var _notice_label: Label = %NoticeLabel
@onready var _help_label: Label = %HelpLabel
@onready var _leave_button: Button = %LeaveButton
@onready var _pause_label: Label = %PauseLabel
@onready var _gm_notice_label: Label = %GmNoticeLabel

var _heroes: Dictionary = {}  # int peer_id -> HeroPlaceholder
var _remote_targets: Dictionary = {}  # int peer_id -> { "position": Vector3, "yaw": float }
var _enemies: Dictionary = {}  # String combatant_id -> HeroPlaceholder
var _enemy_targets: Dictionary = {}  # String combatant_id -> { "position": Vector3, "yaw": float }
## Анимация перемещения героев в бою по маршруту: peer_id -> { "points": Array[Vector3], "index": int, "yaw": float }.
var _combat_hero_anims: Dictionary = {}
## Последняя известная боевая клетка героя-участника: peer_id -> Vector2i.
var _combat_cells: Dictionary = {}
## Последний обработанный seq журнала боя (для эффектов попаданий/промахов).
var _last_combat_log_seq: int = 0
var _hit_vignette: ColorRect = null
var _hit_vignette_material: ShaderMaterial = null
var _hit_vignette_tween: Tween = null
var _npcs: Dictionary = {}  # String npc_id -> HeroPlaceholder (M1.5)
var _npc_targets: Dictionary = {}  # String npc_id -> { "position": Vector3, "yaw": float }
var _props: Dictionary = {}  # String prop_id -> Node3D (M1.5)
var _local_hero: HeroPlaceholder = null
var _local_predictor: LocalHeroPredictor = null
var _camera_target_peer_id: int = -1
var _hero_panel: HeroPanel = null
var _combat_panel: CombatPanel = null
var _gm_console: GmConsole = null
var _trigger_marker: Node3D = null
var _combat_aura_instance: MeshInstance3D = null
var _combat_aura_material: ShaderMaterial = null
var _combat_active: bool = false
## Участники боя-герои (peer_id -> true) по последнему снапшоту боя.
var _combatant_peers: Dictionary = {}
## Локальный герой сейчас в пошаговом бою (в очереди), а не в реальном времени.
var _local_in_combat: bool = false
var _resync_after_combat: bool = false
var _paused_by_gm: bool = false
var _gm_possessed_id: String = ""
var _gm_input_seq: int = 0
var _gm_notice_until_ms: int = 0
var _transitioning: bool = false


func _ready() -> void:
	if NetSession.phase != NetSession.Phase.IN_SESSION or NetSession.snapshot.is_empty():
		_go_to_menu_deferred()
		return
	_build_environment()
	_build_ground()
	_build_grid_lines()
	_build_props()
	_build_trigger_marker()
	_build_combat_aura()
	_configure_camera_bounds()
	_build_hit_vignette()
	_hero_panel = HeroPanel.new()
	_hero_panel.name = "HeroPanel"
	_hud.add_child(_hero_panel)
	_combat_panel = CombatPanel.new()
	_combat_panel.name = "CombatPanel"
	_hud.add_child(_combat_panel)
	# M1.5: консоль Мастера создаётся только для роли gm.
	if NetSession.get_local_role_string() == SessionService.ROLE_GM:
		_gm_console = GmConsole.new()
		_gm_console.name = "GmConsole"
		_gm_console.world = self
		_hud.add_child(_gm_console)
		if _hero_panel.visible:
			_hero_panel.hide_panel()
	_leave_button.pressed.connect(_on_leave_pressed)
	NetSession.state_changed.connect(_on_state_changed)
	NetSession.session_ended.connect(_on_session_ended)
	NetSession.error_occurred.connect(_on_net_error)
	NetSession.world_state_changed.connect(_on_world_state_changed)
	NetSession.hero_roster_changed.connect(_on_hero_roster_changed)
	NetSession.encounter_changed.connect(_on_encounter_changed)
	NetSession.world_info_changed.connect(_on_world_info_changed)
	NetSession.gm_notice.connect(_on_gm_notice)
	_on_state_changed(NetSession.snapshot)
	if not NetSession.latest_encounter.is_empty():
		_on_encounter_changed(NetSession.latest_encounter)
	if not NetSession.latest_world_info.is_empty():
		_on_world_info_changed(NetSession.latest_world_info)
	if not NetSession.latest_world_snapshot.is_empty():
		_on_world_state_changed(NetSession.latest_world_snapshot)


func _process(delta: float) -> void:
	_smooth_remote_heroes(delta)
	_advance_combat_hero_anims(delta)
	_smooth_enemies(delta)
	_smooth_npcs(delta)
	_update_gm_notice_expiry()


func _physics_process(_delta: float) -> void:
	_send_gm_possession_input()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_hero_panel") and not event.is_echo():
		if _hero_panel != null:
			if _hero_panel.visible:
				_hero_panel.hide_panel()
			else:
				if _gm_console != null and _gm_console.visible:
					_gm_console.visible = false
				_hero_panel.toggle_panel()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(&"toggle_gm_console") and not event.is_echo():
		if _gm_console != null:
			if not _gm_console.visible and _hero_panel != null and _hero_panel.visible:
				_hero_panel.hide_panel()
			_gm_console.toggle_panel()
			get_viewport().set_input_as_handled()
		return
	if _combat_active and _local_in_combat and event is InputEventMouseButton:
		var mouse_event: InputEventMouseButton = event
		if mouse_event.button_index == MOUSE_BUTTON_LEFT and mouse_event.pressed and not _camera_rig.is_free_mode():
			var cell: Vector2i = _cell_under_screen_point(mouse_event.position)
			if request_move_click(cell):
				get_viewport().set_input_as_handled()


## --- События сети ---

func _on_hero_roster_changed(_roster: Dictionary) -> void:
	if _transitioning:
		return
	_sync_predictor_with_hero_state()
	# Успешное действие с героем сбрасывает старую ошибку в HUD (панель обновляется сама).
	_refresh_hud(NetSession.snapshot)


func _on_state_changed(current_snapshot: Dictionary) -> void:
	if _transitioning:
		return
	if str(current_snapshot.get("phase", "")) != SessionService.PHASE_IN_SESSION:
		return
	_sync_heroes()
	_configure_camera_for_local()
	_refresh_hud(current_snapshot)


func _on_session_ended(_reason: String, _was_error: bool) -> void:
	_go_to_menu_deferred()


func _on_net_error(message: String) -> void:
	_notice_label.text = message
	_notice_label.add_theme_color_override("font_color", COLOR_NOTICE_ERROR)


func _on_leave_pressed() -> void:
	if _transitioning:
		return
	NetSession.leave_session()


## --- Герои (M1.2) ---

func _sync_heroes() -> void:
	var players: Array[Dictionary] = NetSession.get_players()
	var active_peer_ids: Array[int] = []
	for participant: Dictionary in players:
		var peer_id: int = int(participant.get("peer_id", 0))
		active_peer_ids.append(peer_id)
		if not _heroes.has(peer_id):
			_heroes[peer_id] = _spawn_hero(participant)
		else:
			var existing: HeroPlaceholder = _heroes[peer_id]
			if (
				existing.player_slot != int(participant.get("slot", 0))
				or existing.display_name != str(participant.get("name", ""))
			):
				existing.setup(participant)
	for peer_key: Variant in _heroes.keys():
		var existing_peer_id: int = int(peer_key)
		if not active_peer_ids.has(existing_peer_id):
			var removed_hero: HeroPlaceholder = _heroes[existing_peer_id]
			_heroes.erase(existing_peer_id)
			_remote_targets.erase(existing_peer_id)
			if is_instance_valid(removed_hero):
				removed_hero.queue_free()


func _spawn_hero(participant: Dictionary) -> HeroPlaceholder:
	var peer_id: int = int(participant.get("peer_id", 0))
	var slot: int = clampi(int(participant.get("slot", 1)), 1, HeroSpawnLayout.SPAWN_CELLS.size())
	var hero: HeroPlaceholder = _instantiate_placeholder()
	hero.name = "Hero_%d" % peer_id
	_heroes_root.add_child(hero)
	hero.global_position = HeroSpawnLayout.spawn_position(slot)
	hero.rotation = Vector3(0.0, HeroSpawnLayout.spawn_yaw(slot), 0.0)
	hero.setup(participant)
	_remote_targets[peer_id] = {
		"position": hero.global_position,
		"yaw": hero.rotation.y,
	}
	return hero


func _instantiate_placeholder() -> HeroPlaceholder:
	var placeholder: HeroPlaceholder = null
	if hero_scene != null:
		placeholder = hero_scene.instantiate() as HeroPlaceholder
	if placeholder == null:
		push_error("WorldScene: hero_scene не назначена или не является HeroPlaceholder")
		placeholder = HeroPlaceholder.new()
	return placeholder


func _configure_camera_for_local() -> void:
	var local_role: String = NetSession.get_local_role_string()
	var local_peer_id: int = NetSession.local_peer_id
	if local_role == SessionService.ROLE_PLAYER:
		_local_hero = _heroes.get(local_peer_id) as HeroPlaceholder
		if _local_hero != null:
			_camera_rig.follow_enabled = true
			if _camera_target_peer_id != local_peer_id:
				_camera_rig.set_follow_target(_local_hero, true)
				_camera_target_peer_id = local_peer_id
			else:
				_camera_rig.set_follow_target(_local_hero, false)
			_ensure_local_predictor(local_peer_id)
		else:
			_configure_camera_for_non_player(local_peer_id)
	else:
		_configure_camera_for_non_player(local_peer_id)


func _ensure_local_predictor(local_peer_id: int) -> void:
	if _local_predictor != null or _local_hero == null:
		return
	var local_participant: Dictionary = NetSession.get_local_participant()
	var slot: int = int(local_participant.get("slot", 1))
	_local_predictor = LocalHeroPredictor.new()
	_local_predictor.name = "LocalHeroPredictor"
	add_child(_local_predictor)
	_local_predictor.configure(_local_hero, _camera_rig, local_peer_id, slot)
	if _combat_active:
		_local_predictor.set_active(false)
	else:
		_sync_predictor_with_hero_state()


func _configure_camera_for_non_player(local_peer_id: int) -> void:
	_local_hero = null
	if _camera_target_peer_id != local_peer_id:
		_camera_rig.follow_enabled = false
		_camera_rig.set_follow_target(null, false)
		_camera_rig.set_free_mode(true)
		_camera_target_peer_id = local_peer_id


## Предсказание локального героя активно в реальном времени: не для участника пошагового боя,
## не на паузе Мастера, не в момент пост-боевой синхронизации и пока герой в сознании (HP > 0).
## Герой вне ауры боя продолжает ходить в реальном времени, даже пока другие дерутся.
func _sync_predictor_with_hero_state() -> void:
	if _local_predictor == null:
		return
	var in_combat: bool = _combat_active and _local_in_combat
	var should_run: bool = (
		not in_combat and not _paused_by_gm and not _resync_after_combat and _local_hero_can_move()
	)
	if not should_run:
		if _local_predictor.is_active():
			_local_predictor.set_active(false)
		return
	if not _local_predictor.is_active():
		var heroes_state: Dictionary = NetSession.latest_world_snapshot.get("heroes", {})
		if heroes_state.has(_local_predictor.peer_id) and heroes_state[_local_predictor.peer_id] is Dictionary:
			_local_predictor.resync_from_snapshot(heroes_state[_local_predictor.peer_id] as Dictionary)
		_local_predictor.set_active(true)


func _local_hero_can_move() -> bool:
	if _local_predictor == null:
		return false
	var heroes: Dictionary = NetSession.latest_hero_roster.get("heroes", {})
	var entry: Dictionary = heroes.get(_local_predictor.peer_id, {}) as Dictionary
	if entry.is_empty():
		# Герой ещё не подтверждён (черновик) — движение в исследовании доступно.
		return true
	return int(entry.get("hp", 1)) > 0


func _on_world_state_changed(world_snapshot: Dictionary) -> void:
	if _transitioning:
		return
	_update_npc_targets(world_snapshot)
	if _resync_after_combat:
		_resync_after_combat = false
		_resume_after_combat(world_snapshot)
		return
	var heroes_state: Dictionary = world_snapshot.get("heroes", {})
	for peer_key: Variant in heroes_state.keys():
		var peer_id: int = int(peer_key)
		if not _heroes.has(peer_id):
			continue
		# Участники пошагового боя двигаются по снапшоту боя (клетки), а не по 20-Гц снапшоту мира;
		# свободные герои вне ауры обновляются из снапшота мира как обычно.
		if _combat_active and _combatant_peers.has(peer_id):
			continue
		if _local_predictor != null and _local_predictor.is_active() and peer_id == _local_predictor.peer_id:
			continue
		var entry_variant: Variant = heroes_state[peer_key]
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var position_value: Variant = entry.get("p", Vector3.ZERO)
		if not (position_value is Vector3):
			continue
		_remote_targets[peer_id] = {
			"position": position_value,
			"yaw": float(entry.get("yaw", 0.0)),
		}


## После боя: синхронизировать предсказание с первым пост-боевым снапшотом мира и возобновить движение.
func _resume_after_combat(world_snapshot: Dictionary) -> void:
	if _local_predictor == null:
		return
	var heroes_state: Dictionary = world_snapshot.get("heroes", {})
	var own_variant: Variant = heroes_state.get(_local_predictor.peer_id, null)
	if own_variant is Dictionary:
		_local_predictor.resync_from_snapshot(own_variant as Dictionary)
	_local_predictor.set_active(false)
	_sync_predictor_with_hero_state()


func _smooth_remote_heroes(delta: float) -> void:
	if _remote_targets.is_empty():
		return
	var weight: float = 1.0 - exp(-REMOTE_SMOOTHING * delta)
	for peer_key: Variant in _remote_targets.keys():
		var peer_id: int = int(peer_key)
		if _local_predictor != null and _local_predictor.is_active() and peer_id == _local_predictor.peer_id:
			continue
		# Герой в бою сейчас идёт по маршруту — им управляет _advance_combat_hero_anims.
		if _combat_hero_anims.has(peer_id):
			continue
		var hero_variant: Variant = _heroes.get(peer_id)
		if not (hero_variant is HeroPlaceholder):
			continue
		var hero: HeroPlaceholder = hero_variant
		var target: Dictionary = _remote_targets[peer_id]
		var target_position: Vector3 = target["position"]
		hero.global_position = hero.global_position.lerp(target_position, weight)
		hero.rotation.y = lerp_angle(hero.rotation.y, float(target["yaw"]), weight)


## --- M1.5: мир Мастера — NPC, объекты, пауза, вселение, сообщения ---

func _on_world_info_changed(world_info: Dictionary) -> void:
	if _transitioning or world_info.is_empty():
		return
	_sync_npcs(world_info)
	_sync_props(world_info)
	var paused_now: bool = bool(world_info.get("paused", false))
	if paused_now != _paused_by_gm:
		_paused_by_gm = paused_now
		if _pause_label != null:
			_pause_label.visible = _paused_by_gm
		_sync_predictor_with_hero_state()
	var possessed_now: String = str(world_info.get("possessed", ""))
	if possessed_now != _gm_possessed_id:
		_apply_possession_change(possessed_now)
	_refresh_hud(NetSession.snapshot)


func _sync_npcs(world_info: Dictionary) -> void:
	var npcs_info: Dictionary = world_info.get("npcs", {}) as Dictionary
	var active_ids: Array[String] = []
	for id_variant: Variant in world_info.get("order", []) as Array:
		var npc_id: String = str(id_variant)
		if not npcs_info.has(npc_id):
			continue
		active_ids.append(npc_id)
		var npc: Dictionary = npcs_info[npc_id] as Dictionary
		var node: HeroPlaceholder = _npcs.get(npc_id) as HeroPlaceholder
		var color: Color = npc.get("color", Color(0.45, 0.62, 0.9, 1.0)) as Color
		if node == null:
			node = _instantiate_placeholder()
			node.name = "Npc_%s" % npc_id.replace(":", "_")
			_npcs_root.add_child(node)
			node.setup_world_actor(npc_id, str(npc.get("name", "NPC")), color)
			var npc_cell: Vector2i = npc.get("cell", Vector2i.ZERO) as Vector2i
			node.global_position = GridMetrics.cell_center(npc_cell)
			_npc_targets[npc_id] = {"position": node.global_position, "yaw": node.rotation.y}
			_npcs[npc_id] = node
		node.update_world_actor_view(str(npc.get("name", "NPC")), color, bool(npc.get("possessed", false)))
	for existing_key: Variant in _npcs.keys():
		var existing_id: String = str(existing_key)
		if not active_ids.has(existing_id):
			var stale: HeroPlaceholder = _npcs[existing_id] as HeroPlaceholder
			_npcs.erase(existing_id)
			_npc_targets.erase(existing_id)
			if is_instance_valid(stale):
				stale.queue_free()


func _sync_props(world_info: Dictionary) -> void:
	var props_info: Dictionary = world_info.get("props", {}) as Dictionary
	for id_variant: Variant in world_info.get("order", []) as Array:
		var prop_id: String = str(id_variant)
		if not props_info.has(prop_id) or _props.has(prop_id):
			continue
		var prop: Dictionary = props_info[prop_id] as Dictionary
		var node: Node3D = _build_spawned_prop_node(prop)
		_spawned_props_root.add_child(node)
		_props[prop_id] = node
	for existing_key: Variant in _props.keys():
		var existing_id: String = str(existing_key)
		if not props_info.has(existing_id):
			var stale_node: Node3D = _props[existing_id] as Node3D
			_props.erase(existing_id)
			if is_instance_valid(stale_node):
				stale_node.queue_free()


func _build_spawned_prop_node(prop: Dictionary) -> Node3D:
	var shape: String = str(prop.get("shape", "box"))
	var size: Vector3 = prop.get("size", Vector3(0.9, 0.9, 0.9)) as Vector3
	var color: Color = prop.get("color", Color(0.48, 0.32, 0.19, 1.0)) as Color
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.85
	var mesh: PrimitiveMesh = null
	if shape == "cylinder":
		var cylinder: CylinderMesh = CylinderMesh.new()
		cylinder.top_radius = size.x
		cylinder.bottom_radius = size.x
		cylinder.height = size.y
		mesh = cylinder
	else:
		var box: BoxMesh = BoxMesh.new()
		box.size = size
		mesh = box
	mesh.material = material
	var instance: MeshInstance3D = MeshInstance3D.new()
	instance.name = "SpawnedProp_%s" % str(prop.get("id", "prop")).replace(":", "_")
	instance.mesh = mesh
	var prop_position: Vector3 = prop.get("position", Vector3.ZERO) as Vector3
	instance.position = Vector3(prop_position.x, GROUND_LEVEL + size.y * 0.5, prop_position.z)
	instance.rotation.y = float(prop.get("yaw", 0.0))
	return instance


func _update_npc_targets(world_snapshot: Dictionary) -> void:
	var npcs_state: Dictionary = world_snapshot.get("npcs", {}) as Dictionary
	for npc_key: Variant in npcs_state.keys():
		var npc_id: String = str(npc_key)
		var entry_variant: Variant = npcs_state[npc_key]
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var position_value: Variant = entry.get("p", Vector3.ZERO)
		if position_value is Vector3:
			_npc_targets[npc_id] = {"position": position_value, "yaw": float(entry.get("yaw", 0.0))}


func _smooth_npcs(delta: float) -> void:
	if _npc_targets.is_empty():
		return
	var weight: float = 1.0 - exp(-REMOTE_SMOOTHING * delta)
	for npc_key: Variant in _npc_targets.keys():
		var npc_id: String = str(npc_key)
		var node_variant: Variant = _npcs.get(npc_id)
		if not (node_variant is HeroPlaceholder):
			continue
		var node: HeroPlaceholder = node_variant as HeroPlaceholder
		var target: Dictionary = _npc_targets[npc_id]
		var target_position: Vector3 = target["position"] as Vector3
		node.global_position = node.global_position.lerp(target_position, weight)
		node.rotation.y = lerp_angle(node.rotation.y, float(target["yaw"]), weight)


## Вселение Мастера: камера следует за вселённым NPC, WASD ведёт его; при освобождении — свободная камера.
func _apply_possession_change(new_id: String) -> void:
	_gm_possessed_id = new_id
	_gm_input_seq = 0
	if NetSession.get_local_role_string() != SessionService.ROLE_GM:
		return
	var local_peer_id: int = NetSession.local_peer_id
	if not new_id.is_empty() and _npcs.has(new_id):
		var npc_node: HeroPlaceholder = _npcs[new_id] as HeroPlaceholder
		_camera_rig.pan_input_enabled = false
		_camera_rig.follow_enabled = true
		_camera_rig.set_free_mode(false)
		_camera_rig.set_follow_target(npc_node, true)
		_camera_target_peer_id = -1
	else:
		_camera_rig.pan_input_enabled = true
		_camera_rig.follow_enabled = false
		_camera_rig.set_follow_target(null, false)
		_camera_rig.set_free_mode(true)
		_camera_target_peer_id = local_peer_id


## Ручной ввод вселённого NPC: 8-way относительно камеры, отправляется каждый физический тик (как у героя).
func _send_gm_possession_input() -> void:
	if _gm_console == null or _gm_possessed_id.is_empty():
		return
	if NetSession.get_local_role_string() != SessionService.ROLE_GM:
		return
	var input_vector: Vector2 = Vector2.ZERO
	if not _camera_rig.is_free_mode():
		input_vector = Input.get_vector(&"move_left", &"move_right", &"move_up", &"move_down")
	var direction: Vector3 = HeroInput.camera_relative_direction(_camera_rig, input_vector)
	_gm_input_seq += 1
	NetSession.send_gm_npc_input(_gm_input_seq, direction)


func _on_gm_notice(text: String) -> void:
	if _gm_notice_label == null:
		return
	_gm_notice_label.text = text
	_gm_notice_label.visible = not text.is_empty()
	_gm_notice_until_ms = Time.get_ticks_msec() + 8000


func _update_gm_notice_expiry() -> void:
	if _gm_notice_label == null or not _gm_notice_label.visible:
		return
	if Time.get_ticks_msec() > _gm_notice_until_ms:
		_gm_notice_label.visible = false
		_gm_notice_label.text = ""


## Клетка для спавна Мастером: клетка в центре камеры (или ближайшая свободная рядом).
func spawn_cell_from_camera() -> Vector2i:
	var focus: Vector3 = _camera_rig.get_focus_target()
	var center: Vector2i = GridMetrics.world_to_cell(Vector3(focus.x, 0.0, focus.z))
	var occupied: Dictionary = {}
	var info: Dictionary = NetSession.latest_world_info
	for prop_variant: Variant in (info.get("props", {}) as Dictionary).values():
		var prop: Dictionary = prop_variant as Dictionary
		if bool(prop.get("blocking", true)):
			occupied[prop.get("cell", Vector2i.ZERO) as Vector2i] = true
	for npc_variant: Variant in (info.get("npcs", {}) as Dictionary).values():
		var npc: Dictionary = npc_variant as Dictionary
		occupied[npc.get("cell", Vector2i.ZERO) as Vector2i] = true
	for radius: int in range(0, 8):
		for dx: int in range(-radius, radius + 1):
			for dy: int in range(-radius, radius + 1):
				if absi(dx) + absi(dy) != radius:
					continue
				var cell: Vector2i = center + Vector2i(dx, dy)
				if ArenaLayout.is_walkable(cell) and not occupied.has(cell):
					return cell
	return center


## --- Бой (M1.4) ---

func _on_encounter_changed(encounter_snapshot: Dictionary) -> void:
	if _transitioning:
		return
	_apply_encounter_snapshot(encounter_snapshot)


func _apply_encounter_snapshot(snapshot: Dictionary) -> void:
	var snapshot_status: String = str(snapshot.get("status", Encounter.STATUS_IDLE))
	if snapshot_status == Encounter.STATUS_IDLE or snapshot.is_empty():
		# M1.7: загрузка среза без боя посреди активного боя — гасим ауру/очередь и возвращаем
		# локального героя в реальное время по первому снапшоту мира.
		if _combat_active:
			_combat_active = false
			_combatant_peers.clear()
			_local_in_combat = false
			_combat_hero_anims.clear()
			_combat_cells.clear()
			_update_combat_aura_overlay(snapshot)
			_resync_after_combat = true
			if _local_predictor != null:
				_local_predictor.set_active(false)
			_sync_predictor_with_hero_state()
			_refresh_hud(NetSession.snapshot)
		return
	if _trigger_marker != null:
		_trigger_marker.visible = false
	var combatants: Dictionary = snapshot.get("combatants", {})
	var order: Array = snapshot.get("order", [])
	_sync_enemies(combatants, order)
	var new_combatant_peers: Dictionary = {}
	if snapshot_status == Encounter.STATUS_ACTIVE:
		_process_combat_fx(snapshot)
	if snapshot_status == Encounter.STATUS_ACTIVE and not _combat_active:
		# Новый бой: анимации/клетки прошлого боя сбрасываем.
		_combat_hero_anims.clear()
		_combat_cells.clear()
	if snapshot_status == Encounter.STATUS_ENDED:
		_process_combat_fx(snapshot)
	for id_variant: Variant in order:
		var c_variant: Variant = combatants.get(str(id_variant), null)
		if not (c_variant is Dictionary):
			continue
		var c: Dictionary = c_variant
		if str(c.get("kind", "")) != Combatant.KIND_HERO:
			continue
		var peer_id: int = int(c.get("peer_id", 0))
		new_combatant_peers[peer_id] = true
		var combat_cell: Vector2i = c.get("cell", Vector2i.ZERO) as Vector2i
		_remote_targets[peer_id] = {
			"position": GridMetrics.cell_center(combat_cell),
			"yaw": float(c.get("yaw", 0.0)),
		}
		if snapshot_status == Encounter.STATUS_ACTIVE:
			_update_combat_hero_move(peer_id, combat_cell, float(c.get("yaw", 0.0)), snapshot)
			_combat_cells[peer_id] = combat_cell
		else:
			_combat_hero_anims.erase(peer_id)
			_combat_cells.erase(peer_id)
	if snapshot_status == Encounter.STATUS_ACTIVE:
		_combatant_peers = new_combatant_peers
		_update_combat_aura_overlay(snapshot)
		if not _combat_active:
			_combat_active = true
			_resync_after_combat = false
		var local_in_combat_now: bool = new_combatant_peers.has(NetSession.local_peer_id)
		if local_in_combat_now:
			# Герой в очереди боя: предсказание движения в исследовании на паузе, панель героя скрыта.
			if _local_predictor != null:
				_local_predictor.set_active(false)
			if _hero_panel != null:
				_hero_panel.hide_panel()
		elif _local_in_combat:
			# Герой вышел из боя за край ауры, а бой продолжается: вернуть его в реальное время
			# по первому снапшоту мира (синхронизация позиции + возобновление предсказания).
			_resync_after_combat = true
			if _local_predictor != null:
				_local_predictor.set_active(false)
		_local_in_combat = local_in_combat_now
		_sync_predictor_with_hero_state()
		_refresh_hud(NetSession.snapshot)
	elif snapshot_status == Encounter.STATUS_ENDED:
		_combatant_peers.clear()
		_local_in_combat = false
		_update_combat_aura_overlay(snapshot)
		if _combat_active:
			_combat_active = false
			_resync_after_combat = true
		elif _hero_panel != null:
			# Бой закончился в том же тике, что и начался (например, поражение в первом же раунде):
			# панель героя прячем, чтобы не перекрывала итог и журнал боя.
			_hero_panel.hide_panel()
		if _local_predictor != null:
			_local_predictor.set_active(false)
		_sync_predictor_with_hero_state()
		_refresh_hud(NetSession.snapshot)


func _sync_enemies(combatants: Dictionary, order: Array) -> void:
	var active_ids: Array[String] = []
	for id_variant: Variant in order:
		var c_id: String = str(id_variant)
		var c_variant: Variant = combatants.get(c_id, null)
		if not (c_variant is Dictionary):
			continue
		var c: Dictionary = c_variant
		if str(c.get("kind", "")) != Combatant.KIND_ENEMY:
			continue
		active_ids.append(c_id)
		var node: HeroPlaceholder = _enemies.get(c_id) as HeroPlaceholder
		if node == null:
			node = _instantiate_placeholder()
			node.name = "Enemy_%s" % c_id.replace(":", "_")
			_enemies_root.add_child(node)
			node.setup_enemy(c_id, str(c.get("name", "Противник")), bool(c.get("is_leader", false)))
			_enemies[c_id] = node
		var cell: Vector2i = c.get("cell", Vector2i.ZERO)
		var target_position: Vector3 = GridMetrics.cell_center(cell)
		var target_yaw: float = float(c.get("yaw", 0.0))
		if _combat_active and _enemy_targets.has(c_id):
			# Противник идёт по клеткам в реальном времени — плавно догоняем цель (без телепортации).
			_enemy_targets[c_id] = {"position": target_position, "yaw": target_yaw}
		else:
			node.global_position = target_position
			node.rotation.y = target_yaw
			if _combat_active:
				_enemy_targets[c_id] = {"position": target_position, "yaw": target_yaw}
			else:
				_enemy_targets.erase(c_id)
		var fled: bool = bool(c.get("fled", false))
		var alive: bool = bool(c.get("alive", true))
		var conscious: bool = bool(c.get("conscious", true))
		var label_text: String = str(c.get("name", "Противник"))
		if bool(c.get("is_leader", false)):
			label_text = "★ " + label_text
		label_text += " · HP %d/%d" % [int(c.get("hp", 0)), int(c.get("max_hp", 0))]
		if fled:
			label_text += " · бежит"
		elif not alive:
			label_text += " · мёртв"
		elif not conscious:
			label_text += " · без сознания"
		elif bool(c.get("asleep", false)):
			label_text += " · спит"
		node.update_enemy_view(label_text, not alive or not conscious, fled or not alive)
	# Противники, которых нет в новом бою (например, после нового триггера), убираются.
	for existing_key: Variant in _enemies.keys():
		var existing_id: String = str(existing_key)
		if not active_ids.has(existing_id):
			var stale: HeroPlaceholder = _enemies[existing_id] as HeroPlaceholder
			_enemies.erase(existing_id)
			_enemy_targets.erase(existing_id)
			if is_instance_valid(stale):
				stale.queue_free()


## Плавное движение противников к их клеткам по боевым снапшотам (сервер шагает их по клетке в реальном времени).
func _smooth_enemies(delta: float) -> void:
	if _enemy_targets.is_empty():
		return
	var weight: float = 1.0 - exp(-REMOTE_SMOOTHING * delta)
	for enemy_key: Variant in _enemy_targets.keys():
		var c_id: String = str(enemy_key)
		var node_variant: Variant = _enemies.get(c_id)
		if not (node_variant is HeroPlaceholder):
			continue
		var node: HeroPlaceholder = node_variant as HeroPlaceholder
		var target: Dictionary = _enemy_targets[c_id] as Dictionary
		node.global_position = node.global_position.lerp(target["position"] as Vector3, weight)
		node.rotation.y = lerp_angle(node.rotation.y, float(target["yaw"]), weight)


## Герой в бою сменил клетку — запускаем видимое перемещение по маршруту (BFS) со скоростью ~1 клетка / 0.12 с.
func _update_combat_hero_move(peer_id: int, new_cell: Vector2i, new_yaw: float, snapshot: Dictionary) -> void:
	var node: HeroPlaceholder = _heroes.get(peer_id) as HeroPlaceholder
	if node == null:
		return
	if not _combat_cells.has(peer_id):
		# Первый боевой снапшот для героя: сразу ставим в центр клетки.
		_combat_hero_anims.erase(peer_id)
		node.global_position = GridMetrics.cell_center(new_cell)
		node.rotation.y = new_yaw
		return
	var old_cell: Vector2i = _combat_cells[peer_id] as Vector2i
	if old_cell == new_cell:
		return
	_finish_combat_hero_anim(peer_id)
	var points: Array[Vector3] = _combat_path_points(old_cell, new_cell, snapshot, peer_id)
	_combat_hero_anims[peer_id] = {"points": points, "index": 0, "yaw": new_yaw}


## Мгновенно завершить текущую анимацию перемещения героя (если он ходит несколько раз подряд).
func _finish_combat_hero_anim(peer_id: int) -> void:
	if not _combat_hero_anims.has(peer_id):
		return
	var anim: Dictionary = _combat_hero_anims[peer_id] as Dictionary
	var points: Array = anim.get("points", []) as Array
	var node: HeroPlaceholder = _heroes.get(peer_id) as HeroPlaceholder
	if node != null and not points.is_empty():
		var last: Vector3 = points[points.size() - 1] as Vector3
		node.global_position = Vector3(last.x, node.global_position.y, last.z)
		node.rotation.y = float(anim.get("yaw", node.rotation.y))
	_combat_hero_anims.erase(peer_id)


## Точки маршрута (центры клеток) от old_cell к new_cell в обход препятствий и занятых клеток.
func _combat_path_points(old_cell: Vector2i, new_cell: Vector2i, snapshot: Dictionary, moving_peer: int) -> Array[Vector3]:
	var points: Array[Vector3] = []
	var blocked: Dictionary = {}
	for cell_variant: Variant in snapshot.get("blocked_cells", []) as Array:
		blocked[cell_variant as Vector2i] = true
	var combatants: Dictionary = snapshot.get("combatants", {}) as Dictionary
	for id_variant: Variant in snapshot.get("order", []) as Array:
		var c: Dictionary = combatants.get(str(id_variant), {}) as Dictionary
		if c.is_empty():
			continue
		if str(c.get("kind", "")) == Combatant.KIND_HERO and int(c.get("peer_id", 0)) == moving_peer:
			continue
		blocked[c.get("cell", Vector2i.ZERO) as Vector2i] = true
	blocked.erase(old_cell)
	var path: Array[Vector2i] = CombatGrid.shortest_path(old_cell, new_cell, blocked)
	if path.is_empty():
		points.append(GridMetrics.cell_center(new_cell))
		return points
	points.append(GridMetrics.cell_center(old_cell))
	for step_cell: Vector2i in path:
		points.append(GridMetrics.cell_center(step_cell))
	return points


## Продвинуть анимации перемещения героев в бою (равномерная скорость по маршруту).
func _advance_combat_hero_anims(delta: float) -> void:
	if _combat_hero_anims.is_empty():
		return
	var speed: float = GridMetrics.CELL_METERS / COMBAT_HERO_STEP_SECONDS
	for peer_key: Variant in _combat_hero_anims.keys():
		var peer_id: int = int(peer_key)
		var anim: Dictionary = _combat_hero_anims[peer_id] as Dictionary
		var node: HeroPlaceholder = _heroes.get(peer_id) as HeroPlaceholder
		if node == null:
			_combat_hero_anims.erase(peer_id)
			continue
		var points: Array = anim.get("points", []) as Array
		var index: int = int(anim.get("index", 0))
		var budget: float = speed * delta
		var position_now: Vector3 = node.global_position
		while index < points.size() and budget > 0.0:
			var target: Vector3 = points[index] as Vector3
			var to_target: Vector3 = Vector3(target.x - position_now.x, 0.0, target.z - position_now.z)
			var dist: float = to_target.length()
			if dist <= budget:
				position_now = Vector3(target.x, position_now.y, target.z)
				budget -= dist
				index += 1
			else:
				position_now += to_target.normalized() * budget
				budget = 0.0
		node.global_position = position_now
		node.rotation.y = lerp_angle(node.rotation.y, float(anim.get("yaw", node.rotation.y)), 1.0 - exp(-18.0 * delta))
		if index >= points.size():
			_combat_hero_anims.erase(peer_id)
		else:
			anim["index"] = index


## --- Эффекты попаданий (M1.5+) ---

func _build_hit_vignette() -> void:
	_hit_vignette = ColorRect.new()
	_hit_vignette.name = "HitVignette"
	_hit_vignette.color = Color(1.0, 1.0, 1.0, 1.0)
	_hit_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hit_vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shader: Shader = load(HIT_VIGNETTE_SHADER_PATH) as Shader
	if shader == null:
		push_warning("WorldScene: шейдер виньетки попадания не найден: %s" % HIT_VIGNETTE_SHADER_PATH)
		return
	_hit_vignette_material = ShaderMaterial.new()
	_hit_vignette_material.shader = shader
	_hit_vignette_material.set_shader_parameter("intensity", 0.0)
	_hit_vignette.material = _hit_vignette_material
	_hit_vignette.visible = false
	_hud.add_child(_hit_vignette)
	_hud.move_child(_hit_vignette, 0)


## Разобрать новые записи журнала боя: попадания/криты/промахи запускают эффекты на клиенте.
func _process_combat_fx(snapshot: Dictionary) -> void:
	var total: int = int(snapshot.get("log_total", 0))
	if _last_combat_log_seq == 0:
		_last_combat_log_seq = total
		return
	if total <= _last_combat_log_seq:
		if total < _last_combat_log_seq:
			_last_combat_log_seq = total
		return
	var rolls_by_id: Dictionary = {}
	for roll_variant: Variant in snapshot.get("rolls", []) as Array:
		var roll: Dictionary = roll_variant
		rolls_by_id[int(roll.get("roll_id", 0))] = roll
	var new_entries: Array[Dictionary] = []
	for entry_variant: Variant in snapshot.get("log", []) as Array:
		var entry: Dictionary = entry_variant
		if int(entry.get("seq", 0)) > _last_combat_log_seq:
			new_entries.append(entry)
	new_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("seq", 0)) < int(b.get("seq", 0)))
	for entry: Dictionary in new_entries:
		_last_combat_log_seq = maxi(_last_combat_log_seq, int(entry.get("seq", 0)))
		var kind: String = str(entry.get("kind", ""))
		if kind != "attack_hit" and kind != "attack_crit" and kind != "attack_miss":
			continue
		var target_id: String = str(entry.get("target", ""))
		if kind == "attack_miss":
			_play_miss_fx(target_id)
			continue
		var damage: int = 0
		for roll_id_variant: Variant in entry.get("roll_ids", []) as Array:
			var roll_entry: Dictionary = rolls_by_id.get(int(roll_id_variant), {}) as Dictionary
			if str(roll_entry.get("kind", "")) == "damage":
				damage = int(roll_entry.get("total", 0))
		_play_hit_fx(target_id, damage, kind == "attack_crit")


func _placeholder_for_target(target_id: String) -> HeroPlaceholder:
	if target_id.begins_with("hero:"):
		return _heroes.get(int(target_id.trim_prefix("hero:"))) as HeroPlaceholder
	if target_id.begins_with("enemy:"):
		return _enemies.get(target_id) as HeroPlaceholder
	# M1.6: NPC, втянутый в бой из мира, использует свою фигурку в _npcs (id вида "npc:N").
	if target_id.begins_with("npc:"):
		return _npcs.get(target_id) as HeroPlaceholder
	return null


## Попадание по участнику: вспышка и тряска фигуры + всплывающее число урона; если это герой игрока —
## красная виньетка по краям экрана и тряска камеры.
func _play_hit_fx(target_id: String, damage: int, crit: bool) -> void:
	var node: HeroPlaceholder = _placeholder_for_target(target_id)
	if node != null:
		node.play_hit_flash()
		var text: String = "−%d" % damage if damage > 0 else ("КРИТ!" if crit else "попадание")
		node.spawn_float_text(text, Color(1.0, 0.86, 0.3, 1.0) if crit else Color(1.0, 0.42, 0.34, 1.0), crit)
	var is_local_hero: bool = target_id == "hero:%d" % NetSession.local_peer_id
	if is_local_hero:
		_play_hit_vignette(1.0 if crit else 0.8)
		if _camera_rig != null:
			_camera_rig.add_shake(0.36 if crit else 0.26, 0.42 if crit else 0.34)


func _play_miss_fx(target_id: String) -> void:
	var node: HeroPlaceholder = _placeholder_for_target(target_id)
	if node != null:
		node.spawn_float_text("промах", Color(0.72, 0.76, 0.84, 1.0), false)


func _play_hit_vignette(strength: float) -> void:
	if _hit_vignette == null or _hit_vignette_material == null:
		return
	if _hit_vignette_tween != null and _hit_vignette_tween.is_valid():
		_hit_vignette_tween.kill()
	var start_value: float = clampf(strength, 0.0, 1.0)
	_hit_vignette.visible = true
	_hit_vignette_material.set_shader_parameter("intensity", start_value)
	_hit_vignette_tween = create_tween()
	_hit_vignette_tween.tween_method(
		func(value: float) -> void: _hit_vignette_material.set_shader_parameter("intensity", value),
		start_value, 0.0, 0.55
	)
	_hit_vignette_tween.tween_callback(func() -> void: _hit_vignette.visible = false)


## Клик по клетке во время боя: перемещение, если локальный герой в бою и клетка достижима.
func request_move_click(cell: Vector2i) -> bool:
	if not _combat_active or not _local_in_combat:
		return false
	var snapshot: Dictionary = NetSession.latest_encounter
	if str(snapshot.get("status", "")) != Encounter.STATUS_ACTIVE:
		return false
	var combatants: Dictionary = snapshot.get("combatants", {})
	var local_id: String = "hero:%d" % NetSession.local_peer_id
	var local_variant: Variant = combatants.get(local_id, null)
	if not (local_variant is Dictionary):
		return false
	var local: Dictionary = local_variant
	if not bool(local.get("can_act", false)):
		return false
	var reachable: Array = local.get("reachable", [])
	for cell_variant: Variant in reachable:
		if cell_variant is Vector2i and (cell_variant as Vector2i) == cell:
			NetSession.combat_move(cell)
			return true
	return false


func _cell_under_screen_point(screen_point: Vector2) -> Vector2i:
	var camera: Camera3D = _camera_rig.get_node_or_null("%Camera") as Camera3D
	if camera == null:
		return Vector2i(9999, 9999)
	var origin: Vector3 = camera.project_ray_origin(screen_point)
	var direction: Vector3 = camera.project_ray_normal(screen_point)
	if absf(direction.y) <= 0.00001:
		return Vector2i(9999, 9999)
	var distance: float = -origin.y / direction.y
	if distance < 0.0:
		return Vector2i(9999, 9999)
	return GridMetrics.world_to_cell(origin + direction * distance)


func _build_trigger_marker() -> void:
	_trigger_marker = Node3D.new()
	_trigger_marker.name = "TriggerMarker"
	add_child(_trigger_marker)
	var definition: EncounterData = ContentDB.get_default_encounter()
	if definition == null:
		return
	var marker_mesh: PlaneMesh = PlaneMesh.new()
	var marker_size: float = GridMetrics.CELL_METERS * 0.84
	marker_mesh.size = Vector2(marker_size, marker_size)
	var marker_material: StandardMaterial3D = StandardMaterial3D.new()
	marker_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	marker_material.albedo_color = Color(0.95, 0.36, 0.26, 0.42)
	marker_mesh.material = marker_material
	for cell: Vector2i in definition.trigger_cells():
		if not ArenaLayout.is_walkable(cell):
			continue
		var instance: MeshInstance3D = MeshInstance3D.new()
		instance.name = "TriggerCell_%d_%d" % [cell.x, cell.y]
		instance.mesh = marker_mesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var center: Vector3 = GridMetrics.cell_center(cell)
		instance.position = Vector3(center.x, TRIGGER_MARKER_Y, center.z)
		_trigger_marker.add_child(instance)


## Аура боя на земле: плоскость на всю арену с шейдером, рисующим заливку/сетку/пульсирующую кромку
## зоны вокруг бойцов. Видима всем участникам, пока бой активен; обновляется из снапшота боя.
func _build_combat_aura() -> void:
	var side: float = float(WORLD_HALF_CELLS * 2 + 1) * GridMetrics.CELL_METERS
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(side, side)
	var shader: Shader = load(COMBAT_AURA_SHADER_PATH) as Shader
	if shader == null:
		push_warning("WorldScene: шейдер ауры боя не найден: %s" % COMBAT_AURA_SHADER_PATH)
		return
	_combat_aura_material = ShaderMaterial.new()
	_combat_aura_material.shader = shader
	_combat_aura_material.set_shader_parameter("cell_size", GridMetrics.CELL_METERS)
	_combat_aura_material.set_shader_parameter("aura_radius", Encounter.AURA_RADIUS_CELLS)
	_combat_aura_material.set_shader_parameter("source_count", 0)
	_combat_aura_material.set_shader_parameter("sources", _aura_padded_sources([]))
	plane.material = _combat_aura_material
	_combat_aura_instance = MeshInstance3D.new()
	_combat_aura_instance.name = "CombatAura"
	_combat_aura_instance.mesh = plane
	_combat_aura_instance.position = Vector3(0.0, AURA_MARKER_Y, 0.0)
	_combat_aura_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_combat_aura_instance.visible = false
	add_child(_combat_aura_instance)


func _aura_padded_sources(sources: Array[Vector3]) -> PackedVector3Array:
	var padded: PackedVector3Array = PackedVector3Array()
	for source: Vector3 in sources:
		padded.append(source)
	while padded.size() < MAX_AURA_SOURCES:
		padded.append(Vector3(9999.0, 9999.0, 0.0))
	return padded


## Обновить визуал ауры по снапшоту боя: источники — клетки всех бойцов в строю (жив, в сознании, не сбежал).
func _update_combat_aura_overlay(snapshot: Dictionary) -> void:
	if _combat_aura_instance == null or _combat_aura_material == null:
		return
	var snapshot_status: String = str(snapshot.get("status", Encounter.STATUS_IDLE))
	if snapshot_status != Encounter.STATUS_ACTIVE:
		_combat_aura_instance.visible = false
		return
	var combatants: Dictionary = snapshot.get("combatants", {}) as Dictionary
	var sources: Array[Vector3] = []
	for id_variant: Variant in snapshot.get("order", []) as Array:
		var c: Dictionary = combatants.get(str(id_variant), {}) as Dictionary
		if c.is_empty():
			continue
		if not bool(c.get("alive", true)) or not bool(c.get("conscious", true)) or bool(c.get("fled", false)):
			continue
		var cell: Vector2i = c.get("cell", Vector2i.ZERO) as Vector2i
		sources.append(Vector3(float(cell.x), float(cell.y), 0.0))
		if sources.size() >= MAX_AURA_SOURCES:
			break
	_combat_aura_material.set_shader_parameter("sources", _aura_padded_sources(sources))
	_combat_aura_material.set_shader_parameter("source_count", sources.size())
	_combat_aura_material.set_shader_parameter("aura_radius", int(snapshot.get("aura_radius", Encounter.AURA_RADIUS_CELLS)))
	_combat_aura_instance.visible = not sources.is_empty()


## --- HUD ---

func _refresh_hud(current_snapshot: Dictionary) -> void:
	var world_id: String = str(current_snapshot.get("world_id", SessionService.DEFAULT_WORLD_ID))
	var seed_value: int = int(current_snapshot.get("world_seed", 0))
	var connected_count: int = int(current_snapshot.get("connected_count", 0))
	_session_label.text = "M1.5 · Мир: %s · seed %d · участников: %d" % [world_id, seed_value, connected_count]

	var local_participant: Dictionary = NetSession.get_local_participant()
	var local_role: String = str(local_participant.get("role", "player"))
	var local_slot: int = int(local_participant.get("slot", 0))
	var local_name: String = str(local_participant.get("name", "—"))
	var role_color: Color = HeroPalette.role_color(local_role, local_slot)
	if _pause_label != null:
		_pause_label.visible = _paused_by_gm
	if _combat_active:
		var encounter_name: String = str(NetSession.latest_encounter.get("display_name", "Бой"))
		if local_role == SessionService.ROLE_PLAYER and not _local_in_combat:
			_notice_label.text = "Бой: %s. Вы вне ауры боя — ходите в реальном времени; войдите в светящуюся зону, чтобы встать в очередь." % encounter_name
			_help_label.text = "WASD — движение · Tab — Follow / Free · колесо — зум · C — панель героя"
		else:
			_notice_label.text = "Бой: %s. Панель боя справа: атака, трюки, заклинания и завершение хода." % encounter_name
			_help_label.text = "Бой: клик по подсвеченной клетке — перемещение · кнопки действий — на панели справа · C — панель героя (экипировка)"
		if local_role == SessionService.ROLE_GM:
			_help_label.text = "Мастер в бою: G — консоль (арбитр Knave, журнал бросков) · свободная камера: СКМ + мышь · колесо — зум"
	elif local_role == SessionService.ROLE_PLAYER:
		_role_label.text = "Вы: Игрок %d · %s" % [local_slot, local_name]
		_notice_label.text = "M1.5: создайте героя в панели слева (C). Красная зона у северной стены запускает бой с патрулём гоблинов. Патрульных NPC можно встретить у западной стены."
		_help_label.text = "WASD — движение · Tab — Follow / Free · колесо — зум · C — панель героя"
	elif local_role == SessionService.ROLE_GM:
		_role_label.text = "Вы: Мастер · %s" % local_name
		_notice_label.text = "Режим Мастера: G — консоль (мир, NPC/объекты, пауза, арбитр Knave, сообщения игрокам). Бой идёт на панели справа."
		_help_label.text = "G — консоль Мастера · свободная камера: WASD / СКМ + мышь · колесо — зум · C — панель партии"
	else:
		_role_label.text = "Вы: Наблюдатель · %s" % local_name
		_notice_label.text = "Режим наблюдателя: камера свободна, бой идёт на панели справа."
		_help_label.text = "Свободная камера: WASD или СКМ + мышь — панорамирование · колесо — зум · C — панель партии"
	_role_label.add_theme_color_override("font_color", role_color.lightened(0.2))
	_notice_label.add_theme_color_override("font_color", COLOR_NOTICE_NORMAL)
	_leave_button.text = "Закрыть сессию" if NetSession.is_host() else "Покинуть сессию"


func _configure_camera_bounds() -> void:
	var half_extent: float = (float(WORLD_HALF_CELLS) + 0.5) * GridMetrics.CELL_METERS
	_camera_rig.pan_bounds_min = Vector2(-half_extent, -half_extent)
	_camera_rig.pan_bounds_max = Vector2(half_extent, half_extent)
	_camera_rig.follow_focus_offset = Vector3(0.0, CAMERA_HERO_FOCUS_HEIGHT, 0.0)


func _go_to_menu_deferred() -> void:
	if _transitioning:
		return
	if main_menu_scene_path.is_empty():
		push_error("WorldScene: main_menu_scene_path не назначен")
		return
	_transitioning = true
	get_tree().call_deferred("change_scene_to_file", main_menu_scene_path)


## --- Greybox-окружение (декор и препятствия строятся из ArenaLayout — общего источника правды с боем) ---

func _build_environment() -> void:
	var environment: Environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.055, 0.07, 0.1, 1.0)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.52, 0.6, 0.78, 1.0)
	environment.ambient_light_energy = 0.55
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_environment: WorldEnvironment = WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	add_child(world_environment)

	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	sun.light_color = Color(1.0, 0.93, 0.82, 1.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 70.0
	add_child(sun)


func _build_ground() -> void:
	var ground_side: float = float(WORLD_HALF_CELLS * 2 + 1) * GridMetrics.CELL_METERS
	var plane_mesh: PlaneMesh = PlaneMesh.new()
	plane_mesh.size = Vector2(ground_side, ground_side)

	var ground_material: StandardMaterial3D = StandardMaterial3D.new()
	ground_material.albedo_color = Color(0.15, 0.18, 0.23, 1.0)
	ground_material.roughness = 0.95
	ground_material.metallic = 0.0
	plane_mesh.material = ground_material

	var ground: MeshInstance3D = MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = plane_mesh
	ground.position = Vector3(0.0, GROUND_LEVEL, 0.0)
	add_child(ground)


func _build_grid_lines() -> void:
	var half_extent: float = (float(WORLD_HALF_CELLS) + 0.5) * GridMetrics.CELL_METERS
	var line_count: int = WORLD_HALF_CELLS * 2 + 2

	var grid_material: StandardMaterial3D = StandardMaterial3D.new()
	grid_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	grid_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	grid_material.albedo_color = Color(0.62, 0.72, 0.86, 0.36)

	var grid_mesh: ImmediateMesh = ImmediateMesh.new()
	grid_mesh.surface_begin(Mesh.PRIMITIVE_LINES, grid_material)
	for index: int in range(line_count):
		var offset: float = (-float(WORLD_HALF_CELLS) - 0.5 + float(index)) * GridMetrics.CELL_METERS
		grid_mesh.surface_add_vertex(Vector3(offset, GRID_LINE_Y, -half_extent))
		grid_mesh.surface_add_vertex(Vector3(offset, GRID_LINE_Y, half_extent))
		grid_mesh.surface_add_vertex(Vector3(-half_extent, GRID_LINE_Y, offset))
		grid_mesh.surface_add_vertex(Vector3(half_extent, GRID_LINE_Y, offset))
	grid_mesh.surface_end()

	var grid_instance: MeshInstance3D = MeshInstance3D.new()
	grid_instance.name = "GridLines"
	grid_instance.mesh = grid_mesh
	grid_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(grid_instance)


func _build_props() -> void:
	var stone_material: StandardMaterial3D = StandardMaterial3D.new()
	stone_material.albedo_color = Color(0.34, 0.37, 0.42, 1.0)
	stone_material.roughness = 0.88

	var crate_material: StandardMaterial3D = StandardMaterial3D.new()
	crate_material.albedo_color = Color(0.48, 0.32, 0.19, 1.0)
	crate_material.roughness = 0.82

	var props_root: Node3D = Node3D.new()
	props_root.name = "Props"
	add_child(props_root)

	# Колонны по углам площади.
	for cell: Vector2i in ArenaLayout.COLUMN_CELLS:
		_add_block(props_root, cell, Vector3(0.95, 2.4, 0.95), stone_material)

	# Стены по краям (каждая занимает 3 клетки в длину — см. ArenaLayout.WALL_CELLS).
	_add_block(props_root, Vector2i(7, 0), Vector3(GridMetrics.CELL_METERS * 0.45, 2.2, GridMetrics.CELL_METERS * 3.0), stone_material)
	_add_block(props_root, Vector2i(-7, 0), Vector3(GridMetrics.CELL_METERS * 0.45, 2.2, GridMetrics.CELL_METERS * 3.0), stone_material)
	_add_block(props_root, Vector2i(0, -7), Vector3(GridMetrics.CELL_METERS * 3.0, 2.2, GridMetrics.CELL_METERS * 0.45), stone_material)
	_add_block(props_root, Vector2i(0, 7), Vector3(GridMetrics.CELL_METERS * 3.0, 2.2, GridMetrics.CELL_METERS * 0.45), stone_material)

	# Центральный постамент и ящики (не на клетках спавна).
	for cell: Vector2i in ArenaLayout.PEDESTAL_CELLS:
		_add_block(props_root, cell, Vector3(GridMetrics.CELL_METERS * 1.2, 0.9, GridMetrics.CELL_METERS * 1.2), stone_material)
	for cell: Vector2i in ArenaLayout.CRATE_CELLS:
		_add_block(props_root, cell, Vector3(0.9, 0.65, 0.9), crate_material)


func _add_block(parent: Node3D, cell: Vector2i, size: Vector3, material: StandardMaterial3D) -> void:
	var box_mesh: BoxMesh = BoxMesh.new()
	box_mesh.size = size
	box_mesh.material = material

	var block: MeshInstance3D = MeshInstance3D.new()
	block.name = "Block_%d_%d" % [cell.x, cell.y]
	block.mesh = box_mesh
	var center: Vector3 = GridMetrics.cell_center(cell)
	block.position = Vector3(center.x, GROUND_LEVEL + size.y * 0.5, center.z)
	parent.add_child(block)
