extends Node
## Сетевой шлюз сессии (autoload /root/NetSession).
## Транспорт: ENet. Сервер авторитетен: клиенты присылают запросы, сервер валидирует
## через SessionService и рассылает полный снапшот лобби/сессии.
## M1.1: лобби, роли (до 4 игроков + 1 Мастер + наблюдатели в пределах 5 участников),
## готовность, старт сессии и приём/отключение участников. Синхронизация движения — M1.2.
## M1.4: бой v0 — серверный Encounter, триггер встречи в исследовании, RPC боевых намерений
## и полный снапшот боя (encounter_changed ≈ после каждого изменения).
## M1.5: GM-консоль v0 — NPC/объекты мира (WorldEntityRegistry), пауза симуляции, вселение в NPC
## с ручным ведением, сообщения игрокам, арбитраж Knave (GmService), журнал бросков для Мастера.


signal state_changed(snapshot: Dictionary)
signal session_started(info: Dictionary)
signal session_ended(reason: String, was_error: bool)
signal error_occurred(message: String)
## Частые снапшоты движения (≈20 Гц): { "tick": int, "heroes": { peer_id: {p, v, yaw, ack} }, "npcs": { id: {p, v, yaw} } }.
signal world_state_changed(world_snapshot: Dictionary)
## M1.3: снапшот партии — черновики создания и готовые герои: { "drafts": {...}, "heroes": {...} }.
signal hero_roster_changed(hero_roster: Dictionary)
## M1.4: снапшот боя (Encounter.get_snapshot()); приходит после каждого изменения боя (reliable).
signal encounter_changed(encounter_snapshot: Dictionary)
## M1.5: надёжный снапшот мира — NPC, объекты, пауза, владение NPC (WorldEntityRegistry.get_snapshot() + paused).
signal world_info_changed(world_info: Dictionary)
## M1.5: снапшот для Мастера — журнал бросков, журнал действий GM, реакция NPC, итог арбитража (только GM).
signal gm_changed(gm_snapshot: Dictionary)
## M1.5: сообщение/уведомление от Мастера всем игрокам (баннер в HUD).
signal gm_notice(text: String)

enum Mode { NONE, HOST, CLIENT }
enum Phase { OFFLINE, CONNECTING, LOBBY, IN_SESSION }

const DEFAULT_PORT: int = 24565
const CONNECT_TIMEOUT_SECONDS: float = 6.0
const HOST_PEER_ID: int = 1
const ENET_MAX_CLIENTS: int = 8
const ENET_CHANNELS: int = 4
const CHANNEL_MOVEMENT_INPUT: int = 1
const CHANNEL_WORLD_SNAPSHOT: int = 2
const WORLD_SNAPSHOT_INTERVAL: float = 1.0 / 20.0
## M1.7+: автосохранение полного среза в отдельный слот (по таймеру и после боя); переключается Мастером.
const AUTOSAVE_SLOT: String = "autosave"
const AUTOSAVE_INTERVAL_SECONDS: float = 60.0
const RPC_JOIN_REQUEST: StringName = &"_rpc_request_join"
const RPC_SYNC_SNAPSHOT: StringName = &"_rpc_sync_snapshot"
const RPC_JOIN_REJECTED: StringName = &"_rpc_join_rejected"
const RPC_ACTION_ERROR: StringName = &"_rpc_action_error"
const RPC_REQUEST_ROLE: StringName = &"_rpc_request_role"
const RPC_SET_READY: StringName = &"_rpc_set_ready"
const RPC_MOVE_INPUT: StringName = &"_rpc_move_input"
const RPC_WORLD_SNAPSHOT: StringName = &"_rpc_world_snapshot"
const RPC_HERO_SWAP_ABILITIES: StringName = &"_rpc_hero_swap_abilities"
const RPC_HERO_SET_GEAR_DISCARDED: StringName = &"_rpc_hero_set_gear_discarded"
const RPC_HERO_SELECT_WEAPON: StringName = &"_rpc_hero_select_weapon"
const RPC_HERO_CONFIRM: StringName = &"_rpc_hero_confirm"
const RPC_HERO_ITEM_ACTION: StringName = &"_rpc_hero_item_action"
const RPC_SYNC_HERO_ROSTER: StringName = &"_rpc_sync_hero_roster"
const RPC_COMBAT_ACTION: StringName = &"_rpc_combat_action"
const RPC_SYNC_ENCOUNTER: StringName = &"_rpc_sync_encounter"
const RPC_GM_COMMAND: StringName = &"_rpc_gm_command"
const RPC_GM_NPC_INPUT: StringName = &"_rpc_gm_npc_input"
const RPC_SYNC_WORLD_INFO: StringName = &"_rpc_sync_world_info"
const RPC_SYNC_GM: StringName = &"_rpc_sync_gm"
const RPC_GM_NOTICE: StringName = &"_rpc_gm_notice"

var mode: Mode = Mode.NONE
var phase: Phase = Phase.OFFLINE
var snapshot: Dictionary = {}
var local_peer_id: int = 0
var local_port: int = DEFAULT_PORT
var last_notice: String = ""
## Последний полученный снапшот движения (на хосте — сразу после симуляции, у клиентов — по RPC).
var latest_world_snapshot: Dictionary = {}
## Последний полученный снапшот партии (черновики/герои); на хосте — после изменения, у клиентов — по RPC.
var latest_hero_roster: Dictionary = {}
## Последний полученный снапшот боя (M1.4); пустой словарь, пока боёв не было; status: idle/active/ended.
var latest_encounter: Dictionary = {}
## M1.5: последний надёжный снапшот мира (NPC, объекты, пауза); пустой, пока сессия не активна.
var latest_world_info: Dictionary = {}
## M1.5: последний снапшот для Мастера (журнал бросков и действий GM, реакция NPC); заполняется только у GM.
var latest_gm: Dictionary = {}

var _session_service: SessionService = null
var _movement_sim: MovementSimulation = null
var _hero_roster: HeroRoster = null
var _encounter: Encounter = null
var _encounter_outcome_emitted: bool = false
var _trigger_consumed: bool = false
var _world: WorldEntityRegistry = null
var _alife: AlifeSimulation = null
var _gm: GmService = null
var _last_pause_emitted: bool = false
var _npc_combat_signature: String = ""
var _last_gm_npc_input_seq: int = 0
var _world_snapshot_accumulator: float = 0.0
## M1.7+: таймер автосохранения, последняя ошибка/время успешного автосохранения (диагностика и тесты).
var _autosave_accumulator: float = 0.0
var last_autosave_error: String = ""
var last_autosave_msec: int = 0
var _pending_autosave_after_combat: bool = false
var _pending_display_name: String = ""
var _pending_role_key: StringName = &""
var _connect_attempt_id: int = 0


func _ready() -> void:
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func _physics_process(delta: float) -> void:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _movement_sim == null:
		return
	var gm_paused: bool = _gm != null and _gm.paused
	var encounter_active: bool = _encounter != null and _encounter.is_active()
	if encounter_active and not gm_paused:
		# Бой пошаговый: таймер хода тикает, если Мастер не поставил общую паузу.
		_encounter.step(delta)
	if not gm_paused:
		# M1.7+: автосохранение среза по таймеру (в том числе во время боя; на паузе Мастера не пишется).
		if _gm != null and _gm.autosave_enabled:
			_autosave_accumulator += delta
			if _autosave_accumulator >= AUTOSAVE_INTERVAL_SECONDS:
				_autosave_accumulator = 0.0
				autosave_now()
		# Аура боя: свободные герои (вне боя) продолжают ходить в реальном времени, пока идёт бой;
		# участники боя стоят (их ввод обнуляется в _apply_move_input). Пауза Мастера замораживает всех.
		_movement_sim.step(delta)
		if encounter_active:
			_check_combat_aura_joins()
		else:
			_check_encounter_trigger()
	if _alife != null:
		# M1.6: A-Life seed — часы/L1 стоят на паузе и в бою; L2-акторы и бегство нейтралов идут,
		# вселённый NPC управляется вручную и на паузе.
		var focus_cells: Array[Vector2i] = _current_focus_cells()
		if not focus_cells.is_empty():
			_alife.update_focus(focus_cells)
		var encounter_context: Dictionary = {}
		if encounter_active and _encounter != null:
			encounter_context = {"combatants": _encounter.get_combatants()}
		_alife.step(delta, not gm_paused, encounter_active, encounter_context)
	elif _world != null:
		# Упрощённый режим без A-Life (юнит-тесты/совместимость).
		_world.step(delta, not gm_paused and not encounter_active)
	_world_snapshot_accumulator += delta
	if _world_snapshot_accumulator >= WORLD_SNAPSHOT_INTERVAL:
		_world_snapshot_accumulator -= WORLD_SNAPSHOT_INTERVAL
		_broadcast_world_snapshot()


## Создать listen-сервер (хост одновременно является локальным участником).
func host_session(display_name: String, role_key: StringName, port: int = DEFAULT_PORT) -> Error:
	if mode != Mode.NONE:
		return ERR_ALREADY_IN_USE
	if port < 0 or port > 65535:
		_report_local_error("Некорректный порт: %d" % port)
		return ERR_INVALID_PARAMETER
	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var error: Error = peer.create_server(port, ENET_MAX_CLIENTS, ENET_CHANNELS)
	if error != OK:
		_report_local_error("Не удалось открыть сервер на порту %d (код %d)" % [port, error])
		return error
	var service: SessionService = SessionService.new()
	var host_error: String = service.add_host(display_name, role_key)
	if host_error != "":
		peer.close()
		_report_local_error(host_error)
		return ERR_INVALID_PARAMETER
	multiplayer.multiplayer_peer = peer
	_session_service = service
	mode = Mode.HOST
	local_peer_id = HOST_PEER_ID
	local_port = port
	last_notice = ""
	_connect_attempt_id += 1
	_update_snapshot(service.get_snapshot())
	return OK


## Подключиться к серверу как клиент. Роль запрашивается у сервера; при отказе придёт session_ended.
func join_session(
	address: String, port: int, display_name: String, requested_role: StringName
) -> Error:
	if mode != Mode.NONE:
		return ERR_ALREADY_IN_USE
	if port < 1 or port > 65535:
		_report_local_error("Некорректный порт: %d" % port)
		return ERR_INVALID_PARAMETER
	var normalized_role: StringName = _normalize_role_key(requested_role)
	if normalized_role.is_empty():
		_report_local_error("Недопустимая роль для подключения")
		return ERR_INVALID_PARAMETER
	var host_address: String = address.strip_edges()
	if host_address.is_empty():
		host_address = "127.0.0.1"
	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var error: Error = peer.create_client(host_address, port, ENET_CHANNELS)
	if error != OK:
		_report_local_error("Не удалось начать подключение к %s:%d (код %d)" % [host_address, port, error])
		return error
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	phase = Phase.CONNECTING
	snapshot = {}
	local_peer_id = 0
	local_port = port
	_pending_display_name = display_name
	_pending_role_key = normalized_role
	last_notice = ""
	_connect_attempt_id += 1
	var attempt_id: int = _connect_attempt_id
	var timer: SceneTreeTimer = get_tree().create_timer(CONNECT_TIMEOUT_SECONDS, true)
	timer.timeout.connect(_on_connect_timeout.bind(attempt_id))
	return OK


## Запросить смену роли в лобби (хост применяет локально, клиент шлёт запрос серверу).
func request_role(role_key: StringName) -> void:
	var normalized_role: StringName = _normalize_role_key(role_key)
	if normalized_role.is_empty():
		_report_local_error("Недопустимая роль")
		return
	if mode == Mode.HOST:
		_server_handle_role_request(HOST_PEER_ID, normalized_role)
	elif mode == Mode.CLIENT:
		if phase != Phase.LOBBY:
			_report_local_error("Роль можно менять только в лобби")
			return
		rpc_id(1, RPC_REQUEST_ROLE, normalized_role)
	else:
		_report_local_error("Нет активной сессии")


## Отметить готовность (хост всегда готов, наблюдатели не отмечаются).
func set_ready(is_ready: bool) -> void:
	if mode == Mode.HOST:
		_server_handle_ready(HOST_PEER_ID, is_ready)
	elif mode == Mode.CLIENT:
		if phase != Phase.LOBBY:
			_report_local_error("Менять готовность можно только в лобби")
			return
		rpc_id(1, RPC_SET_READY, is_ready)
	else:
		_report_local_error("Нет активной сессии")


## Запустить сессию (только хост). После валидации все клиенты получают снапшот in_session,
## а сервер создаёт симуляцию движения героев.
func start_session() -> void:
	if mode != Mode.HOST or _session_service == null:
		_report_local_error("Начать игру может только хост")
		return
	var start_error: String = _session_service.start_session(randi())
	if start_error != "":
		_report_local_error(start_error)
		return
	var start_snapshot: Dictionary = _session_service.get_snapshot()
	var participants: Array = start_snapshot.get("participants", [])
	_movement_sim = MovementSimulation.new()
	_movement_sim.configure(participants)
	latest_world_snapshot = {}
	_world_snapshot_accumulator = 0.0
	_hero_roster = HeroRoster.new()
	_hero_roster.configure(participants, int(start_snapshot.get("world_seed", 0)))
	latest_hero_roster = {}
	_encounter = null
	_encounter_outcome_emitted = false
	_trigger_consumed = false
	latest_encounter = {}
	# M1.6: A-Life seed — регион Crossroads (8 NPC, 2 отряда-токена L1, smart objects, расписания).
	_world = WorldEntityRegistry.new()
	_alife = AlifeSimulation.new()
	_alife.configure(_world, null, int(start_snapshot.get("world_seed", 0)), _current_focus_cells())
	_gm = GmService.new()
	_gm.configure(_world, _hero_roster, _alife)
	# M1.7: команды Мастера save_world/load_world сохраняют/загружают полный срез через NetSession.
	_gm.save_callback = Callable(self, "_gm_save_slice")
	_gm.load_callback = Callable(self, "_gm_load_slice")
	_npc_combat_signature = ""
	_last_pause_emitted = false
	_last_gm_npc_input_seq = 0
	_autosave_accumulator = 0.0
	last_autosave_error = ""
	last_autosave_msec = 0
	_pending_autosave_after_combat = false
	latest_world_info = {}
	latest_gm = {}
	_server_broadcast_snapshot()
	_broadcast_hero_roster()
	_broadcast_world_info()
	_broadcast_gm_snapshot()


## Отправить ввод движения героя (мировое направление XZ; сервер ограничивает длину и скорость).
## Хост применяет ввод локально к своей симуляции, клиент шлёт unreliable_ordered RPC.
func send_move_input(input_seq: int, direction: Vector3) -> void:
	if phase != Phase.IN_SESSION or input_seq <= 0:
		return
	if is_nan(direction.x) or is_nan(direction.z) or is_inf(direction.x) or is_inf(direction.z):
		return
	var wire_direction: Vector2 = Vector2(direction.x, direction.z)
	if wire_direction.length_squared() > 1.0:
		wire_direction = wire_direction.normalized()
	if mode == Mode.HOST:
		_apply_move_input(HOST_PEER_ID, input_seq, wire_direction)
	elif mode == Mode.CLIENT:
		rpc_id(HOST_PEER_ID, RPC_MOVE_INPUT, input_seq, wire_direction)


## Применить ввод движения на сервере: на паузе Мастера, для участников пошагового боя
## и для героев без сознания/погибших направление обнуляется, но seq подтверждается
## (клиентское предсказание сверяется по ack). Свободные герои вне ауры боя ходят как обычно.
func _apply_move_input(peer_id: int, input_seq: int, direction: Vector2) -> void:
	if _movement_sim == null:
		return
	var effective: Vector2 = direction
	var combatant_in_fight: bool = (
		_encounter != null and _encounter.is_active() and _encounter.get_hero_combatant(peer_id) != null
	)
	if (_gm != null and _gm.paused) or combatant_in_fight:
		# Пауза Мастера или герой — участник пошагового боя: ввод в исследовании обнуляется.
		effective = Vector2.ZERO
	elif _hero_roster != null:
		# Герой без сознания/погибший (лист создан и HP ≤ 0) не двигается; черновик без листа ходить может.
		var hero: KnaveHero = _hero_roster.get_hero(peer_id)
		if hero != null and hero.hp <= 0:
			effective = Vector2.ZERO
	_movement_sim.set_input(peer_id, input_seq, effective)


## --- M1.3: команды создания героя и инвентаря (сервер авторитетен) ---

## Поменять местами две характеристики в черновике (один раз). Хост — локально, клиент — RPC.
func swap_hero_abilities(first: String, second: String) -> void:
	if not _can_request_hero_command():
		return
	if mode == Mode.HOST:
		_server_handle_hero_swap(HOST_PEER_ID, first, second)
	else:
		rpc_id(HOST_PEER_ID, RPC_HERO_SWAP_ABILITIES, first, second)


## Отметить снаряжение из таблиц как выброшенное (true) или оставленное (false).
func set_hero_gear_discarded(key: String, discarded: bool) -> void:
	if not _can_request_hero_command():
		return
	if mode == Mode.HOST:
		_server_handle_hero_gear_discarded(HOST_PEER_ID, key, discarded)
	else:
		rpc_id(HOST_PEER_ID, RPC_HERO_SET_GEAR_DISCARDED, key, discarded)


## Выбрать стартовое оружие из списка Knave.
func select_hero_weapon(item_id: String) -> void:
	if not _can_request_hero_command():
		return
	if mode == Mode.HOST:
		_server_handle_hero_select_weapon(HOST_PEER_ID, item_id)
	else:
		rpc_id(HOST_PEER_ID, RPC_HERO_SELECT_WEAPON, item_id)


## Подтвердить создание героя по текущему черновику.
func confirm_hero() -> void:
	if not _can_request_hero_command():
		return
	if mode == Mode.HOST:
		_server_handle_hero_confirm(HOST_PEER_ID)
	else:
		rpc_id(HOST_PEER_ID, RPC_HERO_CONFIRM)


## Действие с готовым героем: "hold" / "stow" / "wear" / "unwear".
func hero_item_action(action: String, uid: int) -> void:
	if not _can_request_hero_command():
		return
	if mode == Mode.HOST:
		_server_handle_hero_item_action(HOST_PEER_ID, action, uid)
	else:
		rpc_id(HOST_PEER_ID, RPC_HERO_ITEM_ACTION, action, uid)


## --- M1.4: бой v0 ---

## Принудительно начать встречу (только хост/сервер; используется тестами и будущей GM-консолью).
## encounter_id == "" — встреча по умолчанию из ContentDB. Возвращает true, если бой начался.
func start_encounter(encounter_id: String = "") -> bool:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _hero_roster == null:
		_report_local_error("Начать встречу может только хост в активной сессии")
		return false
	if _encounter != null and _encounter.is_active():
		_report_local_error("Бой уже идёт")
		return false
	var definition: EncounterData = ContentDB.get_encounter(encounter_id) if not encounter_id.is_empty() else ContentDB.get_default_encounter()
	if definition == null:
		_report_local_error("Встреча не найдена: %s" % encounter_id)
		return false
	return _start_encounter(definition)


## Активен ли бой (по последнему снапшоту; одинаково для хоста и клиентов).
func is_in_combat() -> bool:
	return str(latest_encounter.get("status", "")) == Encounter.STATUS_ACTIVE


## --- M1.7: полное сохранение/загрузка состояния среза ---

## Сохранить полный срез в слот (только хост в активной сессии). Доступно и во время боя.
## Возвращает "" или текст ошибки. Слот по умолчанию «quick» → user://saves/quick.json.
func save_game(slot: String = "quick") -> String:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _session_service == null:
		return "Сохранение доступно только хосту в активной сессии"
	return _save_slice(slot)


## Загрузить полный срез из слота (только хост в активной сессии) и разослать снапшоты.
## Возвращает "" или текст ошибки; при ошибке текущее состояние не меняется.
func load_game(slot: String = "quick") -> String:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _session_service == null:
		return "Загрузка доступна только хосту в активной сессии"
	var error: String = _load_slice(slot)
	if error.is_empty():
		_after_slice_loaded()
	return error


## Автосохранение полного среза в слот «autosave» (только хост; учитывает переключатель Мастера).
## Возвращает "" при успехе/если автосохранение выключено или сессия не активна, иначе текст ошибки.
func autosave_now() -> String:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _session_service == null:
		return ""
	if _gm != null and not _gm.autosave_enabled:
		last_autosave_error = ""
		return ""
	var error: String = _save_slice(AUTOSAVE_SLOT)
	last_autosave_error = error
	if error.is_empty():
		last_autosave_msec = Time.get_ticks_msec()
	return error


## Собрать JSON-совместимое состояние среза: метаданные сессии, A-Life, ростер героев,
## позиции, бой (если был/идёт) и состояние Мастера.
func export_slice_state() -> Dictionary:
	var session_snap: Dictionary = _session_service.get_snapshot() if _session_service != null else {}
	var meta: Dictionary = {
		"world_id": str(session_snap.get("world_id", "")),
		"world_seed": int(session_snap.get("world_seed", 0)),
		"saved_at": Time.get_unix_time_from_system(),
		"trigger_consumed": _trigger_consumed,
	}
	var encounter_state: Dictionary = {}
	if _encounter != null:
		encounter_state = _encounter.export_state()
	return SliceSave.make_envelope(
		meta,
		_alife.export_state() if _alife != null else {},
		_hero_roster.export_state() if _hero_roster != null else {},
		_movement_sim.export_state() if _movement_sim != null else {},
		encounter_state,
		_gm.export_state() if _gm != null else {}
	)


func _save_slice(slot: String) -> String:
	if _alife == null or _hero_roster == null or _movement_sim == null or _gm == null:
		return "Сессия не активна"
	var path: String = SliceSave.slot_path(slot)
	return SliceSave.write_file(path, export_slice_state())


## Загрузить срез без рассылки (вызывается из load_game и из GM-команды load_world).
## Сначала готовятся новые ростер/движение/бой, затем применяется A-Life и состояние коммитится:
## при любой ошибке текущее состояние остаётся прежним.
func _load_slice(slot: String) -> String:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _session_service == null:
		return "Загрузка доступна только хосту в активной сессии"
	if _alife == null or _hero_roster == null or _movement_sim == null or _gm == null:
		return "Сессия не активна"
	var path: String = SliceSave.slot_path(slot)
	var read: Dictionary = SliceSave.read_file(path)
	var read_error: String = str(read.get("error", ""))
	if not read_error.is_empty():
		return read_error
	var data: Dictionary = read["data"] as Dictionary
	var meta: Dictionary = data.get("meta", {}) as Dictionary
	var session_snap: Dictionary = _session_service.get_snapshot()
	var participants: Array = session_snap.get("participants", []) as Array
	var current_world_id: String = str(session_snap.get("world_id", ""))
	var saved_world_id: String = str(meta.get("world_id", ""))
	if (
		not bool(meta.get("legacy", false))
		and not saved_world_id.is_empty() and not current_world_id.is_empty()
		and saved_world_id != current_world_id
	):
		return "Сохранение относится к другому миру: %s" % saved_world_id
	# 1. Ростер героев (черновики, инвентари, RNG бросков) — в новый объект.
	var new_roster: HeroRoster = HeroRoster.new()
	var roster_error: String = new_roster.import_state(
		data.get("roster", {}) as Dictionary, participants, int(meta.get("world_seed", 0))
	)
	if not roster_error.is_empty():
		return roster_error
	# 2. Позиции героев — в новую симуляцию движения.
	var new_movement: MovementSimulation = MovementSimulation.new()
	new_movement.import_state(data.get("movement", {}) as Dictionary, participants)
	# 3. Бой (активный или завершённый) — в новый Encounter.
	var new_encounter: Encounter = null
	var encounter_state: Dictionary = data.get("encounter", {}) as Dictionary
	if not encounter_state.is_empty() and str(encounter_state.get("status", Encounter.STATUS_IDLE)) != Encounter.STATUS_IDLE:
		new_encounter = Encounter.new()
		var encounter_error: String = new_encounter.import_state(encounter_state, new_roster, new_roster.get_dice())
		if not encounter_error.is_empty():
			return encounter_error
	# 4. A-Life-срез и объекты Мастера (импорт сам проверяет версию/регион; при ошибке не коммитим).
	var alife_error: String = _alife.import_state(data.get("alife", {}) as Dictionary)
	if not alife_error.is_empty():
		return alife_error
	# 5. Коммит: новый ростер/движение/бой, состояние Мастера (пауза, журналы). Вселение снято
	#    (реестр и записи NPC заменены импортом A-Life).
	_hero_roster = new_roster
	_movement_sim = new_movement
	_gm.roster = new_roster
	_gm.dice = new_roster.get_dice()
	_gm.import_state(data.get("gm", {}) as Dictionary)
	if new_encounter != null:
		new_encounter.changed.connect(_on_encounter_changed)
		new_encounter.npc_damaged_callback = Callable(self, "_on_npc_damaged_in_combat")
	_encounter = new_encounter
	_encounter_outcome_emitted = new_encounter != null and new_encounter.status == Encounter.Status.ENDED
	_trigger_consumed = bool(meta.get("trigger_consumed", false))
	_npc_combat_signature = ""
	_last_gm_npc_input_seq = 0
	_world_snapshot_accumulator = 0.0
	_autosave_accumulator = 0.0
	_pending_autosave_after_combat = false
	# Метаданные сессии: сид/мир из сохранения (для legacy-сейва M1.6 сид берём из A-Life).
	if not bool(meta.get("legacy", false)) and meta.has("world_seed"):
		_session_service.world_seed = int(meta.get("world_seed", _session_service.world_seed))
	if not saved_world_id.is_empty():
		_session_service.world_id = saved_world_id
	# 6. Согласование восстановленного боя с миром: герои-бойцы — на боевые клетки,
	#    NPC-бойцы — снова в бою в A-Life, HP/клетки синхронизируются.
	if _encounter != null:
		if _encounter.is_active():
			for combatant: Combatant in _encounter.get_combatants():
				if combatant.is_npc():
					_alife.restore_npc_in_combat(combatant.world_npc_id, combatant.team, combatant.side_detail)
		for hero: KnaveHero in _hero_roster.get_heroes():
			var hero_combatant: Combatant = _encounter.get_hero_combatant(hero.peer_id)
			if hero_combatant != null:
				_movement_sim.place_hero(hero.peer_id, GridMetrics.cell_center(hero_combatant.cell), hero_combatant.yaw)
		_sync_npcs_from_encounter()
	return ""


func _gm_save_slice(slot: String) -> Dictionary:
	var error: String = _save_slice(slot)
	return {"ok": error.is_empty(), "error": error}


func _gm_load_slice(slot: String) -> Dictionary:
	var error: String = _load_slice(slot)
	return {"ok": error.is_empty(), "error": error}


## Разослать все снапшоты после загрузки среза: сессия (сид/мир), ростер, мир, бой, A-Life, Мастер.
func _after_slice_loaded() -> void:
	_npc_combat_signature = ""
	_server_broadcast_snapshot()
	_broadcast_hero_roster()
	_broadcast_world_snapshot()
	_broadcast_world_info()
	if _encounter != null:
		_broadcast_encounter()
	else:
		_broadcast_empty_encounter()
	_broadcast_gm_snapshot()
	_update_pause_signal()


## Перемещение героя в клетку (x, y) в пределах movement_left.
func combat_move(cell: Vector2i) -> void:
	_send_combat_action("move", {"to": cell})


## Атака цели (id вида "enemy:0") оружием в руках.
func combat_attack(target_id: String) -> void:
	_send_combat_action("attack", {"target": target_id})


## Трюк: "prone" (сбить с ног), "disarm" (обезоружить) или "push" (толкнуть).
func combat_stunt(stunt: String, target_id: String) -> void:
	_send_combat_action("stunt", {"stunt": stunt, "target": target_id})


## Заклинание из книги (uid в инвентаре; книга должна быть в обеих руках) по цели.
func combat_cast(spell_uid: int, target_id: String) -> void:
	_send_combat_action("cast", {"uid": spell_uid, "target": target_id})


## Действие «второе перемещение»: тратит действие, добавляет скорость к остатку перемещения.
func combat_second_move() -> void:
	_send_combat_action("second_move", {})


## Завершить ход героя (в фазе героев порядок свободный).
func combat_end_turn() -> void:
	_send_combat_action("end_turn", {})


func _send_combat_action(action: String, payload: Dictionary) -> void:
	if mode == Mode.NONE or phase != Phase.IN_SESSION:
		_report_local_error("Бой доступен только в активной сессии")
		return
	if mode == Mode.HOST:
		_server_handle_combat_action(HOST_PEER_ID, action, payload)
	else:
		rpc_id(HOST_PEER_ID, RPC_COMBAT_ACTION, action, payload)


## --- M1.5: команды Мастера (GM-консоль v0) ---

## Отправить команду Мастера (роль gm; сервер проверяет отправителя по get_remote_sender_id()).
## Действия: pause, message, possess, release, spawn_prop, spawn_npc, remove_entity,
## arbiter_advantage, arbiter_clear, arbiter_check, arbiter_stunt, arbiter_morale, arbiter_reaction.
func gm_command(action: String, payload: Dictionary = {}) -> void:
	if mode == Mode.NONE or phase != Phase.IN_SESSION:
		_report_local_error("Команды Мастера доступны только в активной сессии")
		return
	if mode == Mode.HOST:
		_server_handle_gm_command(HOST_PEER_ID, action, payload)
	else:
		rpc_id(HOST_PEER_ID, RPC_GM_COMMAND, action, payload)


## Ручной ввод вселённого NPC (мировое направление XZ; unreliable_ordered, канал 1).
func send_gm_npc_input(input_seq: int, direction: Vector3) -> void:
	if phase != Phase.IN_SESSION or input_seq <= 0:
		return
	if is_nan(direction.x) or is_nan(direction.z) or is_inf(direction.x) or is_inf(direction.z):
		return
	var wire_direction: Vector2 = Vector2(direction.x, direction.z)
	if wire_direction.length_squared() > 1.0:
		wire_direction = wire_direction.normalized()
	if mode == Mode.HOST:
		_apply_gm_npc_input(HOST_PEER_ID, input_seq, wire_direction)
	elif mode == Mode.CLIENT:
		rpc_id(HOST_PEER_ID, RPC_GM_NPC_INPUT, input_seq, wire_direction)


## Id NPC, в которого вселён Мастер (по последнему надёжному снапшоту мира); "" — никто не вселён.
func get_possessed_npc_id() -> String:
	return str(latest_world_info.get("possessed", ""))


## Стоит ли симуляция на паузе, поставленной Мастером (по последнему надёжному снапшоту мира).
func is_paused_by_gm() -> bool:
	return bool(latest_world_info.get("paused", false))


func _apply_gm_npc_input(peer_id: int, input_seq: int, direction: Vector2) -> void:
	if _world == null or _session_service == null:
		return
	if _role_of(peer_id) != SessionService.ROLE_GM:
		return
	if _world.get_possessed_npc_id().is_empty():
		return
	if input_seq <= _last_gm_npc_input_seq:
		return
	_last_gm_npc_input_seq = input_seq
	_world.set_manual_input(Vector3(direction.x, 0.0, direction.y))


## Выйти из сессии (клиент) или закрыть сервер (хост).
func leave_session(notice: String = "") -> void:
	if mode == Mode.NONE:
		return
	var was_host: bool = mode == Mode.HOST
	_reset_connection()
	var final_notice: String = notice
	if final_notice.is_empty():
		final_notice = "Сессия закрыта" if was_host else "Вы вышли из лобби"
	last_notice = final_notice
	session_ended.emit(final_notice, false)


func clear_notice() -> void:
	last_notice = ""


func is_online() -> bool:
	return mode != Mode.NONE


func is_host() -> bool:
	return mode == Mode.HOST


func is_in_session() -> bool:
	return phase == Phase.IN_SESSION


func get_local_participant() -> Dictionary:
	if local_peer_id <= 0:
		return {}
	var participants: Array = snapshot.get("participants", [])
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		if int(participant.get("peer_id", 0)) == local_peer_id:
			return participant
	return {}


func get_local_role_string() -> String:
	var participant: Dictionary = get_local_participant()
	if participant.is_empty():
		return ""
	return str(participant.get("role", ""))


func get_players() -> Array[Dictionary]:
	var players: Array[Dictionary] = []
	var participants: Array = snapshot.get("participants", [])
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		if str(participant.get("role", "")) == SessionService.ROLE_PLAYER:
			players.append(participant)
	players.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			return int(left.get("slot", 0)) < int(right.get("slot", 0))
	)
	return players


## --- RPC: клиент → сервер (валидируются по отправителю и роли сервера) ---

@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_join(display_name: String, requested_role: StringName) -> void:
	if not _is_server_authority() or _session_service == null:
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	var result: Dictionary = _session_service.handle_join_request(sender_id, display_name, requested_role)
	if not bool(result.get("ok", false)):
		var reason: String = str(result.get("error", "Не удалось войти в лобби"))
		rpc_id(sender_id, RPC_JOIN_REJECTED, reason)
		_schedule_peer_disconnect(sender_id)
		return
	_server_broadcast_snapshot()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_role(role_key: StringName) -> void:
	if not _is_server_authority() or _session_service == null:
		return
	_server_handle_role_request(multiplayer.get_remote_sender_id(), role_key)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_set_ready(is_ready: bool) -> void:
	if not _is_server_authority() or _session_service == null:
		return
	_server_handle_ready(multiplayer.get_remote_sender_id(), is_ready)


## Ввод движения: не чаще 60 Гц, unreliable_ordered, отдельный канал 1.
@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _rpc_move_input(input_seq: int, direction: Vector2) -> void:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _movement_sim == null:
		return
	_apply_move_input(multiplayer.get_remote_sender_id(), input_seq, direction)


## Боевое намерение героя: reliable, канал 0; отправитель берётся из get_remote_sender_id().
@rpc("any_peer", "call_remote", "reliable")
func _rpc_combat_action(action: String, payload: Dictionary) -> void:
	if not _can_handle_combat_rpc():
		return
	_server_handle_combat_action(multiplayer.get_remote_sender_id(), action, payload)


## Команда Мастера: reliable, канал 0; роль отправителя проверяется на сервере.
@rpc("any_peer", "call_remote", "reliable")
func _rpc_gm_command(action: String, payload: Dictionary) -> void:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _gm == null:
		return
	_server_handle_gm_command(multiplayer.get_remote_sender_id(), action, payload)


## Ручной ввод вселённого NPC: unreliable_ordered, канал 1; только от Мастера.
@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _rpc_gm_npc_input(input_seq: int, direction: Vector2) -> void:
	if mode != Mode.HOST or phase != Phase.IN_SESSION or _world == null:
		return
	_apply_gm_npc_input(multiplayer.get_remote_sender_id(), input_seq, direction)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hero_swap_abilities(first: String, second: String) -> void:
	if not _can_handle_hero_rpc():
		return
	_server_handle_hero_swap(multiplayer.get_remote_sender_id(), first, second)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hero_set_gear_discarded(key: String, discarded: bool) -> void:
	if not _can_handle_hero_rpc():
		return
	_server_handle_hero_gear_discarded(multiplayer.get_remote_sender_id(), key, discarded)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hero_select_weapon(item_id: String) -> void:
	if not _can_handle_hero_rpc():
		return
	_server_handle_hero_select_weapon(multiplayer.get_remote_sender_id(), item_id)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hero_confirm() -> void:
	if not _can_handle_hero_rpc():
		return
	_server_handle_hero_confirm(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_hero_item_action(action: String, uid: int) -> void:
	if not _can_handle_hero_rpc():
		return
	_server_handle_hero_item_action(multiplayer.get_remote_sender_id(), action, uid)


## --- RPC: сервер → клиенты (authority = peer 1) ---

@rpc("authority", "call_remote", "reliable")
func _rpc_sync_snapshot(new_snapshot: Dictionary) -> void:
	if mode != Mode.CLIENT:
		return
	_update_snapshot(new_snapshot)


@rpc("authority", "call_remote", "reliable")
func _rpc_join_rejected(reason: String) -> void:
	if mode != Mode.CLIENT:
		return
	_finish_client_with_error(reason)


@rpc("authority", "call_remote", "reliable")
func _rpc_action_error(message: String) -> void:
	if mode != Mode.CLIENT:
		return
	last_notice = message
	error_occurred.emit(message)


## Снапшот движения: ≈20 Гц, unreliable_ordered, отдельный канал 2.
@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _rpc_world_snapshot(world_snapshot: Dictionary) -> void:
	if mode != Mode.CLIENT or phase != Phase.IN_SESSION:
		return
	latest_world_snapshot = world_snapshot
	world_state_changed.emit(world_snapshot)


## Снапшот партии (черновики/герои): reliable, приходит после снапшота сессии.
@rpc("authority", "call_remote", "reliable")
func _rpc_sync_hero_roster(hero_roster_snapshot: Dictionary) -> void:
	if mode != Mode.CLIENT or phase != Phase.IN_SESSION:
		return
	_apply_hero_roster(hero_roster_snapshot)


## Снапшот боя (M1.4): reliable, канал 0; приходит после каждого изменения боя.
@rpc("authority", "call_remote", "reliable")
func _rpc_sync_encounter(encounter_snapshot: Dictionary) -> void:
	if mode != Mode.CLIENT or phase != Phase.IN_SESSION:
		return
	_apply_encounter(encounter_snapshot)


## Надёжный снапшот мира (M1.5): NPC, объекты, пауза, владение NPC.
@rpc("authority", "call_remote", "reliable")
func _rpc_sync_world_info(world_info: Dictionary) -> void:
	if mode != Mode.CLIENT or phase != Phase.IN_SESSION:
		return
	_apply_world_info(world_info)


## Снапшот для Мастера (M1.5): журнал бросков/действий, реакция. Отправляется только роли gm.
@rpc("authority", "call_remote", "reliable")
func _rpc_sync_gm(gm_snapshot: Dictionary) -> void:
	if mode != Mode.CLIENT or phase != Phase.IN_SESSION:
		return
	_apply_gm(gm_snapshot)


## Сообщение/уведомление от Мастера всем игрокам.
@rpc("authority", "call_remote", "reliable")
func _rpc_gm_notice(text: String) -> void:
	if mode != Mode.CLIENT or phase != Phase.IN_SESSION:
		return
	gm_notice.emit(text)


## --- Внутренние обработчики сервера ---

func _server_handle_role_request(peer_id: int, role_key: StringName) -> void:
	if _session_service == null:
		return
	var role_error: String = _session_service.set_role(peer_id, role_key)
	if role_error != "":
		_deliver_action_error(peer_id, role_error)
		return
	_server_broadcast_snapshot()


func _server_handle_ready(peer_id: int, is_ready: bool) -> void:
	if _session_service == null:
		return
	var ready_error: String = _session_service.set_ready(peer_id, is_ready)
	if ready_error != "":
		_deliver_action_error(peer_id, ready_error)
		return
	_server_broadcast_snapshot()


func _server_handle_hero_swap(peer_id: int, first: String, second: String) -> void:
	if _hero_roster == null:
		return
	_finish_hero_command(peer_id, _hero_roster.swap_abilities(peer_id, first, second))


func _server_handle_hero_gear_discarded(peer_id: int, key: String, discarded: bool) -> void:
	if _hero_roster == null:
		return
	_finish_hero_command(peer_id, _hero_roster.set_gear_discarded(peer_id, key, discarded))


func _server_handle_hero_select_weapon(peer_id: int, item_id: String) -> void:
	if _hero_roster == null:
		return
	_finish_hero_command(peer_id, _hero_roster.select_weapon(peer_id, item_id))


func _server_handle_hero_confirm(peer_id: int) -> void:
	if _hero_roster == null:
		return
	var result: Dictionary = _hero_roster.confirm_hero(peer_id)
	if not bool(result.get("ok", false)):
		_deliver_action_error(peer_id, str(result.get("error", "Не удалось создать героя")))
		return
	_broadcast_hero_roster()


func _server_handle_hero_item_action(peer_id: int, action: String, uid: int) -> void:
	if _hero_roster == null:
		return
	if _encounter != null and _encounter.is_active():
		# В бою экипировку можно менять только в свой ход и до совершения действия.
		var turn_error: String = _encounter.validate_equipment_change(peer_id)
		if not turn_error.is_empty():
			_deliver_action_error(peer_id, turn_error)
			return
		var error_message: String = _hero_roster.hero_item_action(peer_id, action, uid)
		if not error_message.is_empty():
			_deliver_action_error(peer_id, error_message)
			return
		_broadcast_hero_roster()
		if _encounter != null and _encounter.is_active():
			_broadcast_encounter()
		return
	_finish_hero_command(peer_id, _hero_roster.hero_item_action(peer_id, action, uid))


func _finish_hero_command(peer_id: int, error_message: String) -> void:
	if not error_message.is_empty():
		_deliver_action_error(peer_id, error_message)
		return
	_broadcast_hero_roster()


func _server_broadcast_snapshot() -> void:
	if _session_service == null:
		return
	var new_snapshot: Dictionary = _session_service.get_snapshot()
	if mode == Mode.HOST:
		var recipients: Array = new_snapshot.get("participants", [])
		for participant_variant: Variant in recipients:
			var participant: Dictionary = participant_variant
			var peer_id: int = int(participant.get("peer_id", 0))
			if peer_id != HOST_PEER_ID:
				rpc_id(peer_id, RPC_SYNC_SNAPSHOT, new_snapshot)
	_update_snapshot(new_snapshot)


func _broadcast_world_snapshot() -> void:
	if _movement_sim == null or _session_service == null:
		return
	var world_snapshot: Dictionary = _movement_sim.build_snapshot()
	if _world != null:
		world_snapshot["npcs"] = _world.build_motion_snapshot().get("npcs", {})
	latest_world_snapshot = world_snapshot
	world_state_changed.emit(world_snapshot)
	if mode != Mode.HOST:
		return
	var connected_peers: PackedInt32Array = multiplayer.get_peers()
	var participants: Array = _session_service.get_snapshot().get("participants", [])
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != HOST_PEER_ID and connected_peers.has(peer_id):
			rpc_id(peer_id, RPC_WORLD_SNAPSHOT, world_snapshot)


func _broadcast_hero_roster() -> void:
	if _hero_roster == null:
		return
	var roster_snapshot: Dictionary = _hero_roster.get_snapshot()
	_apply_hero_roster(roster_snapshot)
	# Журнал бросков пополняется при создании героев и находках — обновляем снимок для Мастера.
	_broadcast_gm_snapshot()
	if mode != Mode.HOST:
		return
	var connected_peers: PackedInt32Array = multiplayer.get_peers()
	var participants: Array = []
	if _session_service != null:
		participants = _session_service.get_snapshot().get("participants", [])
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != HOST_PEER_ID and connected_peers.has(peer_id):
			rpc_id(peer_id, RPC_SYNC_HERO_ROSTER, roster_snapshot)


func _apply_hero_roster(roster_snapshot: Dictionary) -> void:
	latest_hero_roster = roster_snapshot
	hero_roster_changed.emit(roster_snapshot)


func _can_request_hero_command() -> bool:
	if mode == Mode.NONE or phase != Phase.IN_SESSION:
		_report_local_error("Герой доступен только в активной сессии")
		return false
	return true


func _can_handle_hero_rpc() -> bool:
	return mode == Mode.HOST and phase == Phase.IN_SESSION and _hero_roster != null


func _can_handle_combat_rpc() -> bool:
	return mode == Mode.HOST and phase == Phase.IN_SESSION and _encounter != null


## --- M1.4: серверные обработчики боя ---

## Проверка зоны триггера встречи по позициям героев в исследовании (вызывается после шага движения).
func _check_encounter_trigger() -> void:
	if _encounter != null or _trigger_consumed or _hero_roster == null:
		return
	var definition: EncounterData = ContentDB.get_default_encounter()
	if definition == null:
		return
	for participant_variant: Variant in _session_service.get_snapshot().get("participants", []):
		var participant: Dictionary = participant_variant
		if str(participant.get("role", "")) != SessionService.ROLE_PLAYER:
			continue
		var peer_id: int = int(participant.get("peer_id", 0))
		var hero: KnaveHero = _hero_roster.get_hero(peer_id)
		if hero == null or hero.hp <= 0:
			continue
		var state: HeroMotionState = _movement_sim.get_hero_state(peer_id)
		if state == null:
			continue
		var cell: Vector2i = GridMetrics.world_to_cell(state.position)
		if definition.is_cell_in_trigger(cell):
			_start_encounter(definition, peer_id)
			return


## Кто из героев попадает в ауру боя на старте встречи (радиус Encounter.AURA_RADIUS_CELLS):
## герой-триггер (если есть), а также все сознательные герои, чья клетка не дальше радиуса
## от клетки триггера или от клетки любого противника встречи. Остальные остаются в реальном времени.
func _hero_peers_in_aura(
	definition: EncounterData, trigger_peer_id: int, trigger_cell: Variant, positions: Dictionary
) -> Array[int]:
	var centers: Array[Vector2i] = []
	for index: int in range(definition.enemies.size()):
		if index < definition.enemy_cells.size():
			centers.append(definition.enemy_cells[index])
		else:
			centers.append(Vector2i(0, -6))
	if trigger_cell is Vector2i:
		centers.append(trigger_cell as Vector2i)
	var hero_peers: Array[int] = []
	for hero: KnaveHero in _hero_roster.get_heroes():
		if hero.hp <= 0:
			continue
		if trigger_peer_id != 0 and hero.peer_id == trigger_peer_id:
			hero_peers.append(hero.peer_id)
			continue
		if not positions.has(hero.peer_id):
			continue
		var hero_cell: Vector2i = GridMetrics.world_to_cell(positions[hero.peer_id] as Vector3)
		for center: Vector2i in centers:
			if GridMetrics.manhattan_distance(hero_cell, center) <= Encounter.AURA_RADIUS_CELLS:
				hero_peers.append(hero.peer_id)
				break
	return hero_peers


## Запуск встречи. trigger_peer_id — герой, вошедший в зону триггера (0 — принудительный старт хостом).
## В бой вступают только герои в ауре боя; остальные продолжают ходить в реальном времени.
func _start_encounter(definition: EncounterData, trigger_peer_id: int = 0) -> bool:
	if _encounter != null and _encounter.is_active():
		return false
	var positions: Dictionary = {}
	for hero: KnaveHero in _hero_roster.get_heroes():
		var state: HeroMotionState = _movement_sim.get_hero_state(hero.peer_id)
		if state != null:
			positions[hero.peer_id] = state.position
	var trigger_cell: Variant = null
	if trigger_peer_id != 0 and positions.has(trigger_peer_id):
		trigger_cell = GridMetrics.world_to_cell(positions[trigger_peer_id] as Vector3)
	var hero_peers: Array[int] = _hero_peers_in_aura(definition, trigger_peer_id, trigger_cell, positions)
	if hero_peers.is_empty():
		_report_local_error("В ауре боя нет героев — встреча не началась")
		return false
	# Клетки блокирующих объектов, заспавненных Мастером, непроходимы и в бою.
	var blocking_props: Array[Vector2i] = _world.blocking_cells() if _world != null else []
	var encounter: Encounter = Encounter.new()
	encounter.changed.connect(_on_encounter_changed)
	var start_error: String = encounter.start(
		definition, _hero_roster, _hero_roster.get_dice(), positions, blocking_props, hero_peers
	)
	if not start_error.is_empty():
		_report_local_error(start_error)
		return false
	encounter.npc_damaged_callback = Callable(self, "_on_npc_damaged_in_combat")
	_encounter = encounter
	_encounter_outcome_emitted = false
	_npc_combat_signature = ""
	# Участники встают на боевые клетки (их предсказание на паузе до конца боя);
	# герои вне ауры остаются на своих местах и продолжают движение в реальном времени.
	for hero: KnaveHero in _hero_roster.get_heroes():
		var combatant: Combatant = _encounter.get_hero_combatant(hero.peer_id)
		if combatant == null:
			continue
		_movement_sim.place_hero(hero.peer_id, GridMetrics.cell_center(combatant.cell), combatant.yaw)
	# M1.6: NPC в ауре боя втягиваются по матрице отношений (или пугаются и уходят).
	_pull_npcs_into_combat_aura()
	_broadcast_world_snapshot()
	EventBus.encounter_started.emit(hash(definition.id))
	_update_pause_signal()
	_broadcast_encounter()
	# Находки у места встречи (книги заклинаний) меняют инвентарь героев — обновляем и ростер.
	_broadcast_hero_roster()
	return true


## Свободный герой в реальном времени вошёл в ауру идущего боя — сервер сразу ставит его в очередь
## (на ближайшую свободную клетку к его положению). Если сейчас фаза героев — он может ходить в этом
## же раунде, иначе — в следующем.
func _check_combat_aura_joins() -> void:
	if _encounter == null or not _encounter.is_active() or _hero_roster == null or _movement_sim == null:
		return
	for hero: KnaveHero in _hero_roster.get_heroes():
		if hero.hp <= 0:
			continue
		if _encounter.get_hero_combatant(hero.peer_id) != null:
			continue
		var state: HeroMotionState = _movement_sim.get_hero_state(hero.peer_id)
		if state == null:
			continue
		var cell: Vector2i = GridMetrics.world_to_cell(state.position)
		if not _encounter.is_cell_in_aura(cell):
			continue
		var result: Dictionary = _encounter.join_hero(hero, cell)
		if not bool(result.get("ok", false)):
			continue
		var join_cell: Vector2i = result.get("cell", cell) as Vector2i
		_movement_sim.place_hero(hero.peer_id, GridMetrics.cell_center(join_cell), float(result.get("yaw", 0.0)))
		_broadcast_world_snapshot()
	# Свободные NPC, оказавшиеся в ауре: союзники/враги входят в бой, нейтралы пугаются.
	_pull_npcs_into_combat_aura()


## Клетки фокуса A-Life — позиции героев-игроков (для пузыря L2 и гистерезиса).
func _current_focus_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if _movement_sim == null or _session_service == null:
		return cells
	for participant_variant: Variant in _session_service.get_snapshot().get("participants", []):
		var participant: Dictionary = participant_variant as Dictionary
		if str(participant.get("role", "")) != SessionService.ROLE_PLAYER:
			continue
		var state: HeroMotionState = _movement_sim.get_hero_state(int(participant.get("peer_id", 0)))
		if state != null:
			cells.append(GridMetrics.world_to_cell(state.position))
	return cells


## NPC в ауре боя: RelationshipMatrix решает сторону (герои/противники/нейтралитет).
## Союзник/враг входит в Encounter.join_npc; нейтрал не входит в очередь и уходит (L2-бегство).
func _pull_npcs_into_combat_aura() -> void:
	if _alife == null or _world == null or _encounter == null or not _encounter.is_active():
		return
	var participants: Dictionary = RelationshipMatrix.participants_from_encounter(_encounter)
	var standing_cells: Array[Vector2i] = []
	for combatant: Combatant in _encounter.get_combatants():
		if combatant.alive and combatant.conscious and not combatant.fled:
			standing_cells.append(combatant.cell)
	var joined_any: bool = false
	for npc: WorldNpc in _world.get_npcs():
		if npc.in_combat or npc.hp <= 0:
			continue
		var npc_cell: Vector2i = npc.cell()
		if not _encounter.is_cell_in_aura(npc_cell):
			continue
		var npc_data: NpcData = ContentDB.get_npc(npc.archetype_id)
		if npc_data == null:
			continue
		var record: Dictionary = _alife.get_record(npc.id)
		if record.is_empty():
			continue
		var side_info: Dictionary = RelationshipMatrix.resolve_side(npc_data, record.get("threat_by", {}) as Dictionary, participants)
		var side: String = str(side_info.get("side", RelationshipMatrix.SIDE_NEUTRAL))
		if side == RelationshipMatrix.SIDE_NEUTRAL:
			var threat_center: Vector2i = _nearest_cell(npc_cell, standing_cells)
			_alife.flee_npc(npc.id, threat_center, _encounter.aura_cells())
			continue
		var result: Dictionary = _encounter.join_npc(npc, npc_cell, side, side_info, false)
		if not bool(result.get("ok", false)):
			continue
		var join_cell: Vector2i = result.get("cell", npc_cell) as Vector2i
		var join_yaw: float = float(result.get("yaw", 0.0))
		_alife.on_npc_joined_combat(npc.id, side, side_info)
		npc.position = GridMetrics.cell_center(join_cell)
		npc.yaw = join_yaw
		npc.velocity = Vector3.ZERO
		joined_any = true
	if joined_any:
		_sync_npcs_from_encounter()
		_broadcast_encounter()
		_broadcast_world_snapshot()


func _nearest_cell(from_cell: Vector2i, cells: Array[Vector2i]) -> Vector2i:
	var best: Vector2i = from_cell
	var best_distance: int = 1 << 30
	for cell: Vector2i in cells:
		var dist: int = GridMetrics.manhattan_distance(from_cell, cell)
		if dist < best_distance:
			best_distance = dist
			best = cell
	return best


## Колбэк Encounter: сторону атаковали этого NPC — фиксируем для уровня «угроза» матрицы отношений.
func _on_npc_damaged_in_combat(npc_id: String, attacker_team: String) -> void:
	if _alife != null:
		_alife.note_npc_threat(npc_id, attacker_team)


## Синхронизировать бойцов-NPC с A-Life (HP/клетка/состояние). При изменении состава/HP
## рассылает надёжный world_info (частая позиционная синхронизация идёт через 20-Гц снапшот).
func _sync_npcs_from_encounter() -> void:
	if _alife == null or _encounter == null:
		return
	var parts: Array[String] = []
	var active: bool = _encounter.is_active()
	for combatant: Combatant in _encounter.get_combatants():
		if not combatant.is_npc():
			continue
		_alife.sync_npc_in_combat(
			combatant.world_npc_id, combatant.hp, combatant.cell, combatant.yaw,
			active, combatant.alive, combatant.fled
		)
		if active:
			parts.append("%s:%d:%s:%s" % [combatant.id, combatant.hp, str(combatant.alive), str(combatant.fled)])
	parts.sort()
	var signature: String = "|".join(parts) + "#%s#%s#%d" % [_encounter.status_key(), _encounter.outcome, _encounter.round_number]
	if signature == _npc_combat_signature:
		return
	_npc_combat_signature = signature
	_broadcast_world_info()


func _on_encounter_changed() -> void:
	if _encounter == null:
		return
	if _movement_sim != null:
		# Герои, вышедшие из боя за край ауры, возвращаются в исследование на клетку выхода.
		var left_heroes: Dictionary = _encounter.take_left_heroes()
		for peer_key: Variant in left_heroes.keys():
			var left: Dictionary = left_heroes[peer_key] as Dictionary
			var left_cell: Vector2i = left.get("cell", Vector2i.ZERO) as Vector2i
			_movement_sim.place_hero(int(peer_key), GridMetrics.cell_center(left_cell), float(left.get("yaw", 0.0)))
		if _encounter.status == Encounter.Status.ACTIVE:
			# Позиции участников боя в исследовании всегда совпадают с их боевыми клетками
			# (перемещение, толчок, вход в ауру) — 20-Гц снапшот мира остаётся согласованным.
			for combatant: Combatant in _encounter.get_combatants():
				if combatant.is_hero():
					_movement_sim.place_hero(
						combatant.peer_id, GridMetrics.cell_center(combatant.cell), combatant.yaw
					)
	# M1.6: позиции/HP/состояния NPC-бойцов переносятся в A-Life и реестр мира.
	_sync_npcs_from_encounter()
	if _encounter.status == Encounter.Status.ENDED:
		# Возвращаем участников в исследование на их боевые клетки (или фиксируем павших на месте).
		if _movement_sim != null and _hero_roster != null:
			for hero: KnaveHero in _hero_roster.get_heroes():
				var combatant: Combatant = _encounter.get_hero_combatant(hero.peer_id)
				if combatant == null:
					continue
				_movement_sim.place_hero(hero.peer_id, GridMetrics.cell_center(combatant.cell), combatant.yaw)
			_movement_sim.reset_inputs()
		if _trigger_consumed == false and _encounter_id_definition_oneshot():
			_trigger_consumed = true
		if not _encounter_outcome_emitted:
			_encounter_outcome_emitted = true
			_pending_autosave_after_combat = true
			EventBus.encounter_ended.emit(hash(_encounter.encounter_id), StringName(_encounter.outcome))
			_update_pause_signal()
		_broadcast_world_snapshot()
	_broadcast_encounter()
	_broadcast_hero_roster()
	_broadcast_gm_snapshot()
	# M1.7+: автосохранение после завершения боя (включается/выключается Мастером).
	if _pending_autosave_after_combat:
		_pending_autosave_after_combat = false
		autosave_now()


func _encounter_id_definition_oneshot() -> bool:
	if _encounter == null:
		return false
	var definition: EncounterData = ContentDB.get_encounter(_encounter.encounter_id)
	return definition == null or definition.one_shot


func _broadcast_encounter() -> void:
	if _encounter == null:
		return
	var encounter_snapshot: Dictionary = _encounter.get_snapshot()
	_apply_encounter(encounter_snapshot)
	if mode != Mode.HOST:
		return
	var connected_peers: PackedInt32Array = multiplayer.get_peers()
	var participants: Array = []
	if _session_service != null:
		participants = _session_service.get_snapshot().get("participants", [])
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != HOST_PEER_ID and connected_peers.has(peer_id):
			rpc_id(peer_id, RPC_SYNC_ENCOUNTER, encounter_snapshot)


## После загрузки среза без боя: сбросить у клиентов панель/ауру прошлого боя пустым снапшотом.
func _broadcast_empty_encounter() -> void:
	_apply_encounter({})
	if mode != Mode.HOST:
		return
	var connected_peers: PackedInt32Array = multiplayer.get_peers()
	var participants: Array = []
	if _session_service != null:
		participants = _session_service.get_snapshot().get("participants", [])
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != HOST_PEER_ID and connected_peers.has(peer_id):
			rpc_id(peer_id, RPC_SYNC_ENCOUNTER, {})


func _apply_encounter(encounter_snapshot: Dictionary) -> void:
	latest_encounter = encounter_snapshot
	encounter_changed.emit(encounter_snapshot)


func _server_handle_combat_action(peer_id: int, action: String, payload: Dictionary) -> void:
	if phase != Phase.IN_SESSION:
		_deliver_action_error(peer_id, "Сессия не активна")
		return
	if _encounter == null or not _encounter.is_active():
		_deliver_action_error(peer_id, "Сейчас нет активного боя")
		return
	var action_error: String = ""
	match action:
		"move":
			var to_value: Variant = payload.get("to", null)
			if not (to_value is Vector2i):
				action_error = "Некорректная клетка перемещения"
			else:
				action_error = _encounter.request_move(peer_id, to_value as Vector2i)
		"attack":
			action_error = _encounter.request_attack(peer_id, str(payload.get("target", "")))
		"stunt":
			action_error = _encounter.request_stunt(peer_id, str(payload.get("stunt", "")), str(payload.get("target", "")))
		"cast":
			action_error = _encounter.request_cast(peer_id, int(payload.get("uid", 0)), str(payload.get("target", "")))
		"second_move":
			action_error = _encounter.request_second_move(peer_id)
		"end_turn":
			action_error = _encounter.request_end_turn(peer_id)
		_:
			action_error = "Неизвестное боевое действие: %s" % action
	if not action_error.is_empty():
		_deliver_action_error(peer_id, action_error)


## --- M1.5: серверные обработчики команд Мастера и снапшоты мира ---

func _server_handle_gm_command(peer_id: int, action: String, payload: Dictionary) -> void:
	if phase != Phase.IN_SESSION or _gm == null or _world == null:
		_deliver_action_error(peer_id, "Сессия не активна")
		return
	if _role_of(peer_id) != SessionService.ROLE_GM:
		_deliver_action_error(peer_id, "Команды Мастера доступны только Мастеру")
		return
	var result: Dictionary = _gm.execute(action, payload, _encounter)
	if not bool(result.get("ok", false)):
		_deliver_action_error(peer_id, str(result.get("error", "Команда Мастера отклонена")))
		return
	var notice: String = str(result.get("notice", ""))
	if not notice.is_empty():
		_broadcast_gm_notice(notice)
	if action == "load_world":
		# M1.7: загрузка могла заменить героев, позиции, бой, паузу, A-Life и объекты —
		# рассылаем все снапшоты (сессия, ростер, мир, бой, A-Life, Мастер).
		_after_slice_loaded()
		return
	if action == "pause":
		_update_pause_signal()
		_broadcast_world_snapshot()
	_broadcast_world_info()
	_broadcast_gm_snapshot()


func _apply_world_info(world_info: Dictionary) -> void:
	latest_world_info = world_info
	world_info_changed.emit(world_info)


func _apply_gm(gm_snapshot: Dictionary) -> void:
	latest_gm = gm_snapshot
	gm_changed.emit(gm_snapshot)


func _build_gm_snapshot() -> Dictionary:
	return {
		"journal": _gm.get_journal(80),
		"gm_log": _gm.gm_log.duplicate(true),
		"reaction": _gm.last_reaction.duplicate(true),
		"last_result": _gm.last_result,
		"paused": _gm.paused,
		"autosave_enabled": _gm.autosave_enabled,
		"possessed": _world.get_possessed_npc_id() if _world != null else "",
	}


func _broadcast_world_info() -> void:
	if _world == null or _gm == null or _session_service == null:
		return
	var world_info: Dictionary = _world.get_snapshot()
	world_info["paused"] = _gm.paused
	if _alife != null:
		world_info["alife"] = _alife.get_snapshot()
	_apply_world_info(world_info)
	if mode != Mode.HOST:
		return
	var connected_peers: PackedInt32Array = multiplayer.get_peers()
	for participant_variant: Variant in _session_service.get_snapshot().get("participants", []):
		var participant: Dictionary = participant_variant
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != HOST_PEER_ID and connected_peers.has(peer_id):
			rpc_id(peer_id, RPC_SYNC_WORLD_INFO, world_info)


func _broadcast_gm_snapshot() -> void:
	if _gm == null or _session_service == null:
		return
	var gm_snapshot: Dictionary = _build_gm_snapshot()
	# Снапшот Мастера (журнал бросков и действий) применяется локально только если локальный хост — Мастер.
	# Хост-игрок его не хранит; удалённые клиенты-не-Мастера его не получают.
	if _role_of(HOST_PEER_ID) == SessionService.ROLE_GM:
		_apply_gm(gm_snapshot)
	if mode != Mode.HOST:
		return
	var connected_peers: PackedInt32Array = multiplayer.get_peers()
	for participant_variant: Variant in _session_service.get_snapshot().get("participants", []):
		var participant: Dictionary = participant_variant
		var peer_id: int = int(participant.get("peer_id", 0))
		if (
			peer_id != HOST_PEER_ID and connected_peers.has(peer_id)
			and str(participant.get("role", "")) == SessionService.ROLE_GM
		):
			rpc_id(peer_id, RPC_SYNC_GM, gm_snapshot)


func _broadcast_gm_notice(text: String) -> void:
	gm_notice.emit(text)
	if mode != Mode.HOST or _session_service == null:
		return
	var connected_peers: PackedInt32Array = multiplayer.get_peers()
	for participant_variant: Variant in _session_service.get_snapshot().get("participants", []):
		var participant: Dictionary = participant_variant
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id != HOST_PEER_ID and connected_peers.has(peer_id):
			rpc_id(peer_id, RPC_GM_NOTICE, text)


func _role_of(peer_id: int) -> String:
	if _session_service == null:
		return ""
	for participant_variant: Variant in _session_service.get_snapshot().get("participants", []):
		var participant: Dictionary = participant_variant
		if int(participant.get("peer_id", 0)) == peer_id:
			return str(participant.get("role", ""))
	return ""


## Пауза симуляции для EventBus: бой или пауза, поставленная Мастером.
func _host_simulation_paused() -> bool:
	return (_gm != null and _gm.paused) or (_encounter != null and _encounter.is_active())


func _update_pause_signal() -> void:
	var paused_now: bool = _host_simulation_paused()
	if paused_now == _last_pause_emitted:
		return
	_last_pause_emitted = paused_now
	EventBus.simulation_pause_changed.emit(paused_now)


func _deliver_action_error(peer_id: int, message: String) -> void:
	if peer_id == HOST_PEER_ID:
		_report_local_error(message)
		return
	rpc_id(peer_id, RPC_ACTION_ERROR, message)


func _schedule_peer_disconnect(peer_id: int) -> void:
	# Даём reliable-RPC с причиной отказа дойти до клиента, затем отключаем отклонённого.
	var timer: SceneTreeTimer = get_tree().create_timer(0.25, true)
	timer.timeout.connect(_disconnect_rejected_peer.bind(peer_id))


func _disconnect_rejected_peer(peer_id: int) -> void:
	if mode != Mode.HOST:
		return
	var current_peer: MultiplayerPeer = multiplayer.multiplayer_peer
	if current_peer is ENetMultiplayerPeer:
		var enet_peer: ENetMultiplayerPeer = current_peer as ENetMultiplayerPeer
		if multiplayer.get_peers().has(peer_id):
			enet_peer.disconnect_peer(peer_id)


## --- Обновление состояния и синхронизация с UI/App ---

func _update_snapshot(new_snapshot: Dictionary) -> void:
	var previous_phase: Phase = phase
	snapshot = new_snapshot
	phase = _phase_from_snapshot(new_snapshot)
	if mode == Mode.CLIENT and multiplayer.multiplayer_peer != null:
		local_peer_id = multiplayer.get_unique_id()
	_sync_app_role()
	state_changed.emit(snapshot)
	if phase == Phase.IN_SESSION and previous_phase != Phase.IN_SESSION:
		session_started.emit({
			"world_seed": int(snapshot.get("world_seed", 0)),
			"world_id": str(snapshot.get("world_id", SessionService.DEFAULT_WORLD_ID)),
			"local_peer_id": local_peer_id,
			"local_role": get_local_role_string(),
		})


func _sync_app_role() -> void:
	var participant: Dictionary = get_local_participant()
	if participant.is_empty():
		return
	var role_string: String = str(participant.get("role", ""))
	if role_string.is_empty():
		return
	App.set_role(GameRole.kind_from_key(StringName(role_string)))


func _phase_from_snapshot(current_snapshot: Dictionary) -> Phase:
	if current_snapshot.is_empty():
		return Phase.OFFLINE
	var phase_key: String = str(current_snapshot.get("phase", SessionService.PHASE_LOBBY))
	if phase_key == SessionService.PHASE_IN_SESSION:
		return Phase.IN_SESSION
	return Phase.LOBBY


## --- Сигналы MultiplayerAPI ---

func _on_connected_to_server() -> void:
	if mode != Mode.CLIENT:
		return
	local_peer_id = multiplayer.get_unique_id()
	rpc_id(HOST_PEER_ID, RPC_JOIN_REQUEST, _pending_display_name, _pending_role_key)


func _on_connection_failed() -> void:
	if mode != Mode.CLIENT:
		return
	_finish_client_with_error("Не удалось подключиться к серверу")


func _on_server_disconnected() -> void:
	if mode != Mode.CLIENT:
		return
	_finish_client_with_error("Сессия завершена: хост закрыл сервер или связь потеряна")


func _on_peer_disconnected(peer_id: int) -> void:
	if mode != Mode.HOST or _session_service == null:
		return
	var was_gm: bool = _role_of(peer_id) == SessionService.ROLE_GM
	if _session_service.remove_participant(peer_id):
		if _movement_sim != null:
			_movement_sim.remove_hero(peer_id)
		var roster_changed: bool = _hero_roster != null and _hero_roster.remove_player(peer_id)
		var encounter_changed: bool = _encounter != null and _encounter.handle_peer_disconnected(peer_id)
		_server_broadcast_snapshot()
		if roster_changed and not encounter_changed:
			_broadcast_hero_roster()
		# Мастер отключился: снимаем вселение и паузу, чтобы игроки не остались замороженными.
		if was_gm and _gm != null and _gm.handle_gm_disconnected():
			_update_pause_signal()
			_broadcast_world_snapshot()
			_broadcast_world_info()
			_broadcast_gm_snapshot()


func _on_connect_timeout(attempt_id: int) -> void:
	if mode != Mode.CLIENT or phase != Phase.CONNECTING or attempt_id != _connect_attempt_id:
		return
	_finish_client_with_error("Сервер не ответил вовремя")


## --- Служебное ---

func _finish_client_with_error(reason: String) -> void:
	_reset_connection()
	last_notice = reason
	session_ended.emit(reason, true)


func _reset_connection() -> void:
	mode = Mode.NONE
	phase = Phase.OFFLINE
	snapshot = {}
	_session_service = null
	_movement_sim = null
	_hero_roster = null
	_encounter = null
	_encounter_outcome_emitted = false
	_trigger_consumed = false
	_world = null
	_alife = null
	_gm = null
	_npc_combat_signature = ""
	_last_pause_emitted = false
	_last_gm_npc_input_seq = 0
	_autosave_accumulator = 0.0
	last_autosave_error = ""
	last_autosave_msec = 0
	_pending_autosave_after_combat = false
	latest_world_snapshot = {}
	latest_hero_roster = {}
	latest_encounter = {}
	latest_world_info = {}
	latest_gm = {}
	_world_snapshot_accumulator = 0.0
	local_peer_id = 0
	_pending_display_name = ""
	_pending_role_key = &""
	_connect_attempt_id += 1
	var old_peer: MultiplayerPeer = multiplayer.multiplayer_peer
	multiplayer.multiplayer_peer = null
	if old_peer != null:
		old_peer.close()
	if not App.is_server():
		App.set_role(GameRole.Kind.PLAYER)


func _report_local_error(message: String) -> void:
	last_notice = message
	error_occurred.emit(message)


func _is_server_authority() -> bool:
	return mode == Mode.HOST or (mode == Mode.NONE and OS.has_feature("dedicated_server"))


func _normalize_role_key(role_key: StringName) -> StringName:
	match String(role_key).to_lower():
		"player":
			return GameRole.KEY_PLAYER
		"gm", "master":
			return GameRole.KEY_GM
		"observer", "spectator":
			return GameRole.KEY_OBSERVER
		_:
			return &""
