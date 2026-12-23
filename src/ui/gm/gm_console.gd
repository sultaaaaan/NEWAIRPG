class_name GmConsole
extends Control
## Консоль Мастера (M1.5, GM-консоль v0) — отдельный UI-слой только для роли gm.
## Три вкладки:
##  - «Мир»: список сущностей (герои, противники в бою, NPC, объекты), инспектор, вселение/освобождение NPC,
##    удаление сущностей, спавн объектов и NPC в клетке в центре камеры;
##  - «Арбитр»: журнал бросков, преимущество/помеха (режимы A/B), проверки/спасброски с DC,
##    трюк Мастера (спасбросок → состояние), проверка морали, реакция NPC 2d6;
##  - «Симуляция»: пауза, статус вселения, сообщение игрокам, журнал действий Мастера.
## Панель только отображает снапшоты NetSession (latest_world_info/latest_gm/latest_encounter/ростер)
## и отправляет команды через NetSession.gm_command; все правила и проверки прав — на сервере.

const COLOR_TITLE: Color = Color(0.96, 0.8, 0.48, 1.0)
const COLOR_TEXT: Color = Color(0.88, 0.92, 0.97, 1.0)
const COLOR_MUTED: Color = Color(0.62, 0.69, 0.8, 1.0)
const COLOR_GOOD: Color = Color(0.62, 0.85, 0.66, 1.0)
const COLOR_WARN: Color = Color(0.96, 0.77, 0.45, 1.0)
const COLOR_ERROR: Color = Color(0.96, 0.57, 0.5, 1.0)

const PANEL_OFFSET_LEFT: float = 20.0
const PANEL_OFFSET_TOP: float = 104.0
const PANEL_OFFSET_RIGHT: float = 620.0
const PANEL_OFFSET_BOTTOM: float = -14.0
const JOURNAL_VISIBLE: int = 40
const GM_LOG_VISIBLE: int = 20

const ABILITY_KEYS: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
const CHECK_MODES: Array[String] = ["normal", "advantage", "disadvantage"]
const CHECK_MODE_LABELS: Dictionary = {"normal": "обычный", "advantage": "преимущество", "disadvantage": "помеха"}
const STUNT_STATES: Array[String] = ["none", "prone", "disarm", "asleep"]
const STUNT_STATE_LABELS: Dictionary = {
	"none": "без состояния",
	"prone": "сбит с ног",
	"disarm": "обезоружен",
	"asleep": "спит",
}
## M1.7+: слоты полного сохранения/загрузки, доступные в GM-консоли.
const SAVE_SLOTS: Array[String] = ["quick", "slot_1", "slot_2", "slot_3", "autosave"]

## Ссылка на WorldScene (для клетки спавна в центре камеры); задаётся WorldScene при создании.
var world: Node = null

var _panel: PanelContainer = null
var _title_label: Label = null
var _status_label: Label = null
var _tabs: TabContainer = null

# Вкладка «Мир»
var _entity_list: VBoxContainer = null
var _inspector_label: Label = null
var _possess_button: Button = null
var _remove_button: Button = null
var _prop_option: OptionButton = null
var _npc_option: OptionButton = null

# Вкладка «Арбитр»
var _journal_box: VBoxContainer = null
var _arb_target_option: OptionButton = null
var _arb_buttons: Array[Button] = []
var _check_target_option: OptionButton = null
var _check_ability_option: OptionButton = null
var _check_dc_spin: SpinBox = null
var _check_mode_option: OptionButton = null
var _check_button: Button = null
var _stunt_target_option: OptionButton = null
var _stunt_ability_option: OptionButton = null
var _stunt_dc_spin: SpinBox = null
var _stunt_state_option: OptionButton = null
var _stunt_label_edit: LineEdit = null
var _stunt_button: Button = null
var _morale_target_option: OptionButton = null
var _morale_button: Button = null
var _reaction_button: Button = null
var _arbiter_result_label: Label = null

# Вкладка «Симуляция»
var _sim_status_label: Label = null
var _pause_check: CheckButton = null
var _autosave_check: CheckButton = null
var _save_slot_option: OptionButton = null
var _possession_label: Label = null
var _release_button: Button = null
var _message_edit: LineEdit = null
var _send_button: Button = null
var _gm_log_box: VBoxContainer = null

var _selected_id: String = ""
var _option_keys: Dictionary = {}  # OptionButton -> строка ключей текущих пунктов
var _refresh_scheduled: bool = false
var _dirty: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_shell()
	for signal_ref: Signal in [
		NetSession.world_info_changed, NetSession.gm_changed,
		NetSession.encounter_changed, NetSession.hero_roster_changed,
	]:
		if not signal_ref.is_connected(_on_external_change):
			signal_ref.connect(_on_external_change)
	_refresh_all()


func toggle_panel() -> void:
	visible = not visible
	if visible:
		_schedule_refresh()


func _on_external_change(_arg: Variant = null) -> void:
	_schedule_refresh()


func _schedule_refresh() -> void:
	_dirty = true
	if not visible or _refresh_scheduled:
		return
	_refresh_scheduled = true
	call_deferred("_flush_refresh")


func _flush_refresh() -> void:
	_refresh_scheduled = false
	if _dirty:
		_refresh_all()


## --- Каркас ---

func _build_shell() -> void:
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.anchor_left = 0.0
	_panel.anchor_top = 0.0
	_panel.anchor_right = 0.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = PANEL_OFFSET_LEFT
	_panel.offset_top = PANEL_OFFSET_TOP
	_panel.offset_right = PANEL_OFFSET_RIGHT
	_panel.offset_bottom = PANEL_OFFSET_BOTTOM
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.085, 0.07, 0.05, 0.95)
	style.border_color = Color(0.5, 0.4, 0.25, 1.0)
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 10
	style.corner_radius_top_right = 10
	style.corner_radius_bottom_left = 10
	style.corner_radius_bottom_right = 10
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var margin: MarginContainer = MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_bottom", 10)
	_panel.add_child(margin)

	var layout: VBoxContainer = VBoxContainer.new()
	layout.add_theme_constant_override("separation", 6)
	margin.add_child(layout)

	var header: HBoxContainer = HBoxContainer.new()
	layout.add_child(header)
	_title_label = _make_label("Консоль Мастера", 19, COLOR_TITLE)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title_label)
	var hide_button: Button = _make_button("Скрыть [G]", Callable())
	hide_button.pressed.connect(func() -> void: visible = false)
	header.add_child(hide_button)

	_status_label = _make_label("", 12, COLOR_MUTED, true)
	layout.add_child(_status_label)

	_tabs = TabContainer.new()
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(_tabs)

	_tabs.add_child(_build_world_tab())
	_tabs.add_child(_build_arbiter_tab())
	_tabs.add_child(_build_simulation_tab())


func _make_tab(name_text: String) -> Array:
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.name = name_text
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var root_margin: MarginContainer = MarginContainer.new()
	root_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		root_margin.add_theme_constant_override("margin_%s" % side, 8)
	scroll.add_child(root_margin)
	var column: VBoxContainer = VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 5)
	root_margin.add_child(column)
	return [scroll, column]


func _build_world_tab() -> Control:
	var parts: Array = _make_tab("Мир")
	var column: VBoxContainer = parts[1] as VBoxContainer
	column.add_child(_make_label("Сущности мира — нажмите, чтобы выбрать:", 13, COLOR_TITLE))
	var list_scroll: ScrollContainer = ScrollContainer.new()
	list_scroll.custom_minimum_size = Vector2(0.0, 150.0)
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(list_scroll)
	_entity_list = VBoxContainer.new()
	_entity_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entity_list.add_theme_constant_override("separation", 2)
	list_scroll.add_child(_entity_list)

	_inspector_label = _make_label("", 12, COLOR_TEXT, true)
	_inspector_label.custom_minimum_size = Vector2(0.0, 120.0)
	column.add_child(_inspector_label)

	var inspect_row: HBoxContainer = HBoxContainer.new()
	inspect_row.add_theme_constant_override("separation", 8)
	column.add_child(inspect_row)
	_possess_button = _make_button("Вселиться в NPC", _on_possess_pressed)
	inspect_row.add_child(_possess_button)
	_remove_button = _make_button("Удалить сущность", _on_remove_pressed)
	inspect_row.add_child(_remove_button)

	column.add_child(HSeparator.new())
	column.add_child(_make_label("Создать объект (в клетке в центре камеры):", 13, COLOR_TITLE))
	var prop_row: HBoxContainer = HBoxContainer.new()
	prop_row.add_theme_constant_override("separation", 8)
	column.add_child(prop_row)
	_prop_option = _make_option()
	_prop_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for prop_data: PropData in ContentDB.get_all_props():
		_add_option_item(_prop_option, "%s (%s)" % [prop_data.display_name, prop_data.id], prop_data.id)
	prop_row.add_child(_prop_option)
	var spawn_prop_button: Button = _make_button("Заспавнить объект", _on_spawn_prop_pressed)
	prop_row.add_child(spawn_prop_button)

	column.add_child(_make_label("Создать NPC (в клетке в центре камеры):", 13, COLOR_TITLE))
	var npc_row: HBoxContainer = HBoxContainer.new()
	npc_row.add_theme_constant_override("separation", 8)
	column.add_child(npc_row)
	_npc_option = _make_option()
	_npc_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for npc_data: NpcData in ContentDB.get_all_npcs():
		_add_option_item(_npc_option, "%s (%s)" % [npc_data.display_name, npc_data.id], npc_data.id)
	npc_row.add_child(_npc_option)
	var spawn_npc_button: Button = _make_button("Заспавнить NPC", _on_spawn_npc_pressed)
	npc_row.add_child(spawn_npc_button)

	column.add_child(_make_wrapped("Заспавненные NPC стоят на месте; стартовые NPC с маршрутом патрулируют. Объекты с blocking = true непроходимы в бою.", 11, COLOR_MUTED))
	return parts[0] as Control


func _build_arbiter_tab() -> Control:
	var parts: Array = _make_tab("Арбитр")
	var column: VBoxContainer = parts[1] as VBoxContainer

	column.add_child(_make_label("Журнал бросков (новые сверху):", 13, COLOR_TITLE))
	var journal_scroll: ScrollContainer = ScrollContainer.new()
	journal_scroll.custom_minimum_size = Vector2(0.0, 140.0)
	journal_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	journal_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(journal_scroll)
	_journal_box = VBoxContainer.new()
	_journal_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_journal_box.add_theme_constant_override("separation", 1)
	journal_scroll.add_child(_journal_box)

	column.add_child(HSeparator.new())
	column.add_child(_make_label("Преимущество / помеха (только в активном бою):", 13, COLOR_TITLE))
	_arb_target_option = _make_option()
	_arb_target_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(_arb_target_option)
	var arb_row: HBoxContainer = HBoxContainer.new()
	arb_row.add_theme_constant_override("separation", 6)
	column.add_child(arb_row)
	for spec: Array in [
		["Преимущество (A)", "advantage", "A"],
		["Преимущество (B)", "advantage", "B"],
		["Помеха", "disadvantage", "A"],
		["Снять", "", ""],
	]:
		var button: Button = _make_button(str(spec[0]), Callable())
		if str(spec[1]).is_empty():
			button.pressed.connect(_on_arb_clear_pressed)
		else:
			button.pressed.connect(_on_arb_advantage_pressed.bind(str(spec[1]), str(spec[2])))
		arb_row.add_child(button)
		_arb_buttons.append(button)

	column.add_child(HSeparator.new())
	column.add_child(_make_label("Проверка / спасбросок:", 13, COLOR_TITLE))
	var check_row: HBoxContainer = HBoxContainer.new()
	check_row.add_theme_constant_override("separation", 6)
	column.add_child(check_row)
	_check_target_option = _make_option()
	_check_target_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check_row.add_child(_check_target_option)
	_check_ability_option = _make_option()
	for ability_key: String in ABILITY_KEYS:
		_add_option_item(_check_ability_option, "%s · %s" % [ability_key.to_upper(), KnaveRules.ability_label(ability_key)], ability_key)
	check_row.add_child(_check_ability_option)
	check_row.add_child(_make_label("DC", 12, COLOR_MUTED))
	_check_dc_spin = _make_spin(15)
	check_row.add_child(_check_dc_spin)
	_check_mode_option = _make_option()
	for mode_key: String in CHECK_MODES:
		_add_option_item(_check_mode_option, str(CHECK_MODE_LABELS[mode_key]), mode_key)
	check_row.add_child(_check_mode_option)
	_check_button = _make_button("Бросить", _on_check_pressed)
	check_row.add_child(_check_button)

	column.add_child(_make_label("Трюк Мастера:", 13, COLOR_TITLE))
	var stunt_row: HBoxContainer = HBoxContainer.new()
	stunt_row.add_theme_constant_override("separation", 6)
	column.add_child(stunt_row)
	_stunt_target_option = _make_option()
	_stunt_target_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stunt_row.add_child(_stunt_target_option)
	_stunt_ability_option = _make_option()
	for ability_key: String in ABILITY_KEYS:
		_add_option_item(_stunt_ability_option, "спасбросок %s" % ability_key.to_upper(), ability_key)
	_stunt_ability_option.select(1)
	stunt_row.add_child(_stunt_ability_option)
	stunt_row.add_child(_make_label("DC", 12, COLOR_MUTED))
	_stunt_dc_spin = _make_spin(15)
	stunt_row.add_child(_stunt_dc_spin)
	_stunt_state_option = _make_option()
	for state_key: String in STUNT_STATES:
		_add_option_item(_stunt_state_option, str(STUNT_STATE_LABELS[state_key]), state_key)
	stunt_row.add_child(_stunt_state_option)
	var stunt_row2: HBoxContainer = HBoxContainer.new()
	stunt_row2.add_theme_constant_override("separation", 6)
	column.add_child(stunt_row2)
	_stunt_label_edit = LineEdit.new()
	_stunt_label_edit.placeholder_text = "Название трюка (например, «Сбить с ног»)"
	_stunt_label_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stunt_label_edit.add_theme_font_size_override("font_size", 12)
	stunt_row2.add_child(_stunt_label_edit)
	_stunt_button = _make_button("Назначить трюк", _on_stunt_pressed)
	stunt_row2.add_child(_stunt_button)

	var morale_row: HBoxContainer = HBoxContainer.new()
	morale_row.add_theme_constant_override("separation", 6)
	column.add_child(morale_row)
	morale_row.add_child(_make_label("Мораль:", 12, COLOR_MUTED))
	_morale_target_option = _make_option()
	_morale_target_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	morale_row.add_child(_morale_target_option)
	_morale_button = _make_button("Проверка морали", _on_morale_pressed)
	morale_row.add_child(_morale_button)
	_reaction_button = _make_button("Реакция 2d6", _on_reaction_pressed)
	morale_row.add_child(_reaction_button)

	_arbiter_result_label = _make_label("", 12, COLOR_WARN, true)
	column.add_child(_arbiter_result_label)
	return parts[0] as Control


func _build_simulation_tab() -> Control:
	var parts: Array = _make_tab("Симуляция")
	var column: VBoxContainer = parts[1] as VBoxContainer
	_sim_status_label = _make_label("", 13, COLOR_TEXT, true)
	column.add_child(_sim_status_label)
	_pause_check = CheckButton.new()
	_pause_check.text = "Пауза симуляции"
	_pause_check.add_theme_font_size_override("font_size", 14)
	_pause_check.toggled.connect(_on_pause_toggled)
	column.add_child(_pause_check)
	_possession_label = _make_label("", 12, COLOR_MUTED, true)
	column.add_child(_possession_label)
	_release_button = _make_button("Освободить NPC", _on_release_pressed)
	_release_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	column.add_child(_release_button)

	column.add_child(HSeparator.new())
	column.add_child(_make_label("Сохранение и загрузка среза (M1.7)", 13, COLOR_TITLE))
	var slot_row: HBoxContainer = HBoxContainer.new()
	slot_row.add_theme_constant_override("separation", 6)
	column.add_child(slot_row)
	slot_row.add_child(_make_label("Слот:", 12, COLOR_MUTED))
	_save_slot_option = _make_option()
	_save_slot_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for slot_name: String in SAVE_SLOTS:
		_add_option_item(_save_slot_option, "%s (user://saves/%s.json)" % [slot_name, slot_name], slot_name)
	_save_slot_option.select(0)
	slot_row.add_child(_save_slot_option)
	var save_row: HBoxContainer = HBoxContainer.new()
	save_row.add_theme_constant_override("separation", 6)
	column.add_child(save_row)
	var save_button: Button = _make_button("Сохранить мир", _on_save_world_pressed)
	save_row.add_child(save_button)
	var load_button: Button = _make_button("Загрузить мир", _on_load_world_pressed)
	save_row.add_child(load_button)
	_autosave_check = CheckButton.new()
	_autosave_check.text = "Автосохранение (autosave)"
	_autosave_check.add_theme_font_size_override("font_size", 12)
	_autosave_check.toggled.connect(_on_autosave_toggled)
	column.add_child(_autosave_check)
	column.add_child(_make_wrapped("Слот хранит весь срез: герои и инвентари, ростер, позиции, активный бой и пауза, A-Life-срез (часы, L1/L2-записи NPC, отряды-токены, smart objects) и объекты Мастера. Сохранение и загрузка доступны и во время боя. Автосохранение пишет слот «autosave» раз в 60 с (без паузы Мастера) и после боя. Загрузка применяется к текущим участникам сессии и снимает вселение.", 11, COLOR_MUTED))

	column.add_child(HSeparator.new())
	column.add_child(_make_label("Сообщение игрокам:", 13, COLOR_TITLE))
	var msg_row: HBoxContainer = HBoxContainer.new()
	msg_row.add_theme_constant_override("separation", 6)
	column.add_child(msg_row)
	_message_edit = LineEdit.new()
	_message_edit.placeholder_text = "Текст сообщения…"
	_message_edit.max_length = GmService.MAX_MESSAGE_LENGTH
	_message_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message_edit.add_theme_font_size_override("font_size", 13)
	_message_edit.text_submitted.connect(func(_text: String) -> void: _on_send_pressed())
	msg_row.add_child(_message_edit)
	_send_button = _make_button("Отправить игрокам", _on_send_pressed)
	msg_row.add_child(_send_button)

	column.add_child(HSeparator.new())
	column.add_child(_make_label("Журнал действий Мастера (новые сверху):", 13, COLOR_TITLE))
	var log_scroll: ScrollContainer = ScrollContainer.new()
	log_scroll.custom_minimum_size = Vector2(0.0, 140.0)
	log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(log_scroll)
	_gm_log_box = VBoxContainer.new()
	_gm_log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gm_log_box.add_theme_constant_override("separation", 1)
	log_scroll.add_child(_gm_log_box)
	return parts[0] as Control


## --- Обновление по снапшотам ---

func _refresh_all() -> void:
	_dirty = false
	if _entity_list == null:
		return
	var info: Dictionary = NetSession.latest_world_info
	var gm: Dictionary = NetSession.latest_gm
	var npcs: Dictionary = info.get("npcs", {}) as Dictionary
	var props: Dictionary = info.get("props", {}) as Dictionary
	var alife: Dictionary = info.get("alife", {}) as Dictionary
	var alife_clock: Dictionary = alife.get("clock", {}) as Dictionary
	var alife_counts: Dictionary = alife.get("counts", {}) as Dictionary
	_status_label.text = "Симуляция: %s · %s · L2 NPC: %d · L1 NPC: %d · отрядов L1: %d · объектов: %d · бой: %s" % [
		"ПАУЗА (Мастер)" if bool(info.get("paused", false)) else "идёт",
		str(alife_clock.get("full_text", "—")),
		int(alife_counts.get("l2", npcs.size())), int(alife_counts.get("l1", 0)), int(alife_counts.get("squads", 0)),
		props.size(), _encounter_summary(),
	]
	_refresh_world_tab(info, npcs, props)
	_refresh_arbiter_tab(gm)
	_refresh_sim_tab(info, gm)


func _encounter_summary() -> String:
	var snap: Dictionary = NetSession.latest_encounter
	match str(snap.get("status", "")):
		Encounter.STATUS_ACTIVE:
			var active_id: String = str(snap.get("active_combatant_id", ""))
			var combatants: Dictionary = snap.get("combatants", {}) as Dictionary
			var active_name: String = str((combatants.get(active_id, {}) as Dictionary).get("name", "—"))
			return "раунд %d, ход: %s" % [int(snap.get("round", 0)), active_name]
		Encounter.STATUS_ENDED:
			return "завершён (%s)" % str(snap.get("outcome", ""))
		_:
			return "нет"


func _refresh_world_tab(info: Dictionary, npcs: Dictionary, props: Dictionary) -> void:
	_clear_children(_entity_list)
	var roster_heroes: Dictionary = NetSession.latest_hero_roster.get("heroes", {}) as Dictionary
	for peer_key: Variant in roster_heroes.keys():
		var peer_id: int = int(peer_key)
		var hero: Dictionary = roster_heroes[peer_key] as Dictionary
		_add_entity_row("hero:%d" % peer_id, "Герой · %s (HP %d/%d)" % [str(hero.get("display_name", "")), int(hero.get("hp", 0)), int(hero.get("max_hp", 0))])
	var encounter_snap: Dictionary = NetSession.latest_encounter
	var combatants: Dictionary = encounter_snap.get("combatants", {}) as Dictionary
	for id_variant: Variant in encounter_snap.get("order", []) as Array:
		var c_id: String = str(id_variant)
		var c: Dictionary = combatants.get(c_id, {}) as Dictionary
		if str(c.get("team", "")) != "enemies":
			continue
		_add_entity_row(c_id, "Противник · %s (HP %d/%d)" % [str(c.get("name", "")), int(c.get("hp", 0)), int(c.get("max_hp", 0))])
	for id_variant: Variant in info.get("order", []) as Array:
		var entity_id: String = str(id_variant)
		if npcs.has(entity_id):
			var npc: Dictionary = npcs[entity_id] as Dictionary
			_add_entity_row(entity_id, "NPC · %s%s" % [str(npc.get("name", "")), " · вселён Мастером" if bool(npc.get("possessed", false)) else ""])
		elif props.has(entity_id):
			var prop: Dictionary = props[entity_id] as Dictionary
			var cell: Vector2i = prop.get("cell", Vector2i.ZERO)
			_add_entity_row(entity_id, "Объект · %s · клетка (%d, %d)" % [str(prop.get("name", "")), cell.x, cell.y])
	# M1.6: записи NPC вне пузыря (L1) и отряды-токены L1.
	var alife: Dictionary = info.get("alife", {}) as Dictionary
	var alife_records: Dictionary = alife.get("records", {}) as Dictionary
	for record_id_variant: Variant in alife.get("record_order", []) as Array:
		var record_id: String = str(record_id_variant)
		var record: Dictionary = alife_records.get(record_id, {}) as Dictionary
		if record.is_empty() or str(record.get("lod", "L2")) != "L1":
			continue
		_add_entity_row("alife:%s" % record_id, "NPC L1 · %s · вне пузыря" % str(record.get("name", record_id)))
	var alife_squads: Dictionary = alife.get("squads", {}) as Dictionary
	for squad_id_variant: Variant in alife.get("squad_order", []) as Array:
		var squad_id: String = str(squad_id_variant)
		var token: Dictionary = alife_squads.get(squad_id, {}) as Dictionary
		if token.is_empty():
			continue
		var token_cell: Vector2i = token.get("token_cell", Vector2i.ZERO) as Vector2i
		_add_entity_row("token:%s" % squad_id, "Отряд L1 · %s · клетка (%d, %d)" % [
			str(token.get("name", squad_id)), token_cell.x, token_cell.y
		])
	if _entity_list.get_child_count() == 0:
		_entity_list.add_child(_make_label("Нет данных мира.", 12, COLOR_MUTED))

	_inspector_label.text = _build_inspector_text(info, npcs, props, roster_heroes, combatants)
	var selected_is_npc: bool = npcs.has(_selected_id)
	var possessed: String = str(info.get("possessed", ""))
	if selected_is_npc and possessed == _selected_id:
		_possess_button.text = "Освободить NPC"
		_possess_button.disabled = false
	else:
		_possess_button.text = "Вселиться в NPC"
		_possess_button.disabled = not selected_is_npc
	_remove_button.disabled = not (npcs.has(_selected_id) or props.has(_selected_id) or _selected_id.begins_with("alife:"))


func _add_entity_row(entity_id: String, text: String) -> void:
	var button: Button = _make_button(text, Callable())
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if entity_id == _selected_id:
		button.text = "▶ " + text
		button.add_theme_color_override("font_color", COLOR_TITLE)
	button.pressed.connect(_on_entity_selected.bind(entity_id))
	_entity_list.add_child(button)


func _build_inspector_text(
	info: Dictionary, npcs: Dictionary, props: Dictionary,
	roster_heroes: Dictionary, combatants: Dictionary
) -> String:
	if _selected_id.is_empty():
		return "Инспектор: выберите сущность в списке выше. Здесь появятся её характеристики, клетка, состояние и владелец (ИИ/Мастер)."
	var world_snapshot: Dictionary = NetSession.latest_world_snapshot
	var alife: Dictionary = info.get("alife", {}) as Dictionary
	if _selected_id.begins_with("token:"):
		var squad_id: String = _selected_id.trim_prefix("token:")
		var token: Dictionary = (alife.get("squads", {}) as Dictionary).get(squad_id, {}) as Dictionary
		if token.is_empty():
			return "Отряд %s больше не существует." % squad_id
		var cell: Vector2i = token.get("token_cell", Vector2i.ZERO) as Vector2i
		return "%s — отряд-токен L1 (%s, фракция %s)\nРоль: %s · клетка токена (%d, %d) · шагов по маршруту: %d\nСостав: всего %d, в L1 %d, в L2 %d\n%s" % [
			str(token.get("name", squad_id)), squad_id, str(token.get("faction_id", "")),
			str(token.get("role_label", "")), cell.x, cell.y, int(token.get("steps", 0)),
			(token.get("members_all", []) as Array).size(), (token.get("members_l1", []) as Array).size(),
			(token.get("members_l2", []) as Array).size(),
			"Токен движется по маршруту L1, пока участники вне пузыря L2.",
		]
	if _selected_id.begins_with("alife:"):
		var record_id: String = _selected_id.trim_prefix("alife:")
		var record: Dictionary = (alife.get("records", {}) as Dictionary).get(record_id, {}) as Dictionary
		if record.is_empty():
			return "Запись NPC %s больше не существует." % record_id
		var rec_cell: Vector2i = record.get("cell", Vector2i.ZERO) as Vector2i
		return "%s — NPC в L1 (%s, архетип %s)\nФракция: %s · отряд: %s\nLOD: L1 (снят с арены, ждёт возврата в пузырь L2)\nПозиция записи: клетка (%d, %d) · HP %d/%d · патруль %d\nЗанятие при возврате: по расписанию (%s)" % [
			str(record.get("name", record_id)), record_id, str(record.get("archetype_id", "")),
			str(record.get("faction_id", "")), str(record.get("squad_id", "")) if not str(record.get("squad_id", "")).is_empty() else "—",
			rec_cell.x, rec_cell.y, int(record.get("hp", 0)), int(record.get("max_hp", 0)), int(record.get("patrol_index", 0)),
			str(record.get("activity_label", "")),
		]
	if _selected_id.begins_with("hero:") and roster_heroes.has(int(_selected_id.trim_prefix("hero:"))):
		var peer_id: int = int(_selected_id.trim_prefix("hero:"))
		var hero: Dictionary = roster_heroes[peer_id] as Dictionary
		var lines: Array[String] = []
		lines.append("%s — герой игрока (peer %d)" % [str(hero.get("display_name", "")), peer_id])
		lines.append("HP %d / %d · ЗЩ %d · уровень %d · XP %d" % [int(hero.get("hp", 0)), int(hero.get("max_hp", 0)), int(hero.get("armor_class", 11)), int(hero.get("level", 1)), int(hero.get("xp", 0))])
		lines.append("Слоты %d / %d · свободно рук: %d" % [int(hero.get("slots_used", 0)), int(hero.get("slots_capacity", 0)), int(hero.get("hands_free", 0))])
		var snapshot_heroes: Dictionary = world_snapshot.get("heroes", {}) as Dictionary
		if snapshot_heroes.has(peer_id):
			var pos: Vector3 = (snapshot_heroes[peer_id] as Dictionary).get("p", Vector3.ZERO) as Vector3
			lines.append("Клетка: (%d, %d)" % [GridMetrics.world_to_cell(pos).x, GridMetrics.world_to_cell(pos).y])
		if not bool(hero.get("alive", true)) or int(hero.get("hp", 1)) <= 0:
			lines.append("Состояние: без сознания/погиб — в исследовании не двигается")
		var combatant: Dictionary = combatants.get("hero:%d" % peer_id, {}) as Dictionary
		if not combatant.is_empty():
			lines.append("В бою: %s" % _combatant_brief(combatant))
		return "\n".join(lines)
	if combatants.has(_selected_id) and str((combatants[_selected_id] as Dictionary).get("team", "")) == "enemies":
		var c: Dictionary = combatants[_selected_id] as Dictionary
		return "%s — противник (%s)\n%s\nОружие: %s (d%d)" % [
			str(c.get("name", "")), _selected_id, _combatant_brief(c),
			str((c.get("weapon", {}) as Dictionary).get("name", "—")), int((c.get("weapon", {}) as Dictionary).get("damage_sides", 0)),
		]
	if npcs.has(_selected_id):
		var npc: Dictionary = npcs[_selected_id] as Dictionary
		var lines: Array[String] = []
		lines.append("%s — NPC (%s, архетип %s)" % [str(npc.get("name", "")), _selected_id, str(npc.get("archetype_id", ""))])
		lines.append(str(npc.get("description", "")))
		lines.append("HD %d · HP %d/%d · ЗЩ %d · атака +%d · урон d%d · мораль %d · скорость %.1f м/с" % [
			int(npc.get("hd", 1)), int(npc.get("hp", 0)), int(npc.get("max_hp", 0)), int(npc.get("armor_class", 11)),
			int(npc.get("attack_bonus", 1)), int(npc.get("damage_sides", 6)), int(npc.get("morale", 7)), float(npc.get("move_speed", 3.0)),
		])
		var npc_cell: Vector2i = npc.get("cell", Vector2i.ZERO) as Vector2i
		lines.append("Клетка: (%d, %d)%s" % [npc_cell.x, npc_cell.y, " · создан Мастером" if bool(npc.get("spawned_by_gm", false)) else ""])
		var patrol: Array = npc.get("patrol", []) as Array
		if bool(npc.get("possessed", false)):
			lines.append("Контроллер: Мастер (вселение) — идёт по ручному вводу WASD")
		elif patrol.size() >= 2:
			var cells_text: Array[String] = []
			for cell_variant: Variant in patrol:
				var patrol_cell: Vector2i = cell_variant as Vector2i
				cells_text.append("(%d, %d)" % [patrol_cell.x, patrol_cell.y])
			lines.append("Контроллер: ИИ · патруль: %s" % " → ".join(cells_text))
		else:
			lines.append("Контроллер: ИИ · стоит на месте (патрульного маршрута нет)")
		var record: Dictionary = (alife.get("records", {}) as Dictionary).get(_selected_id, {}) as Dictionary
		lines.append("A-Life: L2 · фракция %s · отряд %s · занятие: %s" % [
			str(npc.get("faction_id", "—")),
			str(npc.get("squad_id", "")) if not str(npc.get("squad_id", "")).is_empty() else "—",
			str(npc.get("activity_label", "—")),
		])
		if not str(npc.get("smart_object_id", "")).is_empty():
			lines.append("Smart object: %s" % str(npc.get("smart_object_id", "")))
		if bool(npc.get("in_combat", false)):
			lines.append("Участвует в активном бою (сторона — по матрице отношений).")
		if not record.is_empty():
			lines.append("Запись A-Life: %s · HP %d/%d" % [str(record.get("lod", "L2")), int(record.get("hp", 0)), int(record.get("max_hp", 0))])
		return "\n".join(lines)
	if props.has(_selected_id):
		var prop: Dictionary = props[_selected_id] as Dictionary
		var size: Vector3 = prop.get("size", Vector3.ZERO) as Vector3
		var prop_cell: Vector2i = prop.get("cell", Vector2i.ZERO) as Vector2i
		return "%s — объект (%s, %s)\n%s\nФорма: %s · размер %.2f × %.2f × %.2f · клетка (%d, %d)\nНепроходим в бою: %s%s" % [
			str(prop.get("name", "")), _selected_id, str(prop.get("prop_id", "")), str(prop.get("description", "")),
			"цилиндр" if str(prop.get("shape", "box")) == "cylinder" else "параллелепипед",
			size.x, size.y, size.z, prop_cell.x, prop_cell.y,
			"да" if bool(prop.get("blocking", true)) else "нет",
			" · создан Мастером" if bool(prop.get("spawned_by_gm", false)) else "",
		]
	return "Инспектор: сущность %s больше не существует." % _selected_id


func _combatant_brief(c: Dictionary) -> String:
	var parts: Array[String] = []
	parts.append("HP %d/%d" % [int(c.get("hp", 0)), int(c.get("max_hp", 0))])
	parts.append("ЗЩ %d" % int(c.get("armor_class", 11)))
	var cell: Vector2i = c.get("cell", Vector2i.ZERO) as Vector2i
	parts.append("клетка (%d, %d)" % [cell.x, cell.y])
	if bool(c.get("fled", false)):
		parts.append("сбежал")
	elif not bool(c.get("alive", true)):
		parts.append("мёртв")
	elif not bool(c.get("conscious", true)):
		parts.append("без сознания")
	if bool(c.get("asleep", false)):
		parts.append("спит")
	if bool(c.get("prone", false)):
		parts.append("сбит с ног")
	if bool(c.get("disarmed", false)):
		parts.append("обезоружен")
	if bool(c.get("hasted", false)):
		parts.append("ускорен")
	var arbiter: Dictionary = c.get("arbiter", {}) as Dictionary
	if not str(arbiter.get("mode", "")).is_empty():
		parts.append("арбитр: %s" % str(arbiter.get("mode", "")))
	if bool(arbiter.get("combo", false)):
		parts.append("режим B (атака+трюк)")
	if bool(arbiter.get("free_stunt", false)):
		parts.append("режим B (доступен трюк)")
	return ", ".join(parts)


func _refresh_arbiter_tab(gm: Dictionary) -> void:
	# Журнал бросков (новые сверху).
	_clear_children(_journal_box)
	var journal: Array = gm.get("journal", []) as Array
	if journal.is_empty():
		_journal_box.add_child(_make_label("Журнал пуст.", 11, COLOR_MUTED))
	else:
		var start: int = maxi(0, journal.size() - JOURNAL_VISIBLE)
		for index: int in range(journal.size() - 1, start - 1, -1):
			var roll: Dictionary = journal[index] as Dictionary
			var kind: String = str(roll.get("kind", ""))
			var head: String = "#%d %s · %s · %s" % [int(roll.get("roll_id", 0)), kind, str(roll.get("actor", "")), str(roll.get("label", ""))]
			_journal_box.add_child(_make_label(head, 11, COLOR_MUTED, true))
			_journal_box.add_child(_make_label("    " + Encounter.format_roll(roll), 11, _roll_color(kind), true))

	# Цели арбитража: участники активного боя; проверки доступны и героям вне боя.
	var arb_items: Array = []
	var check_items: Array = []
	var stunt_items: Array = []
	var morale_items: Array = []
	var encounter_snap: Dictionary = NetSession.latest_encounter
	var active: bool = str(encounter_snap.get("status", "")) == Encounter.STATUS_ACTIVE
	var combatants: Dictionary = encounter_snap.get("combatants", {}) as Dictionary
	var seen_check_ids: Array[String] = []
	if active:
		for id_variant: Variant in encounter_snap.get("order", []) as Array:
			var c_id: String = str(id_variant)
			var c: Dictionary = combatants.get(c_id, {}) as Dictionary
			if not bool(c.get("alive", true)) or bool(c.get("fled", false)):
				continue
			var label: String = "%s [%s]" % [str(c.get("name", "")), c_id]
			var item: Dictionary = {"text": label, "meta": c_id}
			if bool(c.get("conscious", true)):
				arb_items.append(item)
				stunt_items.append(item)
				check_items.append(item)
				seen_check_ids.append(c_id)
			if str(c.get("team", "")) == "enemies":
				morale_items.append(item)
	var roster_heroes: Dictionary = NetSession.latest_hero_roster.get("heroes", {}) as Dictionary
	for peer_key: Variant in roster_heroes.keys():
		var hero_id: String = "hero:%d" % int(peer_key)
		if seen_check_ids.has(hero_id):
			continue
		var hero: Dictionary = roster_heroes[peer_key] as Dictionary
		check_items.append({"text": "%s [%s]" % [str(hero.get("display_name", "")), hero_id], "meta": hero_id})
	_refresh_option(_arb_target_option, arb_items)
	_refresh_option(_check_target_option, check_items)
	_refresh_option(_stunt_target_option, stunt_items)
	_refresh_option(_morale_target_option, morale_items)
	for button: Button in _arb_buttons:
		button.disabled = arb_items.is_empty()
	_check_button.disabled = check_items.is_empty()
	_stunt_button.disabled = stunt_items.is_empty()
	_morale_button.disabled = morale_items.is_empty()
	_reaction_button.disabled = false

	var result_text: String = str(gm.get("last_result", ""))
	var reaction: Dictionary = gm.get("reaction", {}) as Dictionary
	if not reaction.is_empty() and not result_text.contains("Реакция NPC"):
		var reaction_line: String = "Реакция NPC: %s" % str(reaction.get("text", ""))
		result_text = reaction_line if result_text.is_empty() else "%s\n%s" % [reaction_line, result_text]
	if result_text.is_empty():
		result_text = "Итог арбитража появится здесь (проверка, трюк, реакция, мораль)."
	_arbiter_result_label.text = result_text


func _roll_color(kind: String) -> Color:
	match kind:
		"gm_check", "gm_stunt_save":
			return COLOR_WARN
		"reaction":
			return COLOR_GOOD
		"initiative", "attack", "damage", "stunt", "morale", "spell_save":
			return COLOR_TEXT
		_:
			return COLOR_MUTED


func _refresh_sim_tab(info: Dictionary, gm: Dictionary) -> void:
	var paused: bool = bool(info.get("paused", false))
	if _pause_check.button_pressed != paused:
		_pause_check.set_pressed_no_signal(paused)
	var autosave_on: bool = bool(gm.get("autosave_enabled", true))
	if _autosave_check.button_pressed != autosave_on:
		_autosave_check.set_pressed_no_signal(autosave_on)
	var encounter_snap: Dictionary = NetSession.latest_encounter
	var alife: Dictionary = info.get("alife", {}) as Dictionary
	var alife_clock: Dictionary = alife.get("clock", {}) as Dictionary
	var alife_counts: Dictionary = alife.get("counts", {}) as Dictionary
	var alife_scheduler: Dictionary = alife.get("scheduler", {}) as Dictionary
	var alife_budgets: Dictionary = alife_scheduler.get("budgets", {}) as Dictionary
	_sim_status_label.text = "Симуляция мира: %s.\nA-Life: %s · регион %s · NPC L2 %d / L1 %d · отрядов L1 %d · занято smart objects %d/%d.\nБюджет тика: L2-акторов %d, L1-токенов %d, переходов %d, планов пути %d · шагов L2 %d, L1 %d, переходов %d.\nБой: %s.\nПауза Мастера замораживает часы, героев, патрули и таймер боя; ручное ведение вселённого NPC работает и на паузе." % [
		"ПАУЗА (Мастер)" if paused else "идёт", str(alife_clock.get("full_text", "—")), str(alife.get("region_name", "—")),
		int(alife_counts.get("l2", 0)), int(alife_counts.get("l1", 0)), int(alife_counts.get("squads", 0)),
		int(alife_counts.get("claimed_objects", 0)), int(alife_counts.get("objects", 0)),
		int(alife_budgets.get("l2_actors", 0)), int(alife_budgets.get("l1_tokens", 0)),
		int(alife_budgets.get("transitions", 0)), int(alife_budgets.get("path_plans", 0)),
		int(alife_scheduler.get("l2_actor_steps_total", 0)), int(alife_scheduler.get("l1_token_steps_total", 0)),
		int(alife_scheduler.get("transitions", 0)), _encounter_summary(),
	]
	var possessed: String = str(info.get("possessed", ""))
	var npcs: Dictionary = info.get("npcs", {}) as Dictionary
	if possessed.is_empty():
		_possession_label.text = "Вселение: нет. Выберите NPC во вкладке «Мир» и нажмите «Вселиться в NPC»."
	else:
		var npc_name: String = str((npcs.get(possessed, {}) as Dictionary).get("name", possessed))
		_possession_label.text = "Вселение: %s (%s). WASD — вести NPC (камера следует за ним); G — скрыть/показать консоль; освободить — кнопкой ниже или во вкладке «Мир»." % [npc_name, possessed]
	_release_button.disabled = possessed.is_empty()
	_clear_children(_gm_log_box)
	var gm_log: Array = gm.get("gm_log", []) as Array
	if gm_log.is_empty():
		_gm_log_box.add_child(_make_label("Действий Мастера пока не было.", 11, COLOR_MUTED))
		return
	var start: int = maxi(0, gm_log.size() - GM_LOG_VISIBLE)
	for index: int in range(gm_log.size() - 1, start - 1, -1):
		var entry: Dictionary = gm_log[index] as Dictionary
		_gm_log_box.add_child(_make_label("• %s" % str(entry.get("text", "")), 11, COLOR_TEXT, true))


## Обновить OptionButton списком {text, meta}, сохранив выбор, если он ещё доступен.
func _refresh_option(option: OptionButton, items: Array) -> void:
	var key_parts: Array[String] = []
	for item_variant: Variant in items:
		key_parts.append(str((item_variant as Dictionary).get("meta", "")))
	var key: String = "|".join(key_parts)
	var current_meta: String = _selected_meta(option)
	if str(_option_keys.get(option, "")) == key and not items.is_empty():
		return
	_option_keys[option] = key
	option.clear()
	for item_variant: Variant in items:
		var item: Dictionary = item_variant as Dictionary
		_add_option_item(option, str(item.get("text", "")), str(item.get("meta", "")))
	option.disabled = items.is_empty()
	if items.is_empty():
		option.add_item("— нет целей —", 0)
		option.set_item_metadata(0, "")
		option.select(0)
		return
	var target_index: int = 0
	if not current_meta.is_empty():
		for index: int in range(option.item_count):
			if str(option.get_item_metadata(index)) == current_meta:
				target_index = index
				break
	option.select(target_index)


## --- Обработчики UI ---

func _on_entity_selected(entity_id: String) -> void:
	_selected_id = entity_id
	_schedule_refresh()


func _on_possess_pressed() -> void:
	if _selected_id.is_empty():
		return
	if str(NetSession.latest_world_info.get("possessed", "")) == _selected_id:
		NetSession.gm_command("release", {})
	elif _selected_id.begins_with("npc:"):
		NetSession.gm_command("possess", {"npc_id": _selected_id})


func _on_remove_pressed() -> void:
	if _selected_id.is_empty() or _selected_id.begins_with("token:") or _selected_id.begins_with("hero:"):
		return
	var target_id: String = _selected_id.trim_prefix("alife:") if _selected_id.begins_with("alife:") else _selected_id
	NetSession.gm_command("remove_entity", {"id": target_id})
	_selected_id = ""
	_schedule_refresh()


func _selected_save_slot() -> String:
	var slot: String = _selected_meta(_save_slot_option)
	return slot if not slot.is_empty() else "quick"


func _on_save_world_pressed() -> void:
	NetSession.gm_command("save_world", {"slot": _selected_save_slot()})


func _on_load_world_pressed() -> void:
	NetSession.gm_command("load_world", {"slot": _selected_save_slot()})


func _on_autosave_toggled(pressed: bool) -> void:
	if not NetSession.is_in_session():
		return
	NetSession.gm_command("set_autosave", {"enabled": pressed})


func _on_spawn_prop_pressed() -> void:
	var prop_id: String = _selected_meta(_prop_option)
	if prop_id.is_empty():
		return
	NetSession.gm_command("spawn_prop", {"prop_id": prop_id, "cell": _spawn_cell()})


func _on_spawn_npc_pressed() -> void:
	var archetype_id: String = _selected_meta(_npc_option)
	if archetype_id.is_empty():
		return
	NetSession.gm_command("spawn_npc", {"archetype_id": archetype_id, "cell": _spawn_cell()})


func _spawn_cell() -> Vector2i:
	if world != null and is_instance_valid(world) and world.has_method("spawn_cell_from_camera"):
		var cell: Variant = world.call("spawn_cell_from_camera")
		if cell is Vector2i:
			return cell as Vector2i
	return Vector2i.ZERO


func _on_arb_advantage_pressed(kind: String, mode: String) -> void:
	var target: String = _selected_meta(_arb_target_option)
	if target.is_empty():
		return
	NetSession.gm_command("arbiter_advantage", {"target": target, "kind": kind, "mode": mode})


func _on_arb_clear_pressed() -> void:
	var target: String = _selected_meta(_arb_target_option)
	if target.is_empty():
		return
	NetSession.gm_command("arbiter_clear", {"target": target})


func _on_check_pressed() -> void:
	var target: String = _selected_meta(_check_target_option)
	if target.is_empty():
		return
	NetSession.gm_command("arbiter_check", {
		"target": target,
		"ability": _selected_meta(_check_ability_option),
		"dc": int(_check_dc_spin.value),
		"mode": _selected_meta(_check_mode_option),
	})


func _on_stunt_pressed() -> void:
	var target: String = _selected_meta(_stunt_target_option)
	if target.is_empty():
		return
	var label: String = _stunt_label_edit.text.strip_edges()
	if label.is_empty():
		label = "Трюк Мастера"
	NetSession.gm_command("arbiter_stunt", {
		"target": target,
		"ability": _selected_meta(_stunt_ability_option),
		"dc": int(_stunt_dc_spin.value),
		"state": _selected_meta(_stunt_state_option),
		"label": label,
	})


func _on_morale_pressed() -> void:
	var target: String = _selected_meta(_morale_target_option)
	if target.is_empty():
		return
	NetSession.gm_command("arbiter_morale", {"target": target})


func _on_reaction_pressed() -> void:
	NetSession.gm_command("arbiter_reaction", {})


func _on_pause_toggled(pressed: bool) -> void:
	if not NetSession.is_in_session():
		return
	NetSession.gm_command("pause", {"paused": pressed})


func _on_release_pressed() -> void:
	NetSession.gm_command("release", {})


func _on_send_pressed() -> void:
	if _message_edit == null:
		return
	var text: String = _message_edit.text.strip_edges()
	if text.is_empty():
		return
	NetSession.gm_command("message", {"text": text})
	_message_edit.text = ""


## --- Вспомогательные элементы ---

func _make_label(text: String, font_size: int = 13, color: Color = COLOR_TEXT, wrap: bool = false) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _make_wrapped(text: String, font_size: int = 12, color: Color = COLOR_MUTED) -> Label:
	return _make_label(text, font_size, color, true)


func _make_button(text: String, callback: Callable) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.add_theme_font_size_override("font_size", 12)
	button.custom_minimum_size = Vector2(0.0, 28.0)
	if callback.is_valid():
		button.pressed.connect(callback)
	return button


func _make_option() -> OptionButton:
	var option: OptionButton = OptionButton.new()
	option.add_theme_font_size_override("font_size", 12)
	option.custom_minimum_size = Vector2(0.0, 28.0)
	return option


func _make_spin(value: int) -> SpinBox:
	var spin: SpinBox = SpinBox.new()
	spin.min_value = GmService.MIN_CHECK_DC
	spin.max_value = GmService.MAX_CHECK_DC
	spin.step = 1
	spin.value = value
	spin.add_theme_font_size_override("font_size", 12)
	return spin


func _add_option_item(option: OptionButton, text: String, meta: String) -> void:
	var index: int = option.item_count
	option.add_item(text, index)
	option.set_item_metadata(index, meta)


func _selected_meta(option: OptionButton) -> String:
	if option == null or option.selected < 0 or option.selected >= option.item_count:
		return ""
	return str(option.get_item_metadata(option.selected))


func _clear_children(node: Node) -> void:
	for child: Node in node.get_children():
		node.remove_child(child)
		child.queue_free()
