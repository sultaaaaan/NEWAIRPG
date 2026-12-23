extends SceneTree
## E2E-драйвер полного сохранения/загрузки (M1.7): хост-игрок + клиент-игрок через реальный ENet/UI.
## Запускается в двух процессах (см. tools/run_save_integration.ps1):
##   godot --headless --path . -s res://tests/save_sync_driver.gd -- --mode=host --port=24750
##   godot --headless --path . -s res://tests/save_sync_driver.gd -- --mode=client --port=24750
## Сценарий:
##   1. Оба игрока создают героев (UI HeroPanel/ростер), запас HP 200.
##   2. Хост сохраняет небоевой срез (слот e2e_save_out); оба фиксируют отпечатки ростера и позиции.
##   3. Хост запускает goblin_patrol; на ходу героя-хоста делает «второе перемещение» и сохраняет
##      боевой срез (слот e2e_save_combat). Клиент видит то же состояние и шлёт ack-рукопожатие.
##   4. Бой продолжается (конец хода хоста, ходы противников/клиента) — состояние и журнал меняются.
##   5. Хост загружает боевой слот: у обоих снова сохранённые раунд/очередь/герой-боец/инвентарь/журнал,
##      панель боя и аура видимы; отпечатки боя и ростера совпадают с сохранёнными.
##   6. Хост загружает небоевой слот посреди боя: у обоих бой снят (панель/аура скрыты, снапшот пуст),
##      герои на сохранённых позициях, предсказание снова активно; клиент двигается в реальном времени.
##   7. Выход в меню; SHA-256 отпечаток сохранённого боевого снапшота совпадает у хоста и клиента.
##
## Важно: запуск через -s компилирует скрипт до регистрации автозагрузок, поэтому здесь нет
## прямых ссылок на autoload-имена и классы, зависящие от них; используются root.get_node("NetSession"),
## GridMetrics и CombatGrid.

const HOST_WEAPON_ID: String = "heavy_weapon"
const CLIENT_WEAPON_ID: String = "bow"
const HERO_HP: int = 200
const SAVE_SLOT_COMBAT: String = "e2e_save_combat"
const SAVE_SLOT_OUT: String = "e2e_save_out"
## Паузы удержания состояния (с): сохранённое/загруженное состояние держится достаточно долго,
## чтобы второй процесс надёжно увидел его по reliable-снапшотам (без доп. рукопожатий).
const HOLD_SAVED_SEC: float = 1.5
const HOLD_MUTATED_SEC: float = 1.2
const HOLD_RELOADED_SEC: float = 2.0

var _mode: String = "host"
var _port: int = 24750
var _net: Node
var _content: Node


func _initialize() -> void:
	_run.call_deferred()


func _wait_frames(count: int) -> void:
	for _i: int in range(count):
		await process_frame


func _wait_physics(count: int) -> void:
	for _i: int in range(count):
		await physics_frame


func _wait_until(predicate: Callable, timeout_sec: float) -> bool:
	var deadline_ms: int = Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while not bool(predicate.call()):
		await process_frame
		if Time.get_ticks_msec() >= deadline_ms:
			return false
	return true


func _wait_until_physics(predicate: Callable, timeout_sec: float) -> bool:
	var deadline_ms: int = Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while not bool(predicate.call()):
		await physics_frame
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
		_cleanup_slots()
		ok = await _run_host(current_scene)
		_cleanup_slots()
	else:
		ok = await _run_client(current_scene)
	if not ok and bool(_net.call("is_online")):
		_net.call("leave_session")
	print("[save-sync:%s] EXIT code=%d" % [_mode, 0 if ok else 1])
	quit(0 if ok else 1)


func _slot_path(slot: String) -> String:
	return "user://saves/%s.json" % slot


func _cleanup_slots() -> void:
	for slot: String in [SAVE_SLOT_COMBAT, SAVE_SLOT_OUT]:
		var path: String = _slot_path(slot)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## --- Вход в лобби/мир ---

func _run_host(menu: Node) -> bool:
	var tag: String = "[save-sync:host]"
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
	var roster_for_hp: Variant = _net.get("_hero_roster")
	if roster_for_hp != null:
		for hero_variant: Variant in roster_for_hp.call("get_heroes"):
			(hero_variant as Variant).set("max_hp", HERO_HP)
			(hero_variant as Variant).set("hp", HERO_HP)
		# Разослать обновлённый ростер (HP 200), чтобы отпечатки ростера до/после боя совпадали у обоих.
		_net.call("_broadcast_hero_roster")
	var played: bool = await _host_flow(world)
	if not played:
		return false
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
	var tag: String = "[save-sync:client]"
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


func _other_player_peer(local_peer: int) -> int:
	for participant_variant: Variant in (_net.get("snapshot") as Dictionary).get("participants", []) as Array:
		var participant: Dictionary = participant_variant as Dictionary
		if str(participant.get("role", "")) != "player":
			continue
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != local_peer:
			return peer_id
	return 0


## --- Отпечатки ---

func _roster_digest(roster: Dictionary) -> String:
	var heroes: Dictionary = roster.get("heroes", {}) as Dictionary
	var peers: Array = heroes.keys()
	peers.sort()
	var out: Array = []
	for peer_variant: Variant in peers:
		var hero: Dictionary = heroes[peer_variant] as Dictionary
		out.append({
			"peer": int(peer_variant),
			"name": str(hero.get("display_name", "")),
			"hp": int(hero.get("hp", 0)),
			"max_hp": int(hero.get("max_hp", 0)),
			"armor_class": int(hero.get("armor_class", 0)),
			"abilities": hero.get("abilities", {}),
			"inventory": hero.get("inventory", {}),
		})
	return JSON.stringify(out, "", true).sha256_text()


func _encounter_digest(snap: Dictionary) -> String:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	var order: Array = snap.get("order", []) as Array
	var fighters: Array = []
	for id_variant: Variant in order:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		var arbiter: Dictionary = c.get("arbiter", {}) as Dictionary
		fighters.append([
			c_id, str(c.get("kind", "")), str(c.get("team", "")), int(c.get("peer_id", 0)),
			str(c.get("name", "")), str(c.get("cell", Vector2i.ZERO)), int(c.get("hp", 0)), int(c.get("max_hp", 0)),
			int(c.get("armor_class", 0)), int(c.get("movement_left", 0)), bool(c.get("action_used", false)),
			bool(c.get("finished", false)), bool(c.get("alive", false)), bool(c.get("conscious", false)),
			bool(c.get("fled", false)), bool(c.get("asleep", false)), bool(c.get("prone", false)),
			bool(c.get("disarmed", false)), bool(c.get("hasted", false)), int(c.get("ward_bonus", 0)),
			str(arbiter.get("mode", "")), bool(arbiter.get("combo", false)), bool(arbiter.get("free_stunt", false)),
			str((c.get("weapon", {}) as Dictionary).get("item_id", "")),
			bool((c.get("weapon", {}) as Dictionary).get("armed", false)),
			int((c.get("spell", {}) as Dictionary).get("uid", 0)),
			bool((c.get("spell", {}) as Dictionary).get("used", false)),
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
		var entry: Dictionary = entry_variant as Dictionary
		var roll_ids: Array = []
		for id_variant: Variant in entry.get("roll_ids", []) as Array:
			roll_ids.append(int(id_variant))
		logs.append([int(entry.get("seq", 0)), str(entry.get("kind", "")), str(entry.get("text", "")), str(entry.get("actor", "")), str(entry.get("target", "")), roll_ids])
	var normalized: Dictionary = {
		"status": str(snap.get("status", "")),
		"outcome": str(snap.get("outcome", "")),
		"encounter_id": str(snap.get("encounter_id", "")),
		"round": int(snap.get("round", 0)),
		"initiative_roll": int(snap.get("initiative_roll", 0)),
		"active_side": str(snap.get("active_side", "")),
		"active_combatant_id": str(snap.get("active_combatant_id", "")),
		"turn_order": snap.get("turn_order", []),
		"order": order.duplicate(),
		"blocked_cells": snap.get("blocked_cells", []),
		"fighters": fighters,
		"rolls": rolls,
		"logs": logs,
	}
	return JSON.stringify(normalized, "", true).sha256_text()


## --- Поток хоста ---

func _host_flow(world: Node) -> bool:
	var tag: String = "[save-sync:host]"
	var failures: Array[String] = []
	var checks: Dictionary = {}
	var local_peer: int = int(_net.get("local_peer_id"))
	var client_peer: int = _other_player_peer(local_peer)
	if client_peer == 0:
		print("%s FAIL: не найден peer второго игрока" % tag)
		return false
	var panel: Node = world.get("_combat_panel") as Node
	var predictor: Node = world.get("_local_predictor") as Node
	var aura_node: Node3D = world.get("_combat_aura_instance") as Node3D

	# 1. Небоевой срез: оба героя на стартовых позициях.
	await _wait_frames(8)
	var out_host_pos: Vector3 = _hero_snapshot_pos(local_peer)
	var out_client_pos: Vector3 = _hero_snapshot_pos(client_peer)
	var out_roster_digest: String = _roster_digest(_net.get("latest_hero_roster") as Dictionary)
	var out_error: String = str(_net.call("save_game", SAVE_SLOT_OUT))
	checks["saved_out"] = out_error.is_empty()
	if not out_error.is_empty():
		failures.append("save_game(out): %s" % out_error)

	# 2. Бой: ждём ход героя-хоста, тратим действие «второе перемещение» и сохраняем боевой срез.
	if not bool(_net.call("start_encounter", "goblin_patrol")):
		failures.append("start_encounter вернул false")
		return _host_report(tag, checks, failures, "")
	var encounter_obj: Variant = _net.get("_encounter")
	if encounter_obj != null:
		encounter_obj.call("set_pacing_scale", 0.05)
	var active: bool = await _wait_until(func() -> bool: return str(_encounter().get("status", "")) == "active", 10.0)
	checks["active"] = active
	if not active:
		failures.append("бой не начался")
		return _host_report(tag, checks, failures, "")
	var host_turn: bool = await _wait_until(
		func() -> bool:
			var snap: Dictionary = _encounter()
			return str(snap.get("status", "")) != "active" or str(snap.get("active_combatant_id", "")) == "hero:%d" % local_peer,
		20.0
	)
	checks["host_turn"] = host_turn
	if not host_turn or str(_encounter().get("status", "")) != "active":
		failures.append("очередь хода не дошла до героя-хоста")
		return _host_report(tag, checks, failures, "")
	_net.call("combat_second_move")
	var action_done: bool = await _wait_until(
		func() -> bool:
			var hv: Dictionary = _hero_view(_encounter(), local_peer)
			return bool(hv.get("action_used", false)) and int(hv.get("movement_left", 0)) == 16,
		5.0
	)
	checks["second_move_done"] = action_done
	if not action_done:
		failures.append("второе перемещение не применилось до сохранения")
		return _host_report(tag, checks, failures, "")
	var save_combat_error: String = str(_net.call("save_game", SAVE_SLOT_COMBAT))
	checks["saved_combat"] = save_combat_error.is_empty()
	if not save_combat_error.is_empty():
		failures.append("save_game(combat): %s" % save_combat_error)
	var saved_digest: String = _encounter_digest(_encounter())
	var saved_roster_digest: String = _roster_digest(_net.get("latest_hero_roster") as Dictionary)
	var saved_round: int = int(_encounter().get("round", 0))
	var saved_log_count: int = (_encounter().get("log", []) as Array).size()
	# Держим сохранённое состояние: клиент за это время получает те же reliable-снапшоты и считает отпечаток.
	await create_timer(HOLD_SAVED_SEC, true).timeout
	checks["saved_state_held"] = _encounter_digest(_encounter()) == saved_digest
	if not checks["saved_state_held"]:
		failures.append("сохранённое состояние боя изменилось до конца удержания")

	# 3. Порти́м состояние после сохранения: конец хода хоста, ходы противников и клиента.
	_net.call("combat_end_turn")
	var mutated: bool = await _wait_until(
		func() -> bool:
			var snap: Dictionary = _encounter()
			if str(snap.get("status", "")) != "active":
				return true
			if str(snap.get("active_combatant_id", "")) == "hero:%d" % local_peer and bool(_hero_view(snap, local_peer).get("can_act", false)):
				_net.call("combat_end_turn")
			var grew: bool = (_encounter().get("log", []) as Array).size() >= saved_log_count + 2
			var next_round: bool = int(_encounter().get("round", 0)) > saved_round
			return grew or next_round,
		20.0
	)
	checks["state_mutated"] = mutated and _encounter_digest(_encounter()) != saved_digest
	if not checks["state_mutated"]:
		failures.append("после сохранения состояние боя не изменилось")
	# Даём клиенту увидеть изменённое состояние, прежде чем загружать сохранение.
	await create_timer(HOLD_MUTATED_SEC, true).timeout

	# 4. Загрузка боевого среза: у хоста и у клиента всё как в сохранении.
	var load_error: String = str(_net.call("load_game", SAVE_SLOT_COMBAT))
	checks["loaded_combat"] = load_error.is_empty()
	if not load_error.is_empty():
		failures.append("load_game(combat): %s" % load_error)
		return _host_report(tag, checks, failures, saved_digest)
	await _wait_frames(2)
	var after_combat: Dictionary = _encounter()
	checks["combat_active_after_load"] = str(after_combat.get("status", "")) == "active" and bool(_net.call("is_in_combat"))
	checks["combat_digest_after_load"] = _encounter_digest(after_combat) == saved_digest
	checks["roster_digest_after_load"] = _roster_digest(_net.get("latest_hero_roster") as Dictionary) == saved_roster_digest
	checks["round_after_load"] = int(after_combat.get("round", 0)) == saved_round
	checks["hero_still_in_combat"] = bool(world.get("_local_in_combat")) and bool(world.get("_combat_active"))
	checks["combat_panel_visible_after_load"] = panel != null and bool(panel.get("visible"))
	checks["aura_visible_after_load"] = aura_node != null and aura_node.visible
	checks["predictor_paused_after_load"] = predictor != null and not bool(predictor.call("is_active"))
	var host_combat_cell: Vector2i = _hero_view(after_combat, local_peer).get("cell", Vector2i.ZERO) as Vector2i
	checks["host_pos_at_combat_cell"] = _hero_snapshot_pos(local_peer).is_equal_approx(GridMetrics.cell_center(host_combat_cell))
	var client_combat_cell: Vector2i = _hero_view(after_combat, client_peer).get("cell", Vector2i.ZERO) as Vector2i
	checks["client_pos_at_combat_cell"] = _hero_snapshot_pos(client_peer).is_equal_approx(GridMetrics.cell_center(client_combat_cell))
	for key: String in [
		"combat_active_after_load", "combat_digest_after_load", "roster_digest_after_load", "round_after_load",
		"hero_still_in_combat", "combat_panel_visible_after_load", "aura_visible_after_load",
		"predictor_paused_after_load", "host_pos_at_combat_cell", "client_pos_at_combat_cell",
	]:
		if not bool(checks.get(key, false)):
			failures.append("загрузка боя: не выполнено %s" % key)
	# Держим загруженный бой, чтобы клиент тоже успел его проверить, затем загружаем небоевой срез.
	await create_timer(HOLD_RELOADED_SEC, true).timeout

	# 5. Загрузка небоевого среза посреди боя: бой снят, герои на сохранённых позициях.
	var load_out_error: String = str(_net.call("load_game", SAVE_SLOT_OUT))
	checks["loaded_out"] = load_out_error.is_empty()
	if not load_out_error.is_empty():
		failures.append("load_game(out): %s" % load_out_error)
		return _host_report(tag, checks, failures, saved_digest)
	# Сразу после загрузки (до того как клиент начнёт двигаться) проверяем позиции обоих героев.
	var host_restored: bool = _hero_snapshot_pos(local_peer).distance_to(out_host_pos) < 0.05
	var client_restored: bool = _hero_snapshot_pos(client_peer).distance_to(out_client_pos) < 0.05
	await _wait_frames(3)
	checks["combat_cleared"] = _encounter().is_empty() and not bool(_net.call("is_in_combat")) and not bool(world.get("_combat_active")) and not bool(world.get("_local_in_combat"))
	checks["combat_panel_hidden_after_out"] = panel != null and not bool(panel.get("visible"))
	checks["aura_hidden_after_out"] = aura_node != null and not aura_node.visible
	checks["roster_digest_out"] = _roster_digest(_net.get("latest_hero_roster") as Dictionary) == out_roster_digest
	checks["host_pos_restored_out"] = host_restored
	checks["client_pos_restored_out"] = client_restored
	var predictor_resumed: bool = await _wait_until(func() -> bool: return predictor != null and bool(predictor.call("is_active")), 5.0)
	checks["predictor_resumed_after_out"] = predictor_resumed
	# Клиент после загрузки небоевого среза снова ходит в реальном времени — ждём его движения.
	var client_moved: bool = await _wait_until(func() -> bool: return _hero_snapshot_pos(client_peer).distance_to(out_client_pos) > 0.3, 12.0)
	checks["client_moved_after_out"] = client_moved
	for key: String in [
		"combat_cleared", "combat_panel_hidden_after_out", "aura_hidden_after_out", "roster_digest_out",
		"host_pos_restored_out", "client_pos_restored_out", "predictor_resumed_after_out", "client_moved_after_out",
	]:
		if not bool(checks.get(key, false)):
			failures.append("загрузка небоевого среза: не выполнено %s" % key)
	return _host_report(tag, checks, failures, saved_digest)


func _host_report(tag: String, checks: Dictionary, failures: Array[String], digest: String) -> bool:
	print(
		"%s SAVE_SYNC_OK=%s checks=%s failures=%s digest=%s"
		% [tag, str(failures.is_empty()), str(checks), str(failures), digest]
	)
	return failures.is_empty()


## --- Поток клиента ---

func _client_flow(world: Node) -> bool:
	var tag: String = "[save-sync:client]"
	var failures: Array[String] = []
	var checks: Dictionary = {}
	var local_peer: int = int(_net.get("local_peer_id"))
	var host_peer: int = _other_player_peer(local_peer)
	var panel: Node = world.get("_combat_panel") as Node
	var predictor: Node = world.get("_local_predictor") as Node
	var aura_node: Node3D = world.get("_combat_aura_instance") as Node3D

	# Небоевой срез: отпечаток ростера и позиции героев до боя (те же, что сохранил хост).
	# Ждём, пока до клиента дойдёт ростер с запасом HP 200 (его рассылает хост перед сохранением).
	await _wait_until(
		func() -> bool:
			return int(_hero(host_peer).get("hp", 0)) == HERO_HP and int(_hero(local_peer).get("hp", 0)) == HERO_HP,
		10.0
	)
	await _wait_frames(4)
	var out_roster_digest: String = _roster_digest(_net.get("latest_hero_roster") as Dictionary)
	var out_host_pos: Vector3 = _hero_snapshot_pos(host_peer)
	var out_local_pos: Vector3 = _hero_snapshot_pos(local_peer)

	# 1. Ждём сохранённое боевое состояние: ход героя-хоста, «второе перемещение» потрачено.
	var saved_seen: bool = await _wait_until(
		func() -> bool:
			var snap: Dictionary = _encounter()
			if str(snap.get("status", "")) != "active":
				return false
			var active_id: String = str(snap.get("active_combatant_id", ""))
			if active_id == "hero:%d" % local_peer:
				# До сохранённого состояния ход клиента мог идти раньше хода хоста — уступаем его.
				if bool(_hero_view(snap, local_peer).get("can_act", false)):
					_net.call("combat_end_turn")
				return false
			if active_id != "hero:%d" % host_peer:
				return false
			var host_view: Dictionary = _hero_view(snap, host_peer)
			return (
				bool(host_view.get("action_used", false))
				and int(host_view.get("movement_left", 0)) == 16
				and not _hero_view(snap, local_peer).is_empty()
			),
		30.0
	)
	checks["saved_state_seen"] = saved_seen
	if not saved_seen:
		failures.append("клиент не увидел сохранённое состояние боя")
		return _client_report(tag, checks, failures, "")
	await _wait_frames(2)
	var saved_digest: String = _encounter_digest(_encounter())
	var saved_roster_digest: String = _roster_digest(_net.get("latest_hero_roster") as Dictionary)

	# 2. Хост после удержания меняет состояние: клиент завершает свой ход, когда до него доходит очередь,
	#    и ждёт, пока состояние изменится.
	var mutated_seen: bool = await _wait_until(
		func() -> bool:
			var snap: Dictionary = _encounter()
			if str(snap.get("status", "")) == "active" and str(snap.get("active_combatant_id", "")) == "hero:%d" % local_peer:
				if bool(_hero_view(snap, local_peer).get("can_act", false)):
					_net.call("combat_end_turn")
			return _encounter_digest(_encounter()) != saved_digest,
		25.0
	)
	checks["mutation_seen"] = mutated_seen
	if not mutated_seen:
		failures.append("клиент не увидел изменение состояния после сохранения")
		return _client_report(tag, checks, failures, saved_digest)

	# 3. Хост загружает боевой срез: состояние, ростер и UI возвращаются к сохранённым.
	var reloaded: bool = await _wait_until(
		func() -> bool:
			return (
				str(_encounter().get("status", "")) == "active"
				and _encounter_digest(_encounter()) == saved_digest
				and _roster_digest(_net.get("latest_hero_roster") as Dictionary) == saved_roster_digest
			),
		20.0
	)
	checks["combat_reloaded"] = reloaded
	if reloaded:
		await _wait_frames(3)
		var snap: Dictionary = _encounter()
		var local_cell: Vector2i = _hero_view(snap, local_peer).get("cell", Vector2i.ZERO) as Vector2i
		# Мировой 20-Гц снапшот идёт по другому каналу — дожидаемся, пока позиция героя совпадёт с боевой клеткой.
		await _wait_until(func() -> bool: return _hero_snapshot_pos(local_peer).is_equal_approx(GridMetrics.cell_center(local_cell)), 3.0)
		checks["combat_active_after_load"] = bool(_net.call("is_in_combat"))
		checks["combat_panel_visible_after_load"] = panel != null and bool(panel.get("visible"))
		checks["aura_visible_after_load"] = aura_node != null and aura_node.visible
		checks["hero_in_combat_after_load"] = bool(world.get("_local_in_combat")) and bool(world.get("_combat_active"))
		checks["predictor_paused_after_load"] = predictor != null and not bool(predictor.call("is_active"))
		checks["local_pos_at_combat_cell"] = _hero_snapshot_pos(local_peer).is_equal_approx(GridMetrics.cell_center(local_cell))
		checks["active_is_host"] = str(snap.get("active_combatant_id", "")) == "hero:%d" % host_peer
		for key: String in [
			"combat_active_after_load", "combat_panel_visible_after_load", "aura_visible_after_load",
			"hero_in_combat_after_load", "predictor_paused_after_load", "local_pos_at_combat_cell", "active_is_host",
		]:
			if not bool(checks.get(key, false)):
				failures.append("загрузка боя (клиент): не выполнено %s" % key)
	else:
		failures.append("клиент не увидел восстановленное состояние боя")
		return _client_report(tag, checks, failures, saved_digest)

	# 4. Хост загружает небоевой срез посреди боя: бой снят, герои на сохранённых позициях, движение вернулось.
	var cleared: bool = await _wait_until(
		func() -> bool:
			return (
				_encounter().is_empty()
				and not bool(world.get("_combat_active"))
				and not bool(world.get("_local_in_combat"))
			),
		20.0
	)
	checks["combat_cleared"] = cleared
	if not cleared:
		failures.append("клиент не увидел снятие боя после загрузки небоевого среза")
		return _client_report(tag, checks, failures, saved_digest)
	# Позиции проверяем сразу, до возобновления движения (дожидаясь мирового снапшота по каналу 2).
	await _wait_until(
		func() -> bool:
			return (
				_hero_snapshot_pos(local_peer).distance_to(out_local_pos) < 0.05
				and _hero_snapshot_pos(host_peer).distance_to(out_host_pos) < 0.05
			),
		3.0
	)
	var local_pos_ok: bool = _hero_snapshot_pos(local_peer).distance_to(out_local_pos) < 0.05
	var host_pos_ok: bool = _hero_snapshot_pos(host_peer).distance_to(out_host_pos) < 0.05
	checks["local_pos_restored_out"] = local_pos_ok
	checks["host_pos_restored_out"] = host_pos_ok
	checks["roster_digest_out"] = _roster_digest(_net.get("latest_hero_roster") as Dictionary) == out_roster_digest
	checks["combat_panel_hidden_after_out"] = panel != null and not bool(panel.get("visible"))
	checks["aura_hidden_after_out"] = aura_node != null and not aura_node.visible
	var predictor_resumed: bool = await _wait_until(func() -> bool: return predictor != null and bool(predictor.call("is_active")), 5.0)
	checks["predictor_resumed_after_out"] = predictor_resumed
	for key: String in [
		"local_pos_restored_out", "host_pos_restored_out", "roster_digest_out",
		"combat_panel_hidden_after_out", "aura_hidden_after_out", "predictor_resumed_after_out",
	]:
		if not bool(checks.get(key, false)):
			failures.append("загрузка небоевого среза (клиент): не выполнено %s" % key)
	# Движение в реальном времени после загрузки: D → герой едет вправо.
	var before_move: Vector3 = _hero_snapshot_pos(local_peer)
	Input.action_press("move_right")
	await _wait_physics(30)
	Input.action_release("move_right")
	var moved: bool = await _wait_until(func() -> bool: return _hero_snapshot_pos(local_peer).distance_to(before_move) > 0.3, 5.0)
	checks["moved_after_out"] = moved
	if not moved:
		failures.append("клиент не смог двигаться после загрузки небоевого среза")
	return _client_report(tag, checks, failures, saved_digest)


func _client_report(tag: String, checks: Dictionary, failures: Array[String], digest: String) -> bool:
	print(
		"%s SAVE_SYNC_OK=%s checks=%s failures=%s digest=%s"
		% [tag, str(failures.is_empty()), str(checks), str(failures), digest]
	)
	return failures.is_empty()
