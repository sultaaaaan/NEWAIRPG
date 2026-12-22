class_name CombatPanel
extends Control
## Панель боя M1.4 поверх мира: раунд и инициатива, таймер фазы героев, карточки противников
## и героев, кнопки действий локального игрока (атака, трюки, заклинания, второе перемещение,
## завершение хода) и журнал боя. Только отображает NetSession.latest_encounter и отправляет
## намерения через NetSession; все правила и броски считает сервер (Encounter).

const COLOR_TITLE: Color = Color(0.96, 0.8, 0.48, 1.0)
const COLOR_TEXT: Color = Color(0.88, 0.92, 0.97, 1.0)
const COLOR_MUTED: Color = Color(0.62, 0.69, 0.8, 1.0)
const COLOR_GOOD: Color = Color(0.62, 0.85, 0.66, 1.0)
const COLOR_WARN: Color = Color(0.96, 0.77, 0.45, 1.0)
const COLOR_ERROR: Color = Color(0.96, 0.57, 0.5, 1.0)
const COLOR_ENEMY: Color = Color(0.98, 0.66, 0.58, 1.0)

const PANEL_WIDTH: float = 580.0
const PANEL_OFFSET_RIGHT: float = 20.0
const PANEL_OFFSET_TOP: float = 126.0
const PANEL_OFFSET_BOTTOM: float = 16.0
const LOG_VISIBLE_ENTRIES: int = 12

const STUNT_PRONE: String = "prone"
const STUNT_DISARM: String = "disarm"
const STUNT_PUSH: String = "push"

var _panel: PanelContainer = null
var _title_label: Label = null
var _summary_label: Label = null
var _order_label: Label = null
var _timer_label: Label = null
var _content: VBoxContainer = null
var _rebuild_scheduled: bool = false
var _dirty: bool = false
var _snapshot_received_ms: int = 0
var _visible_snapshot_status: String = ""


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_shell()
	if not NetSession.encounter_changed.is_connected(_on_encounter_changed):
		NetSession.encounter_changed.connect(_on_encounter_changed)
	visible = false
	if not NetSession.latest_encounter.is_empty():
		_on_encounter_changed(NetSession.latest_encounter)


func _process(_delta: float) -> void:
	if _timer_label == null:
		return
	if _visible_snapshot_status != Encounter.STATUS_ACTIVE:
		_timer_label.text = ""
		return
	var snapshot: Dictionary = NetSession.latest_encounter
	# Таймер хода — только когда очередь хода у локального героя.
	if (
		NetSession.get_local_role_string() != SessionService.ROLE_PLAYER
		or str(snapshot.get("active_combatant_id", "")) != "hero:%d" % NetSession.local_peer_id
		or str(snapshot.get("active_side", "")) != Combatant.TEAM_HEROES
	):
		_timer_label.text = ""
		return
	var elapsed: float = float(Time.get_ticks_msec() - _snapshot_received_ms) / 1000.0
	var remaining: float = maxf(0.0, float(snapshot.get("turn_time_left", 0.0)) - elapsed)
	_timer_label.text = "Авто-пас через: %d с" % ceili(remaining)


## --- Каркас панели ---

func _build_shell() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.anchor_left = 1.0
	_panel.anchor_top = 0.0
	_panel.anchor_right = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = -PANEL_WIDTH - PANEL_OFFSET_RIGHT
	_panel.offset_top = PANEL_OFFSET_TOP
	_panel.offset_right = -PANEL_OFFSET_RIGHT
	_panel.offset_bottom = PANEL_OFFSET_BOTTOM
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var panel_style: StyleBoxFlat = StyleBoxFlat.new()
	panel_style.bg_color = Color(0.075, 0.05, 0.055, 0.94)
	panel_style.border_color = Color(0.5, 0.31, 0.28, 1.0)
	panel_style.border_width_left = 1
	panel_style.border_width_top = 1
	panel_style.border_width_right = 1
	panel_style.border_width_bottom = 1
	panel_style.corner_radius_top_left = 10
	panel_style.corner_radius_top_right = 10
	panel_style.corner_radius_bottom_left = 10
	panel_style.corner_radius_bottom_right = 10
	_panel.add_theme_stylebox_override("panel", panel_style)
	add_child(_panel)

	var margin: MarginContainer = MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_bottom", 12)
	_panel.add_child(margin)

	var layout: VBoxContainer = VBoxContainer.new()
	layout.add_theme_constant_override("separation", 6)
	margin.add_child(layout)

	_title_label = _make_label("Бой", 20, COLOR_TITLE)
	layout.add_child(_title_label)
	_summary_label = _make_label("", 13, COLOR_TEXT, true)
	layout.add_child(_summary_label)
	_order_label = _make_label("", 12, COLOR_MUTED, true)
	layout.add_child(_order_label)
	_timer_label = _make_label("", 13, COLOR_WARN)
	layout.add_child(_timer_label)

	var separator: HSeparator = HSeparator.new()
	layout.add_child(separator)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(scroll)

	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 6)
	scroll.add_child(_content)


## --- Обновление по снапшоту ---

func _on_encounter_changed(encounter_snapshot: Dictionary) -> void:
	var snapshot_status: String = str(encounter_snapshot.get("status", Encounter.STATUS_IDLE))
	if snapshot_status == Encounter.STATUS_IDLE or encounter_snapshot.is_empty():
		_visible_snapshot_status = snapshot_status
		visible = false
		return
	visible = true
	_schedule_rebuild()


func _schedule_rebuild() -> void:
	_dirty = true
	if not visible or _rebuild_scheduled:
		return
	_rebuild_scheduled = true
	call_deferred("_flush_rebuild")


func _flush_rebuild() -> void:
	_rebuild_scheduled = false
	if _dirty:
		_rebuild()


func _rebuild() -> void:
	_dirty = false
	if _content == null:
		return
	_snapshot_received_ms = Time.get_ticks_msec()
	for child: Node in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	var snapshot: Dictionary = NetSession.latest_encounter
	var snapshot_status: String = str(snapshot.get("status", Encounter.STATUS_IDLE))
	_visible_snapshot_status = snapshot_status
	if snapshot_status == Encounter.STATUS_IDLE:
		visible = false
		return
	var display_name: String = str(snapshot.get("display_name", "Бой"))
	var outcome: String = str(snapshot.get("outcome", ""))
	if snapshot_status == Encounter.STATUS_ENDED:
		if outcome == Encounter.OUTCOME_VICTORY:
			_title_label.text = "Победа героев! · %s" % display_name
			_title_label.add_theme_color_override("font_color", COLOR_GOOD)
		elif outcome == Encounter.OUTCOME_DEFEAT:
			_title_label.text = "Поражение героев · %s" % display_name
			_title_label.add_theme_color_override("font_color", COLOR_ERROR)
		elif outcome == Encounter.OUTCOME_RETREAT:
			_title_label.text = "Герои отступили · %s" % display_name
			_title_label.add_theme_color_override("font_color", COLOR_WARN)
		else:
			_title_label.text = "Бой окончен · %s" % display_name
			_title_label.add_theme_color_override("font_color", COLOR_WARN)
	else:
		_title_label.text = "Бой · %s" % display_name
		_title_label.add_theme_color_override("font_color", COLOR_TITLE)

	var combatants: Dictionary = snapshot.get("combatants", {})
	var order: Array = snapshot.get("order", [])
	if snapshot_status == Encounter.STATUS_ACTIVE:
		var active_id: String = str(snapshot.get("active_combatant_id", ""))
		var active_view: Dictionary = combatants.get(active_id, {}) as Dictionary
		var active_name: String = str(active_view.get("name", "—"))
		_summary_label.text = "Раунд %d · ход: %s (инициатива %d)" % [
			int(snapshot.get("round", 0)), active_name, int(active_view.get("initiative", 0))
		]
		_order_label.text = "Порядок ходов: %s" % _turn_order_text(snapshot)
		_order_label.visible = true
	else:
		_summary_label.text = "Раунд %d завершён · итог: %s" % [int(snapshot.get("round", 0)), _outcome_label(outcome)]
		_order_label.text = ""
		_order_label.visible = false

	var local_id: String = ""
	var local: Dictionary = {}
	if NetSession.get_local_role_string() == SessionService.ROLE_PLAYER:
		local_id = "hero:%d" % NetSession.local_peer_id
		if combatants.has(local_id):
			local = combatants[local_id] as Dictionary
	var local_can_act: bool = not local.is_empty() and bool(local.get("can_act", false))

	# Подсказка о локальном герое.
	if not local.is_empty():
		_add_wrapped(_local_status_text(snapshot, local), _local_status_color(snapshot, local), 13)
		if _spell_in_backpack(local):
			_add_wrapped(
				"Книга «%s» лежит в рюкзаке. Возьмите её в обе руки (панель героя, [C]), чтобы колдовать." % _spell_name(local),
				COLOR_WARN,
				12
			)
	elif snapshot_status == Encounter.STATUS_ACTIVE and NetSession.get_local_role_string() == SessionService.ROLE_PLAYER:
		# Игрок вне ауры боя (или вышел из неё за край ауры): его герой ходит в реальном времени.
		_add_wrapped(
			"Вы вне боя — ваш герой ходит в реальном времени. Войдите в светящуюся ауру боя, чтобы встать в очередь; если вышли из боя в свой ход — вы свободны.",
			COLOR_MUTED,
			13
		)

	# Противники.
	_add_section("Противники")
	var enemy_count: int = 0
	for id_variant: Variant in order:
		var c_id: String = str(id_variant)
		if not combatants.has(c_id):
			continue
		var c: Dictionary = combatants[c_id] as Dictionary
		if str(c.get("team", "")) != Combatant.TEAM_ENEMIES:
			continue
		enemy_count += 1
		_build_enemy_card(c, local, local_can_act, snapshot)
	if enemy_count == 0:
		_add_label("Противников нет.", 13, COLOR_MUTED)

	# Герои.
	_add_section("Герои")
	for id_variant: Variant in order:
		var c_id: String = str(id_variant)
		if not combatants.has(c_id):
			continue
		var c: Dictionary = combatants[c_id] as Dictionary
		if str(c.get("team", "")) != Combatant.TEAM_HEROES:
			continue
		_build_hero_card(c, c_id == local_id, local, local_can_act)

	# Действия локального героя.
	if local_can_act:
		var actions_row: HBoxContainer = HBoxContainer.new()
		actions_row.add_theme_constant_override("separation", 8)
		_content.add_child(actions_row)
		var local_arbiter: Dictionary = local.get("arbiter", {}) as Dictionary
		var local_free_stunt: bool = bool(local_arbiter.get("free_stunt", false))
		var second_move_button: Button = _make_button("Второе перемещение", Callable(), bool(local.get("action_used", true)) or local_free_stunt)
		second_move_button.pressed.connect(_on_second_move_pressed)
		actions_row.add_child(second_move_button)
		var end_turn_button: Button = _make_button("Завершить ход", Callable(), false)
		end_turn_button.pressed.connect(_on_end_turn_pressed)
		actions_row.add_child(end_turn_button)
		_add_wrapped(
			"Клик по подсвеченной клетке — перемещение (4-связная сетка, без диагоналей; 1 клетка = 5 футов).",
			COLOR_MUTED,
			12
		)

	# Журнал боя.
	_add_section("Журнал боя")
	var log_entries: Array = snapshot.get("log", [])
	var log_start: int = maxi(0, log_entries.size() - LOG_VISIBLE_ENTRIES)
	for index: int in range(log_start, log_entries.size()):
		var entry_variant: Variant = log_entries[index]
		if entry_variant is Dictionary:
			var entry: Dictionary = entry_variant
			var text: String = "[Р%d] %s" % [int(entry.get("round", 0)), str(entry.get("text", ""))]
			_add_wrapped(text, _log_color(str(entry.get("kind", ""))), 12)


## Текст порядка ходов текущего раунда: «Имя (5) → Имя (4) → …».
func _turn_order_text(snapshot: Dictionary) -> String:
	var combatants: Dictionary = snapshot.get("combatants", {}) as Dictionary
	var parts: Array[String] = []
	for id_variant: Variant in snapshot.get("turn_order", []) as Array:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		if c.is_empty():
			continue
		var part: String = "%s (%d)" % [str(c.get("name", c_id)), int(c.get("initiative", 0))]
		if c_id == str(snapshot.get("active_combatant_id", "")):
			part = "▶ " + part
		parts.append(part)
	return " → ".join(parts)


func _local_status_text(snapshot: Dictionary, local: Dictionary) -> String:
	var snapshot_status: String = str(snapshot.get("status", ""))
	if snapshot_status == Encounter.STATUS_ENDED:
		return "Бой окончен. Можно возвращаться к исследованию."
	if not bool(local.get("alive", true)):
		return "Ваш герой погиб."
	if not bool(local.get("conscious", true)):
		return "Ваш герой без сознания и не может действовать."
	if bool(local.get("is_active", false)):
		if bool(local.get("finished", false)):
			return "Вы завершили ход — ждём следующего участника."
		var action_text: String = "использовано" if bool(local.get("action_used", false)) else "доступно"
		return "Ваш ход: перемещение %d · действие: %s." % [int(local.get("movement_left", 0)), action_text]
	if bool(local.get("finished", false)):
		return "Вы завершили ход — ждём остальных."
	var active_id: String = str(snapshot.get("active_combatant_id", ""))
	var combatants: Dictionary = snapshot.get("combatants", {}) as Dictionary
	var active_name: String = str((combatants.get(active_id, {}) as Dictionary).get("name", "…"))
	return "Ходит %s — дождитесь своего хода." % active_name


func _local_status_color(snapshot: Dictionary, local: Dictionary) -> Color:
	if str(snapshot.get("status", "")) == Encounter.STATUS_ENDED:
		return COLOR_TEXT
	if not bool(local.get("alive", true)) or not bool(local.get("conscious", true)):
		return COLOR_ERROR
	if bool(local.get("can_act", false)):
		return COLOR_GOOD
	return COLOR_MUTED


func _build_enemy_card(enemy: Dictionary, local: Dictionary, local_can_act: bool, snapshot: Dictionary) -> void:
	var c_id: String = str(enemy.get("id", ""))
	var card: PanelContainer = _make_card(Color(0.15, 0.085, 0.085, 0.92))
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 3)
	card.add_child(column)
	var title: String = str(enemy.get("name", "Противник"))
	if bool(enemy.get("is_leader", false)):
		title = "★ %s (лидер)" % title
	title += " · иниц. %d" % int(enemy.get("initiative", 0))
	if bool(enemy.get("is_active", false)):
		title = "▶ " + title
	var downed: bool = not bool(enemy.get("alive", true)) or not bool(enemy.get("conscious", true)) or bool(enemy.get("fled", false))
	column.add_child(_make_label(title, 14, COLOR_MUTED if downed else COLOR_ENEMY, true))
	var cell: Vector2i = enemy.get("cell", Vector2i.ZERO)
	column.add_child(_make_label(
		"HP %d / %d · ЗЩ %d · клетка (%d, %d)%s" % [
			int(enemy.get("hp", 0)), int(enemy.get("max_hp", 0)), int(enemy.get("armor_class", 11)),
			cell.x, cell.y, _states_suffix(enemy)
		],
		12, COLOR_TEXT, true
	))
	var weapon: Dictionary = enemy.get("weapon", {})
	column.add_child(_make_label(
		"Оружие: %s (d%d, %s)" % [
			str(weapon.get("name", "—")), int(weapon.get("damage_sides", 0)),
			"дальний бой, %d кл." % int(weapon.get("range_cells", 1)) if str(weapon.get("attack_mode", "melee")) == "ranged" else "ближний бой"
		],
		11, COLOR_MUTED, true
	))
	if not local_can_act:
		return
	var buttons: HBoxContainer = HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 6)
	column.add_child(buttons)
	var enemy_ok: bool = bool(enemy.get("alive", true)) and bool(enemy.get("conscious", true)) and not bool(enemy.get("fled", false))
	var action_free: bool = not bool(local.get("action_used", false))
	var free_stunt: bool = bool((local.get("arbiter", {}) as Dictionary).get("free_stunt", false))
	# Режим B Мастера: после атаки в этом ходу доступен только трюк.
	var attack_button: Button = _make_button("Атака", Callable(), not (enemy_ok and action_free and not free_stunt and _can_attack(local, enemy)))
	attack_button.pressed.connect(_on_attack_pressed.bind(c_id))
	buttons.add_child(attack_button)
	var adjacent: bool = enemy_ok and action_free and CombatGrid.distance(local.get("cell", Vector2i.ZERO), enemy.get("cell", Vector2i.ZERO)) == 1
	var prone_button: Button = _make_button("Сбить с ног", Callable(), not (adjacent and not bool(enemy.get("prone", false))))
	prone_button.pressed.connect(_on_stunt_pressed.bind(STUNT_PRONE, c_id))
	buttons.add_child(prone_button)
	var weapon_view: Dictionary = enemy.get("weapon", {})
	var disarm_button: Button = _make_button("Обезоружить", Callable(), not (adjacent and not bool(enemy.get("disarmed", false)) and bool(weapon_view.get("armed", false))))
	disarm_button.pressed.connect(_on_stunt_pressed.bind(STUNT_DISARM, c_id))
	buttons.add_child(disarm_button)
	var push_button: Button = _make_button("Толкнуть", Callable(), not adjacent)
	push_button.pressed.connect(_on_stunt_pressed.bind(STUNT_PUSH, c_id))
	buttons.add_child(push_button)
	var spell: Dictionary = local.get("spell", {})
	if not spell.is_empty() and bool(spell.get("in_hands", false)) and not bool(spell.get("used", false)):
		var spell_id: String = str(spell.get("spell_id", ""))
		if spell_id == Encounter.SPELL_SLEEP:
			var can_sleep: bool = enemy_ok and action_free and not free_stunt and not bool(enemy.get("asleep", false)) and CombatGrid.distance(local.get("cell", Vector2i.ZERO), enemy.get("cell", Vector2i.ZERO)) <= 8
			var sleep_button: Button = _make_button(_spell_short_name(spell_id), Callable(), not can_sleep)
			sleep_button.pressed.connect(_on_cast_pressed.bind(int(spell.get("uid", 0)), c_id))
			buttons.add_child(sleep_button)


func _build_hero_card(hero: Dictionary, is_local: bool, local: Dictionary, local_can_act: bool) -> void:
	var card: PanelContainer = _make_card(Color(0.085, 0.11, 0.15, 0.92))
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override("separation", 3)
	card.add_child(column)
	var title: String = str(hero.get("name", "Герой"))
	if is_local:
		title += " (вы)"
	title += " · иниц. %d" % int(hero.get("initiative", 0))
	if bool(hero.get("is_active", false)):
		title = "▶ " + title
	var downed: bool = not bool(hero.get("alive", true)) or not bool(hero.get("conscious", true))
	column.add_child(_make_label(title, 14, COLOR_MUTED if downed else (COLOR_GOOD if is_local else COLOR_TEXT), true))
	var cell: Vector2i = hero.get("cell", Vector2i.ZERO)
	var finish_text: String = ""
	if str(hero.get("team", "")) == Combatant.TEAM_HEROES and bool(hero.get("finished", false)) and bool(hero.get("conscious", true)) and bool(hero.get("alive", true)):
		finish_text = " · ход завершён"
	column.add_child(_make_label(
		"HP %d / %d · ЗЩ %d · клетка (%d, %d)%s%s" % [
			int(hero.get("hp", 0)), int(hero.get("max_hp", 0)), int(hero.get("armor_class", 11)),
			cell.x, cell.y, _states_suffix(hero), finish_text
		],
		12, COLOR_TEXT, true
	))
	var weapon: Dictionary = hero.get("weapon", {})
	column.add_child(_make_label(
		"В руках: %s (d%d, %s)" % [
			str(weapon.get("name", "—")), int(weapon.get("damage_sides", 0)),
			"дальний бой, %d кл." % int(weapon.get("range_cells", 1)) if str(weapon.get("attack_mode", "melee")) == "ranged" else "ближний бой"
		],
		11, COLOR_MUTED, true
	))
	if not local_can_act or not _spell_ready(local):
		return
	var spell: Dictionary = local.get("spell", {})
	var spell_id: String = str(spell.get("spell_id", ""))
	if spell_id != Encounter.SPELL_WARD and spell_id != Encounter.SPELL_HASTE:
		return
	var hero_ok: bool = bool(hero.get("alive", true)) and bool(hero.get("conscious", true)) and not bool(hero.get("fled", false))
	var action_free: bool = not bool(local.get("action_used", false)) and not bool((local.get("arbiter", {}) as Dictionary).get("free_stunt", false))
	var in_range: bool = CombatGrid.distance(local.get("cell", Vector2i.ZERO), hero.get("cell", Vector2i.ZERO)) <= 8
	var already: bool = (spell_id == Encounter.SPELL_WARD and int(hero.get("ward_bonus", 0)) > 0) or (spell_id == Encounter.SPELL_HASTE and bool(hero.get("hasted", false)))
	var cast_button: Button = _make_button(_spell_short_name(spell_id), Callable(), not (hero_ok and action_free and in_range and not already))
	cast_button.pressed.connect(_on_cast_pressed.bind(int(spell.get("uid", 0)), str(hero.get("id", ""))))
	column.add_child(cast_button)


## --- Проверки доступности (только для отображения; окончательно решает сервер) ---

func _can_attack(local: Dictionary, enemy: Dictionary) -> bool:
	var weapon: Dictionary = local.get("weapon", {})
	var reach: int = 1
	if str(weapon.get("attack_mode", "melee")) == "ranged":
		reach = int(weapon.get("range_cells", 1))
		if _is_engaged(local):
			return false
	return CombatGrid.distance(local.get("cell", Vector2i.ZERO), enemy.get("cell", Vector2i.ZERO)) <= reach


func _is_engaged(local: Dictionary) -> bool:
	var combatants: Dictionary = NetSession.latest_encounter.get("combatants", {})
	var local_cell: Vector2i = local.get("cell", Vector2i.ZERO)
	var local_team: String = str(local.get("team", ""))
	for c_variant: Variant in combatants.values():
		var other: Dictionary = c_variant as Dictionary
		if str(other.get("team", "")) == local_team:
			continue
		if not bool(other.get("alive", true)) or not bool(other.get("conscious", true)) or bool(other.get("fled", false)):
			continue
		if CombatGrid.distance(local_cell, other.get("cell", Vector2i.ZERO)) == 1:
			return true
	return false


func _spell_ready(local: Dictionary) -> bool:
	var spell: Dictionary = local.get("spell", {})
	return not spell.is_empty() and bool(spell.get("in_hands", false)) and not bool(spell.get("used", false))


func _spell_in_backpack(local: Dictionary) -> bool:
	var spell: Dictionary = local.get("spell", {})
	return not spell.is_empty() and not bool(spell.get("in_hands", false)) and not bool(spell.get("used", false))


func _spell_name(local: Dictionary) -> String:
	return str((local.get("spell", {}) as Dictionary).get("name", ""))


func _spell_short_name(spell_id: String) -> String:
	var data: Dictionary = Encounter.SPELLS.get(spell_id, {}) as Dictionary
	return str(data.get("name", spell_id))


## --- Обработчики кнопок ---

func _on_attack_pressed(target_id: String) -> void:
	NetSession.combat_attack(target_id)


func _on_stunt_pressed(stunt: String, target_id: String) -> void:
	NetSession.combat_stunt(stunt, target_id)


func _on_cast_pressed(spell_uid: int, target_id: String) -> void:
	NetSession.combat_cast(spell_uid, target_id)


func _on_second_move_pressed() -> void:
	NetSession.combat_second_move()


func _on_end_turn_pressed() -> void:
	NetSession.combat_end_turn()


## --- Вспомогательные элементы и форматирование ---

func _make_label(text: String, font_size: int = 14, color: Color = COLOR_TEXT, wrap: bool = false) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _add_label(text: String, font_size: int = 14, color: Color = COLOR_TEXT) -> Label:
	var label: Label = _make_label(text, font_size, color, false)
	_content.add_child(label)
	return label


func _add_wrapped(text: String, color: Color = COLOR_TEXT, font_size: int = 13) -> Label:
	var label: Label = _make_label(text, font_size, color, true)
	_content.add_child(label)
	return label


func _add_section(text: String) -> void:
	var spacer: Control = Control.new()
	spacer.custom_minimum_size = Vector2(0.0, 4.0)
	_content.add_child(spacer)
	_content.add_child(_make_label(text, 15, COLOR_TITLE))


func _make_button(text: String, callback: Callable, disabled: bool) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.disabled = disabled
	button.add_theme_font_size_override("font_size", 12)
	button.custom_minimum_size = Vector2(0.0, 28.0)
	if callback.is_valid():
		button.pressed.connect(callback)
	return button


func _make_card(bg_color: Color) -> PanelContainer:
	var card: PanelContainer = PanelContainer.new()
	var card_style: StyleBoxFlat = StyleBoxFlat.new()
	card_style.bg_color = bg_color
	card_style.corner_radius_top_left = 6
	card_style.corner_radius_top_right = 6
	card_style.corner_radius_bottom_left = 6
	card_style.corner_radius_bottom_right = 6
	card_style.content_margin_left = 10
	card_style.content_margin_top = 7
	card_style.content_margin_right = 10
	card_style.content_margin_bottom = 7
	card.add_theme_stylebox_override("panel", card_style)
	_content.add_child(card)
	return card


func _states_suffix(c: Dictionary) -> String:
	var states: Array[String] = []
	if bool(c.get("fled", false)):
		states.append("сбежал")
	if not bool(c.get("alive", true)):
		states.append("мёртв")
	elif not bool(c.get("conscious", true)):
		states.append("без сознания")
	if bool(c.get("asleep", false)):
		states.append("спит")
	if bool(c.get("prone", false)):
		states.append("сбит с ног")
	if bool(c.get("disarmed", false)):
		states.append("обезоружен")
	if bool(c.get("hasted", false)):
		states.append("ускорен")
	if int(c.get("ward_bonus", 0)) > 0:
		states.append("оберег +%d" % int(c.get("ward_bonus", 0)))
	var arbiter: Dictionary = c.get("arbiter", {}) as Dictionary
	var arbiter_mode: String = str(arbiter.get("mode", ""))
	if arbiter_mode == KnaveRules.MODE_ADVANTAGE:
		states.append("преимущество (Мастер)")
	elif arbiter_mode == KnaveRules.MODE_DISADVANTAGE:
		states.append("помеха (Мастер)")
	if bool(arbiter.get("combo", false)):
		states.append("режим B: атака + трюк")
	if bool(arbiter.get("free_stunt", false)):
		states.append("режим B: доступен трюк")
	if states.is_empty():
		return ""
	return " · " + ", ".join(states)


func _outcome_label(outcome: String) -> String:
	match outcome:
		Encounter.OUTCOME_VICTORY:
			return "победа героев"
		Encounter.OUTCOME_DEFEAT:
			return "поражение героев"
		Encounter.OUTCOME_RETREAT:
			return "герои отступили"
		Encounter.OUTCOME_STALEMATE:
			return "без победителя"
		_:
			return "—"


func _log_color(kind: String) -> Color:
	match kind:
		"attack_hit", "attack_crit", "stunt_success", "spell", "find", "outcome", "join", "leave":
			return COLOR_TEXT
		"attack_miss", "stunt_fail", "spell_resist", "skip", "timeout", "turn_end", "initiative":
			return COLOR_MUTED
		"death", "unconscious", "fled", "morale":
			return COLOR_WARN
		"start":
			return COLOR_TITLE
		_:
			return COLOR_TEXT
