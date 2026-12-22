extends Control
## Лобби: участники, роли (игрок 1–4, Мастер, наблюдатель), готовность и старт сессии.
## Вся логика ролей — на сервере (SessionService); этот экран только отображает снапшот
## и отправляет запросы через NetSession.

const STATUS_COLOR_NORMAL: Color = Color(0.7, 0.76, 0.85, 1.0)
const STATUS_COLOR_ERROR: Color = Color(0.95, 0.55, 0.48, 1.0)
const STATUS_COLOR_OK: Color = Color(0.62, 0.85, 0.66, 1.0)
const DEFAULT_HINT: String = "Роль можно менять, пока лобби не стартовало. Готовность сбрасывается при смене роли."

@export_file("*.tscn") var world_scene_path: String = ""
@export_file("*.tscn") var main_menu_scene_path: String = ""

@onready var _session_info_label: Label = %SessionInfoLabel
@onready var _summary_label: Label = %SummaryLabel
@onready var _participants_list: VBoxContainer = %ParticipantsList
@onready var _local_role_label: Label = %LocalRoleLabel
@onready var _role_player_button: Button = %RolePlayerButton
@onready var _role_gm_button: Button = %RoleGmButton
@onready var _role_observer_button: Button = %RoleObserverButton
@onready var _ready_button: Button = %ReadyButton
@onready var _start_button: Button = %StartButton
@onready var _start_hint: Label = %StartHint
@onready var _status_label: Label = %StatusLabel
@onready var _leave_button: Button = %LeaveButton

var _transitioning: bool = false


func _ready() -> void:
	if NetSession.mode == NetSession.Mode.NONE or NetSession.snapshot.is_empty():
		_go_to_menu_deferred()
		return
	_role_player_button.pressed.connect(_on_role_button_pressed.bind(GameRole.KEY_PLAYER))
	_role_gm_button.pressed.connect(_on_role_button_pressed.bind(GameRole.KEY_GM))
	_role_observer_button.pressed.connect(_on_role_button_pressed.bind(GameRole.KEY_OBSERVER))
	_ready_button.toggled.connect(_on_ready_toggled)
	_start_button.pressed.connect(_on_start_pressed)
	_leave_button.pressed.connect(_on_leave_pressed)

	NetSession.state_changed.connect(_on_state_changed)
	NetSession.session_started.connect(_on_session_started)
	NetSession.session_ended.connect(_on_session_ended)
	NetSession.error_occurred.connect(_on_net_error)
	_refresh(NetSession.snapshot)


func _on_state_changed(current_snapshot: Dictionary) -> void:
	if _transitioning:
		return
	if str(current_snapshot.get("phase", "")) == SessionService.PHASE_LOBBY:
		_refresh(current_snapshot)


func _on_role_button_pressed(role_key: StringName) -> void:
	if _transitioning:
		return
	NetSession.request_role(role_key)


func _on_ready_toggled(is_pressed: bool) -> void:
	if _transitioning:
		return
	_update_ready_button_text(is_pressed)
	NetSession.set_ready(is_pressed)


func _on_start_pressed() -> void:
	if _transitioning:
		return
	NetSession.start_session()


func _on_leave_pressed() -> void:
	if _transitioning:
		return
	NetSession.leave_session()


func _on_session_started(_info: Dictionary) -> void:
	if _transitioning:
		return
	if world_scene_path.is_empty():
		push_error("Lobby: world_scene_path не назначен")
		_set_status("Ошибка конфигурации: сцена мира не назначена", STATUS_COLOR_ERROR)
		return
	_transitioning = true
	get_tree().call_deferred("change_scene_to_file", world_scene_path)


func _on_session_ended(_reason: String, _was_error: bool) -> void:
	_go_to_menu_deferred()


func _on_net_error(message: String) -> void:
	if _transitioning:
		return
	_set_status(message, STATUS_COLOR_ERROR)


func _refresh(current_snapshot: Dictionary) -> void:
	var participants: Array = current_snapshot.get("participants", [])
	var local_peer_id: int = NetSession.local_peer_id
	var local_participant: Dictionary = NetSession.get_local_participant()
	var is_host: bool = NetSession.is_host()
	var player_count: int = int(current_snapshot.get("player_count", 0))
	var gm_count: int = int(current_snapshot.get("gm_count", 0))
	var max_players: int = int(current_snapshot.get("max_players", SessionService.MAX_PLAYERS))
	var max_participants: int = int(current_snapshot.get("max_participants", SessionService.MAX_PARTICIPANTS))
	var can_start: bool = bool(current_snapshot.get("can_start", false))

	var gm_text: String = "занят" if gm_count >= 1 else "свободен"
	_summary_label.text = "Игроки: %d/%d   ·   Мастер: %s   ·   Участники: %d/%d" % [
		player_count, max_players, gm_text, participants.size(), max_participants
	]
	_session_info_label.text = "M1.1 · %s · порт %d" % ["хост" if is_host else "клиент", NetSession.local_port]

	_rebuild_participants(participants, local_peer_id)
	_refresh_local_controls(local_participant, can_start, player_count, is_host)
	_set_status(DEFAULT_HINT, STATUS_COLOR_NORMAL)


func _rebuild_participants(participants: Array, local_peer_id: int) -> void:
	for child: Node in _participants_list.get_children():
		_participants_list.remove_child(child)
		child.queue_free()
	if participants.is_empty():
		var empty_label: Label = Label.new()
		empty_label.text = "Пока никого нет"
		empty_label.add_theme_color_override("font_color", STATUS_COLOR_NORMAL)
		_participants_list.add_child(empty_label)
		return
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		_participants_list.add_child(_build_participant_row(participant, local_peer_id))


func _build_participant_row(participant: Dictionary, local_peer_id: int) -> PanelContainer:
	var peer_id: int = int(participant.get("peer_id", 0))
	var role: String = str(participant.get("role", ""))
	var slot: int = int(participant.get("slot", 0))
	var is_host: bool = bool(participant.get("is_host", false))
	var is_ready: bool = bool(participant.get("ready", false))
	var is_local: bool = peer_id == local_peer_id
	var accent: Color = HeroPalette.role_color(role, slot)

	var row: PanelContainer = PanelContainer.new()
	var row_style: StyleBoxFlat = StyleBoxFlat.new()
	row_style.bg_color = Color(0.15, 0.19, 0.26, 1.0) if is_local else Color(0.085, 0.102, 0.138, 1.0)
	row_style.border_color = accent if is_local else Color(0.2, 0.25, 0.33, 1.0)
	row_style.border_width_left = 1
	row_style.border_width_top = 1
	row_style.border_width_right = 1
	row_style.border_width_bottom = 1
	row_style.corner_radius_top_left = 7
	row_style.corner_radius_top_right = 7
	row_style.corner_radius_bottom_left = 7
	row_style.corner_radius_bottom_right = 7
	row_style.content_margin_left = 12.0
	row_style.content_margin_top = 9.0
	row_style.content_margin_right = 14.0
	row_style.content_margin_bottom = 9.0
	row.add_theme_stylebox_override("panel", row_style)

	var content: HBoxContainer = HBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	row.add_child(content)

	var accent_bar: ColorRect = ColorRect.new()
	accent_bar.custom_minimum_size = Vector2(6.0, 42.0)
	accent_bar.color = accent
	accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(accent_bar)

	var text_block: VBoxContainer = VBoxContainer.new()
	text_block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_block.add_theme_constant_override("separation", 2)
	content.add_child(text_block)

	var name_row: HBoxContainer = HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 8)
	text_block.add_child(name_row)

	var name_label: Label = Label.new()
	name_label.text = str(participant.get("name", "—"))
	name_label.add_theme_font_size_override("font_size", 19)
	name_label.add_theme_color_override("font_color", Color(0.94, 0.95, 0.97, 1.0))
	name_row.add_child(name_label)

	if is_host:
		name_row.add_child(_make_badge("ХОСТ", Color(0.92, 0.85, 0.6, 1.0)))
	if is_local:
		name_row.add_child(_make_badge("ВЫ", accent.lightened(0.2)))

	var role_text: String = SessionService.role_label(role)
	if role == SessionService.ROLE_PLAYER:
		role_text = "Игрок %d" % slot
	var subtitle_label: Label = Label.new()
	subtitle_label.text = role_text + (" · голос хоста" if is_host else "")
	subtitle_label.add_theme_font_size_override("font_size", 14)
	subtitle_label.add_theme_color_override("font_color", accent.lightened(0.15))
	text_block.add_child(subtitle_label)

	var status_label: Label = Label.new()
	status_label.add_theme_font_size_override("font_size", 16)
	status_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if role == SessionService.ROLE_OBSERVER:
		status_label.text = "наблюдает"
		status_label.add_theme_color_override("font_color", Color(0.6, 0.66, 0.75, 1.0))
	elif is_host:
		status_label.text = "готов" if is_ready else "хост"
		status_label.add_theme_color_override("font_color", STATUS_COLOR_OK)
	elif is_ready:
		status_label.text = "готов"
		status_label.add_theme_color_override("font_color", STATUS_COLOR_OK)
	else:
		status_label.text = "не готов"
		status_label.add_theme_color_override("font_color", Color(0.9, 0.68, 0.5, 1.0))
	content.add_child(status_label)

	return row


func _make_badge(text_value: String, color: Color) -> PanelContainer:
	var badge: PanelContainer = PanelContainer.new()
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(color.r, color.g, color.b, 0.16)
	style.border_color = Color(color.r, color.g, color.b, 0.55)
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 3
	style.corner_radius_top_right = 3
	style.corner_radius_bottom_left = 3
	style.corner_radius_bottom_right = 3
	style.content_margin_left = 6.0
	style.content_margin_right = 6.0
	style.content_margin_top = 1.0
	style.content_margin_bottom = 1.0
	badge.add_theme_stylebox_override("panel", style)
	var label: Label = Label.new()
	label.text = text_value
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", color)
	badge.add_child(label)
	return badge


func _refresh_local_controls(
	local_participant: Dictionary, can_start: bool, player_count: int, is_host: bool
) -> void:
	var local_role: String = str(local_participant.get("role", "player"))
	var local_slot: int = int(local_participant.get("slot", 0))
	var local_ready: bool = bool(local_participant.get("ready", false))

	var role_text: String = SessionService.role_label(local_role)
	if local_role == SessionService.ROLE_PLAYER:
		role_text = "Игрок %d" % local_slot
	var suffix: String = " · хост" if is_host else ""
	_local_role_label.text = "Вы: %s%s" % [role_text, suffix]
	_local_role_label.add_theme_color_override("font_color", HeroPalette.role_color(local_role, local_slot).lightened(0.15))

	_role_player_button.disabled = local_role == SessionService.ROLE_PLAYER
	_role_gm_button.disabled = local_role == SessionService.ROLE_GM
	_role_observer_button.disabled = local_role == SessionService.ROLE_OBSERVER

	var show_ready: bool = not is_host and local_role != SessionService.ROLE_OBSERVER
	_ready_button.visible = show_ready
	_ready_button.set_pressed_no_signal(local_ready)
	_update_ready_button_text(local_ready)

	_start_button.visible = is_host
	_start_button.disabled = not can_start
	_leave_button.text = "Закрыть сессию" if is_host else "Выйти из лобби"

	if is_host:
		if can_start:
			_start_hint.text = "Можно начинать: все игроки и Мастер готовы."
			_start_hint.add_theme_color_override("font_color", STATUS_COLOR_OK)
		elif player_count <= 0:
			_start_hint.text = "Для старта нужен хотя бы один игрок (или смените свою роль на игрока)."
			_start_hint.add_theme_color_override("font_color", Color(0.9, 0.68, 0.5, 1.0))
		else:
			_start_hint.text = "Ожидаем готовность всех участников, кроме наблюдателей."
			_start_hint.add_theme_color_override("font_color", Color(0.9, 0.68, 0.5, 1.0))
	else:
		if local_role == SessionService.ROLE_OBSERVER:
			_start_hint.text = "Вы наблюдаете за лобби. Хост начнёт игру, когда все будут готовы."
		elif local_ready:
			_start_hint.text = "Вы готовы. Ждём, пока хост начнёт игру."
			_start_hint.add_theme_color_override("font_color", STATUS_COLOR_OK)
		else:
			_start_hint.text = "Отметьте готовность, чтобы хост мог начать игру."
			_start_hint.add_theme_color_override("font_color", Color(0.9, 0.68, 0.5, 1.0))


func _update_ready_button_text(is_ready: bool) -> void:
	_ready_button.text = "Готов ✓" if is_ready else "Я готов"


func _set_status(message: String, color: Color) -> void:
	_status_label.text = message
	_status_label.add_theme_color_override("font_color", color)


func _go_to_menu_deferred() -> void:
	if _transitioning:
		return
	if main_menu_scene_path.is_empty():
		push_error("Lobby: main_menu_scene_path не назначен")
		_set_status("Ошибка конфигурации: сцена меню не назначена", STATUS_COLOR_ERROR)
		return
	_transitioning = true
	get_tree().call_deferred("change_scene_to_file", main_menu_scene_path)
