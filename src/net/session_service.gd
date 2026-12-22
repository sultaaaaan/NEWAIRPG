class_name SessionService
extends RefCounted
## Серверная доменная логика лобби и ролей (без сети и UI).
## Хранит участников, распределяет слоты игроков (1–4), место Мастера (1) и наблюдателей.
## Валидирует все изменения; сетевой слой лишь передаёт сюда запросы и рассылает снапшот.


const MAX_PLAYERS: int = 4
const MAX_GMS: int = 1
const MAX_PARTICIPANTS: int = 5
const MIN_PLAYERS_TO_START: int = 1
const HOST_PEER_ID: int = 1
const MAX_NAME_LENGTH: int = 24
const FALLBACK_HOST_NAME: String = "Хозяин"
const FALLBACK_GUEST_NAME: String = "Странник"

const ROLE_PLAYER: String = "player"
const ROLE_GM: String = "gm"
const ROLE_OBSERVER: String = "observer"

const PHASE_LOBBY: String = "lobby"
const PHASE_IN_SESSION: String = "in_session"

const DEFAULT_WORLD_ID: String = "crossroads"

var phase: String = PHASE_LOBBY
var world_seed: int = 0
var world_id: String = ""

var _participants: Dictionary = {}


## Добавить локального хоста (peer_id = 1). Возвращает "" при успехе или текст ошибки.
func add_host(display_name: String, role_key: StringName) -> String:
	if not _participants.is_empty():
		return "Хост уже добавлен в это лобби"
	return _add_participant(HOST_PEER_ID, display_name, role_key, true, FALLBACK_HOST_NAME)


## Обработать запрос на вход. Возвращает { "ok": bool, "error": String }.
func handle_join_request(peer_id: int, display_name: String, role_key: StringName) -> Dictionary:
	if peer_id <= 0 or peer_id == HOST_PEER_ID:
		return {"ok": false, "error": "Некорректный идентификатор участника"}
	if _participants.has(peer_id):
		return {"ok": true, "error": ""}
	if phase != PHASE_LOBBY:
		return {"ok": false, "error": "Сессия уже идёт — подключение возможно только в лобби"}
	if _participants.size() >= MAX_PARTICIPANTS:
		return {"ok": false, "error": "Лобби заполнено: максимум 5 участников (4 игрока + Мастер)"}
	var error: String = _add_participant(peer_id, display_name, role_key, false, FALLBACK_GUEST_NAME)
	if error != "":
		return {"ok": false, "error": error}
	return {"ok": true, "error": ""}


## Сменить роль участника (только в лобби). Возвращает "" при успехе или текст ошибки.
func set_role(peer_id: int, role_key: StringName) -> String:
	if phase != PHASE_LOBBY:
		return "Роль можно менять только в лобби"
	if not _participants.has(peer_id):
		return "Участник не найден"
	var role: String = _normalize_role(role_key)
	if role.is_empty():
		return "Недопустимая роль"
	var participant: Dictionary = _participants[peer_id]
	if String(participant["role"]) == role:
		return ""
	var availability_error: String = _check_role_available(peer_id, role)
	if availability_error != "":
		return availability_error
	participant["role"] = role
	participant["slot"] = _find_free_player_slot() if role == ROLE_PLAYER else 0
	if peer_id != HOST_PEER_ID:
		participant["ready"] = false
	return ""


## Отметить готовность (только в лобби). Хост всегда готов; наблюдатели не отмечаются.
func set_ready(peer_id: int, is_ready: bool) -> String:
	if phase != PHASE_LOBBY:
		return "Менять готовность можно только в лобби"
	if not _participants.has(peer_id):
		return "Участник не найден"
	var participant: Dictionary = _participants[peer_id]
	if bool(participant["is_host"]):
		participant["ready"] = true
		return ""
	if String(participant["role"]) == ROLE_OBSERVER:
		participant["ready"] = false
		return ""
	participant["ready"] = is_ready
	return ""


## Удалить участника (отключился/вышел). Хост не удаляется — сервер закрывает сессию сам.
func remove_participant(peer_id: int) -> bool:
	if peer_id == HOST_PEER_ID:
		return false
	return _participants.erase(peer_id)


func has_participant(peer_id: int) -> bool:
	return _participants.has(peer_id)


func get_participant(peer_id: int) -> Dictionary:
	if not _participants.has(peer_id):
		return {}
	return (_participants[peer_id] as Dictionary).duplicate(true)


## Можно ли стартовать: фаза lobby, есть хотя бы 1 игрок, все не-хосты (кроме наблюдателей) готовы.
func can_start() -> bool:
	if phase != PHASE_LOBBY:
		return false
	if _count_role(ROLE_PLAYER) < MIN_PLAYERS_TO_START:
		return false
	for participant_variant: Variant in _participants.values():
		var participant: Dictionary = participant_variant
		if bool(participant["is_host"]):
			continue
		if String(participant["role"]) == ROLE_OBSERVER:
			continue
		if not bool(participant["ready"]):
			return false
	return true


## Перевести лобби в активную сессию. Возвращает "" при успехе или причину отказа.
func start_session(seed_value: int, world: String = DEFAULT_WORLD_ID) -> String:
	if phase != PHASE_LOBBY:
		return "Сессия уже запущена"
	if not can_start():
		return "Нельзя начать: нужен хотя бы 1 игрок, а все участники кроме наблюдателей должны быть готовы"
	phase = PHASE_IN_SESSION
	world_seed = seed_value
	world_id = world
	return ""


## Полный снапшот для сети и UI. Копия: вызывающий код не может изменить внутреннее состояние.
func get_snapshot() -> Dictionary:
	var participants_copy: Array = []
	for participant_variant: Variant in _participants.values():
		var participant: Dictionary = participant_variant
		participants_copy.append(participant.duplicate(true))
	participants_copy.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			return int(left["peer_id"]) < int(right["peer_id"])
	)
	return {
		"phase": phase,
		"host_peer_id": HOST_PEER_ID,
		"max_players": MAX_PLAYERS,
		"max_gm": MAX_GMS,
		"max_participants": MAX_PARTICIPANTS,
		"min_players": MIN_PLAYERS_TO_START,
		"participants": participants_copy,
		"connected_count": participants_copy.size(),
		"player_count": _count_role(ROLE_PLAYER),
		"gm_count": _count_role(ROLE_GM),
		"observer_count": _count_role(ROLE_OBSERVER),
		"can_start": can_start(),
		"world_seed": world_seed,
		"world_id": world_id,
	}


static func sanitize_display_name(raw_name: String, fallback: String) -> String:
	var filtered: String = ""
	for index: int in range(raw_name.length()):
		var code: int = raw_name.unicode_at(index)
		if code >= 32 and code != 127:
			filtered += raw_name[index]
		else:
			filtered += " "
	filtered = filtered.strip_edges()
	if filtered.length() > MAX_NAME_LENGTH:
		filtered = filtered.substr(0, MAX_NAME_LENGTH).strip_edges()
	if filtered.is_empty():
		return fallback
	return filtered


static func role_label(role: String) -> String:
	match role:
		ROLE_PLAYER:
			return "Игрок"
		ROLE_GM:
			return "Мастер"
		ROLE_OBSERVER:
			return "Наблюдатель"
		_:
			return "Неизвестно"


func _add_participant(
	peer_id: int, display_name: String, role_key: StringName, is_host: bool, fallback_name: String
) -> String:
	var role: String = _normalize_role(role_key)
	if role.is_empty():
		return "Недопустимая роль"
	var availability_error: String = _check_role_available(peer_id, role)
	if availability_error != "":
		return availability_error
	var slot: int = _find_free_player_slot() if role == ROLE_PLAYER else 0
	_participants[peer_id] = {
		"peer_id": peer_id,
		"name": sanitize_display_name(display_name, fallback_name),
		"role": role,
		"slot": slot,
		"ready": true if is_host else false,
		"is_host": is_host,
	}
	return ""


func _check_role_available(peer_id: int, role: String) -> String:
	match role:
		ROLE_PLAYER:
			if _find_free_player_slot() == 0:
				return "Все места игроков заняты (4/4) — можно выбрать роль наблюдателя"
		ROLE_GM:
			for participant_variant: Variant in _participants.values():
				var participant: Dictionary = participant_variant
				if int(participant["peer_id"]) == peer_id:
					continue
				if String(participant["role"]) == ROLE_GM:
					return "Место Мастера уже занято другим участником"
		ROLE_OBSERVER:
			pass
		_:
			return "Недопустимая роль"
	return ""


func _find_free_player_slot() -> int:
	for slot: int in range(1, MAX_PLAYERS + 1):
		var occupied: bool = false
		for participant_variant: Variant in _participants.values():
			var participant: Dictionary = participant_variant
			if String(participant["role"]) == ROLE_PLAYER and int(participant["slot"]) == slot:
				occupied = true
				break
		if not occupied:
			return slot
	return 0


func _count_role(role: String) -> int:
	var count: int = 0
	for participant_variant: Variant in _participants.values():
		var participant: Dictionary = participant_variant
		if String(participant["role"]) == role:
			count += 1
	return count


static func _normalize_role(role_key: StringName) -> String:
	match String(role_key).to_lower():
		"player":
			return ROLE_PLAYER
		"gm", "master":
			return ROLE_GM
		"observer", "spectator":
			return ROLE_OBSERVER
		_:
			return ""
