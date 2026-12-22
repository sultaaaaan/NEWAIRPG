extends Node
## Точка входа приложения: роль клиента, параметры запуска, версия.
## Не хранит игровое состояние и Node-ссылки на мир/UI.

const VERSION_FALLBACK: String = "0.1.0"

var role: GameRole.Kind = GameRole.Kind.PLAYER
var is_headless: bool = false
var launch_args: PackedStringArray = PackedStringArray()


func _ready() -> void:
	is_headless = DisplayServer.get_name() == "headless"
	launch_args = OS.get_cmdline_user_args()
	role = GameRole.kind_from_cli_args(launch_args)
	EventBus.local_role_changed.emit(get_role_key())


func set_role(new_role: GameRole.Kind) -> void:
	if role == new_role:
		return
	role = new_role
	EventBus.local_role_changed.emit(get_role_key())


func get_role_key() -> StringName:
	return GameRole.key_from_kind(role)


func is_player() -> bool:
	return role == GameRole.Kind.PLAYER


func is_gm() -> bool:
	return role == GameRole.Kind.GM


func is_server() -> bool:
	return role == GameRole.Kind.SERVER


func get_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", VERSION_FALLBACK))


func get_boot_info() -> Dictionary:
	return {
		"name": str(ProjectSettings.get_setting("application/config/name", "NEWAIRPG")),
		"version": get_version(),
		"role": get_role_key(),
		"headless": is_headless,
	}
