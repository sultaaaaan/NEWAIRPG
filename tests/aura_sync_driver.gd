extends SceneTree
## E2E-драйвер ауры боя (M1.5+): только участники ауры ходят по очереди; герои вне ауры —
## в реальном времени; вход в ауру ставит в очередь; выход за край ауры в свой ход освобождает.
## Запускается в двух процессах (см. tools/run_aura_integration.ps1):
##   godot --headless --path . -s res://tests/aura_sync_driver.gd -- --mode=host --port=24730
##   godot --headless --path . -s res://tests/aura_sync_driver.gd -- --mode=client --port=24730
## Сценарий:
##   1. Клиент до боя уходит на юг (S+A → клетка y = 8, граница мира), вне ауры противников и героя-хоста.
##   2. Хост ждёт это по снапшоту мира и запускает встречу goblin_patrol: в очередь попадает только хост
##      (герой-клиент остаётся свободным); у хоста предсказание на паузе, аура видна на земле (шейдер).
##   3. Клиент в реальном времени двигается во время боя (S), затем идёт на север (W+D) в ауру —
##      сервер сам ставит его в очередь; в этом же раунде он может действовать.
##   4. В свой ход клиент кликом уходит за край ауры (клетка вне ауры всех остальных) — выходит из боя
##      без цены, бой продолжается; предсказание возобновляется, движение в реальном времени работает.
##   5. Хост (в очереди) добивает ослабленных противников; бой заканчивается, аура скрывается.
##   6. Оба процесса сверяют одинаковый SHA-256 отпечаток финального снапшота боя.
##
## Важно: запуск через -s компилирует скрипт до регистрации автозагрузок, поэтому здесь нет
## прямых ссылок на autoload-имена и классы, зависящие от них (Encounter, HeroRoster и т.п.);
## используются только root.get_node("NetSession"), GridMetrics и CombatGrid.

const HOST_WEAPON_ID: String = "heavy_weapon"
const CLIENT_WEAPON_ID: String = "bow"
const HERO_HP: int = 300
const AURA_RADIUS: int = 8
const HOST_SPAWN_CELL: Vector2i = Vector2i(-2, 0)
## Клетки противников встречи goblin_patrol (data/encounters/goblin_patrol.tres).
const ENEMY_CELLS: Array = [Vector2i(0, -6), Vector2i(-2, -5), Vector2i(2, -5)]
## Граница мира исследования в клетках (HeroMotion.BOUNDS_HALF_EXTENT = 8 клеток):
## клетку выхода из боя выбираем внутри неё, чтобы герой вернулся в исследование в пределах арены ходьбы.
const EXPLORE_HALF_CELLS: int = 8
const BATTLE_BUDGET_MS: int = 90000

var _mode: String = "host"
var _port: int = 24730
var _net: Node
var _content: Node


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
	_content = root.get_node("ContentDB")
	change_scene_to_file("res://scenes/main_menu.tscn")
	await _wait_frames(8)
	var ok: bool = false
	if _mode == "host":
		ok = await _run_host(current_scene)
	else:
		ok = await _run_client(current_scene)
	if not ok and bool(_net.call("is_online")):
		_net.call("leave_session")
	print("[aura-sync:%s] EXIT code=%d" % [_mode, 0 if ok else 1])
	quit(0 if ok else 1)


## --- Вход в лобби/мир ---

func _run_host(menu: Node) -> bool:
	var tag: String = "[aura-sync:host]"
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
				int(_net.get("snapshot").get("connected_count", 0)) >= 2
				and bool(_net.get("snapshot").get("can_start", false))
			),
		20.0
	)
	if not lobby_ready:
		print("%s FAIL: клиент не подключился/не готов" % tag)
		return false
	lobby.get_node("%StartButton").emit_signal("pressed")
	var world: Node = await _wait_for_world(10.0)
	if world == null:
		print("%s FAIL: мир не открылся" % tag)
		return false
	if not await _confirm_hero(true):
		print("%s FAIL: не удалось подтвердить героя хоста" % tag)
		return false
	var both_ready: bool = await _wait_until(func() -> bool: return _hero_count() == 2, 25.0)
	if not both_ready:
		print("%s FAIL: второй игрок не подтвердил героя (heroes=%d)" % [tag, _hero_count()])
		return false
	await _wait_frames(4)
	# Большой запас HP: бой идёт, пока клиент гуляет вне ауры и заходит в неё (проверяем ауру, а не баланс).
	var roster_for_hp: Variant = _net.get("_hero_roster")
	if roster_for_hp != null:
		for hero_variant: Variant in roster_for_hp.call("get_heroes"):
			(hero_variant as Variant).set("max_hp", HERO_HP)
			(hero_variant as Variant).set("hp", HERO_HP)
	var played: bool = await _host_flow(world)
	if not played:
		return false
	# Хост не закрывает сервер, пока клиент не дочитает финальный снапшот боя и не выйдет сам.
	var client_left: bool = await _wait_until(
		func() -> bool: return int(_net.get("snapshot").get("connected_count", 0)) <= 1, 30.0
	)
	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "MainMenu", 10.0
	)
	var final_ok: bool = client_left and menu_back and int(_net.get("mode")) == 0
	print(
		"%s RESULT ok=%s client_left=%s menu_back=%s mode=%d"
		% [tag, str(final_ok), str(client_left), str(menu_back), int(_net.get("mode"))]
	)
	return final_ok


func _run_client(menu: Node) -> bool:
	var tag: String = "[aura-sync:client]"
	menu.get_node("%NameEdit").text = "Клиент"
	menu.get_node("%JoinPortSpin").value = _port
	menu.get_node("%JoinRoleOption").select(0)
	menu.get_node("%JoinButton").emit_signal("pressed")
	var lobby_ready: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "Lobby", 10.0
	)
	if not lobby_ready:
		print("%s FAIL: лобби не открылось" % tag)
		return false
	await _wait_frames(8)
	current_scene.get_node("%ReadyButton").button_pressed = true
	var world: Node = await _wait_for_world(15.0)
	if world == null:
		print("%s FAIL: мир не открылся" % tag)
		return false
	if not await _confirm_hero(false):
		print("%s FAIL: не удалось подтвердить героя клиента" % tag)
		return false
	var played: bool = await _client_flow(world)
	if not played:
		return false
	await _wait_frames(6)
	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "MainMenu", 10.0
	)
	var final_ok: bool = menu_back and int(_net.get("mode")) == 0
	print("%s RESULT ok=%s menu_back=%s mode=%d" % [tag, str(final_ok), str(menu_back), int(_net.get("mode"))])
	return final_ok


func _wait_for_world(timeout_sec: float) -> Node:
	var ready: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "World", timeout_sec
	)
	if not ready:
		return null
	await _wait_frames(8)
	return current_scene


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
			return false
	await _wait_frames(2)
	_net.call("confirm_hero")
	var local_peer: int = int(_net.get("local_peer_id"))
	return await _wait_until(func() -> bool: return not _hero(local_peer).is_empty(), 10.0)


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


func _encounter() -> Dictionary:
	return _net.get("latest_encounter") as Dictionary


func _hero_view(snap: Dictionary, peer_id: int) -> Dictionary:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	return combatants.get("hero:%d" % peer_id, {}) as Dictionary


func _hero_snapshot_pos(peer_id: int) -> Vector3:
	var heroes: Dictionary = (_net.get("latest_world_snapshot") as Dictionary).get("heroes", {}) as Dictionary
	return (heroes.get(peer_id, {}) as Dictionary).get("p", Vector3.ZERO) as Vector3


func _has_log_kind(snap: Dictionary, kind: String) -> bool:
	for entry_variant: Variant in snap.get("log", []) as Array:
		if str((entry_variant as Dictionary).get("kind", "")) == kind:
			return true
	return false


func _dist_to_enemy_centers(cell: Vector2i) -> int:
	var best: int = 9999
	for center_variant: Variant in ENEMY_CELLS:
		best = mini(best, GridMetrics.manhattan_distance(cell, center_variant as Vector2i))
	return best


## --- Поток хоста ---

func _host_flow(world: Node) -> bool:
	var tag: String = "[aura-sync:host]"
	var failures: Array[String] = []
	var checks: Dictionary = {}
	var local_peer: int = int(_net.get("local_peer_id"))
	var client_peer: int = _other_player_peer(local_peer)
	if client_peer == 0:
		print("%s FAIL: не найден peer второго игрока" % tag)
		return false
	var panel: Node = world.get("_combat_panel") as Node
	var hero_panel: Node = world.get("_hero_panel") as Node
	var predictor: Node = world.get("_local_predictor") as Node
	var aura_node: Node3D = world.get("_combat_aura_instance") as Node3D

	# 1. Ждём, пока клиент уйдёт на юг к границе мира (клетка y = 8) — там он вне ауры даже если
	#    противники в первом же раунде подойдут к герою-хосту (минимум 10 клеток от любой их клетки).
	var client_out: bool = await _wait_until(
		func() -> bool:
			var cell: Vector2i = GridMetrics.world_to_cell(_hero_snapshot_pos(client_peer))
			return (
				cell.y >= EXPLORE_HALF_CELLS
				and _dist_to_enemy_centers(cell) > AURA_RADIUS
				and GridMetrics.manhattan_distance(cell, HOST_SPAWN_CELL) > AURA_RADIUS
			),
		25.0
	)
	checks["client_out_before_start"] = client_out
	if not client_out:
		failures.append("клиент не вышел из будущей ауры до старта боя")
		return _host_report(tag, checks, failures)

	# 2. Старт встречи: в очередь попадает только герой-хост, герой-клиент остаётся в реальном времени.
	if not bool(_net.call("start_encounter", "goblin_patrol")):
		failures.append("start_encounter вернул false")
		return _host_report(tag, checks, failures)
	# Ходы противников на сервере идут в реальном времени; в E2E их темп ускорен.
	var encounter_obj: Variant = _net.get("_encounter")
	if encounter_obj != null:
		encounter_obj.call("set_pacing_scale", 0.05)
	var active: bool = await _wait_until(func() -> bool: return str(_encounter().get("status", "")) == "active", 10.0)
	checks["active"] = active
	if not active:
		failures.append("бой не начался")
		return _host_report(tag, checks, failures)
	await _wait_frames(8)
	var snap: Dictionary = _encounter()
	checks["host_in_queue"] = not _hero_view(snap, local_peer).is_empty()
	checks["client_not_in_queue_at_start"] = _hero_view(snap, client_peer).is_empty()
	checks["aura_radius_snapshot"] = int(snap.get("aura_radius", 0)) == AURA_RADIUS
	checks["aura_cells_snapshot"] = (snap.get("aura_cells", []) as Array).size() > 0
	checks["local_in_combat"] = bool(world.get("_local_in_combat"))
	checks["predictor_paused_in_combat"] = predictor != null and not bool(predictor.call("is_active"))
	checks["hero_panel_hidden"] = hero_panel != null and not bool(hero_panel.get("visible"))
	checks["combat_panel_visible"] = panel != null and bool(panel.get("visible"))
	checks["aura_overlay_visible"] = aura_node != null and aura_node.visible
	for key: String in [
		"host_in_queue", "client_not_in_queue_at_start", "aura_radius_snapshot", "aura_cells_snapshot",
		"local_in_combat", "predictor_paused_in_combat", "hero_panel_hidden", "combat_panel_visible",
		"aura_overlay_visible",
	]:
		if not bool(checks.get(key, false)):
			failures.append("старт боя: не выполнено %s" % key)

	# Ослабляем противников до 1 HP: бой завершится за 1–3 раунда после выхода клиента (проверяем ауру, не баланс).
	var enc: Variant = _net.get("_encounter")
	if enc != null:
		for enemy_id: String in ["enemy:0", "enemy:1", "enemy:2"]:
			var enemy: Variant = enc.call("get_combatant", enemy_id)
			if enemy != null:
				enemy.set("hp", 1)

	# 3. Ведём бой (ходы строго по очереди инициативы; противники ходят в реальном времени).
	#    Пока клиент вне ауры, хост на своём ходу ждёт и не завершает ход — раунд стоит на нём,
	#    поэтому противники не приближаются и аура статична. Клиент входит в ауру — встаёт в очередь
	#    сразу после активного участника (хост уступает ему ход). После его выхода за край ауры
	#    хост ещё ~1.2 с не атакует (клиент проверяет возобновление реального времени), затем добивает противников.
	var joined_seen: bool = false
	var left_seen: bool = false
	var left_seen_at_ms: int = 0
	var client_moved_free: bool = false
	var client_pos_at_start: Vector3 = _hero_snapshot_pos(client_peer)
	var deadline_ms: int = Time.get_ticks_msec() + BATTLE_BUDGET_MS
	while Time.get_ticks_msec() < deadline_ms:
		snap = _encounter()
		var status: String = str(snap.get("status", ""))
		if status == "ended":
			break
		if status != "active":
			await process_frame
			continue
		var has_client: bool = not _hero_view(snap, client_peer).is_empty()
		if has_client and not joined_seen:
			joined_seen = true
		if joined_seen and not has_client and not left_seen:
			left_seen = true
			left_seen_at_ms = Time.get_ticks_msec()
		if not has_client and _hero_snapshot_pos(client_peer).distance_to(client_pos_at_start) > 0.8:
			client_moved_free = true
		if str(snap.get("active_side", "")) == "heroes":
			var local: Dictionary = _hero_view(snap, local_peer)
			if not local.is_empty() and bool(local.get("can_act", false)):
				if not joined_seen:
					# Ждём входа клиента в ауру: хост не завершает ход, раунд стоит на нём.
					await process_frame
				elif not (left_seen and not has_client and Time.get_ticks_msec() >= left_seen_at_ms + 1200):
					# Клиент в очереди (встал сразу после активного участника) — уступаем ему ход;
					# после его выхода ещё ~1.2 с не атакуем.
					_net.call("combat_end_turn")
					await create_timer(0.05, true).timeout
				else:
					await _host_act(snap, local)
				continue
		await process_frame

	await _wait_frames(6)
	snap = _encounter()
	var ended: bool = str(snap.get("status", "")) == "ended"
	var outcome: String = str(snap.get("outcome", ""))
	checks["ended"] = ended
	checks["joined_seen"] = joined_seen
	checks["left_seen"] = left_seen
	checks["client_moved_free"] = client_moved_free
	checks["outcome_ok"] = outcome == "victory" or outcome == "defeat"
	checks["combat_inactive_after"] = not bool(world.get("_combat_active")) and not bool(world.get("_local_in_combat"))
	checks["aura_overlay_hidden_after"] = aura_node != null and not aura_node.visible
	var resumed: bool = await _wait_until(func() -> bool: return predictor != null and bool(predictor.call("is_active")), 5.0)
	checks["predictor_resumed_after_end"] = resumed
	for key: String in [
		"ended", "joined_seen", "left_seen", "client_moved_free", "outcome_ok",
		"combat_inactive_after", "aura_overlay_hidden_after", "predictor_resumed_after_end",
	]:
		if not bool(checks.get(key, false)):
			failures.append("бой: не выполнено %s" % key)
	var digest: String = _encounter_digest(snap)
	print(
		"%s AURA_SYNC_OK=%s outcome=%s round=%d checks=%s failures=%s digest=%s"
		% [tag, str(failures.is_empty()), outcome, int(snap.get("round", 0)), str(checks), str(failures), digest]
	)
	return failures.is_empty()


func _host_report(tag: String, checks: Dictionary, failures: Array[String]) -> bool:
	print(
		"%s AURA_SYNC_OK=%s checks=%s failures=%s digest=%s"
		% [tag, str(failures.is_empty()), str(checks), str(failures), _encounter_digest(_encounter())]
	)
	return failures.is_empty()


func _other_player_peer(local_peer: int) -> int:
	for participant_variant: Variant in (_net.get("snapshot") as Dictionary).get("participants", []) as Array:
		var participant: Dictionary = participant_variant
		if str(participant.get("role", "")) != "player":
			continue
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != local_peer:
			return peer_id
	return 0


## Ход хоста (в очереди): атаковать смежного противника, иначе подойти к ближайшему, иначе завершить ход.
func _host_act(snap: Dictionary, local: Dictionary) -> void:
	var local_peer: int = int(_net.get("local_peer_id"))
	var cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
	if not bool(local.get("action_used", false)):
		var adjacent_id: String = _adjacent_enemy_id(snap, cell)
		if adjacent_id != "":
			_net.call("combat_attack", adjacent_id)
			await _wait_frames(2)
			return
	var nearest_id: String = _nearest_enemy_id(snap, cell)
	if nearest_id != "" and int(local.get("movement_left", 0)) > 0:
		var target_cell: Vector2i = _enemy_view(snap, nearest_id).get("cell", Vector2i.ZERO) as Vector2i
		var best_cell: Vector2i = cell
		var best_dist: int = CombatGrid.distance(cell, target_cell)
		for cell_variant: Variant in local.get("reachable", []) as Array:
			var candidate: Vector2i = cell_variant as Vector2i
			if candidate == cell:
				continue
			var dist: int = CombatGrid.distance(candidate, target_cell)
			if dist < best_dist or (dist == best_dist and (candidate.y < best_cell.y or (candidate.y == best_cell.y and candidate.x < best_cell.x))):
				best_dist = dist
				best_cell = candidate
		if best_cell != cell:
			_net.call("combat_move", best_cell)
			await _wait_frames(2)
			return
	_net.call("combat_end_turn")
	await _wait_frames(2)


func _enemy_view(snap: Dictionary, enemy_id: String) -> Dictionary:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	return combatants.get(enemy_id, {}) as Dictionary


func _enemy_alive(enemy: Dictionary) -> bool:
	return bool(enemy.get("alive", false)) and bool(enemy.get("conscious", false)) and not bool(enemy.get("fled", false))


func _adjacent_enemy_id(snap: Dictionary, cell: Vector2i) -> String:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	for id_variant: Variant in snap.get("order", []) as Array:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		if str(c.get("team", "")) != "enemies" or not _enemy_alive(c):
			continue
		if CombatGrid.distance(cell, c.get("cell", Vector2i.ZERO) as Vector2i) == 1:
			return c_id
	return ""


func _nearest_enemy_id(snap: Dictionary, cell: Vector2i) -> String:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	var best_id: String = ""
	var best_dist: int = 99999
	for id_variant: Variant in snap.get("order", []) as Array:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		if str(c.get("team", "")) != "enemies" or not _enemy_alive(c):
			continue
		var dist: int = CombatGrid.distance(cell, c.get("cell", Vector2i.ZERO) as Vector2i)
		if dist < best_dist:
			best_dist = dist
			best_id = c_id
	return best_id


## --- Поток клиента ---

func _client_flow(world: Node) -> bool:
	var tag: String = "[aura-sync:client]"
	var failures: Array[String] = []
	var checks: Dictionary = {}
	var local_peer: int = int(_net.get("local_peer_id"))
	var panel: Node = world.get("_combat_panel") as Node
	var predictor: Node = world.get("_local_predictor") as Node
	var aura_node: Node3D = world.get("_combat_aura_instance") as Node3D

	# 1. До боя: уйти на юг (S+A = +Z) к границе мира (клетка y = 8) — за пределы будущей ауры,
	#    даже если противники в первом же раунде подойдут к герою-хосту.
	Input.action_press("move_down")
	Input.action_press("move_left")
	var moved_south: bool = await _wait_until(
		func() -> bool: return GridMetrics.world_to_cell(_hero_snapshot_pos(local_peer)).y >= EXPLORE_HALF_CELLS, 12.0
	)
	Input.action_release("move_down")
	Input.action_release("move_left")
	await create_timer(0.4, true).timeout
	var start_cell: Vector2i = GridMetrics.world_to_cell(_hero_snapshot_pos(local_peer))
	checks["moved_south_before_fight"] = moved_south and start_cell.y >= EXPLORE_HALF_CELLS
	if not bool(checks["moved_south_before_fight"]):
		failures.append("не удалось уйти на юг до боя (клетка %s)" % str(start_cell))

	# 2. Ждём старт боя от хоста; герой в ауру не входит и остаётся свободным.
	var active: bool = await _wait_until(func() -> bool: return str(_encounter().get("status", "")) == "active", 25.0)
	checks["fight_active"] = active
	if not active:
		failures.append("бой не начался")
		return _client_report(tag, checks, failures)
	await _wait_frames(8)
	var snap: Dictionary = _encounter()
	checks["not_in_queue_at_start"] = _hero_view(snap, local_peer).is_empty()
	checks["local_in_combat_false"] = not bool(world.get("_local_in_combat"))
	checks["predictor_active_while_free"] = predictor != null and bool(predictor.call("is_active"))
	checks["combat_panel_visible"] = panel != null and bool(panel.get("visible"))
	checks["aura_overlay_visible"] = aura_node != null and aura_node.visible
	checks["aura_radius_snapshot"] = int(snap.get("aura_radius", 0)) == AURA_RADIUS
	for key: String in [
		"not_in_queue_at_start", "local_in_combat_false", "predictor_active_while_free",
		"combat_panel_visible", "aura_overlay_visible", "aura_radius_snapshot",
	]:
		if not bool(checks.get(key, false)):
			failures.append("старт боя (клиент): не выполнено %s" % key)

	# 3. Реальное время во время боя: герой вне ауры двигается, пока бой идёт.
	# Держим клавишу, пока серверный снапшот не покажет смещение (устойчиво к подвисаниям процесса).
	var pos_before: Vector3 = _hero_snapshot_pos(local_peer)
	Input.action_press("move_down")
	var moved_during: bool = await _wait_until(
		func() -> bool: return _hero_snapshot_pos(local_peer).distance_to(pos_before) > 0.6, 8.0
	)
	Input.action_release("move_down")
	await create_timer(0.25, true).timeout
	var pos_after: Vector3 = _hero_snapshot_pos(local_peer)
	checks["realtime_move_during_combat"] = moved_during and pos_after.distance_to(pos_before) > 0.6
	checks["still_not_in_queue"] = (
		str(_encounter().get("status", "")) == "active" and _hero_view(_encounter(), local_peer).is_empty()
	)
	if not bool(checks["realtime_move_during_combat"]):
		failures.append("герой вне ауры не двигается в реальном времени во время боя (сдвиг %.2f м)" % pos_after.distance_to(pos_before))
	if not bool(checks["still_not_in_queue"]):
		failures.append("герой вне ауры неожиданно попал в очередь")

	# 4. Идём на север (W+D = −Z) в ауру: сервер сам ставит героя в очередь.
	Input.action_press("move_up")
	Input.action_press("move_right")
	var joined: bool = await _wait_until(
		func() -> bool:
			var s: Dictionary = _encounter()
			return str(s.get("status", "")) == "active" and not _hero_view(s, local_peer).is_empty(),
		20.0
	)
	Input.action_release("move_up")
	Input.action_release("move_right")
	checks["joined_via_aura"] = joined
	if not joined:
		failures.append("герой не встал в очередь, войдя в ауру (клетка %s)" % str(GridMetrics.world_to_cell(_hero_snapshot_pos(local_peer))))
		return _client_report(tag, checks, failures)
	await _wait_frames(2)
	checks["join_logged"] = _has_log_kind(_encounter(), "join")
	checks["local_in_combat_after_join"] = bool(world.get("_local_in_combat"))
	checks["predictor_paused_after_join"] = predictor != null and not bool(predictor.call("is_active"))
	checks["panel_took_join"] = await _wait_until(
		func() -> bool: return bool(world.get("_local_in_combat")) and not bool(predictor.call("is_active")), 5.0
	)

	# 5. В очереди: в этом же раунде герой может действовать.
	var can_act: bool = await _wait_until(
		func() -> bool:
			var s: Dictionary = _encounter()
			return str(s.get("status", "")) != "active" or bool(_hero_view(s, local_peer).get("can_act", false)),
		20.0
	)
	await _wait_frames(6)
	snap = _encounter()
	var my: Dictionary = _hero_view(snap, local_peer)
	checks["can_act_after_join"] = can_act and not my.is_empty() and bool(my.get("can_act", false))
	if not bool(checks["can_act_after_join"]):
		failures.append("вошедший в ауру герой не может действовать в своём ходу")
		return _client_report(tag, checks, failures)

	# 6. Выход из боя: клик по достижимой клетке вне ауры всех остальных бойцов — без цены.
	var my_cell: Vector2i = my.get("cell", Vector2i.ZERO) as Vector2i
	var exit_cell: Vector2i = _pick_exit_cell(snap, my, local_peer)
	checks["exit_cell_found"] = exit_cell != my_cell
	checks["exit_click_accepted"] = bool(world.call("request_move_click", exit_cell))
	if not bool(checks["exit_click_accepted"]):
		failures.append("клик выхода из боя отклонён (клетка %s)" % str(exit_cell))
	var left: bool = await _wait_until(
		func() -> bool:
			var s: Dictionary = _encounter()
			return _hero_view(s, local_peer).is_empty(),
		8.0
	)
	await _wait_frames(2)
	checks["left_mid_fight"] = left
	checks["leave_logged"] = _has_log_kind(_encounter(), "leave")
	checks["fight_continues_after_leave"] = left and str(_encounter().get("status", "")) == "active"
	if not left:
		failures.append("герой не вышел из боя за край ауры (остался в клетке %s)" % str(my_cell))
	if not bool(checks["fight_continues_after_leave"]):
		failures.append("бой не продолжился после выхода клиента (status=%s)" % str(_encounter().get("status", "")))

	# 7. После выхода герой снова в реальном времени: предсказание возобновилось, движение работает.
	var resumed: bool = await _wait_until(
		func() -> bool:
			return not bool(world.get("_local_in_combat")) and predictor != null and bool(predictor.call("is_active")),
		6.0
	)
	checks["predictor_resumed_after_leave"] = resumed
	if not resumed:
		failures.append("предсказание героя не возобновилось после выхода из боя")
	var pos_before2: Vector3 = _hero_snapshot_pos(local_peer)
	Input.action_press("move_down")
	var moved_after: bool = await _wait_until(
		func() -> bool: return _hero_snapshot_pos(local_peer).distance_to(pos_before2) > 0.6, 8.0
	)
	Input.action_release("move_down")
	await create_timer(0.25, true).timeout
	var pos_after2: Vector3 = _hero_snapshot_pos(local_peer)
	checks["realtime_move_after_leave"] = moved_after and pos_after2.distance_to(pos_before2) > 0.6
	if not bool(checks["realtime_move_after_leave"]):
		failures.append("герой не двигается в реальном времени после выхода из боя (сдвиг %.2f м)" % pos_after2.distance_to(pos_before2))

	# 8. Ждём окончание боя (хост добивает противников) и проверяем итог.
	var ended: bool = await _wait_until(func() -> bool: return str(_encounter().get("status", "")) == "ended", 90.0)
	checks["ended"] = ended
	if not ended:
		failures.append("бой не завершился")
	await _wait_frames(10)
	snap = _encounter()
	var outcome: String = str(snap.get("outcome", ""))
	checks["outcome_ok"] = outcome == "victory" or outcome == "defeat"
	checks["aura_overlay_hidden_after"] = aura_node != null and not aura_node.visible
	checks["resync_after_end"] = await _wait_until(
		func() -> bool: return predictor != null and bool(predictor.call("is_active")), 5.0
	)
	var digest: String = _encounter_digest(snap)
	print(
		"%s AURA_SYNC_OK=%s outcome=%s round=%d checks=%s failures=%s digest=%s"
		% [tag, str(failures.is_empty()), outcome, int(snap.get("round", 0)), str(checks), str(failures), digest]
	)
	return failures.is_empty()


func _client_report(tag: String, checks: Dictionary, failures: Array[String]) -> bool:
	print(
		"%s AURA_SYNC_OK=%s checks=%s failures=%s digest=%s"
		% [tag, str(failures.is_empty()), str(checks), str(failures), _encounter_digest(_encounter())]
	)
	return failures.is_empty()


## Достижимая клетка вне ауры всех остальных бойцов (дальше всего от них) — для выхода из боя.
func _pick_exit_cell(snap: Dictionary, local: Dictionary, local_peer: int) -> Vector2i:
	var local_cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
	var others: Array[Vector2i] = []
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	for id_variant: Variant in snap.get("order", []) as Array:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		if c.is_empty():
			continue
		if str(c.get("kind", "")) == "hero" and int(c.get("peer_id", 0)) == local_peer:
			continue
		if not bool(c.get("alive", true)) or not bool(c.get("conscious", true)) or bool(c.get("fled", false)):
			continue
		others.append(c.get("cell", Vector2i.ZERO) as Vector2i)
	var best_cell: Vector2i = local_cell
	var best_dist: int = -1
	for cell_variant: Variant in local.get("reachable", []) as Array:
		var cell: Vector2i = cell_variant as Vector2i
		if cell == local_cell:
			continue
		if absi(cell.x) > EXPLORE_HALF_CELLS or absi(cell.y) > EXPLORE_HALF_CELLS:
			continue
		var min_dist: int = 9999
		for other_cell: Vector2i in others:
			min_dist = mini(min_dist, CombatGrid.distance(cell, other_cell))
		if min_dist <= AURA_RADIUS:
			continue
		if min_dist > best_dist or (min_dist == best_dist and (cell.y > best_cell.y or (cell.y == best_cell.y and cell.x > best_cell.x))):
			best_dist = min_dist
			best_cell = cell
	return best_cell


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
