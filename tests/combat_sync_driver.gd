extends SceneTree
## E2E-драйвер M1.4: пошаговый бой v0 через реальные UI-сцены (MainMenu → Lobby → World)
## и реальный ENet. Запускается в двух процессах (см. tools/run_combat_integration.ps1):
##   godot --headless --path . -s res://tests/combat_sync_driver.gd -- --mode=host --port=24697
##   godot --headless --path . -s res://tests/combat_sync_driver.gd -- --mode=client --port=24697
## Хост-игрок (тяжёлое оружие, ближний бой; при свободном слоте получает книгу «Сон» и кастует её
## через HeroPanel + CombatPanel) и клиент-игрок (лук, дальний бой) проходят бой с патрулём гоблинов:
## перемещение кликом по подсвеченной клетке, атака кнопками панели, второе перемещение, конец хода,
## заклинание из книги (взять книгу в обе руки → «Сон» → вернуть оружие). Оба процесса сверяют
## одинаковый SHA-256 отпечаток нормализованного снапшота боя (броски, лог, участники, исход).
##
## Важно: запуск через -s компилирует скрипт до регистрации автозагрузок, поэтому здесь нет
## прямых ссылок на autoload-имена и классы, зависящие от них (Encounter, HeroRoster и т.п.);
## используются только root.get_node("NetSession"), GridMetrics и CombatGrid.

const HOST_WEAPON_ID: String = "heavy_weapon"
const HOST_WEAPON_NAME: String = "Тяжёлое оружие"
const CLIENT_WEAPON_ID: String = "bow"
const SPELLBOOK_SLEEP_NAME: String = "Книга заклинаний: Сон"
const TURN_BUDGET_MS: int = 90000
const MAX_TURNS: int = 80


var _mode: String = "host"
var _port: int = 24697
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


func _wait_snapshot(predicate: Callable, timeout_sec: float) -> bool:
	var wrapper: Callable = func() -> bool:
		var snap: Dictionary = _net.get("latest_encounter") as Dictionary
		return snap.is_empty() or bool(predicate.call(snap))
	return await _wait_until(wrapper, timeout_sec)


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
	print("[combat-sync:%s] EXIT code=%d" % [_mode, 0 if ok else 1])
	quit(0 if ok else 1)


## --- Лобби ---

func _run_host(menu: Node) -> bool:
	var tag: String = "[combat-sync:host]"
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
	var confirmed: bool = await _confirm_hero(true)
	if not confirmed:
		print("%s FAIL: не удалось подтвердить героя хоста" % tag)
		return false
	var both_ready: bool = await _wait_until(func() -> bool: return _hero_count() == 2, 25.0)
	if not both_ready:
		print("%s FAIL: второй игрок не подтвердил героя (heroes=%d)" % [tag, _hero_count()])
		return false
	await _wait_frames(4)
	# Тестовый запас HP обоим героям: случайные криты гоблинов не должны приводить к TPK до проверки механик
	# (правила 0/−1 HP проверяются юнит-тестами; здесь важны ход боя, UI и совпадение снапшотов у клиентов).
	var roster_for_hp: Variant = _net.get("_hero_roster")
	if roster_for_hp != null:
		for hero_variant: Variant in roster_for_hp.call("get_heroes"):
			var h: Variant = hero_variant
			h.set("max_hp", 40)
			h.set("hp", 40)
	# Хост принудительно начинает встречу (как это позже будет делать GM-консоль); клиент получает RPC.
	# Ходы противников на сервере идут в реальном времени; в E2E их темп ускорен, чтобы тест не ждал секунды.
	if not bool(_net.call("start_encounter", "goblin_patrol")):
		print("%s FAIL: start_encounter вернул false" % tag)
		return false
	var encounter_obj: Variant = _net.get("_encounter")
	if encounter_obj != null:
		encounter_obj.call("set_pacing_scale", 0.05)
		# Запас HP противникам: при индивидуальной инициативе бой не должен закончиться раньше,
		# чем оба героя успеют сходить и применить приёмы (проверяем механику, а не баланс).
		for enemy_id: String in ["enemy:0", "enemy:1", "enemy:2"]:
			var enemy_c: Variant = encounter_obj.call("get_combatant", enemy_id)
			if enemy_c != null:
				enemy_c.set("max_hp", 14)
				enemy_c.set("hp", 14)
	var played: bool = await _play_combat(world, true)
	if not played:
		return false
	await _wait_frames(6)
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
	var tag: String = "[combat-sync:client]"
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
	var lobby: Node = current_scene
	lobby.get_node("%ReadyButton").button_pressed = true
	var world: Node = await _wait_for_world(15.0)
	if world == null:
		print("%s FAIL: мир не открылся" % tag)
		return false
	var confirmed: bool = await _confirm_hero(false)
	if not confirmed:
		print("%s FAIL: не удалось подтвердить героя клиента" % tag)
		return false
	var played: bool = await _play_combat(world, false)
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


## Подтвердить героя через NetSession (выбор оружия, выбросы лишнего; хосту — ещё один предмет ради слота под книгу).
func _confirm_hero(is_host: bool) -> bool:
	var draft_ready: bool = await _wait_until(func() -> bool: return not _local_draft().is_empty(), 15.0)
	if not draft_ready:
		return false
	var weapon_id: String = HOST_WEAPON_ID if is_host else CLIENT_WEAPON_ID
	_net.call("select_hero_weapon", weapon_id)
	await _wait_frames(2)
	var guard: int = 0
	while int(_local_draft().get("over_capacity", 0)) > 0 and guard < 40:
		guard += 1
		if not await _discard_one_gear():
			return false
	if is_host:
		await _discard_one_gear()
	await _wait_frames(2)
	_net.call("confirm_hero")
	var local_peer: int = int(_net.get("local_peer_id"))
	var ready: bool = await _wait_until(func() -> bool: return not _hero(local_peer).is_empty(), 10.0)
	return ready


func _discard_one_gear() -> bool:
	var draft: Dictionary = _local_draft()
	for choice_variant: Variant in draft.get("gear_choices", []):
		var choice: Dictionary = choice_variant
		var key: String = str(choice.get("key", ""))
		var item_id: String = str(choice.get("item_id", ""))
		if key.is_empty() or bool(choice.get("discarded", false)) or item_id.is_empty():
			continue
		var before: int = (draft.get("discarded_gear_keys", []) as Array).size()
		_net.call("set_hero_gear_discarded", key, true)
		var pred: Callable = func() -> bool:
			return (_local_draft().get("discarded_gear_keys", []) as Array).size() > before
		var done: bool = await _wait_until(pred, 8.0)
		if done:
			await _wait_frames(2)
			return true
	return false


## --- Доступ к снапшотам ---

func _local_draft() -> Dictionary:
	var drafts: Dictionary = (_net.get("latest_hero_roster") as Dictionary).get("drafts", {}) as Dictionary
	var local_peer: int = int(_net.get("local_peer_id"))
	return drafts.get(local_peer, {}) as Dictionary


func _hero(peer_id: int) -> Dictionary:
	var heroes: Dictionary = (_net.get("latest_hero_roster") as Dictionary).get("heroes", {}) as Dictionary
	return heroes.get(peer_id, {}) as Dictionary


func _hero_count() -> int:
	return ((_net.get("latest_hero_roster") as Dictionary).get("heroes", {}) as Dictionary).size()


func _hero_view(snap: Dictionary, peer_id: int) -> Dictionary:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	return combatants.get("hero:%d" % peer_id, {}) as Dictionary


func _enemy_view(snap: Dictionary, enemy_id: String) -> Dictionary:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	return combatants.get(enemy_id, {}) as Dictionary


func _enemy_alive(enemy: Dictionary) -> bool:
	return bool(enemy.get("alive", false)) and bool(enemy.get("conscious", false)) and not bool(enemy.get("fled", false))


func _held_count(peer_id: int) -> int:
	var inventory: Dictionary = _hero(peer_id).get("inventory", {}) as Dictionary
	return (inventory.get("held_uids", []) as Array).size()


## --- Бой ---

func _play_combat(world: Node, is_host: bool) -> bool:
	var tag: String = "[combat-sync:%s]" % _mode
	var started: bool = await _wait_until(
		func() -> bool:
			var status: String = str((_net.get("latest_encounter") as Dictionary).get("status", ""))
			return status == "active" or status == "ended",
		20.0
	)
	if not started:
		print("%s FAIL: снапшот боя не пришёл" % tag)
		return false
	await _wait_frames(6)
	var panel: Node = world.get("_combat_panel") as Node
	var hero_panel: Node = world.get("_hero_panel") as Node
	if panel == null or hero_panel == null:
		print("%s FAIL: панели боя/героя не найдены" % tag)
		return false
	var enemies_nodes: Dictionary = world.get("_enemies") as Dictionary
	if enemies_nodes.size() != 3:
		print("%s FAIL: фигурок противников %d вместо 3" % [tag, enemies_nodes.size()])
		return false
	if not bool(panel.get("visible")):
		print("%s FAIL: CombatPanel не видна в бою" % tag)
		return false
	if bool(hero_panel.get("visible")):
		print("%s FAIL: HeroPanel не скрылась при старте боя" % tag)
		return false
	var local_peer: int = int(_net.get("local_peer_id"))
	var first_local: Dictionary = _hero_view(_net.get("latest_encounter") as Dictionary, local_peer)
	var spell_available: bool = not (first_local.get("spell", {}) as Dictionary).is_empty()
	var state: Dictionary = {"spell_cast": false, "moves": 0, "attacks": 0, "turns": 0, "timeouts": 0}
	var saw_active: bool = false
	var deadline_ms: int = Time.get_ticks_msec() + TURN_BUDGET_MS
	while Time.get_ticks_msec() < deadline_ms and int(state["turns"]) < MAX_TURNS:
		var snap: Dictionary = _net.get("latest_encounter") as Dictionary
		var status: String = str(snap.get("status", ""))
		if status == "ended":
			break
		if status != "active":
			await _wait_frames(2)
			continue
		saw_active = true
		if str(snap.get("active_side", "")) != "heroes":
			await _wait_frames(2)
			continue
		var local: Dictionary = _hero_view(snap, local_peer)
		if not local.is_empty() and bool(local.get("can_act", false)) and int(state.get("last_act_round", -1)) != int(snap.get("round", 0)):
			# Первый ход героя в этом раунде: даём CombatPanel перестроиться (call_deferred) и только потом ищем кнопки.
			state["last_act_round"] = int(snap.get("round", 0))
			await _wait_frames(4)
			snap = _net.get("latest_encounter") as Dictionary
			local = _hero_view(snap, local_peer)
		if local.is_empty() or not bool(local.get("can_act", false)):
			if int(state.get("last_wait_round", -1)) != int(snap.get("round", 0)):
				state["last_wait_round"] = int(snap.get("round", 0))
				print("%s WAIT round=%d side=%s local_empty=%s can_act=%s hp=%s finished=%s" % [
					tag, int(snap.get("round", 0)), str(snap.get("active_side", "")), str(local.is_empty()),
					str(local.get("can_act", "?")), str(local.get("hp", "?")), str(local.get("finished", "?")),
				])
			await _wait_frames(2)
			continue
		state["turns"] = int(state["turns"]) + 1
		if is_host:
			await _host_take_turn(world, panel, hero_panel, state)
		else:
			await _client_take_turn(world, panel, state)
	var final_snap: Dictionary = _net.get("latest_encounter") as Dictionary
	var ended: bool = str(final_snap.get("status", "")) == "ended"
	var outcome: String = str(final_snap.get("outcome", ""))
	var rolls: Array = final_snap.get("rolls", []) as Array
	var attack_rolls: int = 0
	var damage_rolls: int = 0
	var spell_rolls: int = 0
	var morale_rolls: int = 0
	for roll_variant: Variant in rolls:
		var roll: Dictionary = roll_variant
		match str(roll.get("kind", "")):
			"attack":
				attack_rolls += 1
			"damage":
				damage_rolls += 1
			"spell_save":
				spell_rolls += 1
			"morale":
				morale_rolls += 1
	var spell_ok: bool = (not spell_available) or bool(state["spell_cast"])
	var flow_ok: bool = (
		saw_active
		and ended
		and (outcome == "victory" or outcome == "defeat")
		and attack_rolls >= 1
		and damage_rolls >= 1
		and spell_ok
	)
	# Клик-перемещение через UI мира проверяется, только если герою действительно нужно было подойти
	# (если противники сами подошли вплотную, шаг не требуется): поэтому moves не входит в обязательные условия.
	if is_host:
		flow_ok = flow_ok and int(state["attacks"]) >= 1
	else:
		flow_ok = flow_ok and int(state["attacks"]) >= 1
	var digest: String = _encounter_digest(final_snap)
	var final_local: Dictionary = _hero_view(final_snap, local_peer)
	print(
		"%s COMBAT_SYNC_OK=%s outcome=%s round=%d turns=%d moves=%d attacks=%d spell_available=%s spell_cast=%s attack_rolls=%d damage_rolls=%d spell_rolls=%d morale_rolls=%d hp=%d/%d log=%d digest=%s"
		% [
			tag, str(flow_ok), outcome, int(final_snap.get("round", 0)), int(state["turns"]),
			int(state["moves"]), int(state["attacks"]), str(spell_available), str(state["spell_cast"]),
			attack_rolls, damage_rolls, spell_rolls, morale_rolls,
			int(final_local.get("hp", 0)), int(final_local.get("max_hp", 0)),
			(final_snap.get("log", []) as Array).size(), digest,
		]
	)
	return flow_ok


## --- Ход хоста: ближний бой; при книге — «Сон» в первый ход ---

func _host_take_turn(world: Node, panel: Node, hero_panel: Node, state: Dictionary) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	if not bool(state.get("did_click_move", false)):
		# Первый ход: один шаг кликом по подсвеченной клетке (проверка клик-перемещения через UI мира).
		await _host_click_step(world, state)
		if str((_net.get("latest_encounter") as Dictionary).get("status", "")) != "active":
			return
	var snap: Dictionary = _net.get("latest_encounter") as Dictionary
	var local: Dictionary = _hero_view(snap, peer)
	if not bool(local.get("can_act", false)):
		return
	var spell: Dictionary = local.get("spell", {}) as Dictionary
	if not bool(state["spell_cast"]) and not bool(state.get("spell_skipped", false)) and not spell.is_empty() and not bool(spell.get("used", false)):
		await _host_cast_sleep(world, panel, hero_panel, state)
		return
	var weapon_id: String = str((local.get("weapon", {}) as Dictionary).get("item_id", ""))
	if weapon_id != HOST_WEAPON_ID:
		await _equip_item(hero_panel, HOST_WEAPON_NAME, state)
		snap = _net.get("latest_encounter") as Dictionary
		local = _hero_view(snap, peer)
		if not bool(local.get("can_act", false)):
			return
	if bool(local.get("action_used", false)):
		await _press_end_turn(panel)
		return
	var target_id: String = _pick_melee_target(snap, local)
	if target_id.is_empty():
		await _press_end_turn(panel)
		return
	await _approach_enemy(world, panel, target_id, state, true)
	snap = _net.get("latest_encounter") as Dictionary
	if str(snap.get("status", "")) != "active":
		return
	local = _hero_view(snap, peer)
	if not bool(local.get("can_act", false)):
		return
	if bool(local.get("action_used", false)):
		await _press_end_turn(panel)
		return
	var target: Dictionary = _enemy_view(snap, target_id)
	if target.is_empty() or not _enemy_alive(target):
		await _press_end_turn(panel)
		return
	if CombatGrid.distance(local.get("cell", Vector2i.ZERO) as Vector2i, target.get("cell", Vector2i.ZERO) as Vector2i) == 1:
		var round_before: int = int(snap.get("round", 0))
		var pressed: bool = await _press_enemy_button(panel, str(target.get("name", "")), "Атака")
		if pressed:
			state["attacks"] = int(state["attacks"]) + 1
			var attack_pred: Callable = func(s: Dictionary) -> bool:
				if str(s.get("status", "")) != "active":
					return true
				var h: Dictionary = _hero_view(s, peer)
				return (
					bool(h.get("action_used", false)) or int(s.get("round", 0)) != round_before
					or str(s.get("active_side", "")) != "heroes"
				)
			await _wait_snapshot(attack_pred, 8.0)
			await _wait_frames(4)
			snap = _net.get("latest_encounter") as Dictionary
			if str(snap.get("status", "")) != "active":
				return
	await _press_end_turn(panel)


## Один шаг кликом: выбрать достижимую клетку ближе всего к ближайшему противнику и «кликнуть» по ней
## через WorldScene.request_move_click (тот же обработчик, что и у левой кнопки мыши).
func _host_click_step(world: Node, state: Dictionary) -> void:
	state["did_click_move"] = true
	var peer: int = int(_net.get("local_peer_id"))
	var snap: Dictionary = _net.get("latest_encounter") as Dictionary
	var local: Dictionary = _hero_view(snap, peer)
	if local.is_empty() or not bool(local.get("can_act", false)):
		return
	var target_id: String = _pick_melee_target(snap, local)
	if target_id.is_empty():
		return
	var target_cell: Vector2i = (_enemy_view(snap, target_id).get("cell", Vector2i.ZERO) as Vector2i)
	var local_cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
	if CombatGrid.distance(local_cell, target_cell) <= 1:
		return
	# Клетка, с которой можно атаковать цель (соседняя), ближайшая к герою; если недостижима — просто ближайшая к цели.
	var best_cell: Vector2i = local_cell
	var best_score: int = 99999
	for cell_variant: Variant in local.get("reachable", []) as Array:
		var cell: Vector2i = cell_variant
		if cell == local_cell:
			continue
		var dist_to_target: int = CombatGrid.distance(cell, target_cell)
		var score: int = (0 if dist_to_target == 1 else 1000) + dist_to_target
		if score < best_score or (score == best_score and (cell.y < best_cell.y or (cell.y == best_cell.y and cell.x < best_cell.x))):
			best_score = score
			best_cell = cell
	if best_cell == local_cell:
		return
	if not bool(world.call("request_move_click", best_cell)):
		print("[combat-sync:%s] WARN: request_move_click(%s) отклонён" % [_mode, str(best_cell)])
		return
	var move_pred: Callable = func(s: Dictionary) -> bool:
		if str(s.get("status", "")) != "active":
			return true
		return (_hero_view(s, peer).get("cell", Vector2i.ZERO) as Vector2i) != local_cell
	var moved_ok: bool = await _wait_snapshot(move_pred, 8.0)
	if moved_ok:
		state["moves"] = int(state["moves"]) + 1
	else:
		print("[combat-sync:%s] WARN: клик-перемещение не применилось" % _mode)
	await _wait_frames(4)


func _host_cast_sleep(world: Node, panel: Node, hero_panel: Node, state: Dictionary) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	state["spell_cast"] = false
	# 1. Открыть панель героя (в бою она скрыта) и убрать всё из рук.
	if not bool(hero_panel.get("visible")):
		hero_panel.call("toggle_panel")
		await _wait_frames(8)
	await _stow_all_held(hero_panel)
	# 2. Взять книгу «Сон» в обе руки.
	var hold_button: Button = _find_item_action_button(hero_panel, SPELLBOOK_SLEEP_NAME, "Взять в руки")
	if hold_button == null:
		print("[combat-sync:%s] DEBUG hero_panel visible=%s buttons=%s" % [_mode, str(hero_panel.get("visible")), _dump_buttons(hero_panel)])
	if hold_button != null:
		hold_button.emit_signal("pressed")
		var in_hands_pred: Callable = func(s: Dictionary) -> bool:
			var spell_view: Dictionary = _hero_view(s, peer).get("spell", {}) as Dictionary
			return bool(spell_view.get("in_hands", false))
		var in_hands: bool = await _wait_snapshot(in_hands_pred, 8.0)
		if not in_hands:
			print("[combat-sync:%s] WARN: книга не взялась в руки" % _mode)
		await _wait_frames(4)
	# 3. Наложить «Сон» на первую доступную цель (кнопка «Сон» на карточке противника).
	var cast_pressed: bool = false
	for target_name: String in ["Гоблин-лучник", "Гоблин", "Гоблин-вожак"]:
		var spell_button: Button = _find_card_button(panel, target_name, "Сон")
		if spell_button != null and not spell_button.disabled:
			spell_button.emit_signal("pressed")
			cast_pressed = true
			break
	if not cast_pressed:
		print("[combat-sync:%s] WARN: кнопка «Сон» недоступна" % _mode)
		state["spell_skipped"] = true
	else:
		var cast_pred: Callable = func(s: Dictionary) -> bool:
			if str(s.get("status", "")) != "active":
				return true
			return bool(_hero_view(s, peer).get("action_used", false))
		var cast_ok: bool = await _wait_snapshot(cast_pred, 8.0)
		state["spell_cast"] = cast_ok
		await _wait_frames(4)
	await _press_end_turn(panel)


## Убрать все предметы из рук через кнопки HeroPanel («Убрать из рук»), дожидаясь снапшота ростера.
func _stow_all_held(hero_panel: Node) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	var guard: int = 0
	while guard < 6:
		guard += 1
		var buttons: Array[Button] = []
		_collect_buttons(hero_panel, "Убрать из рук", buttons)
		if buttons.is_empty():
			break
		var before: int = _held_count(peer)
		buttons[0].emit_signal("pressed")
		var stowed: bool = await _wait_until(func() -> bool: return _held_count(peer) < before, 8.0)
		await _wait_frames(4)
		if not stowed:
			break


## Взять предмет в руки через кнопки HeroPanel («Взять в руки» в карточке предмета).
func _equip_item(hero_panel: Node, item_name: String, state: Dictionary) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	if not bool(hero_panel.get("visible")):
		hero_panel.call("toggle_panel")
		await _wait_frames(8)
	await _stow_all_held(hero_panel)
	var button: Button = _find_item_action_button(hero_panel, item_name, "Взять в руки")
	if button == null:
		print("[combat-sync:%s] WARN: кнопка «Взять в руки» для '%s' не найдена" % [_mode, item_name])
		return
	var weapon_before: String = str(((_hero_view(_net.get("latest_encounter") as Dictionary, peer)).get("weapon", {}) as Dictionary).get("item_id", ""))
	button.emit_signal("pressed")
	if item_name == HOST_WEAPON_NAME:
		var armed_pred: Callable = func(s: Dictionary) -> bool:
			var weapon: Dictionary = _hero_view(s, peer).get("weapon", {}) as Dictionary
			var now_id: String = str(weapon.get("item_id", ""))
			return now_id == HOST_WEAPON_ID or (weapon_before != HOST_WEAPON_ID and now_id != "")
		var armed: bool = await _wait_snapshot(armed_pred, 8.0)
		if not armed:
			print("[combat-sync:%s] WARN: оружие не взялось в руки" % _mode)
	await _wait_frames(4)


## Подойти к цели: клики по достижимым клеткам (request_move_click — тот же обработчик, что и клик мышью);
## при нехватке перемещения и свободном действии — кнопка «Второе перемещение».
func _approach_enemy(world: Node, panel: Node, target_id: String, state: Dictionary, allow_second_move: bool) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	var guard: int = 0
	while guard < 6:
		guard += 1
		var snap: Dictionary = _net.get("latest_encounter") as Dictionary
		if str(snap.get("status", "")) != "active":
			return
		var local: Dictionary = _hero_view(snap, peer)
		if not bool(local.get("can_act", false)):
			return
		var target: Dictionary = _enemy_view(snap, target_id)
		if target.is_empty() or not _enemy_alive(target):
			return
		var local_cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
		var target_cell: Vector2i = target.get("cell", Vector2i.ZERO) as Vector2i
		if CombatGrid.distance(local_cell, target_cell) == 1:
			return
		var reachable: Array = local.get("reachable", []) as Array
		var best_cell: Vector2i = local_cell
		var best_dist: int = 99999
		for cell_variant: Variant in reachable:
			var cell: Vector2i = cell_variant
			if cell == local_cell and reachable.size() > 1:
				continue
			var dist: int = CombatGrid.distance(cell, target_cell)
			if dist < best_dist or (dist == best_dist and (cell.y < best_cell.y or (cell.y == best_cell.y and cell.x < best_cell.x))):
				best_dist = dist
				best_cell = cell
		if best_cell == local_cell:
			return
		if not bool(world.call("request_move_click", best_cell)):
			return
		state["moves"] = int(state["moves"]) + 1
		var round_now: int = int(snap.get("round", 0))
		var arrive_pred: Callable = func(s: Dictionary) -> bool:
			if str(s.get("status", "")) != "active":
				return true
			var h: Dictionary = _hero_view(s, peer)
			return (
				(h.get("cell", Vector2i.ZERO) as Vector2i) != local_cell
				or int(s.get("round", 0)) != round_now or not bool(h.get("can_act", false))
			)
		var arrived: bool = await _wait_snapshot(arrive_pred, 8.0)
		await _wait_frames(4)
		if not arrived:
			return
		snap = _net.get("latest_encounter") as Dictionary
		if str(snap.get("status", "")) != "active":
			return
		local = _hero_view(snap, peer)
		target = _enemy_view(snap, target_id)
		if target.is_empty() or not _enemy_alive(target):
			return
		if CombatGrid.distance(local.get("cell", Vector2i.ZERO) as Vector2i, target.get("cell", Vector2i.ZERO) as Vector2i) == 1:
			return
		if int(local.get("movement_left", 0)) <= 0:
			if not allow_second_move or bool(local.get("action_used", false)):
				return
			var second_button: Button = _find_button(panel, "Второе перемещение")
			if second_button == null or second_button.disabled:
				return
			var second_pred: Callable = func(s: Dictionary) -> bool:
				if str(s.get("status", "")) != "active" or int(s.get("round", 0)) != round_now:
					return true
				return bool(_hero_view(s, peer).get("action_used", false))
			second_button.emit_signal("pressed")
			var spent: bool = await _wait_snapshot(second_pred, 8.0)
			await _wait_frames(4)
			allow_second_move = false
			if not spent:
				return
		else:
			return


func _pick_melee_target(snap: Dictionary, local: Dictionary) -> String:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	var order: Array = snap.get("order", []) as Array
	var local_cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
	var best_id: String = ""
	var best_dist: int = 99999
	for id_variant: Variant in order:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		if str(c.get("team", "")) != "enemies" or not _enemy_alive(c):
			continue
		var dist: int = CombatGrid.distance(local_cell, c.get("cell", Vector2i.ZERO) as Vector2i)
		if dist < best_dist:
			best_dist = dist
			best_id = c_id
	return best_id


## --- Ход клиента: лук, дальний бой ---

func _client_take_turn(world: Node, panel: Node, state: Dictionary) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	var snap: Dictionary = _net.get("latest_encounter") as Dictionary
	var local: Dictionary = _hero_view(snap, peer)
	if not bool(local.get("can_act", false)):
		return
	if not bool(local.get("action_used", false)):
		# Если лучник вовлечён в ближний бой — отходим на достижимую клетку без соседей-врагов.
		if _local_engaged(snap, local):
			await _step_away(world, state)
			snap = _net.get("latest_encounter") as Dictionary
			if str(snap.get("status", "")) != "active":
				return
			local = _hero_view(snap, peer)
			if not bool(local.get("can_act", false)):
				return
		if not bool(local.get("action_used", false)) and not _local_engaged(snap, local):
			var target_id: String = _pick_ranged_target(snap, local)
			if not target_id.is_empty():
				var target: Dictionary = _enemy_view(snap, target_id)
				var round_before: int = int(snap.get("round", 0))
				var pressed: bool = await _press_enemy_button(panel, str(target.get("name", "")), "Атака")
				if pressed:
					state["attacks"] = int(state["attacks"]) + 1
					var shot_pred: Callable = func(s: Dictionary) -> bool:
						if str(s.get("status", "")) != "active":
							return true
						var h: Dictionary = _hero_view(s, peer)
						return (
							bool(h.get("action_used", false)) or int(s.get("round", 0)) != round_before
							or str(s.get("active_side", "")) != "heroes"
						)
					await _wait_snapshot(shot_pred, 8.0)
					await _wait_frames(4)
					snap = _net.get("latest_encounter") as Dictionary
					if str(snap.get("status", "")) != "active":
						return
	await _press_end_turn(panel)


func _local_engaged(snap: Dictionary, local: Dictionary) -> bool:
	var local_cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
	for c_variant: Variant in (snap.get("combatants", {}) as Dictionary).values():
		var c: Dictionary = c_variant as Dictionary
		if str(c.get("team", "")) != "enemies" or not _enemy_alive(c):
			continue
		if CombatGrid.distance(local_cell, c.get("cell", Vector2i.ZERO) as Vector2i) == 1:
			return true
	return false


func _count_adjacent_enemies(cell: Vector2i, snap: Dictionary) -> int:
	var count: int = 0
	for c_variant: Variant in (snap.get("combatants", {}) as Dictionary).values():
		var c: Dictionary = c_variant as Dictionary
		if str(c.get("team", "")) != "enemies" or not _enemy_alive(c):
			continue
		if CombatGrid.distance(cell, c.get("cell", Vector2i.ZERO) as Vector2i) == 1:
			count += 1
	return count


func _cell_in_enemy_range(cell: Vector2i, snap: Dictionary, reach: int) -> bool:
	for c_variant: Variant in (snap.get("combatants", {}) as Dictionary).values():
		var c: Dictionary = c_variant as Dictionary
		if str(c.get("team", "")) != "enemies" or not _enemy_alive(c):
			continue
		if CombatGrid.distance(cell, c.get("cell", Vector2i.ZERO) as Vector2i) <= reach:
			return true
	return false


## Отойти от врага: выбрать достижимую клетку без соседей-врагов (или с минимумом соседей), откуда враг в пределах дальности.
## Аура боя (радиус 8): клетка должна оставаться в ауре хотя бы одного другого бойца (союзника или врага),
## иначе герой по правилам ауры вышел бы из боя, а не просто отошёл.
const AURA_RADIUS: int = 8


func _cell_in_others_aura(cell: Vector2i, snap: Dictionary, local_peer: int) -> bool:
	for c_variant: Variant in (snap.get("combatants", {}) as Dictionary).values():
		var c: Dictionary = c_variant as Dictionary
		if str(c.get("kind", "")) == "hero" and int(c.get("peer_id", 0)) == local_peer:
			continue
		if not bool(c.get("alive", true)) or not bool(c.get("conscious", true)) or bool(c.get("fled", false)):
			continue
		if CombatGrid.distance(cell, c.get("cell", Vector2i.ZERO) as Vector2i) <= AURA_RADIUS:
			return true
	return false


func _step_away(world: Node, state: Dictionary) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	var snap: Dictionary = _net.get("latest_encounter") as Dictionary
	var local: Dictionary = _hero_view(snap, peer)
	var local_cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
	var reach: int = int((local.get("weapon", {}) as Dictionary).get("range_cells", 1))
	var best_cell: Vector2i = local_cell
	var best_score: int = 99999
	for cell_variant: Variant in local.get("reachable", []) as Array:
		var cell: Vector2i = cell_variant
		if cell == local_cell or not _cell_in_enemy_range(cell, snap, reach):
			continue
		if not _cell_in_others_aura(cell, snap, peer):
			continue
		var score: int = _count_adjacent_enemies(cell, snap)
		if score < best_score or (score == best_score and (cell.y < best_cell.y or (cell.y == best_cell.y and cell.x < best_cell.x))):
			best_score = score
			best_cell = cell
	if best_cell == local_cell:
		return
	if bool(world.call("request_move_click", best_cell)):
		state["moves"] = int(state["moves"]) + 1
		var away_pred: Callable = func(s: Dictionary) -> bool:
			if str(s.get("status", "")) != "active":
				return true
			return (_hero_view(s, peer).get("cell", Vector2i.ZERO) as Vector2i) != local_cell
		await _wait_snapshot(away_pred, 8.0)
		await _wait_frames(4)


func _pick_ranged_target(snap: Dictionary, local: Dictionary) -> String:
	var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
	var order: Array = snap.get("order", []) as Array
	var local_cell: Vector2i = local.get("cell", Vector2i.ZERO) as Vector2i
	var reach: int = int((local.get("weapon", {}) as Dictionary).get("range_cells", 1))
	var best_id: String = ""
	var best_hp: int = 99999
	var best_dist: int = 99999
	for id_variant: Variant in order:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		if str(c.get("team", "")) != "enemies" or not _enemy_alive(c):
			continue
		var dist: int = CombatGrid.distance(local_cell, c.get("cell", Vector2i.ZERO) as Vector2i)
		if dist > reach:
			continue
		var hp: int = int(c.get("hp", 0))
		if hp < best_hp or (hp == best_hp and dist < best_dist):
			best_hp = hp
			best_dist = dist
			best_id = c_id
	return best_id


## --- Кнопки интерфейса ---

func _press_end_turn(panel: Node) -> void:
	var peer: int = int(_net.get("local_peer_id"))
	var round_before: int = int((_net.get("latest_encounter") as Dictionary).get("round", 0))
	var button: Button = _find_button(panel, "Завершить ход")
	if button == null or button.disabled:
		print("[combat-sync:%s] END-TURN-FAIL round=%d found=%s" % [_mode, round_before, str(button != null)])
		await _wait_frames(2)
		return
	button.emit_signal("pressed")
	var end_pred: Callable = func(s: Dictionary) -> bool:
		if str(s.get("status", "")) != "active":
			return true
		var h: Dictionary = _hero_view(s, peer)
		return (
			bool(h.get("finished", false)) or int(s.get("round", 0)) != round_before
			or str(s.get("active_side", "")) != "heroes" or not bool(h.get("can_act", false))
		)
	var ended_ok: bool = await _wait_snapshot(end_pred, 8.0)
	if not ended_ok:
		print("[combat-sync:%s] END-TURN-TIMEOUT round=%d" % [_mode, round_before])
	await _wait_frames(4)


func _press_enemy_button(panel: Node, enemy_name: String, button_text: String) -> bool:
	var button: Button = _find_card_button(panel, enemy_name, button_text)
	if button == null or button.disabled:
		print("[combat-sync:%s] PRESS-FAIL enemy='%s' button='%s' found=%s disabled=%s" % [
			_mode, enemy_name, button_text, str(button != null), str(button.disabled) if button != null else "-"
		])
		return false
	button.emit_signal("pressed")
	return true


func _dump_buttons(root: Node) -> String:
	var texts: Array[String] = []
	_collect_all_button_texts(root, texts)
	return " | ".join(texts)


func _collect_all_button_texts(root: Node, out: Array[String]) -> void:
	if root is Button and not (root is CheckBox) and not (root is OptionButton):
		out.append("%s(disabled=%s)" % [(root as Button).text, str((root as Button).disabled)])
	for child: Node in root.get_children():
		_collect_all_button_texts(child, out)


func _collect_buttons(root: Node, text: String, out: Array[Button]) -> void:
	if root is Button and not (root is CheckBox) and not (root is OptionButton):
		var button: Button = root as Button
		if button.text == text and not button.disabled:
			out.append(button)
	for child: Node in root.get_children():
		_collect_buttons(child, text, out)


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


func _collect_label_texts(root: Node, out: Array[String]) -> void:
	if root is Label:
		out.append((root as Label).text)
	for child: Node in root.get_children():
		_collect_label_texts(child, out)


func _label_matches_name(label_text: String, enemy_name: String) -> bool:
	var text: String = label_text
	if text.begins_with("★ "):
		text = text.substr(2)
	if not text.begins_with(enemy_name):
		return false
	if text.length() == enemy_name.length():
		return true
	var next_char: String = text.substr(enemy_name.length(), 1)
	return next_char == " " or next_char == "("


## Найти кнопку внутри карточки PanelContainer, в которой есть метка с именем противника.
## Обход пост-порядковый: сначала вложенные карточки, затем внешняя панель-оболочка
## (иначе оболочка, содержащая метки всех карточек, перехватила бы поиск).
func _find_card_button(root: Node, enemy_name: String, button_text: String) -> Button:
	for child: Node in root.get_children():
		var nested: Button = _find_card_button(child, enemy_name, button_text)
		if nested != null:
			return nested
	if root is PanelContainer:
		var label_texts: Array[String] = []
		_collect_label_texts(root, label_texts)
		for text: String in label_texts:
			if _label_matches_name(text, enemy_name):
				return _find_button(root, button_text)
	return null


func _find_item_action_button(root: Node, item_name: String, button_text: String) -> Button:
	for child: Node in root.get_children():
		var nested: Button = _find_item_action_button(child, item_name, button_text)
		if nested != null:
			return nested
	if root is PanelContainer:
		var label_texts: Array[String] = []
		_collect_label_texts(root, label_texts)
		for text: String in label_texts:
			if text.begins_with(item_name):
				return _find_button(root, button_text)
	return null


## --- Отпечаток снапшота боя (детерминированная нормализация, SHA-256) ---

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
