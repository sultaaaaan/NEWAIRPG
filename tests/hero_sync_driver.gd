extends SceneTree
## E2E-драйвер M1.3: создание героя и инвентарь через реальные UI-сцены (MainMenu → Lobby → World)
## и реальный ENet. Запускается в двух процессах (см. tools/run_hero_integration.ps1):
##   godot --headless --path . -s res://tests/hero_sync_driver.gd -- --mode=host --port=24695
##   godot --headless --path . -s res://tests/hero_sync_driver.gd -- --mode=client --port=24695
## Оба игрока проходят создание героя КЛИКАМИ ПО UI-панели HeroPanel (обмен, выбор оружия,
## выбросы снаряжения, подтверждение), затем хост убирает и снова берёт оружие кнопками панели.
## Оба процесса сверяют одинаковый отпечаток ростера героев, панель «Лист героя» и возврат в меню.

const HOST_WEAPON_ID: String = "heavy_weapon"
const HOST_WEAPON_NAME: String = "Тяжёлое оружие"
const CLIENT_WEAPON_ID: String = "bow"
const CLIENT_WEAPON_NAME: String = "Лук"


var _mode: String = "host"
var _port: int = 24695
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
	if not ok and bool(_net.call("is_online")):
		_net.call("leave_session")
	print("[hero-sync:%s] EXIT code=%d" % [_mode, 0 if ok else 1])
	quit(0 if ok else 1)


func _run_host(menu: Node) -> bool:
	menu.get_node("%NameEdit").text = "Хост"
	menu.get_node("%HostPortSpin").value = _port
	menu.get_node("%HostButton").emit_signal("pressed")
	await _wait_frames(12)
	if current_scene == null or current_scene.name != "Lobby":
		print("[hero-sync:host] FAIL: лобби не открылось")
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
		print("[hero-sync:host] FAIL: клиент не подключился/не готов")
		return false
	lobby.get_node("%StartButton").emit_signal("pressed")
	var world: Node = await _wait_for_world(10.0)
	if world == null:
		print("[hero-sync:host] FAIL: мир не открылся")
		return false
	var played: bool = await _play_hero_flow(world, true)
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
		"[hero-sync:host] RESULT ok=%s client_left=%s menu_back=%s mode=%d"
		% [str(final_ok), str(client_left), str(menu_back), int(_net.get("mode"))]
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
		print("[hero-sync:client] FAIL: лобби не открылось")
		return false
	await _wait_frames(8)
	var lobby: Node = current_scene
	lobby.get_node("%ReadyButton").button_pressed = true
	var world: Node = await _wait_for_world(15.0)
	if world == null:
		print("[hero-sync:client] FAIL: мир не открылся")
		return false
	var played: bool = await _play_hero_flow(world, false)
	if not played:
		return false
	if is_instance_valid(world):
		world.get_node("%LeaveButton").emit_signal("pressed")
	var menu_back: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "MainMenu", 10.0
	)
	var final_ok: bool = menu_back and int(_net.get("mode")) == 0
	print(
		"[hero-sync:client] RESULT ok=%s menu_back=%s mode=%d"
		% [str(final_ok), str(menu_back), int(_net.get("mode"))]
	)
	return final_ok


func _wait_for_world(timeout_sec: float) -> Node:
	var ready: bool = await _wait_until(
		func() -> bool: return current_scene != null and current_scene.name == "World", timeout_sec
	)
	if not ready:
		return null
	await _wait_frames(8)
	return current_scene


func _play_hero_flow(world: Node, is_host: bool) -> bool:
	var tag: String = "[hero-sync:%s]" % _mode
	# Не типизируем как HeroPanel: при запуске через -s классы с обращением к autoload
	# компилируются до регистрации автозагрузок. В рантайме World создаёт HeroPanel сам.
	var panel: Node = world.get("_hero_panel") as Node
	if panel == null:
		print("%s FAIL: HeroPanel не создана" % tag)
		return false
	if not panel.visible:
		print("%s FAIL: HeroPanel скрыта на старте" % tag)
		return false

	var draft_ready: bool = await _wait_until(
		func() -> bool: return not _local_draft().is_empty(), 15.0
	)
	if not draft_ready:
		print("%s FAIL: черновик героя не пришёл" % tag)
		return false
	await _wait_frames(3)
	if _find_label_starting(panel, "Создание героя") == null:
		print("%s FAIL: панель не показывает экран создания героя" % tag)
		return false

	# 1. Обмен характеристик кнопкой панели (по умолчанию выбраны STR и CON).
	var swap_button: Button = _find_button(panel, "Поменять местами")
	if swap_button == null:
		print("%s FAIL: кнопка обмена характеристик не найдена" % tag)
		return false
	swap_button.emit_signal("pressed")
	var swapped_ok: bool = await _wait_until(
		func() -> bool: return bool(_local_draft().get("abilities_swapped", false)), 8.0
	)
	if not swapped_ok:
		print("%s FAIL: обмен характеристик не применился через UI" % tag)
		return false
	await _wait_frames(3)

	# 2. Выбор оружия через OptionButton панели.
	var weapon_id: String = HOST_WEAPON_ID if is_host else CLIENT_WEAPON_ID
	var weapon_name: String = HOST_WEAPON_NAME if is_host else CLIENT_WEAPON_NAME
	var weapon_option: OptionButton = _find_option_with_text(panel, weapon_name)
	if weapon_option == null:
		print("%s FAIL: OptionButton оружия с '%s' не найден" % [tag, weapon_name])
		return false
	var weapon_index: int = _option_index_starting(weapon_option, weapon_name)
	weapon_option.select(weapon_index)
	weapon_option.item_selected.emit(weapon_index)
	var weapon_ok: bool = await _wait_until(
		func() -> bool: return str(_local_draft().get("weapon_item_id", "")) == weapon_id, 8.0
	)
	if not weapon_ok:
		print("%s FAIL: выбор оружия '%s' не применился через UI" % [tag, weapon_name])
		return false
	await _wait_frames(3)

	# 3. Выбросы снаряжения через чекбоксы панели: минимум один (проверка UI), дальше — пока всё не влезет в слоты.
	var discard_guard: int = 0
	var discarded_one: bool = false
	while discard_guard < 30:
		discard_guard += 1
		var checkboxes: Array[CheckBox] = []
		_collect_unchecked_checkboxes(panel, checkboxes)
		var over_now: int = int(_local_draft().get("over_capacity", 0))
		if over_now <= 0 and (discarded_one or checkboxes.is_empty()):
			break
		if checkboxes.is_empty():
			print("%s FAIL: нет доступных чекбоксов «Выбросить» при переполнении слотов" % tag)
			return false
		var discarded_before: int = (_local_draft().get("discarded_gear_keys", []) as Array).size()
		checkboxes[0].button_pressed = true
		var discard_ok: bool = await _wait_until(
			func() -> bool: return (_local_draft().get("discarded_gear_keys", []) as Array).size() > discarded_before, 8.0
		)
		if not discard_ok:
			print("%s FAIL: выброс снаряжения не применился через UI" % tag)
			return false
		discarded_one = true
		await _wait_frames(3)
	if int(_local_draft().get("over_capacity", 0)) > 0 or not discarded_one:
		print("%s FAIL: не удалось уложиться в слоты/проверить выброс через UI" % tag)
		return false
	var discarded_final: int = (_local_draft().get("discarded_gear_keys", []) as Array).size()

	# 4. Подтверждение героя кнопкой панели.
	var confirm_button: Button = _find_button(panel, "Подтвердить героя")
	if confirm_button == null or confirm_button.disabled:
		print("%s FAIL: кнопка подтверждения героя недоступна" % tag)
		return false
	confirm_button.emit_signal("pressed")
	var local_peer: int = int(_net.get("local_peer_id"))
	var own_hero_ready: bool = await _wait_until(
		func() -> bool: return not _hero(local_peer).is_empty(), 10.0
	)
	if not own_hero_ready:
		print("%s FAIL: свой герой не появился после подтверждения" % tag)
		return false
	var sheet_visible: bool = await _wait_until(
		func() -> bool: return _find_label_starting(panel, "Лист героя") != null, 5.0
	)
	if not sheet_visible:
		print("%s FAIL: панель не переключилась на лист героя" % tag)
		return false
	var all_heroes_ready: bool = await _wait_until(
		func() -> bool: return _hero_count() == 2, 25.0
	)
	if not all_heroes_ready:
		print("%s FAIL: второй игрок не подтвердил героя (heroes=%d)" % [tag, _hero_count()])
		return false

	# 5. Хост убирает и снова берёт тяжёлое оружие кнопками листа героя; клиент ждёт оба состояния.
	if is_host:
		await _wait_frames(4)
		var stow_button: Button = _find_item_action_button(panel, HOST_WEAPON_NAME, "Убрать из рук")
		if stow_button == null:
			print("%s FAIL: кнопка «Убрать из рук» для '%s' не найдена" % [tag, HOST_WEAPON_NAME])
			return false
		stow_button.emit_signal("pressed")
		var stowed: bool = await _wait_until(
			func() -> bool: return int(_hero(1).get("hands_used", -1)) == 0, 8.0
		)
		if not stowed:
			print("%s FAIL: оружие не убралось через кнопку панели" % tag)
			return false
		await _wait_frames(4)
		var hold_button: Button = _find_item_action_button(panel, HOST_WEAPON_NAME, "Взять в руки")
		if hold_button == null:
			print("%s FAIL: кнопка «Взять в руки» для '%s' не найдена" % [tag, HOST_WEAPON_NAME])
			return false
		hold_button.emit_signal("pressed")
		var held_again: bool = await _wait_until(
			func() -> bool: return int(_hero(1).get("hands_used", -1)) == 2, 8.0
		)
		if not held_again:
			print("%s FAIL: оружие не взялось обратно через кнопку панели" % tag)
			return false
	else:
		var saw_stowed: bool = await _wait_until(
			func() -> bool: return int(_hero(1).get("hands_used", -1)) == 0, 25.0
		)
		if not saw_stowed:
			print("%s FAIL: клиент не увидел, как хост убрал оружие" % tag)
			return false
		var saw_held: bool = await _wait_until(
			func() -> bool: return int(_hero(1).get("hands_used", -1)) == 2, 15.0
		)
		if not saw_held:
			print("%s FAIL: клиент не увидел, как хост снова взял оружие" % tag)
			return false

	await _wait_frames(6)
	var digest: String = _roster_digest()
	var own_hero: Dictionary = _hero(local_peer)
	var host_hero: Dictionary = _hero(1)
	var own_ok: bool = (
		not own_hero.is_empty()
		and int(own_hero.get("level", 0)) == 1
		and int(own_hero.get("hp", 0)) == int(own_hero.get("max_hp", -1))
		and int(own_hero.get("hp", 0)) >= 1
		and int(own_hero.get("hp", 0)) <= 8
		and int(own_hero.get("hands_used", 0)) == 2
	)
	var host_ok: bool = not host_hero.is_empty() and int(host_hero.get("hands_used", 0)) == 2
	var panel_ok: bool = _find_label_starting(panel, "Лист героя") != null
	var flow_ok: bool = own_ok and host_ok and panel_ok and _hero_count() == 2
	print(
		"[hero-sync:%s] HERO_SYNC_OK=%s local_peer=%d heroes=%d own_ok=%s host_ok=%s panel_ok=%s discarded=%d weapon=%s digest=%s"
		% [
			_mode,
			str(flow_ok),
			local_peer,
			_hero_count(),
			str(own_ok),
			str(host_ok),
			str(panel_ok),
			discarded_final,
			weapon_id,
			digest,
		]
	)
	return flow_ok


## --- Доступ к снапшотам ---

func _local_draft() -> Dictionary:
	var drafts: Dictionary = _net.get("latest_hero_roster").get("drafts", {})
	var local_peer: int = int(_net.get("local_peer_id"))
	if drafts.has(local_peer):
		return drafts[local_peer] as Dictionary
	return {}


func _hero(peer_id: int) -> Dictionary:
	var heroes: Dictionary = _net.get("latest_hero_roster").get("heroes", {})
	if heroes.has(peer_id):
		return heroes[peer_id] as Dictionary
	return {}


func _hero_count() -> int:
	return (_net.get("latest_hero_roster").get("heroes", {}) as Dictionary).size()


func _roster_digest() -> String:
	var heroes: Dictionary = _net.get("latest_hero_roster").get("heroes", {})
	var peer_ids: Array = heroes.keys()
	peer_ids.sort()
	var normalized: Array = []
	for peer_key: Variant in peer_ids:
		normalized.append(_hero_fingerprint(heroes[peer_key] as Dictionary))
	return JSON.stringify(normalized).sha256_text()


func _hero_fingerprint(hero: Dictionary) -> Array:
	var abilities: Dictionary = hero.get("abilities", {})
	var ability_rows: Array = []
	for key: String in KnaveRules.ABILITY_ORDER:
		var data: Dictionary = abilities.get(key, {})
		ability_rows.append([int(data.get("bonus", 0)), int(data.get("defense", 0))])
	var inventory: Dictionary = hero.get("inventory", {})
	var entry_rows: Array = []
	for entry_variant: Variant in inventory.get("entries", []):
		var entry: Dictionary = entry_variant
		entry_rows.append([
			int(entry.get("uid", 0)),
			str(entry.get("item_id", "")),
			int(entry.get("quantity", 0)),
			int(entry.get("quality", 0)),
		])
	var held_uids: Array = []
	for uid_variant: Variant in inventory.get("held_uids", []):
		held_uids.append(int(uid_variant))
	return [
		int(hero.get("peer_id", 0)),
		str(hero.get("display_name", "")),
		int(hero.get("hp", 0)),
		int(hero.get("max_hp", 0)),
		int(hero.get("level", 0)),
		int(hero.get("xp", 0)),
		int(hero.get("armor_class", 0)),
		int(hero.get("slots_used", 0)),
		int(hero.get("slots_capacity", 0)),
		int(hero.get("hands_used", 0)),
		int(hero.get("hands_free", 0)),
		ability_rows,
		int(inventory.get("capacity_slots", 0)),
		entry_rows,
		int(inventory.get("worn_armor_uid", 0)),
		int(inventory.get("worn_helmet_uid", 0)),
		held_uids,
	]


## --- Поиск элементов панели ---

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


func _find_option_with_text(root: Node, text: String) -> OptionButton:
	if root is OptionButton:
		var option: OptionButton = root as OptionButton
		if _option_index_starting(option, text) >= 0:
			return option
	for child: Node in root.get_children():
		var found: OptionButton = _find_option_with_text(child, text)
		if found != null:
			return found
	return null


func _option_index_starting(option: OptionButton, text: String) -> int:
	for index: int in range(option.item_count):
		if option.get_item_text(index).begins_with(text):
			return index
	return -1


func _find_label_starting(root: Node, prefix: String) -> Label:
	if root is Label:
		var label: Label = root as Label
		if label.text.begins_with(prefix):
			return label
	for child: Node in root.get_children():
		var found: Label = _find_label_starting(child, prefix)
		if found != null:
			return found
	return null


func _collect_unchecked_checkboxes(root: Node, out: Array[CheckBox]) -> void:
	if root is CheckBox:
		var checkbox: CheckBox = root as CheckBox
		if not checkbox.disabled and not checkbox.button_pressed:
			out.append(checkbox)
	for child: Node in root.get_children():
		_collect_unchecked_checkboxes(child, out)


func _collect_label_texts(root: Node, out: Array[String]) -> void:
	if root is Label:
		out.append((root as Label).text)
	for child: Node in root.get_children():
		_collect_label_texts(child, out)


func _find_item_action_button(root: Node, item_name: String, button_text: String) -> Button:
	for child: Node in root.get_children():
		if child is PanelContainer:
			var label_texts: Array[String] = []
			_collect_label_texts(child, label_texts)
			var has_item: bool = false
			for text: String in label_texts:
				if text.begins_with(item_name):
					has_item = true
					break
			if has_item:
				var button: Button = _find_button(child, button_text)
				if button != null:
					return button
		var nested: Button = _find_item_action_button(child, item_name, button_text)
		if nested != null:
			return nested
	return null
