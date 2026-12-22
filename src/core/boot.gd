extends Node
## Стартовая сцена: выбирает, что открыть в зависимости от роли и режима запуска.
## Сцены задаются через @export, а не жёсткими res:// путями в логике.


@export var main_menu_scene: PackedScene
@export var server_scene: PackedScene


func _ready() -> void:
	if App.role == GameRole.Kind.SERVER or App.is_headless:
		if server_scene != null:
			get_tree().call_deferred("change_scene_to_packed", server_scene)
			return
		print("[boot] Headless/server режим: серверная сцена ещё не реализована (этап M1).")
		get_tree().quit(0)
		return
	if main_menu_scene == null:
		push_error("[boot] main_menu_scene не назначена")
		get_tree().quit(1)
		return
	get_tree().call_deferred("change_scene_to_packed", main_menu_scene)
