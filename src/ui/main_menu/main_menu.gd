extends Control
## Главное меню: создать listen-сессию или подключиться по IP.
## Роль выбирается здесь, а в лобби её можно сменить, если место свободно.

const CLIENT_CONFIG_PATH: String = "user://client.cfg"
const ROLE_PLAYER: String = "player"
const ROLE_GM: String = "gm"
const ROLE_OBSERVER: String = "observer"
const STATUS_COLOR_NORMAL: Color = Color(0.7, 0.76, 0.85, 1.0)
const STATUS_COLOR_ERROR: Color = Color(0.95, 0.55, 0.48, 1.0)
const STATUS_COLOR_OK: Color = Color(0.62, 0.85, 0.66, 1.0)

@export_file("*.tscn") var lobby_scene_path: String = ""

@onready var _name_edit: LineEdit = %NameEdit
@onready var _host_role_option: OptionButton = %HostRoleOption
@onready var _host_port_spin: SpinBox = %HostPortSpin
@onready var _host_button: Button = %HostButton
@onready var _address_edit: LineEdit = %AddressEdit
@onready var _join_port_spin: SpinBox = %JoinPortSpin
@onready var _join_role_option: OptionButton = %JoinRoleOption
@onready var _join_button: Button = %JoinButton
@onready var _status_label: Label = %StatusLabel
@onready var _version_label: Label = %VersionLabel
@onready var _role_label: Label = %RoleLabel
@onready var _quit_button: Button = %QuitButton

var _transitioning: bool = false
var _config: ConfigFile = ConfigFile.new()


func _ready() -> void:
	_setup_role_options()
	_load_client_config()
	_version_label.text = "v%s" % App.get_version()
	_refresh_local_role_label()

	_host_button.pressed.connect(_on_host_pressed)
	_join_button.pressed.connect(_on_join_pressed)
	_quit_button.pressed.connect(_on_quit_pressed)
	NetSession.state_changed.connect(_on_net_state_changed)
	NetSession.error_occurred.connect(_on_net_error)
	NetSession.session_ended.connect(_on_net_session_ended)
	EventBus.local_role_changed.connect(_on_local_role_changed)

	if not NetSession.last_notice.is_empty():
		_set_status(NetSession.last_notice, STATUS_COLOR_NORMAL)
		NetSession.clear_notice()
	else:
		_set_status(
			"Создайте игру как хост или подключитесь по IP. Нужен хотя бы 1 игрок; Мастер необязателен.",
			STATUS_COLOR_NORMAL
		)
	_name_edit.grab_focus()


func _setup_role_options() -> void:
	_fill_role_option(_host_role_option)
	_fill_role_option(_join_role_option)


func _fill_role_option(option: OptionButton) -> void:
	option.clear()
	option.add_item("Игрок", 0)
	option.set_item_metadata(0, ROLE_PLAYER)
	option.add_item("Мастер", 1)
	option.set_item_metadata(1, ROLE_GM)
	option.add_item("Наблюдатель", 2)
	option.set_item_metadata(2, ROLE_OBSERVER)
	option.select(0)


func _load_client_config() -> void:
	if _config.load(CLIENT_CONFIG_PATH) != OK:
		return
	_name_edit.text = str(_config.get_value("client", "name", "Странник"))
	_address_edit.text = str(_config.get_value("client", "last_address", "127.0.0.1"))
	_host_port_spin.value = clampf(float(_config.get_value("client", "last_port", NetSession.DEFAULT_PORT)), 1.0, 65535.0)
	_join_port_spin.value = _host_port_spin.value
	_select_role_by_key(_host_role_option, str(_config.get_value("client", "host_role", ROLE_PLAYER)))
	_select_role_by_key(_join_role_option, str(_config.get_value("client", "join_role", ROLE_PLAYER)))


func _save_client_config() -> void:
	_config.set_value("client", "name", _name_edit.text.strip_edges())
	_config.set_value("client", "last_address", _address_edit.text.strip_edges())
	_config.set_value("client", "last_port", int(_host_port_spin.value))
	_config.set_value("client", "host_role", _selected_role_key(_host_role_option))
	_config.set_value("client", "join_role", _selected_role_key(_join_role_option))
	_config.save(CLIENT_CONFIG_PATH)


func _select_role_by_key(option: OptionButton, role_key: String) -> void:
	for index: int in range(option.item_count):
		if str(option.get_item_metadata(index)) == role_key:
			option.select(index)
			return
	option.select(0)


func _selected_role_key(option: OptionButton) -> String:
	var index: int = option.selected
	if index < 0 or index >= option.item_count:
		return ROLE_PLAYER
	return str(option.get_item_metadata(index))


func _on_host_pressed() -> void:
	if _transitioning:
		return
	_save_client_config()
	_set_controls_enabled(false)
	_set_status("Запуск listen-сервера…", STATUS_COLOR_NORMAL)
	var role_key: StringName = StringName(_selected_role_key(_host_role_option))
	var result: Error = NetSession.host_session(_name_edit.text, role_key, int(_host_port_spin.value))
	if result != OK:
		_set_controls_enabled(true)
		var failure_message: String = NetSession.last_notice
		if failure_message.is_empty():
			failure_message = "Не удалось создать игру (код %d)" % result
		_set_status(failure_message, STATUS_COLOR_ERROR)
		return
	_go_to_lobby()


func _on_join_pressed() -> void:
	if _transitioning:
		return
	_save_client_config()
	var address: String = _address_edit.text.strip_edges()
	if address.is_empty():
		address = "127.0.0.1"
	var port: int = int(_join_port_spin.value)
	var role_key: StringName = StringName(_selected_role_key(_join_role_option))
	_set_controls_enabled(false)
	_set_status("Подключение к %s:%d…" % [address, port], STATUS_COLOR_NORMAL)
	var result: Error = NetSession.join_session(address, port, _name_edit.text, role_key)
	if result != OK:
		_set_controls_enabled(true)
		var failure_message: String = NetSession.last_notice
		if failure_message.is_empty():
			failure_message = "Не удалось начать подключение (код %d)" % result
		_set_status(failure_message, STATUS_COLOR_ERROR)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _on_net_state_changed(current_snapshot: Dictionary) -> void:
	if _transitioning:
		return
	if str(current_snapshot.get("phase", "")) == SessionService.PHASE_LOBBY:
		_go_to_lobby()


func _on_net_error(message: String) -> void:
	if _transitioning:
		return
	_set_status(message, STATUS_COLOR_ERROR)


func _on_net_session_ended(reason: String, was_error: bool) -> void:
	if _transitioning:
		return
	_set_controls_enabled(true)
	_set_status(reason, STATUS_COLOR_ERROR if was_error else STATUS_COLOR_NORMAL)


func _on_local_role_changed(_role_key: StringName) -> void:
	_refresh_local_role_label()


func _refresh_local_role_label() -> void:
	_role_label.text = "Локальная роль: %s" % GameRole.display_name(App.role)


func _go_to_lobby() -> void:
	if _transitioning:
		return
	if lobby_scene_path.is_empty():
		push_error("MainMenu: lobby_scene_path не назначен")
		_set_controls_enabled(true)
		_set_status("Ошибка конфигурации: сцена лобби не назначена", STATUS_COLOR_ERROR)
		return
	_transitioning = true
	_set_controls_enabled(false)
	get_tree().call_deferred("change_scene_to_file", lobby_scene_path)


func _set_controls_enabled(is_enabled: bool) -> void:
	_host_button.disabled = not is_enabled
	_join_button.disabled = not is_enabled
	_host_role_option.disabled = not is_enabled
	_join_role_option.disabled = not is_enabled
	_host_port_spin.editable = is_enabled
	_join_port_spin.editable = is_enabled
	_address_edit.editable = is_enabled
	_name_edit.editable = is_enabled


func _set_status(message: String, color: Color) -> void:
	_status_label.text = message
	_status_label.add_theme_color_override("font_color", color)
