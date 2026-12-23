class_name Encounter
extends RefCounted
## Серверная пошаговая встреча по Knave (M1.4, бой v0).
## Владеет раундом, групповой инициативой d6, ресурсами хода (movement_left, action_used),
## бросками (через KnaveDice → журнал), состояниями, моралью и исходом боя.
## Клиенты только присылают намерения; Encounter меняет состояние и испускает changed,
## а NetSession рассылает полный снапшот get_snapshot().
##
## Правила v0 (см. docs/RULES_KNAVE.md §13 и docs/adr/0003-combat-v0.md):
## - сетка 5 футов, 4-связность (без диагоналей), дистанция — манхэттенская;
## - инициатива: d6 в начале каждого раунда, 1–3 — противники, 4–6 — герои;
## - у героя за раунд: перемещение (8 клеток) и одно действие: атака, второе перемещение,
##   трюк, заклинание или завершение хода; порядок героев в фазе свободный;
## - атака: d20 + STR (ближняя) / WIS (дальняя) строго > защиты брони; урон — кость оружия;
##   natural 20 — доп. кость урона и −1 качество брони цели; natural 1 — −1 качество оружия;
## - трюки: «Сбить с ног» (STR против STR), «Обезоружить» (STR против DEX), «Толкнуть» (STR против STR);
## - заклинания: книга в обеих руках, 1 раз за встречу; «Сон», «Оберег», «Ускорение»;
## - мораль: 2d6 строго выше рейтинга — противник бежит (автотриггеры: половина отряда,
##   гибель лидера, одиночная цель на половине HP или ниже);
## - 0 HP — без сознания, −1 HP и ниже — смерть; все противники выведены — победа,
##   все герои выведены — поражение.

signal changed

enum Status { IDLE, ACTIVE, ENDED }

const STATUS_IDLE: String = "idle"
const STATUS_ACTIVE: String = "active"
const STATUS_ENDED: String = "ended"

const OUTCOME_VICTORY: String = "victory"
const OUTCOME_DEFEAT: String = "defeat"
## Герои отступили: все сознательные герои вышли из боя за край ауры (см. AURA_RADIUS_CELLS).
const OUTCOME_RETREAT: String = "retreat"
const OUTCOME_STALEMATE: String = "stalemate"

## Радиус «ауры боя» в клетках (1 клетка = 5 футов; 8 клеток = 40 футов).
## Аура — объединение кругов радиуса AURA_RADIUS_CELLS (манхэттен) вокруг каждого бойца в строю:
## герой вне боя, вошедший в ауру, встаёт в очередь; участник боя, вышедший за край ауры, выходит из боя.
const AURA_RADIUS_CELLS: int = 8

const STUNT_PRONE: String = "prone"
const STUNT_DISARM: String = "disarm"
const STUNT_PUSH: String = "push"
const STUNTS: Array[String] = [STUNT_PRONE, STUNT_DISARM, STUNT_PUSH]
const STUNT_LABELS: Dictionary = {
	STUNT_PRONE: "Сбить с ног",
	STUNT_DISARM: "Обезоружить",
	STUNT_PUSH: "Толкнуть",
}

const SPELL_SLEEP: String = "sleep"
const SPELL_WARD: String = "ward"
const SPELL_HASTE: String = "haste"
const SPELLS: Dictionary = {
	SPELL_SLEEP: {
		"name": "Сон",
		"range_cells": 8,
		"target_team": Combatant.TEAM_ENEMIES,
		"description": "Одна цель в пределах 40 футов совершает спасбросок против защиты INT заклинателя. При провале засыпает и не действует, пока не получит урон.",
	},
	SPELL_WARD: {
		"name": "Оберег",
		"range_cells": 8,
		"target_team": Combatant.TEAM_HEROES,
		"description": "Одна цель в пределах 40 футов получает +2 к защите брони до конца боя.",
	},
	SPELL_HASTE: {
		"name": "Ускорение",
		"range_cells": 8,
		"target_team": Combatant.TEAM_HEROES,
		"description": "Одна цель в пределах 40 футов получает преимущество на броски атаки и двойную скорость до конца боя.",
	},
}

const WARD_BONUS: int = 2
## Таймер хода героя (сетевое дополнение): по истечении сервер сам завершает ход активного героя.
const TURN_TIME_LIMIT: float = 60.0
const MAX_ROUNDS_PER_ADVANCE: int = 500

## --- Реальное время ходов противников (M1.5+) ---
## Ход противника сервер исполняет во времени (Encounter.step), чтобы клиенты видели,
## как противник идёт по клеткам, целится и бьёт, а не телепортировался и не убивал мгновенно.
## Пауза в начале хода (осмотреться/выбрать цель).
const ENEMY_THINK_DELAY: float = 0.35
## Секунд на одну клетку шага противника.
const ENEMY_MOVE_STEP_DELAY: float = 0.35
## Пауза-замах перед ударом.
const ENEMY_WINDUP_DELAY: float = 0.4
## Пауза после удара/промаха перед передачей хода.
const ENEMY_RECOVER_DELAY: float = 0.5
const MAX_LOG_STORED: int = 240
const MAX_LOG_SNAPSHOT: int = 80
const MAX_ROLLS_SNAPSHOT: int = 80
const UNARMED_DAMAGE_SIDES: int = 2
const UNARMED_WEAPON_NAME: String = "без оружия"

var status: Status = Status.IDLE
var outcome: String = ""
var encounter_id: String = ""
var display_name: String = ""
var round_number: int = 0
var initiative_roll: int = 0
var active_side: String = ""
var turn_time_left: float = 0.0

var _definition: EncounterData = null
var _roster: HeroRoster = null
var _dice: KnaveDice = null
var _combatants: Dictionary = {}  # String id -> Combatant
var _order: Array[String] = []
var _blocked_base: Dictionary = {}  # Vector2i -> true (статичные препятствия арены + блокирующие объекты мира)
var _extra_blocked_cells: Array[Vector2i] = []  # клетки объектов Мастера (для отдельного текста ошибки)
var _log: Array[Dictionary] = []
var _log_seq: int = 0
var _rolls: Array[Dictionary] = []
var _total_enemies: int = 0
var _morale_half_triggered: bool = false
var _leader_death_checked: bool = false
## Герои, вышедшие из боя за край ауры: peer_id -> клетка выхода (забирает NetSession, чтобы вернуть героя в исследование).
var _left_heroes: Dictionary = {}
## Был ли хотя бы один герой, вышедший из боя за край ауры (тогда при отсутствии героев в строю исход — «отступили»).
var _retreated: bool = false

## --- Порядок ходов (индивидуальная инициатива, M1.5+) ---
## Порядок ходов текущего раунда (id участников); пересобирается в начале каждого раунда.
var _turn_order: Array[String] = []
## Индекс активного участника в _turn_order; -1 — раунд ещё не начал ходы.
var _turn_index: int = -1
## Броски инициативы этого раунда: id участника -> d6.
var _initiative_values: Dictionary = {}
## Тестовый/отладочный шов: непустой список задаёт порядок ходов раунда вместо бросков d6
## (инициатива при этом не бросается). Пустой — обычные броски d6 каждым участником.
var turn_order_override: Array[String] = []
## Множитель длительности хода противника (1.0 — обычный темп; тесты/E2E могут ускорить).
var pacing_scale: float = 1.0
## Машина состояний хода противника: "" | "think" | "move" | "windup" | "recover".
var _enemy_phase: String = ""
var _enemy_timer: float = 0.0
var _enemy_target_id: String = ""
var _enemy_move_path: Array[Vector2i] = []

## M1.6: колбэк для AlifeSimulation: note_npc_threat(world_npc_id, attacker_team) при уроне NPC.
## Задаёт NetSession; в автономных юнит-тестах может быть пустым.
var npc_damaged_callback: Callable = Callable()


# --- Запуск ---

## Начать встречу. hero_positions: peer_id -> Vector3 (мировая позиция героя в исследовании).
## hero_peers — кто из героев участвует (пусто — все герои ростера; иначе только перечисленные).
## Возвращает "" при успехе или текст ошибки.
func start(
	definition: EncounterData,
	roster: HeroRoster,
	dice: KnaveDice,
	hero_positions: Dictionary = {},
	extra_blocked: Array[Vector2i] = [],
	hero_peers: Array[int] = []
) -> String:
	if definition == null:
		return "Встреча не найдена"
	if roster == null or dice == null:
		return "Бой недоступен: нет партии героев"
	if status == Status.ACTIVE:
		return "Бой уже идёт"
	_reset_state()
	_definition = definition
	_roster = roster
	_dice = dice
	# extra_blocked — клетки, занятые блокирующими объектами мира (например, заспавненными Мастером).
	_extra_blocked_cells = extra_blocked.duplicate()
	_blocked_base = CombatGrid.make_blocked(extra_blocked)
	encounter_id = definition.id
	display_name = definition.display_name
	status = Status.ACTIVE

	var occupied: Dictionary = _blocked_base.duplicate()
	# Противники.
	for index: int in range(definition.enemies.size()):
		var enemy_data: EnemyData = definition.enemies[index]
		if enemy_data == null:
			continue
		var desired: Vector2i = Vector2i(0, -6)
		if index < definition.enemy_cells.size():
			desired = definition.enemy_cells[index]
		var enemy_cell: Vector2i = CombatGrid.nearest_free_cell(desired, occupied)
		occupied[enemy_cell] = true
		var enemy: Combatant = _make_enemy(enemy_data, index, enemy_cell)
		_combatants[enemy.id] = enemy
		_order.append(enemy.id)
		_total_enemies += 1
	# Герои (в порядке ростера = по слотам); при hero_peers непустом — только перечисленные (аура боя).
	for hero: KnaveHero in roster.get_heroes():
		if not hero_peers.is_empty() and not hero_peers.has(hero.peer_id):
			continue
		var desired_cell: Vector2i = HeroSpawnLayout.SPAWN_CELLS[clampi(hero.slot - 1, 0, HeroSpawnLayout.SPAWN_CELLS.size() - 1)]
		if hero_positions.has(hero.peer_id):
			var world_position: Variant = hero_positions[hero.peer_id]
			if world_position is Vector3:
				desired_cell = GridMetrics.world_to_cell(world_position)
		var hero_cell: Vector2i = CombatGrid.nearest_free_cell(desired_cell, occupied)
		occupied[hero_cell] = true
		var combatant: Combatant = _make_hero(hero, hero_cell)
		_combatants[combatant.id] = combatant
		_order.append(combatant.id)

	if _total_enemies == 0:
		status = Status.IDLE
		return "Во встрече нет противников"

	# Начальный поворот: каждый смотрит на ближайшего противника.
	for c_id: String in _order:
		var c: Combatant = _combatants[c_id] as Combatant
		var opponent: Combatant = _nearest_opponent(c)
		if opponent != null:
			_face_towards(c, opponent.cell)

	# Находки у места встречи: книги заклинаний достаются героям со свободным слотом.
	for book_id: String in definition.find_spellbooks:
		_grant_found_spellbook(book_id)

	_log_add("start", "Бой «%s»: героев %d, противников %d." % [display_name, _count_team(Combatant.TEAM_HEROES), _total_enemies], "", "")
	_begin_round()
	_advance_turn()
	return ""


func _reset_state() -> void:
	status = Status.IDLE
	outcome = ""
	encounter_id = ""
	display_name = ""
	round_number = 0
	initiative_roll = 0
	active_side = ""
	turn_time_left = 0.0
	_definition = null
	_combatants.clear()
	_order.clear()
	_blocked_base.clear()
	_extra_blocked_cells.clear()
	_log.clear()
	_log_seq = 0
	_rolls.clear()
	_total_enemies = 0
	_morale_half_triggered = false
	_leader_death_checked = false
	_left_heroes.clear()
	_retreated = false
	_turn_order.clear()
	_turn_index = -1
	_initiative_values.clear()
	_enemy_phase = ""
	_enemy_timer = 0.0
	_enemy_target_id = ""
	_enemy_move_path.clear()


func is_active() -> bool:
	return status == Status.ACTIVE


func get_combatant(combatant_id: String) -> Combatant:
	return _combatants.get(combatant_id) as Combatant


func get_hero_combatant(peer_id: int) -> Combatant:
	return _combatants.get("hero:%d" % peer_id) as Combatant


## Все участники боя в порядке _order (копия массива).
func get_combatants() -> Array[Combatant]:
	var result: Array[Combatant] = []
	for c_id: String in _order:
		result.append(_combatants[c_id] as Combatant)
	return result


## --- Аура боя (радиус AURA_RADIUS_CELLS вокруг каждого бойца в строю) ---

## Участник в строю: жив, в сознании и не сбежал. Только вокруг таких бойцов строится аура.
func _is_standing(c: Combatant) -> bool:
	return c != null and c.alive and c.conscious and not c.fled


## Входит ли клетка в ауру боя (объединение кругов радиуса AURA_RADIUS_CELLS вокруг бойцов в строю).
func is_cell_in_aura(cell: Vector2i) -> bool:
	return _is_cell_in_aura_of_others(cell, "")


## То же, но без учёта бойца exclude_id (для выхода героя за край ауры: остальные бойцы ещё держат ауру?).
func _is_cell_in_aura_of_others(cell: Vector2i, exclude_id: String) -> bool:
	for c_variant: Variant in _combatants.values():
		var c: Combatant = c_variant as Combatant
		if c.id == exclude_id or not _is_standing(c):
			continue
		if CombatGrid.distance(cell, c.cell) <= AURA_RADIUS_CELLS:
			return true
	return false


## Все клетки арены, входящие в ауру боя (для визуализации зоны на земле).
func aura_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var seen: Dictionary = {}
	var radius: int = AURA_RADIUS_CELLS
	for c_variant: Variant in _combatants.values():
		var c: Combatant = c_variant as Combatant
		if not _is_standing(c):
			continue
		for dx: int in range(-radius, radius + 1):
			var rest: int = radius - absi(dx)
			for dy: int in range(-rest, rest + 1):
				var cell: Vector2i = c.cell + Vector2i(dx, dy)
				if seen.has(cell) or not ArenaLayout.is_in_bounds(cell):
					continue
				seen[cell] = true
				cells.append(cell)
	cells.sort_custom(
		func(left: Vector2i, right: Vector2i) -> bool:
			if left.y != right.y:
				return left.y < right.y
			return left.x < right.x
	)
	return cells


## Ввести в идущий бой героя, вошедшего в ауру: ближайшая свободная клетка к desired_cell.
## Герой встаёт в очередь ходов сразу после текущего активного участника и успевает сходить в этом же раунде.
## Возвращает {ok, error, cell, yaw, combatant}.
func join_hero(hero: KnaveHero, desired_cell: Vector2i) -> Dictionary:
	if status != Status.ACTIVE:
		return {"ok": false, "error": "Сейчас нет активного боя", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	if hero == null:
		return {"ok": false, "error": "Герой не найден", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	var existing: Combatant = get_hero_combatant(hero.peer_id)
	if existing != null:
		return {"ok": false, "error": "Герой уже участвует в бою", "cell": existing.cell, "yaw": existing.yaw, "combatant": existing}
	if hero.hp <= 0:
		return {"ok": false, "error": "Герой без сознания и не может вступить в бой", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	var blocked: Dictionary = _blocked_cells("")
	var cell: Vector2i = CombatGrid.nearest_free_cell(desired_cell, blocked)
	if not CombatGrid.is_free(cell, blocked):
		return {"ok": false, "error": "На арене нет свободной клетки для входа в бой", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	var c: Combatant = _make_hero(hero, cell)
	c.finished = false
	c.action_used = false
	c.movement_left = c.effective_speed()
	_combatants[c.id] = c
	_order.append(c.id)
	# В очередь ходов — сразу после текущего активного участника: герой успеет сходить в этом же раунде.
	var insert_at: int = _turn_order.size()
	if _turn_index >= 0:
		insert_at = clampi(_turn_index + 1, 0, _turn_order.size())
	_turn_order.insert(insert_at, c.id)
	var opponent: Combatant = _nearest_opponent(c)
	if opponent != null:
		_face_towards(c, opponent.cell)
	_log_add(
		"join",
		"%s входит в ауру боя и встаёт в очередь ходов (клетка (%d, %d))." % [c.display_name, cell.x, cell.y],
		c.id
	)
	changed.emit()
	return {"ok": true, "error": "", "cell": cell, "yaw": c.yaw, "combatant": c}


## Ввести в идущий бой NPC мира (M1.6). team — "heroes"/"enemies" по матрице отношений.
## NPC встаёт на ближайшую свободную клетку к desired_cell (своей текущей клетке) и в очередь
## сразу после активного участника. side_info — результат RelationshipMatrix.resolve_side().
## Возвращает {ok, error, cell, yaw, combatant}.
func join_npc(npc: WorldNpc, desired_cell: Vector2i, team: String, side_info: Dictionary = {}, emit_change: bool = true) -> Dictionary:
	if status != Status.ACTIVE:
		return {"ok": false, "error": "Сейчас нет активного боя", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	if npc == null:
		return {"ok": false, "error": "NPC не найден", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	if team != Combatant.TEAM_HEROES and team != Combatant.TEAM_ENEMIES:
		return {"ok": false, "error": "Неизвестная сторона NPC: %s" % team, "cell": desired_cell, "yaw": 0.0, "combatant": null}
	if _combatants.has(npc.id):
		return {"ok": false, "error": "NPC уже участвует в бою", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	if npc.hp <= 0:
		return {"ok": false, "error": "NPC без сознания и не может вступить в бой", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	var blocked: Dictionary = _blocked_cells("")
	var cell: Vector2i = CombatGrid.nearest_free_cell(desired_cell, blocked)
	if not CombatGrid.is_free(cell, blocked):
		return {"ok": false, "error": "На арене нет свободной клетки для входа NPC", "cell": desired_cell, "yaw": 0.0, "combatant": null}
	var c: Combatant = _make_npc(npc, cell, team)
	c.side_reason = str(side_info.get("reason", ""))
	c.side_detail = side_info.duplicate(true)
	c.finished = false
	c.action_used = false
	c.movement_left = c.effective_speed()
	_combatants[c.id] = c
	_order.append(c.id)
	if team == Combatant.TEAM_ENEMIES:
		_total_enemies += 1
	# В очередь — сразу после текущего активного участника (успеет сходить в этом же раунде).
	var insert_at: int = _turn_order.size()
	if _turn_index >= 0:
		insert_at = clampi(_turn_index + 1, 0, _turn_order.size())
	_turn_order.insert(insert_at, c.id)
	var opponent: Combatant = _nearest_opponent(c)
	if opponent != null:
		_face_towards(c, opponent.cell)
	_log_add(
		"join",
		"%s вступает в бой на стороне %s (%s; клетка (%d, %d))." % [
			c.display_name,
			"героев" if team == Combatant.TEAM_HEROES else "противников",
			RelationshipMatrix.reason_label(c.side_reason),
			cell.x, cell.y,
		],
		c.id
	)
	if emit_change:
		changed.emit()
	return {"ok": true, "error": "", "cell": cell, "yaw": c.yaw, "combatant": c}


## Забрать героев, вышедших из боя за край ауры: peer_id -> {cell: Vector2i, yaw: float}.
## Сбрасывает накопленный список (сервер возвращает этих героев в исследование).
func take_left_heroes() -> Dictionary:
	var result: Dictionary = _left_heroes.duplicate(true)
	_left_heroes.clear()
	return result


## Выход героя из боя за край ауры: без цены и без атак, герой возвращается в исследование.
## Если в строю не осталось сознательных героев — бой заканчивается исходом «герои отступили».
func _leave_encounter(c: Combatant) -> void:
	_log_add("leave", "%s выходит за край ауры и покидает бой." % c.display_name, c.id)
	_left_heroes[c.peer_id] = {"cell": c.cell, "yaw": c.yaw}
	_retreated = true
	var was_active: bool = _active_combatant_id() == c.id
	_combatants.erase(c.id)
	_order.erase(c.id)
	var idx: int = _turn_order.find(c.id)
	if idx >= 0:
		_turn_order.remove_at(idx)
		if idx <= _turn_index:
			_turn_index -= 1
	_check_end_conditions()
	if status == Status.ACTIVE and was_active:
		_advance_turn()


## --- Публичные намерения героев (вызываются только сервером) ---

## Перемещение по 4-связной сетке в пределах movement_left. to == c.cell — встать с земли (1 клетка).
func request_move(peer_id: int, to: Vector2i) -> String:
	var check: Dictionary = _validate_hero_turn(peer_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	if to == c.cell:
		if not c.prone:
			return "Герой уже в этой клетке"
		if c.movement_left < 1:
			return "Не хватает перемещения, чтобы встать (нужна 1 клетка)"
		c.movement_left -= 1
		c.prone = false
		_log_add("move", "%s встаёт с земли (1 клетка перемещения)." % c.display_name, c.id)
		changed.emit()
		return ""
	if not ArenaLayout.is_in_bounds(to):
		return "Клетка за пределами арены"
	if not ArenaLayout.is_walkable(to) or _extra_blocked_cells.has(to):
		return "Клетка занята препятствием"
	var blocked: Dictionary = _blocked_cells(c.id)
	if blocked.has(to):
		return "Клетка занята другим участником"
	var path: Array[Vector2i] = CombatGrid.shortest_path(c.cell, to, blocked)
	if path.is_empty():
		return "Путь к клетке недоступен"
	var stand_cost: int = 1 if c.prone else 0
	var cost: int = path.size() + stand_cost
	if cost > c.movement_left:
		return "Не хватает перемещения: нужно %d, осталось %d" % [cost, c.movement_left]
	var stood_up: bool = c.prone
	var delta: Vector2i = to - c.cell
	if stood_up:
		c.prone = false
	c.movement_left -= cost
	c.cell = to
	c.yaw = yaw_from_delta(delta)
	_log_add(
		"move",
		"%s перемещается в клетку (%d, %d)%s." % [c.display_name, to.x, to.y, " и встаёт с земли" if stood_up else ""],
		c.id
	)
	# Аура боя: если герой в свой ход вышел за её край (вне ауры всех остальных бойцов) — он свободен.
	if not _is_cell_in_aura_of_others(to, c.id):
		_leave_encounter(c)
	changed.emit()
	return ""


## Действие «второе перемещение»: тратит действие и добавляет скорость к остатку перемещения.
func request_second_move(peer_id: int) -> String:
	var check: Dictionary = _validate_hero_turn(peer_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	if c.arbiter_free_stunt:
		return "В этом ходу по режиму B доступен только трюк"
	if c.action_used:
		return "Действие уже использовано"
	c.action_used = true
	var gain: int = c.effective_speed()
	c.movement_left += gain
	_log_add("second_move", "%s берёт второе перемещение (+%d клеток)." % [c.display_name, gain], c.id)
	changed.emit()
	return ""


func request_attack(peer_id: int, target_id: String) -> String:
	var check: Dictionary = _validate_hero_turn(peer_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	if c.arbiter_free_stunt:
		return "В этом ходу по режиму B доступен только трюк"
	if c.action_used:
		return "Действие уже использовано"
	var t: Combatant = _combatants.get(target_id) as Combatant
	if t == null or t.team == c.team:
		return "Цель не найдена"
	var target_error: String = _validate_attack_target(c, t)
	if not target_error.is_empty():
		return target_error
	c.action_used = true
	_face_towards(c, t.cell)
	_execute_attack(c, t)
	# Преимущество Мастера по режиму B: атака не завершает действие — в этом же ходу можно сделать трюк.
	if c.arbiter_combo:
		c.arbiter_combo = false
		c.arbiter_free_stunt = true
		c.action_used = false
		if status == Status.ACTIVE:
			_log_add("arbiter", "Преимущество (режим B): %s атаковал и может совершить трюк в этом же ходу." % c.display_name, c.id, t.id)
	_check_end_conditions()
	changed.emit()
	return ""


func request_stunt(peer_id: int, stunt: String, target_id: String) -> String:
	var check: Dictionary = _validate_hero_turn(peer_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	if c.action_used and not c.arbiter_free_stunt:
		return "Действие уже использовано"
	if not STUNTS.has(stunt):
		return "Неизвестный трюк: %s" % stunt
	var t: Combatant = _combatants.get(target_id) as Combatant
	if t == null or t.team == c.team:
		return "Цель не найдена"
	if not t.alive:
		return "Цель уже мертва"
	if not t.conscious:
		return "Цель без сознания"
	if t.fled:
		return "Цель уже сбежала"
	if CombatGrid.distance(c.cell, t.cell) != 1:
		return "Для трюка цель должна быть на соседней клетке"
	var effect_text: String = ""
	var push_destination: Vector2i = t.cell
	match stunt:
		STUNT_PRONE:
			if t.prone:
				return "Цель уже сбита с ног"
			effect_text = "Цель сбита с ног."
		STUNT_DISARM:
			if t.disarmed:
				return "Цель уже обезоружена"
			if not bool(_weapon_profile(t).get("armed", false)):
				return "У цели нет оружия"
			effect_text = "Цель обезоружена."
		STUNT_PUSH:
			push_destination = t.cell + (t.cell - c.cell)
			if not ArenaLayout.is_walkable(push_destination) or _blocked_cells("").has(push_destination):
				return "Позади цели нет свободной клетки — толчок невозможен"
			effect_text = "Цель отброшена в клетку (%d, %d)." % [push_destination.x, push_destination.y]
	var defend_ability: String = KnaveRules.ABILITY_DEX if stunt == STUNT_DISARM else KnaveRules.ABILITY_STR
	var attacker_bonus: int = c.save_bonus(KnaveRules.ABILITY_STR)
	var target_defense: int = t.save_defense(defend_ability)
	var mode: String = _roll_mode(c, t, true)
	var label: String = "Трюк «%s»: %s → %s" % [str(STUNT_LABELS[stunt]), c.display_name, t.display_name]
	var roll: Dictionary = _roll_check(
		attacker_bonus, target_defense, mode, "stunt", c.actor_key(), label, 0,
		{
			"attacker": c.id, "target": t.id, "stunt": stunt,
			"ability": KnaveRules.ABILITY_STR, "defend_ability": defend_ability,
		}
	)
	c.arbiter_mode = ""
	c.action_used = true
	c.arbiter_free_stunt = false
	_face_towards(c, t.cell)
	var roll_text: String = format_roll(roll)
	if not bool(roll["success"]):
		_log_add(
			"stunt_fail",
			"%s: трюк «%s» против %s — %s. Не удался." % [c.display_name, str(STUNT_LABELS[stunt]), t.display_name, roll_text],
			c.id, t.id, roll
		)
		changed.emit()
		return ""
	match stunt:
		STUNT_PRONE:
			t.prone = true
		STUNT_DISARM:
			t.disarmed = true
		STUNT_PUSH:
			t.cell = push_destination
	_log_add(
		"stunt_success",
		"%s: трюк «%s» против %s — %s. %s" % [c.display_name, str(STUNT_LABELS[stunt]), t.display_name, roll_text, effect_text],
		c.id, t.id, roll
	)
	changed.emit()
	return ""


## Заклинание из книги: книга должна быть взята в обе руки, тратит действие, 1 раз за встречу.
func request_cast(peer_id: int, spell_uid: int, target_id: String) -> String:
	var check: Dictionary = _validate_hero_turn(peer_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	if c.arbiter_free_stunt:
		return "В этом ходу по режиму B доступен только трюк"
	if c.action_used:
		return "Действие уже использовано"
	var hero: KnaveHero = _roster.get_hero(peer_id)
	if hero == null:
		return "Герой не найден"
	var entry: InventoryEntry = hero.inventory.get_entry(spell_uid)
	if entry == null or entry.item == null or not entry.item.is_spellbook():
		return "Книга заклинаний не найдена"
	var spell_id: String = entry.item.spell_id
	if not SPELLS.has(spell_id):
		return "Заклинание не поддерживается: %s" % spell_id
	if not hero.inventory.is_held(spell_uid):
		return "Книга заклинаний должна быть в обеих руках"
	if hero.inventory.get_free_hands() > 0:
		return "Для заклинания нужны обе руки"
	if c.spell_used_uids.has(spell_uid):
		return "Это заклинание уже использовано сегодня"
	var spell: Dictionary = SPELLS[spell_id] as Dictionary
	var t: Combatant = _combatants.get(target_id) as Combatant
	if t == null:
		return "Цель не найдена"
	if t.team != str(spell["target_team"]):
		return "Это заклинание нельзя применить к этой цели"
	if t.fled or not t.alive or not t.conscious:
		return "Цель вне боя"
	var range_cells: int = int(spell["range_cells"])
	if CombatGrid.distance(c.cell, t.cell) > range_cells:
		return "Цель слишком далеко (дальность %d клеток)" % range_cells
	var spell_name: String = str(spell["name"])
	_face_towards(c, t.cell)
	match spell_id:
		SPELL_SLEEP:
			if t.asleep:
				return "Цель уже спит"
			var caster_defense: int = c.save_defense(KnaveRules.ABILITY_INT)
			var label: String = "Заклинание «%s»: %s → %s" % [spell_name, c.display_name, t.display_name]
			var save_roll: Dictionary = _roll_check(
				t.save_bonus(KnaveRules.ABILITY_CON), caster_defense, KnaveRules.MODE_NORMAL, "spell_save",
				t.actor_key(), label, 0,
				{"caster": c.id, "target": t.id, "spell_id": spell_id, "ability": KnaveRules.ABILITY_CON}
			)
			c.action_used = true
			var save_text: String = format_roll(save_roll)
			if bool(save_roll["success"]):
				_log_add(
					"spell_resist",
					"%s читает «%s» на %s — спасбросок %s, цель устояла." % [c.display_name, spell_name, t.display_name, save_text],
					c.id, t.id, save_roll
				)
			else:
				t.asleep = true
				_log_add(
					"spell",
					"%s читает «%s» на %s — спасбросок %s не удался, цель засыпает." % [c.display_name, spell_name, t.display_name, save_text],
					c.id, t.id, save_roll
				)
		SPELL_WARD:
			if t.ward_bonus > 0:
				return "Оберег уже действует на эту цель"
			c.action_used = true
			t.ward_bonus = WARD_BONUS
			_log_add(
				"spell",
				"%s читает «%s» на %s: +%d к защите брони до конца боя." % [c.display_name, spell_name, t.display_name, WARD_BONUS],
				c.id, t.id
			)
		SPELL_HASTE:
			if t.hasted:
				return "Ускорение уже действует на эту цель"
			c.action_used = true
			t.hasted = true
			# Ускоренный герой, ещё не завершивший ход в этом раунде, сразу получает добавку перемещения.
			if t.is_hero() and not t.is_out() and not t.finished:
				t.movement_left += t.speed_cells
			_log_add(
				"spell",
				"%s читает «%s» на %s: преимущество на броски атаки и двойная скорость до конца боя." % [c.display_name, spell_name, t.display_name],
				c.id, t.id
			)
		_:
			return "Заклинание не поддерживается: %s" % spell_id
	c.spell_used_uids.append(spell_uid)
	changed.emit()
	return ""


func request_end_turn(peer_id: int) -> String:
	var check: Dictionary = _validate_hero_turn(peer_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	c.finished = true
	c.movement_left = 0
	c.action_used = true
	c.arbiter_mode = ""
	c.arbiter_combo = false
	c.arbiter_free_stunt = false
	_log_add("turn_end", "%s завершает ход." % c.display_name, c.id)
	_advance_turn()
	changed.emit()
	return ""


## Разрешить герою менять экипировку (взять/убрать предмет): только в свой ход и пока действие не потрачено.
func validate_equipment_change(peer_id: int) -> String:
	var check: Dictionary = _validate_hero_turn(peer_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	if c.action_used:
		return "После действия экипировку менять нельзя"
	return ""


## --- M1.5: крючки арбитра Мастера ---

const ARBITER_STATES: Array[String] = ["none", STUNT_PRONE, STUNT_DISARM, "asleep"]


func _validate_gm_target(target_id: String) -> Dictionary:
	if status != Status.ACTIVE:
		return {"ok": false, "error": "Сейчас нет активного боя", "combatant": null}
	var c: Combatant = _combatants.get(target_id) as Combatant
	if c == null:
		return {"ok": false, "error": "Участник не найден: %s" % target_id, "combatant": null}
	if not c.alive or c.fled:
		return {"ok": false, "error": "%s вне боя" % c.display_name, "combatant": c}
	return {"ok": true, "error": "", "combatant": c}


## Мастер выдаёт преимущество/помеху на следующий бросок d20 цели (атака или трюк).
## kind: "advantage" | "disadvantage"; mode: "A" — преимущество на бросок,
## "B" — атака + трюк в одном ходу без преимущества (только героям).
func gm_grant_arbiter(target_id: String, kind: String, mode: String = "A") -> String:
	var check: Dictionary = _validate_gm_target(target_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	if not c.conscious:
		return "%s без сознания" % c.display_name
	var normalized_kind: String = str(kind).strip_edges().to_lower()
	if normalized_kind != "advantage" and normalized_kind != "disadvantage":
		return "Неизвестный вид арбитража: %s" % kind
	var normalized_mode: String = str(mode).strip_edges().to_upper()
	if normalized_kind == "advantage" and normalized_mode == "B":
		if not c.is_hero():
			return "Режим B (атака + трюк) доступен только героям"
		c.arbiter_mode = ""
		c.arbiter_combo = true
		c.arbiter_free_stunt = false
		_log_add("arbiter", "Мастер: %s получает преимущество (режим B — атака и трюк в одном ходу)." % c.display_name, c.id)
	else:
		c.arbiter_mode = KnaveRules.MODE_ADVANTAGE if normalized_kind == "advantage" else KnaveRules.MODE_DISADVANTAGE
		c.arbiter_combo = false
		_log_add(
			"arbiter",
			"Мастер: %s получает %s на следующий бросок атаки или трюка." % [
				c.display_name, "преимущество" if normalized_kind == "advantage" else "помеху"
			],
			c.id
		)
	changed.emit()
	return ""


## Снять с участника арбитражные эффекты Мастера (преимущество/помеха/режим B).
func gm_clear_arbiter(target_id: String) -> String:
	var check: Dictionary = _validate_gm_target(target_id)
	if not bool(check["ok"]):
		return str(check["error"])
	var c: Combatant = check["combatant"] as Combatant
	c.arbiter_mode = ""
	c.arbiter_combo = false
	c.arbiter_free_stunt = false
	_log_add("arbiter", "Мастер снимает арбитражные эффекты с %s." % c.display_name, c.id)
	changed.emit()
	return ""


## Проверка морали по требованию Мастера (только противник в бою). 2d6 > морали — бежит.
## Возвращает {ok, error, total, morale, fled, roll}.
func gm_force_morale(target_id: String) -> Dictionary:
	var check: Dictionary = _validate_gm_target(target_id)
	if not bool(check["ok"]):
		return {"ok": false, "error": str(check["error"]), "total": 0, "morale": 0, "fled": false, "roll": {}}
	var c: Combatant = check["combatant"] as Combatant
	if not c.uses_ai() or c.team != Combatant.TEAM_ENEMIES:
		return {"ok": false, "error": "Проверка морали доступна только противникам", "total": 0, "morale": 0, "fled": false, "roll": {}}
	if c.fled:
		return {"ok": false, "error": "%s уже сбежал" % c.display_name, "total": 0, "morale": c.morale, "fled": true, "roll": {}}
	if not c.conscious:
		return {"ok": false, "error": "%s без сознания" % c.display_name, "total": 0, "morale": c.morale, "fled": false, "roll": {}}
	if c.asleep:
		return {"ok": false, "error": "%s спит и не может бежать" % c.display_name, "total": 0, "morale": c.morale, "fled": false, "roll": {}}
	var roll: Dictionary = _roll_morale_for_combatant(c, "Мастер")
	var total: int = 0
	for die_variant: Variant in roll.get("dice", []):
		total += int(die_variant)
	changed.emit()
	return {"ok": true, "error": "", "total": total, "morale": c.morale, "fled": c.fled, "roll": roll}


## Трюк Мастера: цель делает спасбросок d20 + бонус(ability) > dc; при провале получает состояние.
## state: "none" | "prone" | "disarm" | "asleep". Возвращает {ok, error, saved, applied, roll, text}.
func gm_stunt(target_id: String, ability: String, dc: int, state: String, label: String = "") -> Dictionary:
	var check: Dictionary = _validate_gm_target(target_id)
	if not bool(check["ok"]):
		return {"ok": false, "error": str(check["error"]), "saved": false, "applied": false, "roll": {}, "text": ""}
	var c: Combatant = check["combatant"] as Combatant
	if not c.conscious:
		return {"ok": false, "error": "%s без сознания" % c.display_name, "saved": false, "applied": false, "roll": {}, "text": ""}
	var ability_key: String = KnaveRules.normalize_ability(ability)
	if ability_key.is_empty():
		return {"ok": false, "error": "Неизвестная характеристика: %s" % ability, "saved": false, "applied": false, "roll": {}, "text": ""}
	if dc < 1 or dc > 40:
		return {"ok": false, "error": "Сложность должна быть от 1 до 40", "saved": false, "applied": false, "roll": {}, "text": ""}
	var state_key: String = str(state).strip_edges().to_lower()
	if not ARBITER_STATES.has(state_key):
		return {"ok": false, "error": "Неизвестное состояние: %s" % state, "saved": false, "applied": false, "roll": {}, "text": ""}
	var stunt_label: String = label.strip_edges()
	if stunt_label.is_empty():
		stunt_label = "Трюк Мастера"
	var roll: Dictionary = _roll_check(
		c.save_bonus(ability_key), dc, KnaveRules.MODE_NORMAL, "gm_stunt_save", c.actor_key(),
		"Трюк Мастера «%s»: спасбросок %s — %s" % [stunt_label, ability_key.to_upper(), c.display_name], 0,
		{"target": c.id, "ability": ability_key, "dc": dc, "state": state_key, "label": stunt_label}
	)
	var saved: bool = bool(roll.get("success", false))
	var effect_text: String = ""
	if saved:
		effect_text = "Эффект не применён."
	else:
		match state_key:
			STUNT_PRONE:
				c.prone = true
				effect_text = "Цель сбита с ног."
			STUNT_DISARM:
				c.disarmed = true
				effect_text = "Цель обезоружена."
			"asleep":
				c.asleep = true
				effect_text = "Цель засыпает."
			_:
				effect_text = "Состояние не назначалось."
	var text: String = "Мастер: трюк «%s» против %s — %s. %s" % [stunt_label, c.display_name, format_roll(roll), effect_text]
	_log_add("arbiter", text, c.id, "", roll)
	_check_end_conditions()
	changed.emit()
	return {"ok": true, "error": "", "saved": saved, "applied": (not saved and state_key != "none"), "roll": roll, "text": text}


## Добавить запись Мастера в журнал боя (проверки/спасброски, назначенные Мастером) и разослать снапшот.
func gm_add_log(kind: String, text: String, roll: Dictionary = {}) -> void:
	if status == Status.IDLE:
		return
	if not roll.is_empty():
		var roll_id: int = int(roll.get("roll_id", 0))
		var known: bool = false
		for existing: Dictionary in _rolls:
			if int(existing.get("roll_id", 0)) == roll_id:
				known = true
				break
		if not known:
			_rolls.append(roll.duplicate(true))
	_log_add(kind, text, "", "", roll)
	changed.emit()


## --- Время боя: таймер хода героя и пошаговое исполнение ходов противников (M1.5+) ---

## Вызывается сервером каждый физический тик (60 Гц), пока бой активен и нет общей паузы Мастера.
## Если ходит герой — тикает таймер его хода (60 с, по истечении ход завершается автоматически).
## Если ходит противник — продвигается его машина состояний: пауза → шаги по клеткам → замах → удар → пауза.
## Каждое действие противника (шаг, удар) испускает changed, чтобы клиенты видели ход в реальном времени.
func step(delta: float) -> void:
	if status != Status.ACTIVE or delta <= 0.0:
		return
	var c: Combatant = get_active_combatant()
	if c == null:
		return
	if c.is_hero():
		turn_time_left = maxf(0.0, turn_time_left - delta)
		if turn_time_left > 0.0:
			return
		if c.conscious and c.alive and not c.fled and not c.finished:
			c.finished = true
			c.action_used = true
			c.movement_left = 0
			_log_add("timeout", "Время хода истекло — %s пропускает оставшиеся действия." % c.display_name, c.id)
		_advance_turn()
		changed.emit()
		return
	var remaining: float = delta
	var guard: int = 0
	while status == Status.ACTIVE and remaining > 0.0 and guard < 1000:
		guard += 1
		var enemy: Combatant = get_active_combatant()
		if enemy == null or not enemy.uses_ai():
			break
		if _enemy_timer > remaining:
			_enemy_timer -= remaining
			remaining = 0.0
			break
		remaining -= _enemy_timer
		_enemy_timer = 0.0
		_enemy_tick(enemy)
		changed.emit()
	# После паузы/удара, если ход перешёл следующему противнику, его таймер уже запущен в _advance_turn.
	# (Если remaining == 0 — просто ждём следующего тика.)


## --- Отключение игрока ---

func handle_peer_disconnected(peer_id: int) -> bool:
	if status != Status.ACTIVE:
		return false
	var c: Combatant = get_hero_combatant(peer_id)
	if c == null or c.fled:
		return false
	var was_active: bool = _active_combatant_id() == c.id
	c.fled = true
	c.finished = true
	c.movement_left = 0
	_log_add("fled", "%s покидает бой (игрок отключился)." % c.display_name, c.id)
	_check_end_conditions()
	if status == Status.ACTIVE and was_active:
		_advance_turn()
	changed.emit()
	return true


## --- Снапшот ---

func status_key() -> String:
	match status:
		Status.ACTIVE:
			return STATUS_ACTIVE
		Status.ENDED:
			return STATUS_ENDED
		_:
			return STATUS_IDLE


func get_snapshot() -> Dictionary:
	var combatants_out: Dictionary = {}
	for c_id: String in _order:
		var c: Combatant = _combatants[c_id] as Combatant
		combatants_out[c_id] = _combatant_snapshot(c)
	var blocked_out: Array[Vector2i] = []
	for cell_variant: Variant in _blocked_base.keys():
		var cell: Vector2i = cell_variant
		blocked_out.append(cell)
	var log_out: Array = []
	var log_start: int = maxi(0, _log.size() - MAX_LOG_SNAPSHOT)
	for index: int in range(log_start, _log.size()):
		log_out.append((_log[index] as Dictionary).duplicate(true))
	var rolls_out: Array = []
	var rolls_start: int = maxi(0, _rolls.size() - MAX_ROLLS_SNAPSHOT)
	for index: int in range(rolls_start, _rolls.size()):
		rolls_out.append((_rolls[index] as Dictionary).duplicate(true))
	return {
		"status": status_key(),
		"outcome": outcome,
		"encounter_id": encounter_id,
		"display_name": display_name,
		"round": round_number,
		"initiative_roll": initiative_roll,
		"active_side": active_side,
		"active_combatant_id": _active_combatant_id(),
		"turn_order": _turn_order.duplicate(),
		"turn_time_left": turn_time_left,
		"turn_time_limit": TURN_TIME_LIMIT,
		"half_extent": ArenaLayout.HALF_EXTENT,
		"blocked_cells": blocked_out,
		"aura_radius": AURA_RADIUS_CELLS,
		"aura_cells": aura_cells(),
		"order": _order.duplicate(),
		"combatants": combatants_out,
		"log": log_out,
		"log_total": _log_seq,
		"rolls": rolls_out,
	}


func _combatant_snapshot(c: Combatant) -> Dictionary:
	var profile: Dictionary = _weapon_profile(c)
	var weapon: Dictionary = {
		"item_id": str(profile.get("item_id", "")),
		"name": str(profile.get("weapon_name", UNARMED_WEAPON_NAME)),
		"damage_sides": int(profile.get("damage_sides", UNARMED_DAMAGE_SIDES)),
		"attack_mode": str(profile.get("attack_mode", "melee")),
		"range_cells": int(profile.get("range_cells", 1)),
		"ability": str(profile.get("ability", KnaveRules.ABILITY_STR)),
		"quality": int(profile.get("quality", 0)),
		"max_quality": int(profile.get("max_quality", 0)),
		"armed": bool(profile.get("armed", false)),
	}
	var reachable: Array[Vector2i] = []
	var is_active: bool = status == Status.ACTIVE and _active_combatant_id() == c.id
	var can_act: bool = (
		is_active
		and c.is_hero()
		and c.conscious and c.alive and not c.fled and not c.finished and not c.asleep
	)
	if can_act:
		reachable = _reachable_for_snapshot(c)
	return {
		"id": c.id,
		"kind": c.kind,
		"team": c.team,
		"peer_id": c.peer_id,
		"index": c.index,
		"world_npc_id": c.world_npc_id,
		"faction_id": c.faction_id,
		"side_reason": c.side_reason,
		"side_detail": c.side_detail.duplicate(true),
		"name": c.display_name,
		"cell": c.cell,
		"yaw": c.yaw,
		"hp": c.hp,
		"max_hp": c.max_hp,
		"armor_class": _armor_class(c),
		"speed_cells": c.effective_speed(),
		"movement_left": c.movement_left,
		"action_used": c.action_used,
		"finished": c.finished,
		"initiative": int(_initiative_values.get(c.id, 0)),
		"is_active": is_active,
		"conscious": c.conscious,
		"alive": c.alive,
		"fled": c.fled,
		"asleep": c.asleep,
		"prone": c.prone,
		"disarmed": c.disarmed,
		"hasted": c.hasted,
		"ward_bonus": c.ward_bonus,
		"is_leader": c.is_leader,
		"morale": c.morale,
		"hd": c.hd,
		"weapon": weapon,
		"spell": _hero_spell_view(c),
		"arbiter": {
			"mode": c.arbiter_mode,
			"combo": c.arbiter_combo,
			"free_stunt": c.arbiter_free_stunt,
		},
		"reachable": reachable,
		"can_act": can_act,
	}


func _reachable_for_snapshot(c: Combatant) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var stand_cost: int = 1 if c.prone else 0
	var steps: Dictionary = CombatGrid.reachable_cells(c.cell, maxi(0, c.movement_left - stand_cost), _blocked_cells(c.id))
	for cell_variant: Variant in steps.keys():
		var cell: Vector2i = cell_variant
		if cell != c.cell:
			result.append(cell)
	if c.prone and c.movement_left >= 1:
		result.append(c.cell)
	result.sort_custom(
		func(left: Vector2i, right: Vector2i) -> bool:
			if left.y != right.y:
				return left.y < right.y
			return left.x < right.x
	)
	return result


## --- Создание участников ---

func _make_enemy(data: EnemyData, index: int, cell: Vector2i) -> Combatant:
	var c: Combatant = Combatant.new()
	c.id = "enemy:%d" % index
	c.kind = Combatant.KIND_ENEMY
	c.team = Combatant.TEAM_ENEMIES
	c.index = index
	c.display_name = data.display_name
	c.cell = cell
	c.hp = data.hp
	c.max_hp = data.hp
	c.base_armor_class = data.armor_class
	c.armor_quality = data.armor_quality
	c.armor_max_quality = data.armor_quality
	c.hd = data.hd
	c.attack_bonus = data.effective_attack_bonus()
	c.str_bonus = data.hd
	c.dex_bonus = data.hd
	c.con_bonus = data.hd
	c.int_bonus = data.hd
	c.wis_bonus = data.hd
	c.speed_cells = data.speed_cells
	c.morale = data.morale
	c.is_leader = data.is_leader
	c.faction_id = _definition.enemy_faction_id if _definition != null else "goblins"
	c.weapon_item_id = data.id
	c.weapon_name = data.weapon_name
	c.weapon_damage_sides = data.damage_sides
	c.weapon_attack_mode = "ranged" if data.attack_mode == "ranged" else "melee"
	c.weapon_range_cells = data.effective_range_cells()
	c.weapon_quality = data.weapon_quality
	c.weapon_max_quality = data.weapon_quality
	return c


func _make_hero(hero: KnaveHero, cell: Vector2i) -> Combatant:
	var c: Combatant = Combatant.new()
	c.id = "hero:%d" % hero.peer_id
	c.kind = Combatant.KIND_HERO
	c.team = Combatant.TEAM_HEROES
	c.peer_id = hero.peer_id
	c.faction_id = "heroes"
	c.display_name = hero.display_name
	c.cell = cell
	c.hp = hero.hp
	c.max_hp = hero.max_hp
	c.base_armor_class = hero.get_armor_class()
	c.hd = hero.level
	c.str_bonus = hero.get_ability_bonus(KnaveRules.ABILITY_STR)
	c.dex_bonus = hero.get_ability_bonus(KnaveRules.ABILITY_DEX)
	c.con_bonus = hero.get_ability_bonus(KnaveRules.ABILITY_CON)
	c.int_bonus = hero.get_ability_bonus(KnaveRules.ABILITY_INT)
	c.wis_bonus = hero.get_ability_bonus(KnaveRules.ABILITY_WIS)
	c.attack_bonus = c.str_bonus
	c.speed_cells = GridMetrics.BASE_SPEED_CELLS
	c.alive = hero.hp > -1
	c.conscious = hero.hp > 0
	return c


## M1.6: боец из мирного NPC (WorldNpc), втянутого в бой на стороне heroes/enemies.
## Стат-блок Knave: HD, HP, ЗЩ, атака, урон dX, мораль; спасброски +HD.
func _make_npc(npc: WorldNpc, cell: Vector2i, team: String) -> Combatant:
	var c: Combatant = Combatant.new()
	c.id = npc.id
	c.kind = Combatant.KIND_NPC
	c.team = team
	c.world_npc_id = npc.id
	c.faction_id = npc.faction_id
	c.index = _order.size()
	c.display_name = npc.display_name
	c.cell = cell
	c.hp = npc.hp
	c.max_hp = npc.max_hp
	c.base_armor_class = npc.armor_class
	c.armor_quality = 0
	c.armor_max_quality = 0
	c.hd = npc.hd
	c.attack_bonus = npc.attack_bonus
	c.str_bonus = npc.hd
	c.dex_bonus = npc.hd
	c.con_bonus = npc.hd
	c.int_bonus = npc.hd
	c.wis_bonus = npc.hd
	c.speed_cells = GridMetrics.BASE_SPEED_CELLS
	c.morale = npc.morale
	c.is_leader = false
	c.weapon_item_id = npc.archetype_id
	c.weapon_name = "оружие (%s)" % npc.display_name
	c.weapon_damage_sides = npc.damage_sides
	c.weapon_attack_mode = "melee"
	c.weapon_range_cells = 1
	c.weapon_quality = 0
	c.weapon_max_quality = 0
	c.alive = npc.hp > -1
	c.conscious = npc.hp > 0
	if npc.yaw != 0.0:
		c.yaw = npc.yaw
	return c


func _grant_found_spellbook(book_id: String) -> void:
	var item: ItemData = ContentDB.get_item(book_id)
	if item == null or not item.is_spellbook():
		return
	# Сначала сознательные герои, затем остальные — в порядке ростера; только участники боя (аура боя).
	var heroes: Array[KnaveHero] = _roster.get_heroes()
	for pass_index: int in range(2):
		for hero: KnaveHero in heroes:
			var c: Combatant = get_hero_combatant(hero.peer_id)
			if c == null:
				continue
			if pass_index == 0 and hero.hp <= 0:
				continue
			if hero.inventory.count_item(book_id) > 0:
				continue
			var entry: InventoryEntry = hero.inventory.add_item(item)
			if entry != null:
				_log_add(
					"find",
					"Партия находит «%s» — книга достаётся %s (1 слот, в рюкзаке; чтобы колдовать, возьмите её в обе руки)." % [item.display_name, hero.display_name],
					c.id
				)
				return
	_log_add("find_skip", "Находка «%s» остаётся лежать: нет героя со свободным слотом (или такая книга уже есть)." % item.display_name)


## --- Раунд, индивидуальная инициатива, ходы (M1.5+) ---

## Ускорить/замедлить ход противников (1.0 — обычный темп; тесты и E2E используют меньшее значение).
func set_pacing_scale(scale: float) -> void:
	pacing_scale = maxf(0.0, scale)


func _paced(base_seconds: float) -> float:
	return maxf(0.0, base_seconds * pacing_scale)


## Сортировка инициативы: d6 по убыванию, при равенстве — выше бонус DEX,
## затем герои раньше противников, затем порядок в ростере/индексе.
static func _initiative_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["roll"]) != int(b["roll"]):
		return int(a["roll"]) > int(b["roll"])
	if int(a["dex"]) != int(b["dex"]):
		return int(a["dex"]) > int(b["dex"])
	if bool(a["is_hero"]) != bool(b["is_hero"]):
		return bool(a["is_hero"])
	return int(a["index"]) < int(b["index"])


## id активного участника (чья сейчас очередь хода); "" — ходов нет (бой окончен/не начат).
func _active_combatant_id() -> String:
	if status != Status.ACTIVE or _turn_index < 0 or _turn_index >= _turn_order.size():
		return ""
	var id: String = _turn_order[_turn_index]
	return id if _combatants.has(id) else ""


## Активный участник (чья сейчас очередь хода) или null.
func get_active_combatant() -> Combatant:
	var id: String = _active_combatant_id()
	if id.is_empty():
		return null
	return _combatants.get(id) as Combatant


## Бросок инициативы участника в текущем раунде (0, если не бросался).
func _initiative_of(c: Combatant) -> int:
	if c == null:
		return 0
	return int(_initiative_values.get(c.id, 0))


func _begin_round() -> void:
	round_number += 1
	_turn_order.clear()
	_turn_index = -1
	_initiative_values.clear()
	_enemy_phase = ""
	_enemy_timer = 0.0
	_enemy_target_id = ""
	_enemy_move_path.clear()
	turn_time_left = 0.0
	# В начале раунда у всех участников сбрасываются ресурсы хода (движение/действие/флаг завершения).
	for c_variant: Variant in _combatants.values():
		var c: Combatant = c_variant as Combatant
		if c.is_out():
			c.finished = true
			c.movement_left = 0
			c.action_used = true
			c.arbiter_mode = ""
			c.arbiter_combo = false
			c.arbiter_free_stunt = false
			continue
		c.finished = false
		c.action_used = false
		c.movement_left = c.effective_speed()
		# Арбитражные эффекты Мастера (преимущество/помеха/режим B) НЕ сбрасываются в начале раунда:
		# они действуют до следующего броска атаки/трюка цели, отмены Мастером или завершения хода героя.
		# Так Мастер может выдать преимущество противнику в фазе героев — оно сработает в фазе противников.
	# Инициатива: тестовый/отладочный фиксированный порядок или честные броски d6 каждым участником.
	if not turn_order_override.is_empty():
		for id_variant: Variant in turn_order_override:
			var id: String = str(id_variant)
			if _combatants.has(id) and not _turn_order.has(id):
				_turn_order.append(id)
		for id: String in _order:
			if not _turn_order.has(id):
				_turn_order.append(id)
		for id: String in _turn_order:
			_initiative_values[id] = 0
		initiative_roll = 0
		_log_add("initiative", "Раунд %d. Порядок ходов: %s." % [round_number, _turn_order_text()])
		return
	var entries: Array[Dictionary] = []
	var index: int = 0
	for c_id: String in _order:
		var c: Combatant = _combatants[c_id] as Combatant
		if c.is_out():
			index += 1
			continue
		var roll: Dictionary = _roll_dice(
			6, 1, "initiative", c.actor_key(),
			"Инициатива: %s (раунд %d)" % [c.display_name, round_number],
			{"round": round_number, "combatant": c.id}
		)
		var dice: Array = roll.get("dice", [])
		var value: int = int(dice[0]) if not dice.is_empty() else 1
		_initiative_values[c.id] = value
		entries.append({"id": c.id, "roll": value, "dex": c.dex_bonus, "is_hero": c.is_hero(), "index": index})
		index += 1
	entries.sort_custom(_initiative_before)
	for entry: Dictionary in entries:
		_turn_order.append(str(entry["id"]))
	initiative_roll = int(entries[0]["roll"]) if not entries.is_empty() else 0
	_log_add("initiative", "Раунд %d. Инициатива: %s." % [round_number, _turn_order_text()])


func _turn_order_text() -> String:
	var parts: Array[String] = []
	for c_id: String in _turn_order:
		var c: Combatant = _combatants.get(c_id) as Combatant
		if c == null:
			continue
		if turn_order_override.is_empty():
			parts.append("%s %d" % [c.display_name, _initiative_of(c)])
		else:
			parts.append(c.display_name)
	return ", ".join(parts)


## Передать ход следующему участнику по порядку инициативы. Пропускает выбывших и спящих.
## Когда порядок раунда исчерпан — начинает новый раунд (новые броски инициативы).
## Если следующий участник — противник, запускает его пошаговый ход (дальше его двигает step()).
func _advance_turn() -> void:
	if status != Status.ACTIVE:
		return
	_enemy_phase = ""
	_enemy_timer = 0.0
	_enemy_target_id = ""
	_enemy_move_path.clear()
	turn_time_left = 0.0
	var guard: int = 0
	while status == Status.ACTIVE and guard < MAX_ROUNDS_PER_ADVANCE:
		guard += 1
		_turn_index += 1
		if _turn_index >= _turn_order.size():
			_begin_round()
			continue
		var c: Combatant = _combatants.get(_turn_order[_turn_index]) as Combatant
		if c == null or c.is_out():
			continue
		if c.asleep:
			c.finished = true
			_log_add("skip", "%s спит и пропускает ход." % c.display_name, c.id)
			continue
		active_side = c.team
		if c.is_hero():
			c.finished = false
			c.action_used = false
			c.movement_left = c.effective_speed()
			turn_time_left = TURN_TIME_LIMIT
			return
		_start_enemy_turn(c)
		return
	if status == Status.ACTIVE:
		_end_encounter(OUTCOME_STALEMATE)


## --- Ход противника в реальном времени (машина состояний) ---

func _start_enemy_turn(c: Combatant) -> void:
	_enemy_phase = "think"
	_enemy_timer = _paced(ENEMY_THINK_DELAY)
	_enemy_target_id = ""
	_enemy_move_path.clear()
	# Любой не-герой (противник встречи или втянутый NPC) атакует ближайшего противника по команде.
	var target: Combatant = _nearest_opponent(c)
	if target == null:
		return
	_enemy_target_id = target.id
	var reach: int = _enemy_attack_reach(c)
	if CombatGrid.distance(c.cell, target.cell) > reach:
		_enemy_move_path = _enemy_path_to_reach(c, target, reach)


## Дальность атаки противника: стрелок в ближнем бою бьёт без оружия (1 клетка), иначе — дальность оружия.
func _enemy_attack_reach(c: Combatant) -> int:
	var profile: Dictionary = _weapon_profile(c)
	if str(profile["attack_mode"]) == "ranged" and not _is_engaged(c):
		return int(profile["range_cells"])
	return 1


## Маршрут противника к ближайшей клетке, откуда он достаёт цель (не длиннее его перемещения).
func _enemy_path_to_reach(c: Combatant, target: Combatant, reach: int) -> Array[Vector2i]:
	var empty: Array[Vector2i] = []
	if c.movement_left <= 0:
		return empty
	var blocked: Dictionary = _blocked_cells(c.id)
	var candidates: Array[Vector2i] = CombatGrid.cells_within_reach(target.cell, reach, blocked)
	var best_path: Array[Vector2i] = []
	for cell: Vector2i in candidates:
		var path: Array[Vector2i] = CombatGrid.shortest_path(c.cell, cell, blocked)
		if path.is_empty():
			continue
		if best_path.is_empty() or path.size() < best_path.size():
			best_path = path
	if best_path.is_empty():
		return empty
	var steps: int = mini(c.movement_left, best_path.size())
	var result: Array[Vector2i] = []
	for i: int in range(steps):
		result.append(best_path[i])
	return result


## Один шаг машины состояний хода противника (step вызывает его, когда истёк _enemy_timer):
## "think" (пауза-осмотреться) → "move" (по одной клетке за шаг) → "windup" (замах) → удар → "recover" → конец хода.
func _enemy_tick(c: Combatant) -> void:
	match _enemy_phase:
		"think":
			if not _enemy_move_path.is_empty():
				_enemy_phase = "move"
				_enemy_timer = _paced(ENEMY_MOVE_STEP_DELAY)
				return
			_enemy_phase = "windup"
			_enemy_timer = _paced(ENEMY_WINDUP_DELAY)
		"move":
			if _enemy_move_path.is_empty():
				_enemy_phase = "windup"
				_enemy_timer = _paced(ENEMY_WINDUP_DELAY)
				return
			var next_cell: Vector2i = _enemy_move_path.pop_front()
			var old_cell: Vector2i = c.cell
			c.cell = next_cell
			c.movement_left = maxi(0, c.movement_left - 1)
			c.yaw = yaw_from_delta(next_cell - old_cell)
			_log_add("move", "%s перемещается в клетку (%d, %d)." % [c.display_name, next_cell.x, next_cell.y], c.id)
			if _enemy_move_path.is_empty():
				_enemy_phase = "windup"
				_enemy_timer = _paced(ENEMY_WINDUP_DELAY)
			else:
				_enemy_timer = _paced(ENEMY_MOVE_STEP_DELAY)
		"windup":
			_enemy_phase = "recover"
			_enemy_timer = _paced(ENEMY_RECOVER_DELAY)
			_enemy_strike(c)
		"recover":
			_end_enemy_turn(c)
		_:
			_end_enemy_turn(c)


## Удар противника в фазе "windup": цель перепроверяется (могла выбыть), стрелок в ближнем бою бьёт d2.
func _enemy_strike(c: Combatant) -> void:
	if status != Status.ACTIVE:
		return
	var target: Combatant = _combatants.get(_enemy_target_id) as Combatant
	if target == null or not target.conscious or not target.alive or target.fled:
		return
	var profile: Dictionary = _weapon_profile(c)
	var effective_profile: Dictionary = profile
	var reach: int = 1
	if str(profile["attack_mode"]) == "ranged":
		if _is_engaged(c):
			# Стрелок в ближнем бою не может стрелять — дерётся без оружия.
			effective_profile = _unarmed_profile()
			reach = 1
		else:
			reach = int(profile["range_cells"])
	if CombatGrid.distance(c.cell, target.cell) > reach:
		return
	c.action_used = true
	_face_towards(c, target.cell)
	_execute_attack(c, target, effective_profile)
	_check_end_conditions()


func _end_enemy_turn(c: Combatant) -> void:
	c.finished = true
	c.action_used = true
	c.movement_left = 0
	_advance_turn()


func _nearest_hero(from_cell: Vector2i) -> Combatant:
	var best: Combatant = null
	var best_distance: int = 1 << 30
	for c_id: String in _order:
		var c: Combatant = _combatants[c_id] as Combatant
		if not c.is_hero() or not c.conscious or not c.alive or c.fled:
			continue
		var dist: int = CombatGrid.distance(from_cell, c.cell)
		if dist < best_distance:
			best_distance = dist
			best = c
	return best


func _nearest_opponent(c: Combatant) -> Combatant:
	var best: Combatant = null
	var best_distance: int = 1 << 30
	for c_id: String in _order:
		var other: Combatant = _combatants[c_id] as Combatant
		if other.team == c.team or not other.conscious or not other.alive or other.fled:
			continue
		var dist: int = CombatGrid.distance(c.cell, other.cell)
		if dist < best_distance:
			best_distance = dist
			best = other
	return best


# --- Валидация ---

func _validate_hero_turn(peer_id: int) -> Dictionary:
	if status != Status.ACTIVE:
		return {"ok": false, "error": "Сейчас нет активного боя", "combatant": null}
	var c: Combatant = get_hero_combatant(peer_id)
	if c == null:
		return {"ok": false, "error": "Ваш герой не участвует в бою", "combatant": null}
	if not c.alive:
		return {"ok": false, "error": "Герой погиб", "combatant": c}
	if not c.conscious:
		return {"ok": false, "error": "Герой без сознания и не может действовать", "combatant": c}
	if c.fled:
		return {"ok": false, "error": "Герой вне боя", "combatant": c}
	if c.finished:
		return {"ok": false, "error": "Ход уже завершён", "combatant": c}
	if _active_combatant_id() != c.id:
		var active: Combatant = get_active_combatant()
		if active != null and active.uses_ai():
			if active.team == Combatant.TEAM_ENEMIES:
				return {"ok": false, "error": "Сейчас ходят противники", "combatant": c}
			return {"ok": false, "error": "Сейчас ход другого участника", "combatant": c}
		return {"ok": false, "error": "Сейчас не ваш ход", "combatant": c}
	return {"ok": true, "error": "", "combatant": c}


func _validate_attack_target(c: Combatant, t: Combatant) -> String:
	if not t.alive:
		return "Цель уже мертва"
	if not t.conscious:
		return "Цель без сознания"
	if t.fled:
		return "Цель уже сбежала"
	var profile: Dictionary = _weapon_profile(c)
	var attack_mode: String = str(profile["attack_mode"])
	var reach: int = int(profile["range_cells"])
	var dist: int = CombatGrid.distance(c.cell, t.cell)
	if attack_mode == "ranged":
		if _is_engaged(c):
			return "Стрелок вовлечён в ближний бой и не может стрелять"
		if dist > reach:
			return "Цель слишком далеко (дальность %d клеток, до цели %d)" % [reach, dist]
	elif dist != 1:
		return "Цель не в пределах досягаемости (нужна соседняя клетка, до цели %d)" % dist
	return ""


## Вовлечён ли участник в ближний бой: рядом (Манхэттен 1) есть сознательный противник.
func _is_engaged(c: Combatant) -> bool:
	for other_variant: Variant in _combatants.values():
		var other: Combatant = other_variant as Combatant
		if other.team == c.team or other.fled or not other.alive or not other.conscious:
			continue
		if CombatGrid.distance(c.cell, other.cell) == 1:
			return true
	return false


func _blocked_cells(exclude_id: String) -> Dictionary:
	var blocked: Dictionary = _blocked_base.duplicate()
	for other_variant: Variant in _combatants.values():
		var other: Combatant = other_variant as Combatant
		if other.id == exclude_id or other.fled:
			continue
		blocked[other.cell] = true
	return blocked


# --- Профили оружия, защита брони, заклинания ---

func _weapon_profile(c: Combatant) -> Dictionary:
	if c.is_hero():
		if c.disarmed:
			return _unarmed_profile()
		var hero: KnaveHero = _roster.get_hero(c.peer_id)
		if hero != null:
			for entry: InventoryEntry in hero.inventory.get_held_entries():
				if entry.item != null and entry.item.is_weapon():
					var ranged: bool = entry.item.attack_mode == "ranged"
					return {
						"ok": true, "error": "", "armed": true,
						"ability": KnaveRules.ABILITY_WIS if ranged else KnaveRules.ABILITY_STR,
						"attack_mode": "ranged" if ranged else "melee",
						"range_cells": entry.item.attack_range_cells(),
						"damage_sides": maxi(1, entry.item.damage_sides),
						"weapon_uid": entry.uid,
						"item_id": entry.item.id,
						"weapon_name": entry.item.display_name,
						"quality": entry.quality,
						"max_quality": entry.item.max_quality,
					}
		return _unarmed_profile()
	if c.disarmed or c.weapon_damage_sides <= 0 or (c.weapon_max_quality > 0 and c.weapon_quality <= 0):
		return _unarmed_profile()
	var enemy_ranged: bool = c.weapon_attack_mode == "ranged"
	return {
		"ok": true, "error": "", "armed": true,
		"ability": KnaveRules.ABILITY_STR,
		"attack_mode": "ranged" if enemy_ranged else "melee",
		"range_cells": maxi(1, c.weapon_range_cells) if enemy_ranged else 1,
		"damage_sides": maxi(1, c.weapon_damage_sides),
		"weapon_uid": 0,
		"item_id": c.weapon_item_id,
		"weapon_name": c.weapon_name,
		"quality": c.weapon_quality,
		"max_quality": c.weapon_max_quality,
	}


static func _unarmed_profile() -> Dictionary:
	return {
		"ok": true, "error": "", "armed": false,
		"ability": KnaveRules.ABILITY_STR,
		"attack_mode": "melee",
		"range_cells": 1,
		"damage_sides": UNARMED_DAMAGE_SIDES,
		"weapon_uid": 0,
		"item_id": "",
		"weapon_name": UNARMED_WEAPON_NAME,
		"quality": 0,
		"max_quality": 0,
	}


func _armor_class(c: Combatant) -> int:
	if c.is_hero():
		var hero: KnaveHero = _roster.get_hero(c.peer_id)
		if hero != null:
			return hero.get_armor_class() + c.ward_bonus
	return c.base_armor_class + c.ward_bonus


func _hero_spell_view(c: Combatant) -> Dictionary:
	if not c.is_hero():
		return {}
	var hero: KnaveHero = _roster.get_hero(c.peer_id)
	if hero == null:
		return {}
	var first_entry: InventoryEntry = null
	var held_entry: InventoryEntry = null
	for entry: InventoryEntry in hero.inventory.get_entries():
		if entry.item == null or not entry.item.is_spellbook():
			continue
		if first_entry == null:
			first_entry = entry
		if hero.inventory.is_held(entry.uid):
			held_entry = entry
			break
	var chosen: InventoryEntry = held_entry if held_entry != null else first_entry
	if chosen == null or chosen.item == null:
		return {}
	var spell_id: String = chosen.item.spell_id
	var spell_data: Dictionary = SPELLS.get(spell_id, {}) as Dictionary
	var in_hands: bool = held_entry != null and hero.inventory.get_free_hands() == 0
	return {
		"uid": chosen.uid,
		"spell_id": spell_id,
		"name": str(spell_data.get("name", spell_id)),
		"used": c.spell_used_uids.has(chosen.uid),
		"in_hands": in_hands,
	}


# --- Боевые резолверы ---

func _roll_mode(attacker: Combatant, target: Combatant, melee: bool) -> String:
	# Арбитраж Мастера имеет приоритет над автоматическими источниками преимущества/помехи.
	if not attacker.arbiter_mode.is_empty():
		return KnaveRules.normalize_mode(attacker.arbiter_mode)
	var advantage: bool = (melee and target.prone) or target.asleep or target.disarmed or attacker.hasted
	var disadvantage: bool = attacker.prone
	if advantage and not disadvantage:
		return KnaveRules.MODE_ADVANTAGE
	if disadvantage and not advantage:
		return KnaveRules.MODE_DISADVANTAGE
	return KnaveRules.MODE_NORMAL


## Атака по правилам Knave. profile_override используется ИИ для стрелка, застигнутого в ближнем бою.
func _execute_attack(c: Combatant, t: Combatant, profile_override: Dictionary = {}) -> Dictionary:
	var profile: Dictionary = profile_override if not profile_override.is_empty() else _weapon_profile(c)
	var ability: String = str(profile["ability"])
	var attack_mode: String = str(profile["attack_mode"])
	var bonus: int = c.save_bonus(ability) if c.is_hero() else c.effective_attack_bonus()
	var target_ac: int = _armor_class(t)
	var mode: String = _roll_mode(c, t, attack_mode == "melee")
	var label: String = "Атака: %s → %s (%s)" % [c.display_name, t.display_name, str(profile["weapon_name"])]
	var roll: Dictionary = _roll_check(
		bonus, target_ac, mode, "attack", c.actor_key(), label, 0,
		{
			"attacker": c.id, "target": t.id, "ability": ability, "attack_mode": attack_mode,
			"weapon_item_id": str(profile["item_id"]), "target_armor_class": target_ac,
		}
	)
	# Арбитражный режим Мастера расходуется на этот бросок.
	c.arbiter_mode = ""
	var roll_text: String = format_roll(roll)
	var result: Dictionary = {"hit": false, "critical": false, "fumble": false, "damage": 0, "roll": roll, "target_defeated": false}
	if bool(roll["is_natural_1"]):
		result["fumble"] = true
		var fumble_text: String = _degrade_attacker_weapon(c)
		var miss_text: String = "%s: %s — промах!" % [c.display_name, roll_text]
		if not fumble_text.is_empty():
			miss_text += " " + fumble_text
		_log_add("attack_miss", miss_text, c.id, t.id, roll)
		return result
	if not bool(roll["success"]):
		_log_add("attack_miss", "%s: %s — промах." % [c.display_name, roll_text], c.id, t.id, roll)
		return result
	result["hit"] = true
	var critical: bool = bool(roll["is_natural_20"])
	result["critical"] = critical
	var dice_count: int = 2 if critical else 1
	var damage_sides: int = int(profile["damage_sides"])
	var damage_roll: Dictionary = _roll_dice(
		damage_sides, dice_count, "damage", c.actor_key(),
		"Урон: %s → %s" % [c.display_name, t.display_name],
		{"attacker": c.id, "target": t.id, "critical": critical, "damage_sides": damage_sides}
	)
	var damage: int = 0
	for die_variant: Variant in damage_roll.get("dice", []):
		damage += int(die_variant)
	result["damage"] = damage
	var text: String = "%s: %s — попадание%s, урон %d (%s)." % [
		c.display_name, roll_text, " (крит!)" if critical else "", damage, _format_dice(damage_roll)
	]
	if critical:
		var armor_text: String = _degrade_target_armor(t)
		if not armor_text.is_empty():
			text += " " + armor_text
	_log_add("attack_crit" if critical else "attack_hit", text, c.id, t.id, roll, damage_roll)
	_apply_damage(t, damage, c)
	result["target_defeated"] = not t.alive or not t.conscious
	return result


func _apply_damage(t: Combatant, amount: int, source: Combatant = null) -> void:
	if amount <= 0:
		return
	var source_id: String = source.id if source != null else ""
	t.hp -= amount
	if t.is_hero():
		var hero: KnaveHero = _roster.get_hero(t.peer_id)
		if hero != null:
			hero.hp = t.hp
	elif t.is_npc() and source != null and npc_damaged_callback.is_valid():
		# Прямое нападение стороны на NPC — вход в матрицу отношений (уровень «угроза»).
		npc_damaged_callback.call(t.world_npc_id, source.team)
	var woke: bool = false
	if t.asleep and t.hp > 0:
		t.asleep = false
		woke = true
	if t.hp <= -1:
		if t.alive or t.conscious:
			t.alive = false
			t.conscious = false
			t.asleep = false
			_log_add("death", "%s погибает (HP %d)." % [t.display_name, t.hp], t.id, source_id)
	elif t.hp == 0:
		if t.conscious:
			t.conscious = false
			t.asleep = false
			_log_add("unconscious", "%s теряет сознание (0 HP)." % t.display_name, t.id, source_id)
	elif woke:
		_log_add("wake", "%s просыпается от урона." % t.display_name, t.id, source_id)
	if status == Status.ACTIVE and t.uses_ai() and t.team == Combatant.TEAM_ENEMIES:
		_handle_morale_triggers(t)
	_check_end_conditions()


func _degrade_attacker_weapon(c: Combatant) -> String:
	if c.uses_ai():
		if c.weapon_max_quality > 0 and c.weapon_quality > 0:
			c.weapon_quality -= 1
			if c.weapon_quality <= 0:
				return "Оружие (%s) сломано." % c.weapon_name
			return "Оружие (%s) теряет качество (%d/%d)." % [c.weapon_name, c.weapon_quality, c.weapon_max_quality]
		return ""
	var hero: KnaveHero = _roster.get_hero(c.peer_id)
	if hero == null:
		return ""
	var profile: Dictionary = _weapon_profile(c)
	var uid: int = int(profile["weapon_uid"])
	if uid <= 0:
		return ""
	var weapon_name: String = str(profile["weapon_name"])
	var res: Dictionary = hero.inventory.damage_quality(uid, 1)
	if not bool(res.get("ok", false)):
		return ""
	if bool(res.get("destroyed", false)):
		return "Оружие (%s) уничтожено (качество 0)." % weapon_name
	return "Оружие (%s) теряет качество (%d)." % [weapon_name, int(res.get("quality", 0))]


func _degrade_target_armor(t: Combatant) -> String:
	if t.is_hero():
		var hero: KnaveHero = _roster.get_hero(t.peer_id)
		if hero == null:
			return ""
		var armor: InventoryEntry = hero.inventory.get_worn_armor()
		if armor == null or armor.item == null:
			return ""
		var armor_name: String = armor.item.display_name
		var armor_max: int = armor.item.max_quality
		var res: Dictionary = hero.inventory.damage_quality(armor.uid, 1)
		if not bool(res.get("ok", false)):
			return ""
		if bool(res.get("destroyed", false)):
			return "Броня (%s) уничтожена (качество 0)." % armor_name
		return "Броня (%s) теряет качество (%d/%d)." % [armor_name, int(res.get("quality", 0)), armor_max]
	if t.armor_max_quality > 0 and t.armor_quality > 0:
		t.armor_quality -= 1
		if t.armor_quality <= 0:
			t.base_armor_class = KnaveRules.BASE_ARMOR_DEFENSE
			return "Броня противника уничтожена (качество 0), защита брони падает до %d." % KnaveRules.BASE_ARMOR_DEFENSE
		return "Броня противника теряет качество (%d/%d)." % [t.armor_quality, t.armor_max_quality]
	return ""


# --- Мораль и исход ---

func _handle_morale_triggers(t: Combatant) -> void:
	# 1. Погиб лидер.
	if t.is_leader and not t.alive and not _leader_death_checked:
		_leader_death_checked = true
		_roll_morale_for_group("лидер погиб")
	# 2. Побеждена половина отряда (или больше).
	if not _morale_half_triggered and _total_enemies > 0:
		var out_count: int = 0
		for c_variant: Variant in _combatants.values():
			var c: Combatant = c_variant as Combatant
			if c.uses_ai() and c.team == Combatant.TEAM_ENEMIES and c.is_out():
				out_count += 1
		if out_count * 2 >= _total_enemies:
			_morale_half_triggered = true
			_roll_morale_for_group("половина отряда побеждена")
	# 3. Одиночная цель на половине HP или ниже.
	if (
		t.conscious and t.alive and not t.fled and not t.morale_half_checked
		and t.max_hp > 0 and t.hp * 2 <= t.max_hp
	):
		t.morale_half_checked = true
		_roll_morale_for_combatant(t, "тяжело ранен")


func _roll_morale_for_group(reason: String) -> void:
	for c_id: String in _order.duplicate():
		var c: Combatant = _combatants[c_id] as Combatant
		if c.uses_ai() and c.team == Combatant.TEAM_ENEMIES and c.conscious and c.alive and not c.fled and not c.asleep:
			_roll_morale_for_combatant(c, reason)
		if status != Status.ACTIVE:
			return


## Проверка морали: 2d6 строго выше рейтинга — противник бежит. Возвращает запись броска или {}.
func _roll_morale_for_combatant(c: Combatant, reason: String) -> Dictionary:
	if not c.uses_ai() or c.team != Combatant.TEAM_ENEMIES or c.fled or not c.conscious or not c.alive or c.asleep:
		return {}
	var roll: Dictionary = _roll_dice(
		6, 2, "morale", c.id, "Мораль: %s (%s)" % [c.display_name, reason],
		{"enemy": c.id, "reason": reason, "morale_rating": c.morale}
	)
	var total: int = 0
	for die_variant: Variant in roll.get("dice", []):
		total += int(die_variant)
	var flees: bool = total > c.morale
	var text: String = "Мораль %s (%s): %s = %d %s %d — %s" % [
		c.display_name, reason, _format_dice(roll), total, ">" if flees else "≤", c.morale,
		"бежит!" if flees else "держится."
	]
	if flees:
		c.fled = true
		c.finished = true
		c.movement_left = 0
	_log_add("morale", text, c.id, "", roll)
	_check_end_conditions()
	return roll


func _check_end_conditions() -> void:
	if status != Status.ACTIVE:
		return
	var heroes_standing: bool = false
	var enemies_standing: bool = false
	for c_variant: Variant in _combatants.values():
		var c: Combatant = c_variant as Combatant
		if c.conscious and c.alive and not c.fled:
			if c.team == Combatant.TEAM_HEROES:
				heroes_standing = true
			else:
				enemies_standing = true
	if not enemies_standing:
		_end_encounter(OUTCOME_VICTORY)
	elif not heroes_standing:
		# Если герои вышли из боя за край ауры — они отступили, а не потерпели поражение.
		_end_encounter(OUTCOME_RETREAT if _retreated else OUTCOME_DEFEAT)


func _end_encounter(outcome_value: String) -> void:
	status = Status.ENDED
	outcome = outcome_value
	active_side = ""
	turn_time_left = 0.0
	_turn_index = -1
	_enemy_phase = ""
	_enemy_timer = 0.0
	_enemy_target_id = ""
	_enemy_move_path.clear()
	for c_variant: Variant in _combatants.values():
		var c: Combatant = c_variant as Combatant
		c.finished = true
		c.movement_left = 0
	var text: String = "Бой окончен."
	if outcome_value == OUTCOME_VICTORY:
		text = "Победа героев!"
	elif outcome_value == OUTCOME_DEFEAT:
		text = "Поражение героев."
	elif outcome_value == OUTCOME_RETREAT:
		text = "Герои отступили."
	elif outcome_value == OUTCOME_STALEMATE:
		text = "Бой окончен без победителя."
	_log_add("outcome", text)


func _count_team(team: String) -> int:
	var count: int = 0
	for c_variant: Variant in _combatants.values():
		var c: Combatant = c_variant as Combatant
		if c.team == team:
			count += 1
	return count


# --- Броски, журнал, форматирование ---

func _roll_check(
	bonus: int, target: int, mode: String, kind: String, actor: String, label: String,
	modifier: int = 0, extra: Dictionary = {}
) -> Dictionary:
	var roll: Dictionary = _dice.roll_check(bonus, target, mode, kind, actor, label, modifier, extra)
	_rolls.append(roll.duplicate(true))
	return roll


func _roll_dice(sides: int, count: int, kind: String, actor: String, label: String, extra: Dictionary = {}) -> Dictionary:
	_dice.roll_dice(sides, count, kind, actor, label, extra)
	var entry: Dictionary = _dice.get_last_roll()
	_rolls.append(entry.duplicate(true))
	return entry


func _log_add(
	kind: String, text: String, actor_id: String = "", target_id: String = "",
	roll: Dictionary = {}, second_roll: Dictionary = {}
) -> void:
	_log_seq += 1
	var roll_ids: Array[int] = []
	if not roll.is_empty():
		roll_ids.append(int(roll.get("roll_id", 0)))
	if not second_roll.is_empty():
		roll_ids.append(int(second_roll.get("roll_id", 0)))
	_log.append({
		"seq": _log_seq,
		"round": round_number,
		"kind": kind,
		"text": text,
		"actor": actor_id,
		"target": target_id,
		"roll_ids": roll_ids,
	})
	while _log.size() > MAX_LOG_STORED:
		_log.pop_front()


## Человекочитаемая запись броска d20 (с целью) или обычных костей.
static func format_roll(roll: Dictionary) -> String:
	if roll.is_empty():
		return ""
	if bool(roll.get("has_target", false)):
		var dice_parts: Array[String] = []
		for die_variant: Variant in roll.get("dice", []):
			dice_parts.append(str(int(die_variant)))
		var mode: String = str(roll.get("mode", KnaveRules.MODE_NORMAL))
		var mode_text: String = ""
		if mode == KnaveRules.MODE_ADVANTAGE:
			mode_text = " с преимуществом"
		elif mode == KnaveRules.MODE_DISADVANTAGE:
			mode_text = " с помехой"
		var text: String = "d20 [%s]%s %s" % ["+".join(dice_parts), mode_text, signed(int(roll.get("bonus", 0)))]
		var modifier: int = int(roll.get("modifier", 0))
		if modifier != 0:
			text += " %s" % signed(modifier)
		var success: bool = bool(roll.get("success", false))
		text += " = %d %s %d (%s)" % [
			int(roll.get("total", 0)), ">" if success else "≤", int(roll.get("target", 0)),
			"успех" if success else "провал"
		]
		return text
	return _format_dice(roll)


static func _format_dice(roll: Dictionary) -> String:
	var sides: int = int(roll.get("sides", 0))
	var dice: Array = roll.get("dice", [])
	var total: int = 0
	for die_variant: Variant in dice:
		total += int(die_variant)
	return "%dd%d [%s] = %d" % [dice.size(), sides, _dice_csv(dice), total]


static func _dice_csv(dice: Variant) -> String:
	if not (dice is Array):
		return ""
	var parts: Array[String] = []
	for die_variant: Variant in (dice as Array):
		parts.append(str(int(die_variant)))
	return ", ".join(parts)


static func signed(value: int) -> String:
	if value >= 0:
		return "+%d" % value
	return str(value)


## Дистанция на сетке (манхэттен, 4-связность) — краткий доступ для тестов и UI.
static func distance(a: Vector2i, b: Vector2i) -> int:
	return CombatGrid.distance(a, b)


static func yaw_from_delta(delta: Vector2i) -> float:
	if delta == Vector2i.ZERO:
		return 0.0
	return atan2(-float(delta.x), -float(delta.y))


func _face_towards(c: Combatant, target_cell: Vector2i) -> void:
	c.yaw = yaw_from_delta(target_cell - c.cell)


# --- M1.7: сохранение/восстановление состояния боя ---

## Полное JSON-совместимое состояние встречи: участники, очередь ходов, фаза хода противника,
## таймер, состояния/эффекты, флаги морали, журнал и броски. Пустое состояние (IDLE) не сохраняется.
func export_state() -> Dictionary:
	var combatants_out: Array = []
	for c_id: String in _order:
		if _combatants.has(c_id):
			combatants_out.append(_combatant_to_save(_combatants[c_id] as Combatant))
	var extra_blocked_out: Array = []
	for cell: Vector2i in _extra_blocked_cells:
		extra_blocked_out.append([cell.x, cell.y])
	var path_out: Array = []
	for cell: Vector2i in _enemy_move_path:
		path_out.append([cell.x, cell.y])
	var initiative_out: Array = []
	for c_id: String in _order:
		initiative_out.append({"id": c_id, "value": int(_initiative_values.get(c_id, 0))})
	var left_out: Array = []
	for peer_key: Variant in _left_heroes.keys():
		var left: Dictionary = _left_heroes[peer_key] as Dictionary
		left_out.append({
			"peer_id": int(peer_key),
			"cell": _cell_to_array(left.get("cell", Vector2i.ZERO) as Vector2i),
			"yaw": float(left.get("yaw", 0.0)),
		})
	var log_out: Array = []
	for entry: Dictionary in _log:
		log_out.append(_log_to_save(entry))
	var rolls_out: Array = []
	for roll: Dictionary in _rolls:
		rolls_out.append(KnaveDice.encode_roll(roll))
	return {
		"status": status_key(),
		"outcome": outcome,
		"encounter_id": encounter_id,
		"display_name": display_name,
		"round": round_number,
		"initiative_roll": initiative_roll,
		"active_side": active_side,
		"turn_time_left": turn_time_left,
		"pacing_scale": pacing_scale,
		"extra_blocked": extra_blocked_out,
		"order": _order.duplicate(),
		"combatants": combatants_out,
		"total_enemies": _total_enemies,
		"morale_half_triggered": _morale_half_triggered,
		"leader_death_checked": _leader_death_checked,
		"retreated": _retreated,
		"left_heroes": left_out,
		"turn_order": _turn_order.duplicate(),
		"turn_index": _turn_index,
		"initiative_values": initiative_out,
		"enemy_phase": _enemy_phase,
		"enemy_timer": _enemy_timer,
		"enemy_target_id": _enemy_target_id,
		"enemy_move_path": path_out,
		"log": log_out,
		"log_seq": _log_seq,
		"rolls": rolls_out,
	}


## Восстановить встречу в этом (новом) объекте Encounter. Возвращает "" или текст ошибки.
## Ростер и генератор бросков должны быть уже восстановлены из того же сохранения.
func import_state(data: Dictionary, roster: HeroRoster, dice: KnaveDice) -> String:
	if roster == null or dice == null:
		return "Бой недоступен: нет партии героев"
	_reset_state()
	_roster = roster
	_dice = dice
	var status_text: String = str(data.get("status", STATUS_IDLE))
	match status_text:
		STATUS_ACTIVE:
			status = Status.ACTIVE
		STATUS_ENDED:
			status = Status.ENDED
		STATUS_IDLE:
			status = Status.IDLE
		_:
			return "Неизвестный статус боя в сохранении: %s" % status_text
	encounter_id = str(data.get("encounter_id", ""))
	if status != Status.IDLE:
		_definition = ContentDB.get_encounter(encounter_id)
		if _definition == null:
			return "Встреча из сохранения не найдена: %s" % encounter_id
	display_name = str(data.get("display_name", _definition.display_name if _definition != null else ""))
	outcome = str(data.get("outcome", ""))
	round_number = int(data.get("round", 0))
	initiative_roll = int(data.get("initiative_roll", 0))
	active_side = str(data.get("active_side", ""))
	turn_time_left = float(data.get("turn_time_left", 0.0))
	pacing_scale = maxf(0.0, float(data.get("pacing_scale", 1.0)))
	turn_order_override = []
	# Статичные препятствия + объекты Мастера.
	var raw_blocked: Variant = data.get("extra_blocked", [])
	if raw_blocked is Array:
		for cell_variant: Variant in raw_blocked as Array:
			_extra_blocked_cells.append(_array_to_cell(cell_variant))
	_blocked_base = CombatGrid.make_blocked(_extra_blocked_cells)
	# Участники. Герой из сохранения, которого нет среди текущих участников сессии,
	# не ломает загрузку: он считается покинувшим бой (см. ниже, как при отключении игрока).
	var missing_hero_ids: Array[String] = []
	var raw_combatants: Variant = data.get("combatants", [])
	if raw_combatants is Array:
		for c_variant: Variant in raw_combatants as Array:
			if not (c_variant is Dictionary):
				return "Повреждённые данные участника боя"
			var c: Combatant = _combatant_from_save(c_variant as Dictionary)
			if c.id.is_empty() or _combatants.has(c.id):
				return "Повреждённый идентификатор участника боя"
			if c.is_hero() and roster.get_hero(c.peer_id) == null:
				missing_hero_ids.append(c.id)
			_combatants[c.id] = c
	var raw_order: Variant = data.get("order", [])
	if raw_order is Array:
		for id_variant: Variant in raw_order as Array:
			var c_id: String = str(id_variant)
			if not _combatants.has(c_id):
				return "Повреждённый порядок участников боя: %s" % c_id
			if not _order.has(c_id):
				_order.append(c_id)
	for c_id: String in _combatants.keys():
		if not _order.has(c_id):
			_order.append(c_id)
	if status != Status.IDLE and _order.is_empty():
		return "В сохранении боя нет участников"
	_total_enemies = int(data.get("total_enemies", 0))
	_morale_half_triggered = bool(data.get("morale_half_triggered", false))
	_leader_death_checked = bool(data.get("leader_death_checked", false))
	_retreated = bool(data.get("retreated", false))
	var raw_left: Variant = data.get("left_heroes", [])
	if raw_left is Array:
		for left_variant: Variant in raw_left as Array:
			if not (left_variant is Dictionary):
				continue
			var left: Dictionary = left_variant as Dictionary
			_left_heroes[int(left.get("peer_id", 0))] = {
				"cell": _array_to_cell(left.get("cell", [0, 0])),
				"yaw": float(left.get("yaw", 0.0)),
			}
	# Очередь ходов и машина состояний хода противника.
	var raw_turn_order: Variant = data.get("turn_order", [])
	if raw_turn_order is Array:
		for id_variant: Variant in raw_turn_order as Array:
			var c_id: String = str(id_variant)
			if _combatants.has(c_id) and not _turn_order.has(c_id):
				_turn_order.append(c_id)
	_turn_index = int(data.get("turn_index", -1))
	if _turn_order.is_empty():
		_turn_index = -1
	else:
		_turn_index = clampi(_turn_index, -1, _turn_order.size() - 1)
	var raw_initiative: Variant = data.get("initiative_values", [])
	if raw_initiative is Array:
		for entry_variant: Variant in raw_initiative as Array:
			if not (entry_variant is Dictionary):
				continue
			var entry: Dictionary = entry_variant as Dictionary
			var c_id: String = str(entry.get("id", ""))
			if _combatants.has(c_id):
				_initiative_values[c_id] = int(entry.get("value", 0))
	_enemy_phase = str(data.get("enemy_phase", ""))
	_enemy_timer = float(data.get("enemy_timer", 0.0))
	_enemy_target_id = str(data.get("enemy_target_id", ""))
	var raw_path: Variant = data.get("enemy_move_path", [])
	if raw_path is Array:
		for cell_variant: Variant in raw_path as Array:
			_enemy_move_path.append(_array_to_cell(cell_variant))
	# Журнал и броски.
	var raw_log: Variant = data.get("log", [])
	if raw_log is Array:
		for entry_variant: Variant in raw_log as Array:
			if entry_variant is Dictionary:
				_log.append(_log_from_save(entry_variant as Dictionary))
	_log_seq = maxi(int(data.get("log_seq", 0)), _log.size())
	var raw_rolls: Variant = data.get("rolls", [])
	if raw_rolls is Array:
		for roll_variant: Variant in raw_rolls as Array:
			if roll_variant is Dictionary:
				_rolls.append(KnaveDice.decode_roll(roll_variant as Dictionary))
	# Герои, которых нет в текущей партии (другой состав участников / отключившийся игрок):
	# помечаются сбежавшими, как при отключении; при необходимости ход передаётся дальше/бой завершается.
	if status == Status.ACTIVE and not missing_hero_ids.is_empty():
		for c_id: String in missing_hero_ids:
			var missing: Combatant = _combatants[c_id] as Combatant
			if missing.fled:
				continue
			missing.fled = true
			missing.finished = true
			missing.movement_left = 0
			_log_add("fled", "%s покидает бой (игрок не в партии)." % missing.display_name, missing.id)
		_check_end_conditions()
		if status == Status.ACTIVE:
			var active_now: Combatant = get_active_combatant()
			if active_now == null or active_now.is_out():
				_advance_turn()
	return ""


func _combatant_to_save(c: Combatant) -> Dictionary:
	return {
		"id": c.id,
		"kind": c.kind,
		"team": c.team,
		"peer_id": c.peer_id,
		"index": c.index,
		"world_npc_id": c.world_npc_id,
		"faction_id": c.faction_id,
		"side_reason": c.side_reason,
		"side_detail": c.side_detail.duplicate(true),
		"display_name": c.display_name,
		"cell": _cell_to_array(c.cell),
		"yaw": c.yaw,
		"hp": c.hp,
		"max_hp": c.max_hp,
		"base_armor_class": c.base_armor_class,
		"armor_quality": c.armor_quality,
		"armor_max_quality": c.armor_max_quality,
		"hd": c.hd,
		"attack_bonus": c.attack_bonus,
		"str_bonus": c.str_bonus,
		"dex_bonus": c.dex_bonus,
		"con_bonus": c.con_bonus,
		"int_bonus": c.int_bonus,
		"wis_bonus": c.wis_bonus,
		"speed_cells": c.speed_cells,
		"movement_left": c.movement_left,
		"action_used": c.action_used,
		"finished": c.finished,
		"alive": c.alive,
		"conscious": c.conscious,
		"fled": c.fled,
		"asleep": c.asleep,
		"prone": c.prone,
		"disarmed": c.disarmed,
		"hasted": c.hasted,
		"ward_bonus": c.ward_bonus,
		"morale": c.morale,
		"is_leader": c.is_leader,
		"morale_half_checked": c.morale_half_checked,
		"weapon_item_id": c.weapon_item_id,
		"weapon_name": c.weapon_name,
		"weapon_damage_sides": c.weapon_damage_sides,
		"weapon_attack_mode": c.weapon_attack_mode,
		"weapon_range_cells": c.weapon_range_cells,
		"weapon_quality": c.weapon_quality,
		"weapon_max_quality": c.weapon_max_quality,
		"spell_used_uids": _int_array(c.spell_used_uids),
		"arbiter_mode": c.arbiter_mode,
		"arbiter_combo": c.arbiter_combo,
		"arbiter_free_stunt": c.arbiter_free_stunt,
	}


func _combatant_from_save(data: Dictionary) -> Combatant:
	var c: Combatant = Combatant.new()
	c.id = str(data.get("id", ""))
	c.kind = str(data.get("kind", Combatant.KIND_ENEMY))
	c.team = str(data.get("team", Combatant.TEAM_ENEMIES))
	c.peer_id = int(data.get("peer_id", 0))
	c.index = int(data.get("index", -1))
	c.world_npc_id = str(data.get("world_npc_id", ""))
	c.faction_id = str(data.get("faction_id", ""))
	c.side_reason = str(data.get("side_reason", ""))
	var raw_detail: Variant = data.get("side_detail", {})
	c.side_detail = (raw_detail as Dictionary).duplicate(true) if raw_detail is Dictionary else {}
	c.display_name = str(data.get("display_name", ""))
	c.cell = _array_to_cell(data.get("cell", [0, 0]))
	c.yaw = float(data.get("yaw", 0.0))
	c.hp = int(data.get("hp", 1))
	c.max_hp = int(data.get("max_hp", c.hp))
	c.base_armor_class = int(data.get("base_armor_class", KnaveRules.BASE_ARMOR_DEFENSE))
	c.armor_quality = int(data.get("armor_quality", 0))
	c.armor_max_quality = int(data.get("armor_max_quality", 0))
	c.hd = int(data.get("hd", 1))
	c.attack_bonus = int(data.get("attack_bonus", 1))
	c.str_bonus = int(data.get("str_bonus", 1))
	c.dex_bonus = int(data.get("dex_bonus", 1))
	c.con_bonus = int(data.get("con_bonus", 1))
	c.int_bonus = int(data.get("int_bonus", 1))
	c.wis_bonus = int(data.get("wis_bonus", 1))
	c.speed_cells = int(data.get("speed_cells", GridMetrics.BASE_SPEED_CELLS))
	c.movement_left = int(data.get("movement_left", 0))
	c.action_used = bool(data.get("action_used", false))
	c.finished = bool(data.get("finished", false))
	c.alive = bool(data.get("alive", true))
	c.conscious = bool(data.get("conscious", true))
	c.fled = bool(data.get("fled", false))
	c.asleep = bool(data.get("asleep", false))
	c.prone = bool(data.get("prone", false))
	c.disarmed = bool(data.get("disarmed", false))
	c.hasted = bool(data.get("hasted", false))
	c.ward_bonus = int(data.get("ward_bonus", 0))
	c.morale = int(data.get("morale", 7))
	c.is_leader = bool(data.get("is_leader", false))
	c.morale_half_checked = bool(data.get("morale_half_checked", false))
	c.weapon_item_id = str(data.get("weapon_item_id", ""))
	c.weapon_name = str(data.get("weapon_name", ""))
	c.weapon_damage_sides = int(data.get("weapon_damage_sides", 0))
	c.weapon_attack_mode = str(data.get("weapon_attack_mode", "melee"))
	c.weapon_range_cells = int(data.get("weapon_range_cells", 0))
	c.weapon_quality = int(data.get("weapon_quality", 0))
	c.weapon_max_quality = int(data.get("weapon_max_quality", 0))
	c.spell_used_uids.clear()
	var raw_spells: Variant = data.get("spell_used_uids", [])
	if raw_spells is Array:
		for uid_variant: Variant in raw_spells as Array:
			c.spell_used_uids.append(int(uid_variant))
	c.arbiter_mode = str(data.get("arbiter_mode", ""))
	c.arbiter_combo = bool(data.get("arbiter_combo", false))
	c.arbiter_free_stunt = bool(data.get("arbiter_free_stunt", false))
	return c


func _log_to_save(entry: Dictionary) -> Dictionary:
	var roll_ids_out: Array = []
	var raw_ids: Variant = entry.get("roll_ids", [])
	if raw_ids is Array:
		for id_variant: Variant in raw_ids as Array:
			roll_ids_out.append(int(id_variant))
	return {
		"seq": int(entry.get("seq", 0)),
		"round": int(entry.get("round", 0)),
		"kind": str(entry.get("kind", "")),
		"text": str(entry.get("text", "")),
		"actor": str(entry.get("actor", "")),
		"target": str(entry.get("target", "")),
		"roll_ids": roll_ids_out,
	}


func _log_from_save(raw: Dictionary) -> Dictionary:
	var roll_ids_out: Array[int] = []
	var raw_ids: Variant = raw.get("roll_ids", [])
	if raw_ids is Array:
		for id_variant: Variant in raw_ids as Array:
			roll_ids_out.append(int(id_variant))
	return {
		"seq": int(raw.get("seq", 0)),
		"round": int(raw.get("round", 0)),
		"kind": str(raw.get("kind", "")),
		"text": str(raw.get("text", "")),
		"actor": str(raw.get("actor", "")),
		"target": str(raw.get("target", "")),
		"roll_ids": roll_ids_out,
	}


static func _cell_to_array(cell: Vector2i) -> Array:
	return [cell.x, cell.y]


static func _array_to_cell(value: Variant) -> Vector2i:
	if value is Vector2i:
		return value as Vector2i
	if value is Array and (value as Array).size() >= 2:
		var arr: Array = value as Array
		return Vector2i(int(arr[0]), int(arr[1]))
	return Vector2i.ZERO


static func _int_array(values: Array[int]) -> Array:
	var out: Array = []
	for value: int in values:
		out.append(value)
	return out
