extends SceneTree
## E2E-драйвер M1.5: GM-консоль v0 через реальные UI-сцены и реальный ENet.
## Запускается в трёх процессах (см. tools/run_gm_integration.ps1):
##   godot --headless --path . -s res://tests/gm_sync_driver.gd -- --mode=host --port=24710
##   godot --headless --path . -s res://tests/gm_sync_driver.gd -- --mode=player2 --port=24710
##   godot --headless --path . -s res://tests/gm_sync_driver.gd -- --mode=gm --port=24710
## Сценарий: хост-игрок + второй игрок + Мастер (клиент). Мастер через консоль (GmConsole):
## вселяется в патрульного NPC и ведёт его WASD, освобождает; спавнит объект и NPC, удаляет объект;
## ставит симуляцию на паузу (герои стоят) и снимает; шлёт сообщение игрокам; в бою через «Арбитр»
## выдаёт преимущество вожаку, назначает трюк «Сбить с ног», бросает проверку STR герою, реакцию 2d6
## и проверку морали лучнику. Все три процесса сверяют одинаковый SHA-256 отпечаток снапшота боя.
##
## Запуск через -s: без прямых ссылок на autoload-имена и классы, зависящие от них —
## только root.get_node(...), GridMetrics.

const HOST_WEAPON_ID: String = "heavy_weapon"
const CLIENT_WEAPON_ID: String = "bow"
const HERO_HP: int = 40
const MESSAGE_TEXT: String = "Привет, герои!"

var _mode: String = "host"
var _port: int = 24710
var _net: Node
var _content: Node
var _gm_notices: Array[String] = []
var _event_bus: Node
var _bus_encounter_started: int = 0
var _bus_pause_events: int = 0
var _combat_watch: Dictionary = {}


func _initialize() -> void:
	_run.call_deferred()


func _on_gm_notice(text: String) -> void:
	_gm_notices.append(text)


func _on_bus_encounter_started(_id: int) -> void:
	_bus_encounter_started += 1


func _on_bus_pause(is_paused: bool) -> void:
	_bus_pause_events += 1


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
	_content = root.get_node("ContentDB")
	_event_bus = root.get_node("EventBus")
	_net.gm_notice.connect(_on_gm_notice)
	_event_bus.encounter_started.connect(_on_bus_encounter_started)
	_event_bus.simulation_pause_changed.connect(_on_bus_pause)
	change_scene_to_file("res://scenes/main_menu.tscn")
	await _wait_frames(8)
	var ok: bool = false
	if _mode == "host":
		ok = await _run_host(current_scene)
	elif _mode == "player2":
		ok = await _run_player2(current_scene)
	else:
		ok = await _run_gm(current_scene)
	if not ok and bool(_net.call("is_online")):
		_net.call("leave_session")
	print("[gm-sync:%s] EXIT code=%d" % [_mode, 0 if ok else 1])
	quit(0 if ok else 1)


## --- Вход в лобби/мир ---

func _run_host(menu: Node) -> bool:
	var tag: String = "[gm-sync:host]"
	menu.get_node("%NameEdit").text = "Хост"
	menu.get_node("%HostPortSpin").value = _port
	menu.get_node("%HostButton").emit_signal("pressed")
	await _wait_frames(12)
	if current_scene == null or current_scene.name != "Lobby":
		print("%s FAIL: лобби не открылось" % tag)
		return false
	var lobby: Node = current_scene
	var lobby_ready: bool = await _wait_until(
		func() -> bool:
			return (
				int(_net.get("snapshot").get("connected_count", 0)) >= 3
				and bool(_net.get("snapshot").get("can_start", false))
			),
		25.0
	)
	if not lobby_ready:
		print("%s FAIL: игроки/Мастер не подключились" % tag)
		return false
	lobby.get_node("%StartButton").emit_signal("pressed")
	var world: Node = await _wait_for_world(10.0)
	if world == null:
		print("%s FAIL: мир не открылся" % tag)
		return false
	if not await _confirm_hero(true):
		print("%s FAIL: герой хоста не подтверждён" % tag)
		return false
	var all_ready: bool = await _wait_until(func() -> bool: return _hero_count() == 2, 25.0)
	if not all_ready:
		print("%s FAIL: второй игрок не подтвердил героя (heroes=%d)" % [tag, _hero_count()])
		return false
	var ok: bool = await _player_flow(world)
	if not ok:
		return false
	# Хост не закрывает сервер, пока клиенты (игрок 2 и Мастер) не дочитают финальный снапшот боя и не выйдут сами.
	var others_left: bool = await _wait_until(
		func() -> bool: return int((_net.get("snapshot") as Dictionary).get("connected_count", 0)) <= 1, 30.0
	)
	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(func() -> bool: return _is_menu(), 10.0)
	if not others_left:
		print("%s FAIL: клиенты не вышли (connected=%d)" % [tag, int((_net.get("snapshot") as Dictionary).get("connected_count", 0))])
	return await _finish(tag, menu_back and others_left)


func _run_player2(menu: Node) -> bool:
	var tag: String = "[gm-sync:player2]"
	menu.get_node("%NameEdit").text = "Игрок 2"
	menu.get_node("%JoinPortSpin").value = _port
	menu.get_node("%JoinRoleOption").select(0)
	menu.get_node("%JoinButton").emit_signal("pressed")
	var lobby_ok: bool = await _wait_until(func() -> bool: return current_scene != null and current_scene.name == "Lobby", 10.0)
	if not lobby_ok:
		print("%s FAIL: лобби не открылось" % tag)
		return false
	await _wait_frames(8)
	current_scene.get_node("%ReadyButton").button_pressed = true
	var world: Node = await _wait_for_world(20.0)
	if world == null:
		print("%s FAIL: мир не открылся" % tag)
		return false
	if not await _confirm_hero(false):
		print("%s FAIL: герой игрока 2 не подтверждён" % tag)
		return false
	var ok: bool = await _player_flow(world)
	if not ok:
		return false
	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(func() -> bool: return _is_menu(), 10.0)
	return await _finish(tag, menu_back)


func _run_gm(menu: Node) -> bool:
	var tag: String = "[gm-sync:gm]"
	menu.get_node("%NameEdit").text = "Мастер"
	menu.get_node("%JoinPortSpin").value = _port
	# JoinRoleOption: 0 — Игрок, 1 — Мастер, 2 — Наблюдатель.
	menu.get_node("%JoinRoleOption").select(1)
	menu.get_node("%JoinButton").emit_signal("pressed")
	var lobby_ok: bool = await _wait_until(func() -> bool: return current_scene != null and current_scene.name == "Lobby", 10.0)
	if not lobby_ok:
		print("%s FAIL: лобби не открылось" % tag)
		return false
	await _wait_frames(8)
	current_scene.get_node("%ReadyButton").button_pressed = true
	var world: Node = await _wait_for_world(25.0)
	if world == null:
		print("%s FAIL: мир не открылся" % tag)
		return false
	var ok: bool = await _gm_flow(world)
	if not ok:
		return false
	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(func() -> bool: return _is_menu(), 10.0)
	return await _finish(tag, menu_back)


func _wait_for_world(timeout_sec: float) -> Node:
	var ready: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "World", timeout_sec
	)
	if not ready:
		return null
	await _wait_frames(8)
	return current_scene


func _is_menu() -> bool:
	return current_scene != null and current_scene.name == "MainMenu"


func _confirm_hero(is_host: bool) -> bool:
	var draft_ready: bool = await _wait_until(func() -> bool: return not _local_draft().is_empty(), 15.0)
	if not draft_ready:
		return false
	_net.call("select_hero_weapon", HOST_WEAPON_ID if is_host else CLIENT_WEAPON_ID)
	await _wait_frames(2)
	var guard: int = 0
	while int(_local_draft().get("over_capacity", 0)) > 0 and guard < 40:
		guard += 1
		if not await _discard_one_gear():
			print("[gm-sync:%s] CONFIRM-DEBUG discard failed: draft=%s notice=%s" % [_mode, str(_local_draft()), str(_net.get("last_notice"))])
			return false
	await _wait_frames(2)
	_net.call("confirm_hero")
	var local_peer: int = int(_net.get("local_peer_id"))
	var confirmed: bool = await _wait_until(func() -> bool: return not _hero(local_peer).is_empty(), 10.0)
	if not confirmed:
		print("[gm-sync:%s] CONFIRM-DEBUG hero missing: local_peer=%d notice=%s heroes=%s over=%s" % [
			_mode, local_peer, str(_net.get("last_notice")),
			str(((_net.get("latest_hero_roster") as Dictionary).get("heroes", {}) as Dictionary).keys()),
			str(_local_draft().get("over_capacity", "?")),
		])
	return confirmed


func _discard_one_gear() -> bool:
	var draft: Dictionary = _local_draft()
	for choice_variant: Variant in draft.get("gear_choices", []):
		var choice: Dictionary = choice_variant
		var key: String = str(choice.get("key", ""))
		if key.is_empty() or bool(choice.get("discarded", false)) or str(choice.get("item_id", "")).is_empty():
			continue
		var before: int = (draft.get("discarded_gear_keys", []) as Array).size()
		_net.call("set_hero_gear_discarded", key, true)
		var pred: Callable = func() -> bool:
			return (_local_draft().get("discarded_gear_keys", []) as Array).size() > before
		if await _wait_until(pred, 8.0):
			await _wait_frames(2)
			return true
	return false


## --- Снапшоты ---

func _local_draft() -> Dictionary:
	var drafts: Dictionary = (_net.get("latest_hero_roster") as Dictionary).get("drafts", {}) as Dictionary
	return drafts.get(int(_net.get("local_peer_id")), {}) as Dictionary


func _hero(peer_id: int) -> Dictionary:
	var heroes: Dictionary = (_net.get("latest_hero_roster") as Dictionary).get("heroes", {}) as Dictionary
	return heroes.get(peer_id, {}) as Dictionary


func _hero_count() -> int:
	return ((_net.get("latest_hero_roster") as Dictionary).get("heroes", {}) as Dictionary).size()


func _world_info() -> Dictionary:
	return _net.get("latest_world_info") as Dictionary


func _encounter() -> Dictionary:
	return _net.get("latest_encounter") as Dictionary


func _hero_view(snap: Dictionary, peer_id: int) -> Dictionary:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	return combatants.get("hero:%d" % peer_id, {}) as Dictionary


func _npc_pos(npc_id: String) -> Vector3:
	var npcs: Dictionary = (_net.get("latest_world_snapshot") as Dictionary).get("npcs", {}) as Dictionary
	return (npcs.get(npc_id, {}) as Dictionary).get("p", Vector3.ZERO) as Vector3


func _has_npc_motion(npc_id: String) -> bool:
	var npcs: Dictionary = (_net.get("latest_world_snapshot") as Dictionary).get("npcs", {}) as Dictionary
	return npcs.has(npc_id)


func _rolls_of_kind(snap: Dictionary, kind: String) -> Array:
	var result: Array = []
	for roll_variant: Variant in snap.get("rolls", []) as Array:
		if str((roll_variant as Dictionary).get("kind", "")) == kind:
			result.append(roll_variant)
	return result


func _rolls_by(snap: Dictionary, kind: String, actor: String) -> Array:
	var result: Array = []
	for roll_variant: Variant in snap.get("rolls", []) as Array:
		var roll: Dictionary = roll_variant
		if str(roll.get("kind", "")) == kind and str(roll.get("actor", "")) == actor:
			result.append(roll)
	return result


func _encounter_has_log_text_part(snap: Dictionary, part: String) -> bool:
	for entry_variant: Variant in snap.get("log", []) as Array:
		if str((entry_variant as Dictionary).get("text", "")).contains(part):
			return true
	return false


## --- Общий поток игрока (хост и игрок 2) ---

func _player_flow(world: Node) -> bool:
	var tag: String = "[gm-sync:%s]" % _mode
	var is_host: bool = _mode == "host"
	var local_peer: int = int(_net.get("local_peer_id"))
	var failures: Array[String] = []
	_combat_watch = {}
	var checks: Dictionary = {
		"patrol_seen": false, "possess_seen": false, "possess_stopped": false, "manual_moved": false,
		"released_resumed": false, "spawn_seen": false, "remove_seen": false, "paused_seen": false,
		"pause_label_seen": false, "unpaused": false, "message_seen": false, "notice_label_seen": false,
		"arbiter_adv_seen": false, "gm_check_seen": false, "gm_stunt_seen": false, "morale_seen": false,
		"chief_adv_attack": false, "ended": false, "gm_snapshot_private": false,
	}

	# 1. Стартовые NPC и патруль (до вмешательства Мастера).
	var ready: bool = await _wait_until(
		func() -> bool: return (_world_info().get("npcs", {}) as Dictionary).size() == 2 and _hero_count() == 2, 25.0
	)
	if not ready:
		failures.append("мир/герои не готовы")
	# Стартовые NPC уже в сцене и в движении: ждём, пока придут и world_info, и motion-снапшот.
	await _wait_until(func() -> bool: return world.get("_npcs").size() == 2 and _has_npc_motion("npc:1"), 8.0)
	if (world.get("_npcs") as Dictionary).size() != 2:
		failures.append("в сцене мира не 2 фигурки NPC (%d)" % (world.get("_npcs") as Dictionary).size())
	var guard_start: Vector3 = _npc_pos("npc:1")
	var merchant_start: Vector3 = _npc_pos("npc:2")
	# Ждём движение стражника не дольше ~1.2 с и выходим сразу, как только он заметно сдвинулся
	# (чтобы не гоняться с Мастером, который вот-вот вселится и остановит патруль).
	var patrol_deadline: int = Time.get_ticks_msec() + 1200
	while Time.get_ticks_msec() < patrol_deadline and _npc_pos("npc:1").distance_to(guard_start) <= 0.6:
		await process_frame
	if _npc_pos("npc:1").distance_to(guard_start) > 0.5:
		checks["patrol_seen"] = true
	else:
		failures.append("стражник не патрулирует")
	if _npc_pos("npc:2").distance_to(merchant_start) > 0.02:
		failures.append("торговец сдвинулся сам")

	# 2. Вселение Мастера в стражника.
	print("%s STEP 1 patrol_seen=%s start=%s end=%s t=%d" % [tag, str(checks["patrol_seen"]), str(guard_start), str(_npc_pos("npc:1")), Time.get_ticks_msec()])
	if await _wait_until(func() -> bool: return str(_world_info().get("possessed", "")) == "npc:1", 20.0):
		checks["possess_seen"] = true
	else:
		failures.append("не дождались вселения в npc:1")
	# Даём последнему «долетевшему» снапшоту движения улечься (по реальному времени, не по кадрам),
	# затем проверяем, что патруль остановлен.
	await create_timer(0.25, true).timeout
	var possessed_pos: Vector3 = _npc_pos("npc:1")
	await create_timer(0.4, true).timeout
	if _npc_pos("npc:1").distance_to(possessed_pos) < 0.06:
		checks["possess_stopped"] = true
	else:
		failures.append("вселённый стражник продолжил патруль сам (сдвиг %.2f м)" % _npc_pos("npc:1").distance_to(possessed_pos))
	print("%s STEP 2 possess=%s stopped=%s moved=%.2f t=%d" % [tag, str(checks["possess_seen"]), str(checks["possess_stopped"]), _npc_pos("npc:1").distance_to(possessed_pos), Time.get_ticks_msec()])
	var moved_ok: bool = await _wait_until(func() -> bool: return _npc_pos("npc:1").distance_to(possessed_pos) > 0.9, 10.0)
	if moved_ok:
		checks["manual_moved"] = true
	else:
		failures.append("вселённый стражник не пошёл по вводу Мастера")
	if await _wait_until(func() -> bool: return str(_world_info().get("possessed", "")) == "", 15.0):
		await _wait_frames(6)
		var release_pos: Vector3 = _npc_pos("npc:1")
		var resumed: bool = await _wait_until(func() -> bool: return _npc_pos("npc:1").distance_to(release_pos) > 0.3, 10.0)
		if resumed:
			checks["released_resumed"] = true
		else:
			failures.append("освобождённый стражник не вернулся к патрулю")
	else:
		failures.append("не дождались освобождения NPC")

	# 3. Спавн объекта и NPC, удаление объекта.
	print("%s STEP 3 released_resumed=%s t=%d" % [tag, str(checks["released_resumed"]), Time.get_ticks_msec()])
	if await _wait_until(
		func() -> bool:
			return (_world_info().get("props", {}) as Dictionary).size() == 1 and (_world_info().get("npcs", {}) as Dictionary).size() == 3,
		20.0
	):
		# Считываем состояние сразу в том же кадре, когда оно появилось (Мастер позже удалит объект).
		var props: Dictionary = _world_info().get("props", {}) as Dictionary
		var prop_id: String = str(props.keys()[0])
		var prop: Dictionary = props[prop_id] as Dictionary
		var prop_is_crate: bool = str(prop.get("prop_id", "")) == "crate"
		await _wait_frames(4)
		if (
			prop_is_crate
			and (world.get("_props") as Dictionary).size() == 1
			and (world.get("_npcs") as Dictionary).size() == 3
		):
			checks["spawn_seen"] = true
		else:
			failures.append("заспавненный объект/NPC не появились в сцене (%s, props=%d, npcs=%d)" % [
				str(prop_is_crate), (world.get("_props") as Dictionary).size(), (world.get("_npcs") as Dictionary).size()
			])
	else:
		failures.append("не дождались спавна объекта и NPC")
	if await _wait_until(
		func() -> bool:
			var info: Dictionary = _world_info()
			return (info.get("props", {}) as Dictionary).is_empty() and (info.get("npcs", {}) as Dictionary).size() == 3,
		15.0
	):
		await _wait_frames(6)
		if (world.get("_props") as Dictionary).is_empty():
			checks["remove_seen"] = true
		else:
			failures.append("удалённый объект остался в сцене")
	else:
		failures.append("не дождались удаления объекта")

	# 4. Пауза Мастера: герой стоит, метка паузы видна; после снятия — снова ходит.
	print("%s STEP 4 spawn=%s remove=%s t=%d" % [tag, str(checks["spawn_seen"]), str(checks["remove_seen"]), Time.get_ticks_msec()])
	if await _wait_until(func() -> bool: return bool(_world_info().get("paused", false)), 25.0):
		checks["paused_seen"] = true
		await _wait_frames(6)
		var pause_label: Label = world.get_node_or_null("%PauseLabel") as Label
		if pause_label != null and pause_label.visible:
			checks["pause_label_seen"] = true
		else:
			failures.append("метка паузы не видна игроку")
		if bool(world.get("_paused_by_gm")):
			pass
		else:
			failures.append("WorldScene не увидел паузу Мастера")
		if is_host:
			# Предсказание локального героя на паузе остановлено; ввод движения не сдвигает героя.
			await _wait_frames(8)
			var predictor: Node = world.get("_local_predictor") as Node
			if predictor != null and bool(predictor.call("is_active")):
				failures.append("предсказание героя не встало на паузу Мастера")
			var hero_before: Vector3 = _hero_snapshot_pos(local_peer)
			Input.action_press("move_right")
			await create_timer(0.7, true).timeout
			Input.action_release("move_right")
			await _wait_frames(6)
			if _hero_snapshot_pos(local_peer).distance_to(hero_before) > 0.05:
				failures.append("герой сдвинулся на паузе Мастера")
		if await _wait_until(func() -> bool: return not bool(_world_info().get("paused", false)), 20.0):
			checks["unpaused"] = true
			await _wait_frames(10)
			var pause_label_after: Label = world.get_node_or_null("%PauseLabel") as Label
			if pause_label_after != null and pause_label_after.visible:
				failures.append("метка паузы не скрылась после снятия")
			if is_host:
				var predictor2: Node = world.get("_local_predictor") as Node
				var resumed: bool = await _wait_until(
					func() -> bool: return predictor2 != null and bool(predictor2.call("is_active")), 6.0
				)
				if not resumed:
					failures.append("предсказание героя не возобновилось после снятия паузы")
				await _wait_frames(10)
				var hero_before2: Vector3 = _hero_snapshot_pos(local_peer)
				Input.action_press("move_right")
				await create_timer(0.8, true).timeout
				Input.action_release("move_right")
				await create_timer(0.4, true).timeout
				if _hero_snapshot_pos(local_peer).distance_to(hero_before2) < 0.4:
					failures.append("герой не пошёл после снятия паузы")
		else:
			failures.append("пауза Мастера не снята")
	else:
		failures.append("не дождались паузы Мастера")

	# 5. Сообщение игрокам.
	var got_message: bool = await _wait_until(func() -> bool: return _gm_notices.has("Мастер: %s" % MESSAGE_TEXT), 15.0)
	if got_message:
		checks["message_seen"] = true
		await _wait_frames(4)
		var notice_label: Label = world.get_node_or_null("%GmNoticeLabel") as Label
		if notice_label != null and notice_label.visible and notice_label.text == "Мастер: %s" % MESSAGE_TEXT:
			checks["notice_label_seen"] = true
		else:
			failures.append("баннер сообщения Мастера не показан в HUD")
	else:
		failures.append("сообщение Мастера не дошло до игрока")

	# 6. Бой: Мастер через арбитр выдаёт преимущество, назначает трюк, проверку и мораль.
	print("%s STEP 5 message=%s notice=%s t=%d" % [tag, str(checks["message_seen"]), str(checks["notice_label_seen"]), Time.get_ticks_msec()])
	if is_host:
		print("%s STEP 6 hosting: starting encounter" % tag)
		var roster: Variant = _net.get("_hero_roster")
		if roster != null:
			for hero_variant: Variant in roster.call("get_heroes"):
				(hero_variant as Variant).set("max_hp", HERO_HP)
				(hero_variant as Variant).set("hp", HERO_HP)
		await _wait_frames(4)
		if not bool(_net.call("start_encounter", "goblin_patrol")):
			failures.append("start_encounter вернул false")
		print("%s STEP 6b start_encounter returned, status=%s" % [tag, str(_encounter().get("status", ""))])
	var active: bool = await _wait_until(
		func() -> bool: return str(_encounter().get("status", "")) == "active", 20.0
	)
	if not active:
		failures.append("бой не начался")
	else:
		await _wait_frames(10)
		if is_host:
			var gm_check_ok: bool = await _wait_until(
				func() -> bool: return _rolls_by(_encounter(), "gm_check", "peer:%d" % local_peer).size() >= 1, 25.0
			)
			if gm_check_ok:
				checks["gm_check_seen"] = true
			else:
				failures.append("нет проверки Мастера для героя в журнале боя")
			if await _wait_until(func() -> bool: return _rolls_of_kind(_encounter(), "gm_stunt_save").size() >= 1, 25.0):
				checks["gm_stunt_seen"] = true
			else:
				failures.append("нет броска трюка Мастера в журнале боя")
			if await _wait_until(
				func() -> bool:
					for roll_variant: Variant in _rolls_of_kind(_encounter(), "morale"):
						var meta: Dictionary = (roll_variant as Dictionary).get("meta", {}) as Dictionary
						if str(meta.get("reason", "")) == "Мастер":
							return true
					return false,
				25.0
			):
				checks["morale_seen"] = true
			else:
				failures.append("нет проверки морали от Мастера в журнале боя")
			# Ждём, пока Мастер выдаст преимущество вожаку: только после этого хост завершает ход.
			var adv_ok: bool = await _wait_until(
				func() -> bool:
					var chief: Dictionary = ((_encounter().get("combatants", {}) as Dictionary).get("enemy:0", {}) as Dictionary)
					return str((chief.get("arbiter", {}) as Dictionary).get("mode", "")) == "advantage",
				25.0
			)
			if adv_ok:
				checks["arbiter_adv_seen"] = true
			else:
				failures.append("Мастер не выдал преимущество вожаку")
		# Завершаем ходы героев (кнопкой CombatPanel, если доступна), пока бой не завершится.
		await _play_out_combat(world, local_peer)
		# Снапшот боя хранит только последние 80 бросков/записей: всё, что нужно проверить, ловим по ходу боя.
		var watch: Dictionary = _combat_watch
		if not is_host:
			# Второй игрок видит общий журнал боя: проверка Мастера назначена герою-хосту (hero:1).
			checks["gm_check_seen"] = bool(watch.get("gm_check", false))
			if not bool(checks["gm_check_seen"]):
				failures.append("нет проверки Мастера в журнале боя")
			checks["gm_stunt_seen"] = bool(watch.get("gm_stunt_save", false))
			if not bool(checks["gm_stunt_seen"]):
				failures.append("нет броска трюка Мастера в журнале боя")
			checks["morale_seen"] = bool(watch.get("morale_master", false))
			if not bool(checks["morale_seen"]):
				failures.append("нет проверки морали от Мастера в журнале боя")
			checks["arbiter_adv_seen"] = bool(watch.get("arbiter_log", false))
			if not bool(checks["arbiter_adv_seen"]):
				failures.append("нет записей арбитра Мастера в журнале боя")
		checks["chief_adv_attack"] = bool(watch.get("chief_adv_attack", false))
		if not bool(checks["chief_adv_attack"]):
			failures.append("атака вожака не прошла с преимуществом Мастера")
		print("%s WATCH=%s" % [tag, str(watch)])
	var ended: bool = str(_encounter().get("status", "")) == "ended"
	checks["ended"] = ended
	if not ended:
		failures.append("бой не завершился")
	var outcome: String = str(_encounter().get("outcome", ""))
	if not (outcome == "victory" or outcome == "defeat"):
		failures.append("некорректный исход боя: %s" % outcome)
	# Снапшот Мастера (журнал) игрокам не приходит.
	if (_net.get("latest_gm") as Dictionary).is_empty():
		checks["gm_snapshot_private"] = true
	else:
		failures.append("снапшот Мастера пришёл игроку")
	var digest: String = _encounter_digest(_encounter())
	var ok: bool = failures.is_empty()
	print(
		"[gm-sync:%s] GM_SYNC_OK=%s outcome=%s round=%d checks=%s failures=%s digest=%s"
		% [_mode, str(ok), outcome, int(_encounter().get("round", 0)), str(checks), str(failures), digest]
	)
	return ok


## Позиция героя в последнем снапшоте движения (leр — локальный peer).
func _hero_snapshot_pos(peer_id: int) -> Vector3:
	var heroes: Dictionary = (_net.get("latest_world_snapshot") as Dictionary).get("heroes", {}) as Dictionary
	return (heroes.get(peer_id, {}) as Dictionary).get("p", Vector3.ZERO) as Vector3


## Отметить в _combat_watch факты, которые встречаются в журнале боя (пока они не вытеснены окном 80 записей).
func _scan_combat_watch(snap: Dictionary) -> void:
	for roll_variant: Variant in snap.get("rolls", []) as Array:
		var roll: Dictionary = roll_variant
		var kind: String = str(roll.get("kind", ""))
		var actor: String = str(roll.get("actor", ""))
		if kind == "gm_check":
			_combat_watch["gm_check"] = true
		elif kind == "gm_stunt_save":
			_combat_watch["gm_stunt_save"] = true
		elif kind == "morale" and str((roll.get("meta", {}) as Dictionary).get("reason", "")) == "Мастер":
			_combat_watch["morale_master"] = true
		elif (
			kind == "attack" and actor == "enemy:0" and str(roll.get("mode", "")) == "advantage"
			and (roll.get("dice", []) as Array).size() == 2
		):
			_combat_watch["chief_adv_attack"] = true
	for entry_variant: Variant in snap.get("log", []) as Array:
		if str((entry_variant as Dictionary).get("kind", "")) == "arbiter":
			_combat_watch["arbiter_log"] = true


## Завершать ходы героев, пока бой не закончится (кнопка CombatPanel или API).
func _play_out_combat(world: Node, local_peer: int) -> void:
	var deadline_ms: int = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < deadline_ms:
		var snap: Dictionary = _encounter()
		_scan_combat_watch(snap)
		var status: String = str(snap.get("status", ""))
		if status == "ended":
			break
		if status == "active" and str(snap.get("active_side", "")) == "heroes":
			var local: Dictionary = _hero_view(snap, local_peer)
			if bool(local.get("can_act", false)):
				var used_button: bool = false
				if _mode == "host":
					var panel: Node = world.get("_combat_panel") as Node
					var button: Button = _find_button(panel, "Завершить ход") if panel != null else null
					if button != null and not button.disabled:
						button.emit_signal("pressed")
						used_button = true
				if not used_button:
					_net.call("combat_end_turn")
				await _wait_frames(4)
				continue
		await _wait_frames(3)


## --- Поток Мастера ---

func _gm_flow(world: Node) -> bool:
	var tag: String = "[gm-sync:gm]"
	var failures: Array[String] = []
	var checks: Dictionary = {}
	var console: Node = world.get("_gm_console") as Node
	if console == null or not bool(console.get("visible")):
		print("%s FAIL: консоль Мастера не создана/не видна" % tag)
		return false
	checks["console_visible"] = true
	var tabs: TabContainer = console.get("_tabs") as TabContainer
	checks["tabs"] = tabs != null and tabs.get_tab_count() == 3
	if not bool(checks["tabs"]):
		failures.append("в консоли не 3 вкладки")

	# Ждём героев и NPC.
	var ready: bool = await _wait_until(
		func() -> bool: return (_world_info().get("npcs", {}) as Dictionary).size() == 2 and _hero_count() == 2, 30.0
	)
	if not ready:
		failures.append("герои/NPC не готовы")
	await _wait_frames(6)
	var entity_list: Node = console.get("_entity_list") as Node
	checks["entity_rows"] = entity_list != null and entity_list.get_child_count() >= 4
	# Фигурки NPC в сцене Мастера.
	checks["npc_nodes"] = (world.get("_npcs") as Dictionary).size() == 2

	# 1. Патруль до вмешательства (фиксированное окно ~1.2 с, чтобы игроки успели увидеть движение).
	var guard_start: Vector3 = _npc_pos("npc:1")
	await create_timer(1.2, true).timeout
	checks["patrol_seen"] = _npc_pos("npc:1").distance_to(guard_start) > 0.5
	if not bool(checks["patrol_seen"]):
		failures.append("стражник не патрулирует (Мастер)")

	# 2. Вселение через UI консоли: выбрать NPC в списке → «Вселиться в NPC».
	# Небольшая пауза по реальному времени: игроки успевают увидеть стартовый патруль стражника
	# (их окно наблюдения ~1.2 с стартует, когда мир/герои готовы у каждого процесса) до вселения.
	await create_timer(1.5, true).timeout
	var row_ok: bool = await _press_entity_row(console, "Стражник перекрёстка")
	if not row_ok:
		failures.append("в списке сущностей нет стражника")
	await _wait_frames(5)
	var possess_ok: bool = await _press_button_and_wait(
		console, "Вселиться в NPC",
		func() -> bool: return str(_world_info().get("possessed", "")) == "npc:1", 8.0
	)
	checks["possess_seen"] = possess_ok
	if not possess_ok:
		failures.append("вселение через консоль не сработало")
	var rig: Node = world.get("_camera_rig") as Node
	var followed: bool = bool(rig.call("is_free_mode")) == false and not bool(rig.get("pan_input_enabled"))
	checks["camera_follows"] = followed
	if not followed:
		failures.append("камера Мастера не следует за вселённым NPC")
	# Даём последнему снапшоту движения улечься (по реальному времени), затем проверяем, что патруль остановлен.
	await create_timer(0.25, true).timeout
	var possessed_pos: Vector3 = _npc_pos("npc:1")
	await create_timer(0.4, true).timeout
	checks["possess_stopped"] = _npc_pos("npc:1").distance_to(possessed_pos) < 0.06
	# Ручное ведение: D (move_right) — камера-относительное движение вправо.
	Input.action_press("move_right")
	await create_timer(0.9, true).timeout
	Input.action_release("move_right")
	await _wait_frames(8)
	var moved_distance: float = _npc_pos("npc:1").distance_to(possessed_pos)
	checks["manual_moved"] = moved_distance > 0.9
	if not bool(checks["manual_moved"]):
		failures.append("вселённый NPC не пошёл по WASD (сдвиг %.2f м)" % moved_distance)
	# Освобождение через кнопку консоли.
	var release_ok: bool = await _press_button_and_wait(
		console, "Освободить NPC",
		func() -> bool: return str(_world_info().get("possessed", "")) == "", 8.0
	)
	checks["released"] = release_ok
	if not release_ok:
		failures.append("освобождение NPC через консоль не сработало")
	await _wait_frames(6)
	checks["camera_free_again"] = bool(rig.call("is_free_mode")) and bool(rig.get("pan_input_enabled"))
	if not bool(checks["camera_free_again"]):
		failures.append("камера Мастера не вернулась в свободный режим")

	# 3. Спавн объекта и NPC кнопками консоли, удаление объекта.
	var prop_option: OptionButton = console.get("_prop_option") as OptionButton
	var prop_selected: bool = _select_option_containing(prop_option, "Ящик")
	checks["prop_option"] = prop_selected
	var spawn_prop_ok: bool = await _press_button_and_wait(
		console, "Заспавнить объект",
		func() -> bool: return (_world_info().get("props", {}) as Dictionary).size() == 1, 8.0
	)
	checks["spawn_prop"] = spawn_prop_ok
	if not spawn_prop_ok:
		failures.append("спавн объекта через консоль не сработал")
	await _wait_frames(6)
	checks["prop_node"] = (world.get("_props") as Dictionary).size() == 1
	var npc_option: OptionButton = console.get("_npc_option") as OptionButton
	_select_option_containing(npc_option, "npc_merchant")
	var spawn_npc_ok: bool = await _press_button_and_wait(
		console, "Заспавнить NPC",
		func() -> bool: return (_world_info().get("npcs", {}) as Dictionary).size() == 3, 8.0
	)
	checks["spawn_npc"] = spawn_npc_ok
	if not spawn_npc_ok:
		failures.append("спавн NPC через консоль не сработал")
	await _wait_frames(6)
	checks["npc_nodes_after_spawn"] = (world.get("_npcs") as Dictionary).size() == 3
	# Пауза по реальному времени: даём обоим игрокам гарантированно увидеть состояние «ящик + новый NPC» до удаления ящика.
	await create_timer(1.6, true).timeout
	# Удаление объекта: выбрать «Объект · Ящик» в списке и нажать «Удалить сущность».
	await _press_entity_row(console, "Объект · Ящик")
	await _wait_frames(5)
	var remove_ok: bool = await _press_button_and_wait(
		console, "Удалить сущность",
		func() -> bool: return (_world_info().get("props", {}) as Dictionary).is_empty(), 8.0
	)
	checks["remove_prop"] = remove_ok
	if not remove_ok:
		failures.append("удаление объекта через консоль не сработало")
	await _wait_frames(6)
	checks["prop_node_removed"] = (world.get("_props") as Dictionary).is_empty()
	# Инспектор показывает выбранную сущность (после удаления выбор сброшен — выберем NPC).
	await _press_entity_row(console, "NPC · Торговец")
	await _wait_frames(5)
	var inspector: Label = console.get("_inspector_label") as Label
	checks["inspector_text"] = (
		inspector != null and inspector.text.contains("архетип npc_merchant") and inspector.text.contains("HD 1")
		and inspector.text.contains("Клетка:")
	)
	if not bool(checks["inspector_text"]):
		failures.append("инспектор не показал данные NPC (торговца)")

	# 4. Пауза симуляции через CheckButton консоли.
	var pause_check: CheckButton = _find_checkbutton(console, "Пауза симуляции")
	if pause_check == null:
		failures.append("чекбокс паузы не найден в консоли")
	else:
		pause_check.button_pressed = true
		var paused_ok: bool = await _wait_until(func() -> bool: return bool(_world_info().get("paused", false)), 8.0)
		checks["paused"] = paused_ok
		if not paused_ok:
			failures.append("пауза не включилась через консоль")
		await _wait_frames(6)
		checks["pause_label"] = (world.get_node_or_null("%PauseLabel") as Label).visible
		checks["pause_local_flag"] = bool(world.get("_paused_by_gm"))
		var frozen_pos: Vector3 = _npc_pos("npc:1")
		await create_timer(1.8, true).timeout
		checks["patrol_frozen"] = _npc_pos("npc:1").distance_to(frozen_pos) < 0.06
		if not bool(checks["patrol_frozen"]):
			failures.append("патруль NPC не замер на паузе")
		pause_check.button_pressed = false
		var unpaused_ok: bool = await _wait_until(func() -> bool: return not bool(_world_info().get("paused", true)), 8.0)
		checks["unpaused"] = unpaused_ok
		if not unpaused_ok:
			failures.append("пауза не снялась через консоль")
		await _wait_frames(8)
		if (world.get_node_or_null("%PauseLabel") as Label).visible:
			failures.append("метка паузы не скрылась у Мастера")

	# 5. Сообщение игрокам через консоль.
	var message_edit: LineEdit = console.get("_message_edit") as LineEdit
	message_edit.text = MESSAGE_TEXT
	var send_ok: bool = await _press_button_and_wait(
		console, "Отправить игрокам",
		func() -> bool: return _gm_notices.has("Мастер: %s" % MESSAGE_TEXT), 8.0
	)
	checks["message_sent"] = send_ok
	if not send_ok:
		failures.append("сообщение через консоль не отправлено/не дошло до Мастера")
	await _wait_frames(4)
	checks["message_edit_cleared"] = message_edit.text.is_empty()
	checks["notice_label"] = (world.get_node_or_null("%GmNoticeLabel") as Label).visible

	# 6. Бой: Мастер действует через вкладку «Арбитр».
	var combat_active: bool = await _wait_until(func() -> bool: return str(_encounter().get("status", "")) == "active", 30.0)
	if not combat_active:
		failures.append("бой не начался")
		return _gm_report(tag, checks, failures)
	await _wait_frames(12)
	# (a) Преимущество (A) вожаку.
	var arb_option: OptionButton = console.get("_arb_target_option") as OptionButton
	checks["arb_target_selected"] = _select_option_containing(arb_option, "[enemy:0]")
	await _wait_frames(3)
	await _press_button_and_wait(
		console, "Преимущество (A)",
		func() -> bool: return str(((_encounter().get("combatants", {}) as Dictionary).get("enemy:0", {}) as Dictionary).get("arbiter", {}).get("mode", "")) == "advantage", 8.0
	)
	await _wait_frames(5)
	# (b) Трюк Мастера: «Сбить с ног» по гоблину enemy:1.
	checks["stunt_target_selected"] = _select_option_containing(console.get("_stunt_target_option") as OptionButton, "[enemy:1]")
	_select_option_meta(console.get("_stunt_ability_option") as OptionButton, "str")
	(console.get("_stunt_dc_spin") as SpinBox).value = 15
	_select_option_meta(console.get("_stunt_state_option") as OptionButton, "prone")
	(console.get("_stunt_label_edit") as LineEdit).text = "Сбить с ног"
	await _wait_frames(3)
	await _press_button_and_wait(
		console, "Назначить трюк",
		func() -> bool:
			for roll_variant: Variant in _rolls_of_kind(_encounter(), "gm_stunt_save"):
				if str(((roll_variant as Dictionary).get("meta", {}) as Dictionary).get("label", "")) == "Сбить с ног":
					return true
			return false,
		8.0
	)
	await _wait_frames(5)
	# (c) Проверка STR героя-хоста со сложностью 15.
	checks["check_target_selected"] = _select_option_containing(console.get("_check_target_option") as OptionButton, "[hero:1]")
	_select_option_meta(console.get("_check_ability_option") as OptionButton, "str")
	(console.get("_check_dc_spin") as SpinBox).value = 15
	_select_option_meta(console.get("_check_mode_option") as OptionButton, "normal")
	await _wait_frames(3)
	await _press_button_and_wait(
		console, "Бросить",
		func() -> bool: return _rolls_by(_encounter(), "gm_check", "peer:1").size() >= 1, 8.0
	)
	await _wait_frames(5)
	var check_notice_seen: bool = false
	for notice: String in _gm_notices:
		if notice.begins_with("Мастер: проверка STR — "):
			check_notice_seen = true
	checks["check_notice"] = check_notice_seen
	# (d) Реакция NPC 2d6 (только Мастеру).
	await _press_button_and_wait(
		console, "Реакция 2d6",
		func() -> bool: return not ((_net.get("latest_gm") as Dictionary).get("reaction", {}) as Dictionary).is_empty(), 8.0
	)
	await _wait_frames(5)
	var gm_state: Dictionary = _net.get("latest_gm") as Dictionary
	var reaction: Dictionary = gm_state.get("reaction", {}) as Dictionary
	var reaction_total: int = int(reaction.get("total", 0))
	checks["reaction"] = reaction_total >= 2 and reaction_total <= 12 and not str(reaction.get("label", "")).is_empty()
	# Журнал бросков и журнал действий в консоли (сверяем до того, как бой успеет завершиться).
	var journal: Array = (gm_state.get("journal", []) as Array)
	var kinds: Dictionary = {}
	for roll_variant: Variant in journal:
		kinds[str((roll_variant as Dictionary).get("kind", ""))] = true
	checks["journal_has_rolls"] = kinds.has("gm_check") and kinds.has("gm_stunt_save") and kinds.has("reaction") and kinds.has("initiative")
	if not bool(checks["journal_has_rolls"]):
		failures.append("в журнале бросков Мастера нет ожидаемых записей (gm_check/gm_stunt_save/reaction/initiative)")
	checks["gm_log_has_entries"] = (gm_state.get("gm_log", []) as Array).size() >= 8
	var journal_box: Node = console.get("_journal_box") as Node
	var gm_log_box: Node = console.get("_gm_log_box") as Node
	checks["journal_ui"] = journal_box != null and journal_box.get_child_count() > 0 and gm_log_box != null and gm_log_box.get_child_count() > 0
	checks["last_result_ui"] = not ((console.get("_arbiter_result_label") as Label).text).is_empty()
	# (e) Мораль лучника enemy:2.
	checks["morale_target_selected"] = _select_option_containing(console.get("_morale_target_option") as OptionButton, "[enemy:2]")
	await _wait_frames(3)
	var morale_pressed: bool = await _press_button_and_wait(
		console, "Проверка морали",
		func() -> bool:
			for roll_variant: Variant in _rolls_by(_encounter(), "morale", "enemy:2"):
				if str(((roll_variant as Dictionary).get("meta", {}) as Dictionary).get("reason", "")) == "Мастер":
					return true
			return false,
		8.0
	)
	checks["morale_sent"] = morale_pressed
	if not morale_pressed:
		failures.append("проверка морали через консоль не сработала (цель=%s)" % str(checks["morale_target_selected"]))
	await _wait_frames(4)
	# Игроки завершают ходы; ждём атаку вожака с преимуществом и конец боя.
	var chief_adv_wait: bool = await _wait_until(
		func() -> bool:
			for roll_variant: Variant in _rolls_by(_encounter(), "attack", "enemy:0"):
				var roll: Dictionary = roll_variant
				if str(roll.get("mode", "")) == "advantage" and (roll.get("dice", []) as Array).size() == 2:
					return true
			return false,
		25.0
	)
	checks["chief_adv_attack"] = chief_adv_wait
	if not chief_adv_wait:
		failures.append("атака вожака с преимуществом не появилась в журнале боя")
	var ended_ok: bool = await _wait_until(func() -> bool: return str(_encounter().get("status", "")) == "ended", 60.0)
	checks["ended"] = ended_ok
	if not ended_ok:
		failures.append("бой не завершился")
	var outcome: String = str(_encounter().get("outcome", ""))
	if not (outcome == "victory" or outcome == "defeat"):
		failures.append("некорректный исход боя: %s" % outcome)
	# После боя мир снова доступен, NPC на месте (2 стартовых + заспавненный торговец).
	await _wait_frames(8)
	checks["world_after_combat"] = (_world_info().get("npcs", {}) as Dictionary).size() == 3 and not bool(_world_info().get("paused", false))
	print(
		"[gm-sync:gm] GM_SYNC_OK=%s outcome=%s round=%d checks=%s failures=%s digest=%s"
		% [str(failures.is_empty()), outcome, int(_encounter().get("round", 0)), str(checks), str(failures), _encounter_digest(_encounter())]
	)
	await _wait_frames(10)
	return failures.is_empty()


func _gm_report(tag: String, checks: Dictionary, failures: Array[String]) -> bool:
	print(
		"[gm-sync:gm] GM_SYNC_OK=%s checks=%s failures=%s digest=%s"
		% [str(failures.is_empty()), str(checks), str(failures), _encounter_digest(_encounter())]
	)
	return failures.is_empty()


## --- UI-хелперы драйвера ---

func _finish(tag: String, ok_before_menu: bool) -> bool:
	var left_ok: bool = ok_before_menu and _is_menu() and int(_net.get("mode")) == 0
	print("%s RESULT ok=%s menu_back=%s mode=%d" % [tag, str(left_ok), str(_is_menu()), int(_net.get("mode"))])
	return left_ok


func _press_entity_row(console: Node, needle: String) -> bool:
	var entity_list: Node = console.get("_entity_list") as Node
	if entity_list == null:
		return false
	for child: Node in entity_list.get_children():
		if child is Button:
			var button: Button = child as Button
			if button.text.contains(needle):
				button.emit_signal("pressed")
				return true
	return false


func _press_button_and_wait(root: Node, text: String, predicate: Callable, timeout_sec: float) -> bool:
	var button: Button = _find_button(root, text)
	if button == null or button.disabled:
		return false
	button.emit_signal("pressed")
	return await _wait_until(predicate, timeout_sec)


func _find_button(root: Node, text: String) -> Button:
	if root is Button and not (root is CheckBox) and not (root is OptionButton):
		var button: Button = root as Button
		if button.text == text:
			return button
	for child: Node in root.get_children():
		var found: Button = _find_button(child, text)
		if found != null:
			return found
	return null


func _find_checkbutton(root: Node, text: String) -> CheckButton:
	if root is CheckButton and (root as CheckButton).text == text:
		return root as CheckButton
	for child: Node in root.get_children():
		var found: CheckButton = _find_checkbutton(child, text)
		if found != null:
			return found
	return null


## Выбрать в OptionButton пункт, текст которого содержит needle.
func _select_option_containing(option: OptionButton, needle: String) -> bool:
	if option == null:
		return false
	for index: int in range(option.item_count):
		if option.get_item_text(index).contains(needle):
			option.select(index)
			option.item_selected.emit(index)
			return true
	return false


## Выбрать в OptionButton пункт с заданным metadata.
func _select_option_meta(option: OptionButton, meta: String) -> bool:
	if option == null:
		return false
	for index: int in range(option.item_count):
		if str(option.get_item_metadata(index)) == meta:
			option.select(index)
			option.item_selected.emit(index)
			return true
	return false


## --- Отпечаток снапшота боя (та же нормализация, что в combat_sync_driver) ---

func _encounter_digest(snap: Dictionary) -> String:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	var order: Array = snap.get("order", []) as Array
	var fighters: Array = []
	for id_variant: Variant in order:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		fighters.append([
			c_id, str(c.get("name", "")), str(c.get("cell", Vector2i.ZERO)), int(c.get("hp", 0)), int(c.get("max_hp", 0)),
			int(c.get("armor_class", 0)), bool(c.get("alive", false)), bool(c.get("conscious", false)),
			bool(c.get("fled", false)), bool(c.get("asleep", false)), bool(c.get("prone", false)),
			bool(c.get("disarmed", false)), bool(c.get("hasted", false)), int(c.get("ward_bonus", 0)),
			str((c.get("weapon", {}) as Dictionary).get("item_id", "")), bool((c.get("spell", {}) as Dictionary).get("used", false)),
		])
	var rolls: Array = []
	for roll_variant: Variant in snap.get("rolls", []) as Array:
		var roll: Dictionary = roll_variant
		rolls.append([
			int(roll.get("roll_id", 0)), str(roll.get("kind", "")), str(roll.get("actor", "")),
			int(roll.get("total", 0)), int(roll.get("target", 0)), bool(roll.get("success", false)),
			str(roll.get("mode", "")), int(roll.get("natural", 0)), roll.get("dice", []),
		])
	var logs: Array = []
	for entry_variant: Variant in snap.get("log", []) as Array:
		var entry: Dictionary = entry_variant
		logs.append([int(entry.get("seq", 0)), str(entry.get("kind", "")), str(entry.get("text", ""))])
	var normalized: Dictionary = {
		"status": str(snap.get("status", "")),
		"outcome": str(snap.get("outcome", "")),
		"encounter_id": str(snap.get("encounter_id", "")),
		"round": int(snap.get("round", 0)),
		"initiative_roll": int(snap.get("initiative_roll", 0)),
		"order": order.duplicate(),
		"fighters": fighters,
		"rolls": rolls,
		"logs": logs,
	}
	return JSON.stringify(normalized, "", true).sha256_text()
