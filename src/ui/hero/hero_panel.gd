class_name HeroPanel
extends Control
## Панель героя M1.3 поверх мира: создание персонажа (черновик с сервера),
## лист готового героя с инвентарём/руками/качеством, обзор партии для Мастера/наблюдателя.
## Только отображает снапшот NetSession.latest_hero_roster и отправляет намерения через NetSession.

const COLOR_TITLE: Color = Color(0.96, 0.8, 0.48, 1.0)
const COLOR_TEXT: Color = Color(0.88, 0.92, 0.97, 1.0)
const COLOR_MUTED: Color = Color(0.62, 0.69, 0.8, 1.0)
const COLOR_GOOD: Color = Color(0.62, 0.85, 0.66, 1.0)
const COLOR_WARN: Color = Color(0.96, 0.77, 0.45, 1.0)
const COLOR_ERROR: Color = Color(0.96, 0.57, 0.5, 1.0)

const PANEL_OFFSET_LEFT: float = 20.0
const PANEL_OFFSET_TOP: float = 126.0
const PANEL_OFFSET_RIGHT: float = 610.0
const PANEL_OFFSET_BOTTOM: float = -86.0

var _panel: PanelContainer = null
var _title_label: Label = null
var _content: VBoxContainer = null
var _rebuild_scheduled: bool = false
var _dirty: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_shell()
	if not NetSession.hero_roster_changed.is_connected(_on_roster_changed):
		NetSession.hero_roster_changed.connect(_on_roster_changed)
	_rebuild()


func hide_panel() -> void:
	visible = false


func toggle_panel() -> void:
	visible = not visible
	if visible:
		_schedule_rebuild()


## --- Каркас панели ---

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
	var panel_style: StyleBoxFlat = StyleBoxFlat.new()
	panel_style.bg_color = Color(0.05, 0.065, 0.095, 0.94)
	panel_style.border_color = Color(0.27, 0.35, 0.48, 1.0)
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
	layout.add_theme_constant_override("separation", 8)
	margin.add_child(layout)

	var header: HBoxContainer = HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	layout.add_child(header)
	_title_label = _make_label("Герой", 20, COLOR_TITLE)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title_label)
	var hide_button: Button = _make_button("Скрыть [C]", Callable(), false)
	hide_button.pressed.connect(hide_panel)
	header.add_child(hide_button)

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

func _on_roster_changed(_roster: Dictionary) -> void:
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
	for child: Node in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	var roster: Dictionary = NetSession.latest_hero_roster
	if roster.is_empty() or NetSession.phase != NetSession.Phase.IN_SESSION:
		_title_label.text = "Герой"
		_add_wrapped("Ожидание данных партии от сервера…", COLOR_MUTED)
		return
	var local_role: String = NetSession.get_local_role_string()
	if local_role == SessionService.ROLE_PLAYER:
		var local_peer: int = NetSession.local_peer_id
		var heroes: Dictionary = roster.get("heroes", {})
		var drafts: Dictionary = roster.get("drafts", {})
		if heroes.has(local_peer):
			var hero: Dictionary = heroes[local_peer]
			_build_hero_view(hero)
		elif drafts.has(local_peer):
			var draft: Dictionary = drafts[local_peer]
			_build_creation_view(draft)
		else:
			_title_label.text = "Герой"
			_add_wrapped("Черновик героя ещё не готов. Подождите немного…", COLOR_MUTED)
	else:
		_build_party_view(roster)


## --- Создание героя ---

func _build_creation_view(draft: Dictionary) -> void:
	var display_name: String = str(draft.get("display_name", "Странник"))
	_title_label.text = "Создание героя · %s" % display_name
	_add_wrapped(
		"3d6 по порядку STR, DEX, CON, INT, WIS, CHA. Бонус = меньшая кость, защита = 10 + бонус. "
		+ "HP = 1d8 без CON. Слоты = защита CON. Один обмен характеристик.",
		COLOR_MUTED
	)
	_add_section("Характеристики")
	var abilities: Dictionary = draft.get("abilities", {})
	var ability_rolls: Dictionary = draft.get("ability_rolls", {})
	_add_abilities_grid(abilities, ability_rolls)

	var swapped: bool = bool(draft.get("abilities_swapped", false))
	var swap_row: HBoxContainer = HBoxContainer.new()
	swap_row.add_theme_constant_override("separation", 8)
	_content.add_child(swap_row)
	if swapped:
		var swap_info: Dictionary = draft.get("swap", {})
		var swap_text: String = "Обмен использован: %s ↔ %s" % [
			str(swap_info.get("first", "")).to_upper(),
			str(swap_info.get("second", "")).to_upper(),
		]
		swap_row.add_child(_make_label(swap_text, 13, COLOR_WARN))
	else:
		var option_a: OptionButton = _make_ability_option(0)
		var option_b: OptionButton = _make_ability_option(2)
		swap_row.add_child(option_a)
		swap_row.add_child(_make_label("↔", 15, COLOR_MUTED))
		swap_row.add_child(option_b)
		var swap_button: Button = _make_button("Поменять местами", Callable(), false)
		swap_button.pressed.connect(_on_swap_pressed.bind(option_a, option_b))
		swap_row.add_child(swap_button)

	var hp_roll: int = int(draft.get("hp_roll", 0))
	_add_label("HP: %d / %d   ·   1d8, бонус CON не прибавляется" % [hp_roll, hp_roll], 14, COLOR_TEXT)

	var capacity: int = int(draft.get("slots_capacity", 0))
	var required: int = int(draft.get("slots_required", 0))
	var over: int = int(draft.get("over_capacity", 0))
	var slots_color: Color = COLOR_GOOD if over == 0 else COLOR_ERROR
	_add_label("Слоты: %d / %d   ·   защита CON" % [required, capacity], 14, slots_color)
	if over > 0:
		_add_wrapped(
			(
				"Не помещается %d слот(а). Отметьте «Выбросить» у части снаряжения или выберите оружие легче — "
				+ "по правилам Knave игрок сам решает, что оставить."
			) % over,
			COLOR_ERROR
		)

	_add_section("Снаряжение по броскам")
	var gear_choices: Array = draft.get("gear_choices", [])
	for choice_variant: Variant in gear_choices:
		if not (choice_variant is Dictionary):
			continue
		var choice: Dictionary = choice_variant
		var key: String = str(choice.get("key", ""))
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_content.add_child(row)
		var item_id: String = str(choice.get("item_id", ""))
		var discarded: bool = bool(choice.get("discarded", false))
		var text: String = _describe_gear_choice(choice)
		var row_label: Label = _make_label(text, 13, COLOR_MUTED if discarded or item_id.is_empty() else COLOR_TEXT, true)
		row_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(row_label)
		if not key.is_empty():
			var discard_check: CheckBox = CheckBox.new()
			discard_check.text = "Выбросить"
			discard_check.add_theme_font_size_override("font_size", 12)
			discard_check.button_pressed = discarded
			discard_check.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			discard_check.toggled.connect(_on_discard_toggled.bind(key))
			row.add_child(discard_check)
	_add_label("Фиксированно: 2 дня пайка (2 слота) и одно оружие на выбор.", 12, COLOR_MUTED)

	_add_section("Оружие на выбор")
	var weapon_option: OptionButton = OptionButton.new()
	weapon_option.add_theme_font_size_override("font_size", 13)
	weapon_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var selected_weapon: String = str(draft.get("weapon_item_id", ""))
	var weapon_choices: Array = draft.get("weapon_choices", StartingGearTables.WEAPON_IDS)
	var selected_index: int = 0
	for index: int in range(weapon_choices.size()):
		var weapon_id: String = str(weapon_choices[index])
		var weapon_item: ItemData = ContentDB.get_item(weapon_id)
		var weapon_text: String = weapon_id
		if weapon_item != null:
			weapon_text = "%s — урон d%d, слотов: %d, рук: %d" % [
				weapon_item.display_name, weapon_item.damage_sides, weapon_item.slots, weapon_item.hands
			]
		weapon_option.add_item(weapon_text, index)
		weapon_option.set_item_metadata(index, weapon_id)
		if weapon_id == selected_weapon:
			selected_index = index
	weapon_option.select(selected_index)
	weapon_option.item_selected.connect(_on_weapon_selected.bind(weapon_option))
	_content.add_child(weapon_option)

	var confirm_button: Button = _make_button("Подтвердить героя", Callable(), over > 0)
	confirm_button.pressed.connect(_on_confirm_pressed)
	_content.add_child(confirm_button)
	_add_wrapped(
		"Броски делает сервер; послаблений нет. После подтверждения лист героя появится здесь, "
		+ "а инвентарь можно будет экипировать.",
		COLOR_MUTED
	)


## --- Лист готового героя ---

func _build_hero_view(hero: Dictionary) -> void:
	var display_name: String = str(hero.get("display_name", "Герой"))
	_title_label.text = "Лист героя · %s" % display_name
	_add_label(
		"Уровень %d   ·   XP %d   ·   HP %d / %d" % [
			int(hero.get("level", 1)), int(hero.get("xp", 0)), int(hero.get("hp", 0)), int(hero.get("max_hp", 0))
		],
		15,
		COLOR_TEXT
	)
	_add_label(
		"Защита брони: %d   ·   Слоты: %d / %d   ·   Свободно рук: %d" % [
			int(hero.get("armor_class", KnaveRules.BASE_ARMOR_DEFENSE)),
			int(hero.get("slots_used", 0)),
			int(hero.get("slots_capacity", 0)),
			int(hero.get("hands_free", 0)),
		],
		14,
		COLOR_GOOD
	)
	_add_section("Характеристики")
	var abilities: Dictionary = hero.get("abilities", {})
	_add_abilities_grid(abilities, {})

	var inventory: Dictionary = hero.get("inventory", {})
	var entries: Array = inventory.get("entries", [])
	_add_section("Экипировка")
	_add_wrapped(_describe_equipment(inventory, entries), COLOR_TEXT)

	_add_section("Инвентарь")
	if entries.is_empty():
		_add_label("Инвентарь пуст.", 13, COLOR_MUTED)
	for entry_variant: Variant in entries:
		if entry_variant is Dictionary:
			_add_inventory_row(entry_variant, inventory)
	_add_wrapped(
		"Действия «Надеть», «Снять», «Взять в руки», «Убрать из рук» проверяет сервер. "
		+ "Качество снижается только критическими эффектами; при 0 предмет уничтожается. "
		+ "Книга заклинаний требует обеих рук; в бою экипировку можно менять только в свой ход до действия.",
		COLOR_MUTED
	)


func _add_inventory_row(entry: Dictionary, inventory: Dictionary) -> void:
	var item_id: String = str(entry.get("item_id", ""))
	var item: ItemData = ContentDB.get_item(item_id)
	if item == null:
		_add_label("Неизвестный предмет: %s" % item_id, 13, COLOR_ERROR)
		return
	var uid: int = int(entry.get("uid", 0))
	var quantity: int = int(entry.get("quantity", 1))
	var quality: int = int(entry.get("quality", 0))
	var worn_armor: int = int(inventory.get("worn_armor_uid", 0))
	var worn_helmet: int = int(inventory.get("worn_helmet_uid", 0))
	var held_uids: Array = inventory.get("held_uids", [])
	var is_worn: bool = worn_armor == uid or worn_helmet == uid
	var is_held: bool = held_uids.has(uid)

	var card: PanelContainer = PanelContainer.new()
	var card_style: StyleBoxFlat = StyleBoxFlat.new()
	card_style.bg_color = Color(0.1, 0.125, 0.17, 0.92)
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

	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	card.add_child(row)

	var info: VBoxContainer = VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 2)
	row.add_child(info)

	var title_text: String = item.display_name
	if quantity > 1:
		title_text += " ×%d" % quantity
	if is_worn:
		title_text += "   · надет"
	elif is_held:
		title_text += "   · в руках"
	info.add_child(_make_label(title_text, 14, COLOR_TEXT, true))
	info.add_child(_make_label(_item_stats_line(item, quality), 12, COLOR_MUTED, true))

	var button_text: String = ""
	var action: String = ""
	if item.is_wearable():
		button_text = "Снять" if is_worn else "Надеть"
		action = "unwear" if is_worn else "wear"
	elif item.is_holdable():
		button_text = "Убрать из рук" if is_held else "Взять в руки"
		action = "stow" if is_held else "hold"
	if not action.is_empty():
		var action_button: Button = _make_button(button_text, Callable(), false)
		action_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		action_button.pressed.connect(_on_item_action_pressed.bind(action, uid))
		row.add_child(action_button)


## --- Обзор партии для Мастера/наблюдателя ---

func _build_party_view(roster: Dictionary) -> void:
	_title_label.text = "Партия · Мастер / наблюдатель"
	var players: Array[Dictionary] = NetSession.get_players()
	if players.is_empty():
		_add_wrapped("В партии пока нет игроков.", COLOR_MUTED)
		return
	var heroes: Dictionary = roster.get("heroes", {})
	var drafts: Dictionary = roster.get("drafts", {})
	for player: Dictionary in players:
		var peer_id: int = int(player.get("peer_id", 0))
		var slot: int = int(player.get("slot", 0))
		var display_name: String = str(player.get("name", "Игрок"))
		var header: String = "Игрок %d · %s" % [slot, display_name]
		if heroes.has(peer_id):
			var hero: Dictionary = heroes[peer_id]
			_add_section(header)
			_add_label(
				"HP %d / %d   ·   Защита брони %d   ·   Слоты %d / %d" % [
					int(hero.get("hp", 0)), int(hero.get("max_hp", 0)), int(hero.get("armor_class", 11)),
					int(hero.get("slots_used", 0)), int(hero.get("slots_capacity", 0))
				],
				13,
				COLOR_GOOD
			)
			_add_wrapped(_abilities_one_line(hero.get("abilities", {})), COLOR_TEXT)
		elif drafts.has(peer_id):
			_add_section(header)
			_add_label("Создаёт героя…", 13, COLOR_WARN)
		else:
			_add_section(header)
			_add_label("Нет данных героя.", 13, COLOR_MUTED)


## --- Обработчики UI ---

func _on_swap_pressed(option_a: OptionButton, option_b: OptionButton) -> void:
	var first: String = _selected_metadata(option_a)
	var second: String = _selected_metadata(option_b)
	NetSession.swap_hero_abilities(first, second)


func _on_discard_toggled(pressed: bool, key: String) -> void:
	NetSession.set_hero_gear_discarded(key, pressed)


func _on_weapon_selected(index: int, option: OptionButton) -> void:
	if index < 0 or index >= option.item_count:
		return
	NetSession.select_hero_weapon(str(option.get_item_metadata(index)))


func _on_confirm_pressed() -> void:
	NetSession.confirm_hero()


func _on_item_action_pressed(action: String, uid: int) -> void:
	NetSession.hero_item_action(action, uid)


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
	button.add_theme_font_size_override("font_size", 13)
	button.custom_minimum_size = Vector2(0.0, 30.0)
	if callback.is_valid():
		button.pressed.connect(callback)
	return button


func _make_ability_option(default_index: int) -> OptionButton:
	var option: OptionButton = OptionButton.new()
	option.add_theme_font_size_override("font_size", 13)
	for index: int in range(KnaveRules.ABILITY_ORDER.size()):
		var key: String = KnaveRules.ABILITY_ORDER[index]
		option.add_item("%s · %s" % [key.to_upper(), KnaveRules.ability_label(key)], index)
		option.set_item_metadata(index, key)
	option.select(clampi(default_index, 0, KnaveRules.ABILITY_ORDER.size() - 1))
	return option


func _selected_metadata(option: OptionButton) -> String:
	if option.selected < 0 or option.selected >= option.item_count:
		return ""
	return str(option.get_item_metadata(option.selected))


func _add_abilities_grid(abilities: Dictionary, ability_rolls: Dictionary) -> void:
	var with_rolls: bool = not ability_rolls.is_empty()
	var columns: int = 5 if with_rolls else 3
	var grid: GridContainer = GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 4)
	_content.add_child(grid)
	grid.add_child(_make_label("Хар.", 12, COLOR_MUTED))
	if with_rolls:
		grid.add_child(_make_label("3d6", 12, COLOR_MUTED))
	grid.add_child(_make_label("Бонус", 12, COLOR_MUTED))
	grid.add_child(_make_label("Защита", 12, COLOR_MUTED))
	if with_rolls:
		grid.add_child(_make_label("Роль", 12, COLOR_MUTED))
	for key: String in KnaveRules.ABILITY_ORDER:
		var data: Dictionary = abilities.get(key, {})
		var bonus: int = int(data.get("bonus", 0))
		var defense: int = int(data.get("defense", KnaveRules.defense_from_bonus(bonus)))
		grid.add_child(_make_label("%s · %s" % [key.to_upper(), KnaveRules.ability_label(key)], 14, COLOR_TEXT))
		if with_rolls:
			var rolls: Variant = ability_rolls.get(key, [])
			grid.add_child(_make_label(_dice_text(rolls), 14, COLOR_MUTED))
		grid.add_child(_make_label("+%d" % bonus, 14, COLOR_TEXT))
		grid.add_child(_make_label("%d" % defense, 14, COLOR_TEXT))
		if with_rolls:
			var role_hint: String = ""
			match key:
				KnaveRules.ABILITY_CON:
					role_hint = "слоты"
				KnaveRules.ABILITY_DEX:
					role_hint = "ловкость"
				KnaveRules.ABILITY_STR:
					role_hint = "ближний бой"
				KnaveRules.ABILITY_WIS:
					role_hint = "дальний бой"
				_:
					role_hint = ""
			grid.add_child(_make_label(role_hint, 12, COLOR_MUTED))


func _abilities_one_line(abilities: Dictionary) -> String:
	var parts: Array[String] = []
	for key: String in KnaveRules.ABILITY_ORDER:
		var data: Dictionary = abilities.get(key, {})
		parts.append("%s +%d/%d" % [key.to_upper(), int(data.get("bonus", 0)), int(data.get("defense", 10))])
	return "   ·   ".join(parts)


func _dice_text(rolls: Variant) -> String:
	if not (rolls is Array):
		return "—"
	var values: Array = rolls
	var parts: Array[String] = []
	for value: Variant in values:
		parts.append(str(int(value)))
	return " · ".join(parts)


func _describe_gear_choice(choice: Dictionary) -> String:
	var table_name: String = StartingGearTables.table_label(str(choice.get("table", "")))
	var roll: int = int(choice.get("roll", 0))
	var item_id: String = str(choice.get("item_id", ""))
	if item_id.is_empty():
		return "%s · d20=%d → ничего" % [table_name, roll]
	var item: ItemData = ContentDB.get_item(item_id)
	if item == null:
		return "%s · d20=%d → %s (нет в контенте)" % [table_name, roll, item_id]
	return "%s · d20=%d → %s (%s)" % [table_name, roll, item.display_name, _item_brief(item)]


func _item_brief(item: ItemData) -> String:
	var parts: Array[String] = []
	parts.append("слотов: %d" % item.slots)
	if item.has_quality():
		parts.append("качество: %d" % item.max_quality)
	if item.is_weapon():
		parts.append("d%d" % item.damage_sides)
	if item.armor_defense > 0:
		parts.append("защита: %d" % item.armor_defense)
	if item.armor_bonus > 0:
		parts.append("+%d к защите" % item.armor_bonus)
	return ", ".join(parts)


func _item_stats_line(item: ItemData, current_quality: int) -> String:
	var parts: Array[String] = []
	parts.append("слоты: %d" % item.slots)
	if item.has_quality():
		parts.append("качество: %d/%d" % [current_quality, item.max_quality])
	if item.is_weapon():
		parts.append("урон: d%d" % item.damage_sides)
		parts.append("рук: %d" % item.hands)
		parts.append("ближний бой" if item.attack_mode == "melee" else "дальний бой")
	if item.kind == ItemData.Kind.ARMOR:
		parts.append("защита брони: %d" % item.armor_defense)
	if item.kind == ItemData.Kind.HELMET or item.kind == ItemData.Kind.SHIELD:
		parts.append("+%d к защите" % item.armor_bonus)
	if item.kind == ItemData.Kind.SHIELD:
		parts.append("рук: %d" % item.hands)
	if item.is_spellbook():
		var spell_data: Dictionary = Encounter.SPELLS.get(item.spell_id, {}) as Dictionary
		parts.append("заклинание: %s" % str(spell_data.get("name", item.spell_id)))
		parts.append("рук: %d (обе руки, 1 раз за бой)" % item.hands)
	parts.append("цена: %d меди" % item.price_copper)
	return "   ·   ".join(parts)


func _describe_equipment(inventory: Dictionary, entries: Array) -> String:
	var armor_text: String = _describe_single_equipped(int(inventory.get("worn_armor_uid", 0)), entries)
	var helmet_text: String = _describe_single_equipped(int(inventory.get("worn_helmet_uid", 0)), entries)
	var held_parts: Array[String] = []
	var held_raw: Variant = inventory.get("held_uids", [])
	if held_raw is Array:
		for uid_variant: Variant in held_raw:
			var held_text: String = _describe_single_equipped(int(uid_variant), entries)
			if held_text != "—":
				held_parts.append(held_text)
	var hands_text: String = "—" if held_parts.is_empty() else ", ".join(held_parts)
	return "Доспех: %s\nШлем: %s\nВ руках: %s" % [armor_text, helmet_text, hands_text]


func _describe_single_equipped(uid: int, entries: Array) -> String:
	if uid == 0:
		return "—"
	for entry_variant: Variant in entries:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		if int(entry.get("uid", 0)) != uid:
			continue
		var item: ItemData = ContentDB.get_item(str(entry.get("item_id", "")))
		if item == null:
			return "?"
		if item.has_quality():
			return "%s (кач. %d/%d)" % [item.display_name, int(entry.get("quality", 0)), item.max_quality]
		return item.display_name
	return "?"
