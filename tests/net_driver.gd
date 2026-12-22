extends Node
## Интеграционный драйвер реального ENet-соединения (запускается отдельным процессом).
## Пример:
##   godot --headless --path . res://tests/net_driver.tscn -- --mode=host --role=gm --name=Мастер --port=24611 --expect-players=4 --hold=1.5
##   godot --headless --path . res://tests/net_driver.tscn -- --mode=client --role=player --name=Аня --port=24611 --auto-ready=1 --expect-players=4
## Драйвер не заменяет UI-тесты: он проверяет сетевой протокол, роли, готовность, старт и отключения.


var _mode: String = "client"
var _role: String = "player"
var _name: String = "Driver"
var _port: int = 24611
var _delay: float = 0.0
var _auto_ready: bool = true
var _expected_players: int = -1
var _expect_reject: bool = false
var _hold: float = 1.0
var _leave_after: float = 0.0
var _timeout: float = 30.0

var _elapsed: float = 0.0
var _attempted: bool = false
var _host_start_requested: bool = false
var _host_left: bool = false
var _ready_sent: bool = false
var _left: bool = false
var _started: bool = false
var _started_elapsed: float = -1.0
var _players_ok: bool = true
var _done: bool = false


func _ready() -> void:
	_parse_args()
	NetSession.state_changed.connect(_on_state_changed)
	NetSession.session_started.connect(_on_session_started)
	NetSession.session_ended.connect(_on_session_ended)
	NetSession.error_occurred.connect(_on_error)
	print("[driver:%s] ready mode=%s role=%s port=%d" % [_name, _mode, _role, _port])


func _process(delta: float) -> void:
	if _done:
		return
	_elapsed += delta
	if _elapsed > _timeout:
		print("[driver:%s] TIMEOUT" % _name)
		if NetSession.is_online():
			NetSession.leave_session()
		_finish(3)
		return
	if _mode == "host":
		_process_host()
	else:
		_process_client()


func _process_host() -> void:
	if not _attempted and _elapsed >= 0.25:
		_attempted = true
		var host_error: Error = NetSession.host_session(_name, StringName(_role), _port)
		print("[driver:%s] host_session err=%d" % [_name, host_error])
		if host_error != OK:
			_finish(2)
			return
	if _attempted and not _host_start_requested and NetSession.phase == NetSession.Phase.LOBBY:
		var current: Dictionary = NetSession.snapshot
		if _expected_players <= 0:
			_expected_players = int(current.get("player_count", 0))
		if int(current.get("player_count", 0)) >= _expected_players and bool(current.get("can_start", false)):
			_host_start_requested = true
			print("[driver:%s] request start_session players=%d" % [_name, int(current.get("player_count", 0))])
			NetSession.start_session()
	if _started and _started_elapsed >= 0.0 and not _host_left and _elapsed - _started_elapsed >= _hold:
		_host_left = true
		print("[driver:%s] host closing server" % _name)
		NetSession.leave_session("интеграционный тест завершён")


func _process_client() -> void:
	if not _attempted and _elapsed >= _delay:
		_attempted = true
		var join_error: Error = NetSession.join_session("127.0.0.1", _port, _name, StringName(_role))
		print("[driver:%s] join_session err=%d" % [_name, join_error])
		if join_error != OK:
			_finish(2)
			return
	if _started and _leave_after > 0.0 and not _left and _elapsed - _started_elapsed >= _leave_after:
		_left = true
		print("[driver:%s] client leaving session" % _name)
		NetSession.leave_session()


func _on_state_changed(current_snapshot: Dictionary) -> void:
	var phase: String = str(current_snapshot.get("phase", ""))
	var local: Dictionary = NetSession.get_local_participant()
	print(
		"[driver:%s] state phase=%s players=%d gm=%d participants=%d local_role=%s can_start=%s"
		% [
			_name,
			phase,
			int(current_snapshot.get("player_count", 0)),
			int(current_snapshot.get("gm_count", 0)),
			int(current_snapshot.get("connected_count", 0)),
			str(local.get("role", "-")),
			str(current_snapshot.get("can_start", false)),
		]
	)
	if _mode == "client" and phase == SessionService.PHASE_LOBBY and _auto_ready and not _ready_sent:
		if not local.is_empty() and not bool(local.get("is_host", false)) and str(local.get("role", "")) != SessionService.ROLE_OBSERVER:
			_ready_sent = true
			call_deferred("_send_ready")


func _send_ready() -> void:
	if _done or NetSession.phase != NetSession.Phase.LOBBY:
		return
	print("[driver:%s] set_ready(true)" % _name)
	NetSession.set_ready(true)


func _on_session_started(info: Dictionary) -> void:
	_started = true
	_started_elapsed = _elapsed
	var player_count: int = int(NetSession.snapshot.get("player_count", -1))
	if _expected_players > 0 and player_count != _expected_players:
		_players_ok = false
	print(
		"[driver:%s] SESSION_STARTED world=%s seed=%d local_role=%s players=%d players_ok=%s"
		% [
			_name,
			str(info.get("world_id", "")),
			int(info.get("world_seed", 0)),
			str(info.get("local_role", "")),
			player_count,
			str(_players_ok),
		]
	)


func _on_session_ended(reason: String, was_error: bool) -> void:
	print("[driver:%s] SESSION_ENDED reason=%s was_error=%s" % [_name, reason, str(was_error)])
	if _done:
		return
	if _mode == "host":
		_finish(0)
		return
	if _expect_reject:
		_finish(0 if was_error else 4)
		return
	if _expected_players > 0 and not _players_ok:
		_finish(4)
		return
	_finish(0)


func _on_error(message: String) -> void:
	print("[driver:%s] error: %s" % [_name, message])


func _finish(code: int) -> void:
	if _done:
		return
	_done = true
	print("[driver:%s] EXIT code=%d" % [_name, code])
	get_tree().quit(code)


func _parse_args() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			continue
		var pair: PackedStringArray = arg.substr(2).split("=", true, 1)
		var key: String = pair[0]
		var value: String = pair[1] if pair.size() > 1 else "1"
		match key:
			"mode":
				_mode = value
			"role":
				_role = value.to_lower()
			"name":
				_name = value
			"port":
				_port = int(value)
			"delay":
				_delay = float(value)
			"auto-ready":
				_auto_ready = value != "0"
			"expect-players":
				_expected_players = int(value)
			"expect-reject":
				_expect_reject = value != "0"
			"hold":
				_hold = float(value)
			"leave-after":
				_leave_after = float(value)
			"timeout":
				_timeout = float(value)
