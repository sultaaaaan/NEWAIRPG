extends SceneTree
## E2E-драйвер синхронизации движения через реальные UI-сцены (MainMenu → Lobby → World).
## Запускается в двух процессах (см. tools/run_movement_integration.ps1):
##   godot --headless --path . -s res://tests/ui_movement_driver.gd -- --mode=host --port=24690
##   godot --headless --path . -s res://tests/ui_movement_driver.gd -- --mode=client --port=24690
## Хост-игрок жмёт D (вправо по экрану), клиент-игрок жмёт W (вверх по экрану).
## Оба процесса проверяют: оба героя сдвинулись, представление совпадает со снапшотом сервера,
## локальное предсказание совпадает с сервером, после выхода — возврат в меню.


var _mode: String = "host"
var _port: int = 24690
var _net: Node


func _initialize() -> void:
	_run.call_deferred()


func _wait_frames(count: int) -> void:
	for _i: int in range(count):
		await process_frame


func _wait_until(predicate: Callable, timeout_sec: float) -> bool:
	var deadline_ms: int = Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while not bool(predicate.call()):
		await process_frame
		if Time.get_ticks_msec() >= deadline_ms:
			return false
	return true


func _run() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--mode="):
			_mode = arg.trim_prefix("--mode=")
		elif arg.begins_with("--port="):
			_port = int(arg.trim_prefix("--port="))
	_net = root.get_node("NetSession")
	change_scene_to_file("res://scenes/main_menu.tscn")
	await _wait_frames(8)
	var ok: bool = false
	if _mode == "host":
		ok = await _run_host(current_scene)
	else:
		ok = await _run_client(current_scene)
	print("[move-sync:%s] EXIT code=%d" % [_mode, 0 if ok else 1])
	quit(0 if ok else 1)


func _run_host(menu: Node) -> bool:
	menu.get_node("%NameEdit").text = "Хост"
	menu.get_node("%HostPortSpin").value = _port
	menu.get_node("%HostButton").emit_signal("pressed")
	await _wait_frames(12)
	if current_scene == null or current_scene.name != "Lobby":
		print("[move-sync:host] FAIL: лобби не открылось")
		return false
	var lobby: Node = current_scene
	var lobby_ready: bool = await _wait_until(
		func() -> bool:
			return (
				int(_net.get("snapshot").get("connected_count", 0)) >= 2
				and bool(_net.get("snapshot").get("can_start", false))
			),
		20.0
	)
	if not lobby_ready:
		print("[move-sync:host] FAIL: клиент не подключился/не готов")
		return false
	lobby.get_node("%StartButton").emit_signal("pressed")
	var world_ready: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "World", 10.0
	)
	if not world_ready:
		print("[move-sync:host] FAIL: мир не открылся")
		return false
	await _wait_frames(8)
	var world: Node = current_scene
	var heroes_ready: bool = await _wait_until(
		func() -> bool: return (world.get("_heroes") as Dictionary).size() == 2, 10.0
	)
	if not heroes_ready:
		print("[move-sync:host] FAIL: второй герой не появился")
		return false

	await create_timer(2.0, true).timeout
	Input.action_press("move_right")
	await create_timer(1.0, true).timeout
	Input.action_release("move_right")
	await create_timer(1.0, true).timeout
	var sync_ok: bool = _evaluate_sync(world)

	var client_left: bool = await _wait_until(
		func() -> bool: return int(_net.get("snapshot").get("connected_count", 0)) <= 1, 20.0
	)
	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "MainMenu", 10.0
	)
	var final_ok: bool = (
		sync_ok
		and client_left
		and menu_back
		and int(_net.get("mode")) == 0
	)
	print(
		"[move-sync:host] RESULT sync=%s client_left=%s menu_back=%s mode=%d"
		% [str(sync_ok), str(client_left), str(menu_back), int(_net.get("mode"))]
	)
	return final_ok


func _run_client(menu: Node) -> bool:
	menu.get_node("%NameEdit").text = "Клиент"
	menu.get_node("%JoinPortSpin").value = _port
	menu.get_node("%JoinRoleOption").select(0)
	menu.get_node("%JoinButton").emit_signal("pressed")
	var lobby_ready: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "Lobby", 10.0
	)
	if not lobby_ready:
		print("[move-sync:client] FAIL: лобби не открылось")
		return false
	await _wait_frames(8)
	var lobby: Node = current_scene
	lobby.get_node("%ReadyButton").button_pressed = true
	var world_ready: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "World", 15.0
	)
	if not world_ready:
		print("[move-sync:client] FAIL: мир не открылся")
		return false
	await _wait_frames(8)
	var world: Node = current_scene

	await create_timer(0.8, true).timeout
	Input.action_press("move_up")
	await create_timer(1.0, true).timeout
	Input.action_release("move_up")
	var host_moved: bool = await _wait_until(
		func() -> bool:
			var snapshot: Dictionary = _net.get("latest_world_snapshot")
			var heroes: Dictionary = snapshot.get("heroes", {})
			if not heroes.has(1):
				return false
			var entry: Dictionary = heroes[1]
			var host_pos: Vector3 = entry.get("p", Vector3.ZERO)
			return host_pos.distance_to(HeroSpawnLayout.spawn_position(1)) > 1.5,
		20.0
	)
	if not host_moved:
		print("[move-sync:client] FAIL: не дождались движения героя хоста")
		return false
	await create_timer(2.6, true).timeout
	var sync_ok: bool = _evaluate_sync(world)

	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "MainMenu", 10.0
	)
	var notice: String = str(current_scene.get_node("%StatusLabel").text) if menu_back else ""
	var final_ok: bool = sync_ok and host_moved and menu_back and int(_net.get("mode")) == 0
	print(
		"[move-sync:client] RESULT sync=%s host_moved=%s menu_back=%s mode=%d notice=%s"
		% [str(sync_ok), str(host_moved), str(menu_back), int(_net.get("mode")), notice]
	)
	return final_ok


func _evaluate_sync(world: Node) -> bool:
	var heroes: Dictionary = world.get("_heroes")
	var snapshot: Dictionary = _net.get("latest_world_snapshot")
	var snapshot_heroes: Dictionary = snapshot.get("heroes", {})
	var own_peer: int = int(_net.get("local_peer_id"))
	var all_ok: bool = heroes.size() >= 2
	var max_view_error: float = 0.0
	var min_moved: float = 999.0
	var parts: Array[String] = []
	for peer_key: Variant in heroes.keys():
		var peer_id: int = int(peer_key)
		var hero: HeroPlaceholder = heroes[peer_key]
		if not snapshot_heroes.has(peer_id):
			all_ok = false
			parts.append("peer=%d no_snapshot" % peer_id)
			continue
		var entry: Dictionary = snapshot_heroes[peer_id]
		var reported: Vector3 = entry.get("p", Vector3.ZERO)
		var view_position: Vector3 = hero.global_position
		var view_error: float = Vector2(view_position.x - reported.x, view_position.z - reported.z).length()
		var spawn: Vector3 = HeroSpawnLayout.spawn_position(hero.player_slot)
		var moved: float = Vector2(reported.x - spawn.x, reported.z - spawn.z).length()
		max_view_error = maxf(max_view_error, view_error)
		min_moved = minf(min_moved, moved)
		if view_error > 0.2 or moved < 0.8:
			all_ok = false
		parts.append(
			"peer=%d moved=%.2f view_err=%.4f view=(%.2f,%.2f) server=(%.2f,%.2f)"
			% [peer_id, moved, view_error, view_position.x, view_position.z, reported.x, reported.z]
		)
	var own_error: float = 0.0
	var predictor: Variant = world.get("_local_predictor")
	if predictor == null:
		all_ok = false
	else:
		var predicted: HeroMotionState = predictor.call("get_predicted_state")
		var own_entry: Dictionary = snapshot_heroes.get(own_peer, {})
		if own_entry.is_empty():
			all_ok = false
		else:
			var own_server: Vector3 = own_entry.get("p", Vector3.ZERO)
			own_error = Vector2(predicted.position.x - own_server.x, predicted.position.z - own_server.z).length()
			if own_error > 0.15:
				all_ok = false
	print(
		"[move-sync:%s] SYNC_OK=%s own_peer=%d tick=%d max_view_error=%.4f own_error=%.4f min_moved=%.3f | %s"
		% [
			_mode,
			str(all_ok),
			own_peer,
			int(snapshot.get("tick", 0)),
			max_view_error,
			own_error,
			min_moved,
			" ; ".join(parts),
		]
	)
	return all_ok
