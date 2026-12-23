class_name GmService
extends RefCounted
## Серверная логика команд Мастера (M1.5, GM-консоль v0).
## Владеет: паузой симуляции, журналом действий Мастера, последней реакцией NPC и итогом арбитража.
## Через WorldEntityRegistry: спавн/удаление NPC и объектов, вселение в NPC.
## Через Encounter: преимущество/помеха (режимы A/B), трюки Мастера, проверка морали.
## Проверки/спасброски и реакция 2d6 бросаются тем же KnaveDice сессии (общий журнал бросков).
## Транспорт и UI сюда не входят: NetSession вызывает execute() и рассылает снапшоты/уведомления.

const MAX_GM_LOG: int = 80
const MAX_MESSAGE_LENGTH: int = 200
const MIN_CHECK_DC: int = 5
const MAX_CHECK_DC: int = 25
const DEFAULT_CHECK_DC: int = 15
const DEFAULT_STUNT_DC: int = 15
const REACTION_KIND: String = "reaction"
const CHECK_KIND: String = "gm_check"

var registry: WorldEntityRegistry = null
var roster: HeroRoster = null
var dice: KnaveDice = null
## M1.6: A-Life-слой (сейв/загрузка среза, постоянные записи NPC).
var alife: AlifeSimulation = null
var paused: bool = false
var gm_log: Array[Dictionary] = []
var last_reaction: Dictionary = {}
var last_result: String = ""
## M1.7: полное сохранение/загрузка среза (герои, позиции, бой, A-Life) — колбэки NetSession.
## Сигнатура: (slot: String) -> Dictionary {ok, error}. Если не заданы — остаётся A-Life-фолбэк M1.6.
var save_callback: Callable = Callable()
var load_callback: Callable = Callable()
## M1.7+: автосохранение полного среза в слот «autosave» (переключается Мастером в GM-консоли).
var autosave_enabled: bool = true

var _log_seq: int = 0


func configure(p_registry: WorldEntityRegistry, p_roster: HeroRoster, p_alife: AlifeSimulation = null) -> void:
	registry = p_registry
	roster = p_roster
	alife = p_alife
	dice = p_roster.get_dice() if p_roster != null else null
	paused = false
	autosave_enabled = true
	gm_log.clear()
	last_reaction = {}
	last_result = ""
	_log_seq = 0


## Таблица реакции NPC по 2d6 (Knave): 2 — враждебно, 3–5 — неприязненно, 6–8 — неуверенно,
## 9–11 — разговорчиво, 12 — дружелюбно.
static func reaction_label(total: int) -> String:
	if total <= 2:
		return "враждебно"
	if total <= 5:
		return "неприязненно"
	if total <= 8:
		return "неуверенно"
	if total <= 11:
		return "разговорчиво"
	if total == 12:
		return "дружелюбно"
	return "?"


## Выполнить команду Мастера. Возвращает {ok: bool, error: String, notice: String}.
## notice (если не пуст) — текст, который нужно показать всем игрокам (сообщение/проверка/трюк).
func execute(action: String, payload: Dictionary, encounter: Encounter) -> Dictionary:
	var result: Dictionary = _execute(action, payload, encounter)
	if bool(result.get("ok", false)):
		result["notice"] = str(result.get("notice", ""))
	else:
		result["notice"] = ""
	return result


## Мастер отключился: снимаем вселение и паузу, чтобы игроки не остались замороженными.
## Возвращает true, если состояние изменилось (нужно разослать снапшоты).
func handle_gm_disconnected() -> bool:
	var changed: bool = false
	if registry != null and not registry.get_possessed_npc_id().is_empty():
		var released_id: String = registry.release_npc()
		if alife != null:
			alife.on_npc_released(released_id)
		changed = true
	if paused:
		paused = false
		changed = true
	if changed:
		_log("Мастер отключился — пауза снята, вселение прекращено.")
	return changed


func get_journal(limit: int = 80) -> Array:
	if dice == null:
		return []
	var full: Array[Dictionary] = dice.get_log()
	var start: int = maxi(0, full.size() - maxi(1, limit))
	var out: Array = []
	for index: int in range(start, full.size()):
		out.append((full[index] as Dictionary).duplicate(true))
	return out


func _execute(action: String, payload: Dictionary, encounter: Encounter) -> Dictionary:
	match action:
		"pause":
			return _do_pause(payload)
		"message":
			return _do_message(payload)
		"possess":
			return _do_possess(payload)
		"release":
			return _do_release()
		"spawn_prop":
			return _do_spawn_prop(payload)
		"spawn_npc":
			return _do_spawn_npc(payload)
		"remove_entity":
			return _do_remove_entity(payload)
		"arbiter_advantage":
			return _do_arbiter_advantage(payload, encounter)
		"arbiter_clear":
			return _do_arbiter_clear(payload, encounter)
		"arbiter_check":
			return _do_arbiter_check(payload, encounter)
		"arbiter_stunt":
			return _do_arbiter_stunt(payload, encounter)
		"arbiter_morale":
			return _do_arbiter_morale(payload, encounter)
		"arbiter_reaction":
			return _do_arbiter_reaction()
		"save_world":
			return _do_save_world(payload, encounter)
		"load_world":
			return _do_load_world(payload, encounter)
		"set_autosave":
			return _do_set_autosave(payload)
		_:
			return _fail("Неизвестная команда Мастера: %s" % action)


# --- Симуляция и сообщения ---

func _do_pause(payload: Dictionary) -> Dictionary:
	var new_paused: bool = bool(payload.get("paused", not paused))
	if new_paused == paused:
		return _ok("")
	paused = new_paused
	var text: String = "Мастер ставит симуляцию на паузу." if paused else "Мастер снимает паузу симуляции."
	_log(text)
	return _ok("")


func _do_message(payload: Dictionary) -> Dictionary:
	var text: String = str(payload.get("text", "")).strip_edges()
	if text.is_empty():
		return _fail("Пустое сообщение")
	if text.length() > MAX_MESSAGE_LENGTH:
		text = text.substr(0, MAX_MESSAGE_LENGTH)
	var notice: String = "Мастер: %s" % text
	_log("Сообщение игрокам: %s" % text)
	return _ok(notice)


# --- NPC и объекты ---

func _do_possess(payload: Dictionary) -> Dictionary:
	var npc_id: String = str(payload.get("npc_id", ""))
	if registry == null:
		return _fail("Мир недоступен")
	if registry.get_npc(npc_id) == null:
		# Удобство для UI: можно передать архетип («npc_guard») — берём первого NPC этого архетипа.
		for npc: WorldNpc in registry.get_npcs():
			if npc.archetype_id == npc_id or npc.id == npc_id:
				npc_id = npc.id
				break
	var error: String = registry.possess_npc(npc_id)
	if not error.is_empty():
		return _fail(error)
	var npc: WorldNpc = registry.get_npc(npc_id)
	_log("Мастер вселился в NPC «%s» (%s)." % [npc.display_name if npc != null else npc_id, npc_id])
	return _ok("")


func _do_release() -> Dictionary:
	if registry == null:
		return _fail("Мир недоступен")
	var released_id: String = registry.release_npc()
	if released_id.is_empty():
		return _fail("Мастер ни в кого не вселён")
	if alife != null:
		alife.on_npc_released(released_id)
	var npc: WorldNpc = registry.get_npc(released_id)
	_log("Мастер освободил NPC «%s» (%s) — тот возвращается к патрулю." % [npc.display_name if npc != null else released_id, released_id])
	return _ok("")


func _do_spawn_prop(payload: Dictionary) -> Dictionary:
	if registry == null:
		return _fail("Мир недоступен")
	var prop_id: String = str(payload.get("prop_id", ""))
	var cell_value: Variant = payload.get("cell", null)
	if not (cell_value is Vector2i):
		return _fail("Не указана клетка для объекта")
	var result: Dictionary = registry.spawn_prop(prop_id, cell_value as Vector2i)
	if not bool(result.get("ok", false)):
		return _fail(str(result.get("error", "Не удалось создать объект")))
	var prop: WorldProp = registry.get_prop(str(result.get("id", "")))
	var prop_cell: Vector2i = prop.cell() if prop != null else cell_value as Vector2i
	_log("Мастер создал объект «%s» в клетке (%d, %d)." % [prop.display_name if prop != null else prop_id, prop_cell.x, prop_cell.y])
	return _ok("")


func _do_spawn_npc(payload: Dictionary) -> Dictionary:
	if registry == null:
		return _fail("Мир недоступен")
	var archetype_id: String = str(payload.get("archetype_id", ""))
	var cell_value: Variant = payload.get("cell", null)
	if not (cell_value is Vector2i):
		return _fail("Не указана клетка для NPC")
	var result: Dictionary = registry.spawn_npc(archetype_id, cell_value as Vector2i)
	if not bool(result.get("ok", false)):
		return _fail(str(result.get("error", "Не удалось создать NPC")))
	var npc: WorldNpc = registry.get_npc(str(result.get("id", "")))
	# M1.6: заспавненный Мастером NPC получает постоянную A-Life-запись (участвует в save/load и LOD).
	if alife != null and npc != null:
		alife.adopt_gm_npc(npc.id)
	var npc_cell: Vector2i = npc.cell() if npc != null else cell_value as Vector2i
	_log("Мастер создал NPC «%s» (%s) в клетке (%d, %d)." % [npc.display_name if npc != null else archetype_id, str(result.get("id", "")), npc_cell.x, npc_cell.y])
	return _ok("")


func _do_remove_entity(payload: Dictionary) -> Dictionary:
	if registry == null:
		return _fail("Мир недоступен")
	var entity_id: String = str(payload.get("id", ""))
	var error: String = ""
	if alife != null and alife.has_npc_record(entity_id):
		# NPC может быть в L1 (не материализован) — удаляем и постоянную запись, и реестр.
		alife.remove_npc(entity_id)
	else:
		error = registry.remove_entity(entity_id)
	if not error.is_empty():
		return _fail(error)
	_log("Мастер удалил сущность %s." % entity_id)
	return _ok("")


## --- M1.6: сохранение/загрузка среза мира ---

func _do_save_world(payload: Dictionary, encounter: Encounter) -> Dictionary:
	if alife == null:
		return _fail("A-Life недоступен")
	var slot: String = str(payload.get("slot", "quick")).strip_edges()
	if save_callback.is_valid():
		# M1.7: полный срез (герои, инвентари, позиции, бой/пауза, A-Life, объекты) — в том числе в бою.
		var result_variant: Variant = save_callback.call(slot)
		var callback_error: String = _callback_error(result_variant)
		if not callback_error.is_empty():
			return _fail(callback_error)
		_log("Мастер сохранил мир в слот «%s»." % slot)
		return _ok("")
	if encounter != null and encounter.is_active():
		return _fail("Нельзя сохранить мир во время активного боя")
	var error: String = alife.save_to_file(AlifeSimulation.slot_path(slot))
	if not error.is_empty():
		return _fail(error)
	_log("Мастер сохранил мир в слот «%s»." % slot)
	return _ok("")


func _do_load_world(payload: Dictionary, encounter: Encounter) -> Dictionary:
	if alife == null:
		return _fail("A-Life недоступен")
	var slot: String = str(payload.get("slot", "quick")).strip_edges()
	if load_callback.is_valid():
		# M1.7: полный срез; загрузка заменяет ростер/позиции/бой/A-Life и снимает вселение.
		var result_variant: Variant = load_callback.call(slot)
		var callback_error: String = _callback_error(result_variant)
		if not callback_error.is_empty():
			return _fail(callback_error)
		_log("Мастер загрузил мир из слота «%s»." % slot)
		return _ok("")
	if encounter != null and encounter.is_active():
		return _fail("Нельзя загрузить мир во время активного боя")
	# Загрузка снимает вселение (записи NPC заменяются).
	if registry != null:
		registry.release_npc()
	var error: String = alife.load_from_file(AlifeSimulation.slot_path(slot))
	if not error.is_empty():
		return _fail(error)
	_log("Мастер загрузил мир из слота «%s»." % slot)
	return _ok("")


## Включить/выключить автосохранение в слот «autosave» (сервер сохраняет срез по таймеру и после боя).
func _do_set_autosave(payload: Dictionary) -> Dictionary:
	var new_enabled: bool = bool(payload.get("enabled", not autosave_enabled))
	if new_enabled == autosave_enabled:
		return _ok("")
	autosave_enabled = new_enabled
	_log("Мастер включил автосохранение." if autosave_enabled else "Мастер выключил автосохранение.")
	return _ok("")


static func _callback_error(result_variant: Variant) -> String:
	if result_variant is Dictionary:
		var result: Dictionary = result_variant as Dictionary
		if not bool(result.get("ok", false)):
			return str(result.get("error", "Операция сохранения/загрузки отклонена"))
		return ""
	if result_variant is String:
		return result_variant as String
	if result_variant == null:
		return ""
	return str(result_variant)


## --- M1.7: сохранение/восстановление состояния Мастера (пауза, журналы, реакция) ---

func export_state() -> Dictionary:
	return {
		"paused": paused,
		"gm_log": gm_log.duplicate(true),
		"last_reaction": last_reaction.duplicate(true),
		"last_result": last_result,
		"log_seq": _log_seq,
		"autosave_enabled": autosave_enabled,
	}


## Восстановить паузу/журналы Мастера. Вселение не сохраняется и снимается загрузкой.
func import_state(data: Dictionary) -> void:
	paused = bool(data.get("paused", false))
	autosave_enabled = bool(data.get("autosave_enabled", true))
	gm_log.clear()
	var max_seq: int = 0
	var raw_log: Variant = data.get("gm_log", [])
	if raw_log is Array:
		for entry_variant: Variant in raw_log as Array:
			if not (entry_variant is Dictionary):
				continue
			var entry: Dictionary = entry_variant as Dictionary
			var seq: int = int(entry.get("seq", 0))
			max_seq = maxi(max_seq, seq)
			gm_log.append({"seq": seq, "text": str(entry.get("text", ""))})
	_log_seq = maxi(int(data.get("log_seq", 0)), max_seq)
	var raw_reaction: Variant = data.get("last_reaction", {})
	last_reaction = (raw_reaction as Dictionary).duplicate(true) if raw_reaction is Dictionary else {}
	last_result = str(data.get("last_result", ""))


# --- Арбитраж Knave ---

func _require_active_encounter(encounter: Encounter) -> String:
	if encounter == null or not encounter.is_active():
		return "Арбитраж доступен только во время активного боя"
	return ""


func _do_arbiter_advantage(payload: Dictionary, encounter: Encounter) -> Dictionary:
	var error: String = _require_active_encounter(encounter)
	if not error.is_empty():
		return _fail(error)
	var target_id: String = str(payload.get("target", ""))
	var kind: String = str(payload.get("kind", "advantage"))
	var mode: String = str(payload.get("mode", "A"))
	var grant_error: String = encounter.gm_grant_arbiter(target_id, kind, mode)
	if not grant_error.is_empty():
		return _fail(grant_error)
	var target: Combatant = encounter.get_combatant(target_id)
	var text: String = ""
	if kind == "advantage" and mode == "B":
		text = "Преимущество (режим B): %s — атака и трюк в одном ходу." % (target.display_name if target != null else target_id)
	else:
		text = "%s: %s на следующий бросок атаки или трюка." % [
			target.display_name if target != null else target_id, "преимущество" if kind == "advantage" else "помеха"
		]
	last_result = text
	_log("Арбитр: %s" % text)
	return _ok("")


func _do_arbiter_clear(payload: Dictionary, encounter: Encounter) -> Dictionary:
	var error: String = _require_active_encounter(encounter)
	if not error.is_empty():
		return _fail(error)
	var target_id: String = str(payload.get("target", ""))
	var clear_error: String = encounter.gm_clear_arbiter(target_id)
	if not clear_error.is_empty():
		return _fail(clear_error)
	last_result = "Арбитражные эффекты сняты с %s." % target_id
	_log("Арбитр: сняты эффекты с %s." % target_id)
	return _ok("")


func _do_arbiter_check(payload: Dictionary, encounter: Encounter) -> Dictionary:
	if dice == null:
		return _fail("Журнал бросков недоступен")
	var ability_key: String = KnaveRules.normalize_ability(str(payload.get("ability", "")))
	if ability_key.is_empty():
		return _fail("Неизвестная характеристика: %s" % str(payload.get("ability", "")))
	var dc: int = int(payload.get("dc", DEFAULT_CHECK_DC))
	if dc < MIN_CHECK_DC or dc > MAX_CHECK_DC:
		return _fail("Сложность проверки должна быть от %d до %d" % [MIN_CHECK_DC, MAX_CHECK_DC])
	var mode: String = KnaveRules.normalize_mode(str(payload.get("mode", KnaveRules.MODE_NORMAL)))
	var target_id: String = str(payload.get("target", ""))
	if target_id.is_empty():
		return _fail("Не указана цель проверки")
	var combat_active: bool = encounter != null and encounter.is_active()
	var bonus: int = 0
	var actor_key: String = target_id
	var display_name: String = target_id
	if target_id.begins_with("hero:"):
		var peer_id: int = int(target_id.trim_prefix("hero:"))
		var hero: KnaveHero = roster.get_hero(peer_id) if roster != null else null
		if hero == null:
			return _fail("Герой не найден: %s" % target_id)
		bonus = hero.get_ability_bonus(ability_key)
		actor_key = "peer:%d" % peer_id
		display_name = hero.display_name
	else:
		if not combat_active:
			return _fail("Проверка доступна только для героев или участников активного боя")
		var combatant: Combatant = encounter.get_combatant(target_id)
		if combatant == null:
			return _fail("Участник не найден: %s" % target_id)
		bonus = combatant.save_bonus(ability_key)
		actor_key = combatant.actor_key()
		display_name = combatant.display_name
	var roll: Dictionary = dice.roll_check(
		bonus, dc, mode, CHECK_KIND, actor_key,
		"Проверка %s: %s (DC %d)" % [ability_key.to_upper(), display_name, dc], 0,
		{"target": target_id, "ability": ability_key, "dc": dc, "source": "gm"}
	)
	var text: String = "Мастер: проверка %s — %s: %s" % [ability_key.to_upper(), display_name, Encounter.format_roll(roll)]
	last_result = text
	_log(text)
	if combat_active:
		encounter.gm_add_log("arbiter", text, roll)
	return _ok(text)


func _do_arbiter_stunt(payload: Dictionary, encounter: Encounter) -> Dictionary:
	var error: String = _require_active_encounter(encounter)
	if not error.is_empty():
		return _fail(error)
	var target_id: String = str(payload.get("target", ""))
	var ability: String = str(payload.get("ability", ""))
	var dc: int = int(payload.get("dc", DEFAULT_STUNT_DC))
	var state: String = str(payload.get("state", "none"))
	var label: String = str(payload.get("label", "Трюк Мастера"))
	var result: Dictionary = encounter.gm_stunt(target_id, ability, dc, state, label)
	if not bool(result.get("ok", false)):
		return _fail(str(result.get("error", "Трюк не выполнен")))
	var text: String = str(result.get("text", ""))
	last_result = text
	_log(text)
	return _ok(text)


func _do_arbiter_morale(payload: Dictionary, encounter: Encounter) -> Dictionary:
	var error: String = _require_active_encounter(encounter)
	if not error.is_empty():
		return _fail(error)
	var target_id: String = str(payload.get("target", ""))
	var result: Dictionary = encounter.gm_force_morale(target_id)
	if not bool(result.get("ok", false)):
		return _fail(str(result.get("error", "Проверка морали не выполнена")))
	var target: Combatant = encounter.get_combatant(target_id)
	var text: String = "Мораль %s: 2d6 = %d против рейтинга %d — %s." % [
		target.display_name if target != null else target_id, int(result.get("total", 0)), int(result.get("morale", 0)),
		"бежит!" if bool(result.get("fled", false)) else "держится."
	]
	last_result = text
	_log(text)
	return _ok("")


func _do_arbiter_reaction() -> Dictionary:
	if dice == null:
		return _fail("Журнал бросков недоступен")
	dice.roll_dice(6, 2, REACTION_KIND, "gm", "Реакция NPC (2d6)")
	var entry: Dictionary = dice.get_last_roll()
	var dice_values: Array = entry.get("dice", []) as Array
	var total: int = 0
	for die_variant: Variant in dice_values:
		total += int(die_variant)
	var label: String = reaction_label(total)
	var text: String = "Реакция NPC: 2d6 [%s] = %d — %s." % [Encounter._dice_csv(dice_values), total, label]
	last_reaction = {"total": total, "label": label, "dice": dice_values.duplicate(), "roll_id": int(entry.get("roll_id", 0)), "text": text}
	last_result = text
	_log(text)
	return _ok("")


func _log(text: String) -> void:
	_log_seq += 1
	gm_log.append({"seq": _log_seq, "text": text})
	while gm_log.size() > MAX_GM_LOG:
		gm_log.pop_front()


func _ok(notice: String) -> Dictionary:
	return {"ok": true, "error": "", "notice": notice}


func _fail(error: String) -> Dictionary:
	return {"ok": false, "error": error, "notice": ""}
