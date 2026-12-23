class_name AlifeScheduler
extends RefCounted
## Бюджетный планировщик A-Life (M1.6): один на сервер.
## Не имеет собственного _process: AlifeSimulation вызывает begin_tick()/take_*() из физического тика.
## Считает бюджеты L2-акторов, L1-токенов, переходов LOD и планирования пути, честно ротирует акторов
## и хранит метрики для GM-консоли/тестов.

const L2_TICK_INTERVAL: float = 0.1
const L1_TICK_INTERVAL: float = 1.5
const MAX_TICKS_PER_CALL: int = 8

## Бюджеты на один L2/L1-тик. Значения можно менять через set_budget().
var l2_actor_budget: int = 8
var l1_token_budget: int = 2
var transition_budget: int = 2
var path_plan_budget: int = 4

var metrics: Dictionary = {}
## Служебные аккумуляторы реального времени (не сохраняются в сейв).
var _l2_accumulator: float = 0.0
var _l1_accumulator: float = 0.0
var _l2_cursor: int = 0
var _l1_cursor: int = 0
var _tick_started_usec: int = 0
var _last_tick_usec: int = 0


func configure(budgets: Dictionary = {}) -> void:
	l2_actor_budget = maxi(1, int(budgets.get("l2_actors", l2_actor_budget)))
	l1_token_budget = maxi(1, int(budgets.get("l1_tokens", l1_token_budget)))
	transition_budget = maxi(1, int(budgets.get("transitions", transition_budget)))
	path_plan_budget = maxi(1, int(budgets.get("path_plans", path_plan_budget)))
	_l2_accumulator = 0.0
	_l1_accumulator = 0.0
	_l2_cursor = 0
	_l1_cursor = 0
	_tick_started_usec = 0
	_last_tick_usec = 0
	metrics = {
		"tick_count": 0,
		"real_seconds": 0.0,
		"l2_ticks": 0,
		"l1_ticks": 0,
		"l2_actor_steps": 0,
		"l2_actor_steps_total": 0,
		"l2_actor_skips": 0,
		"l1_token_steps": 0,
		"l1_token_steps_total": 0,
		"l1_token_skips": 0,
		"transitions": 0,
		"transitions_deferred": 0,
		"path_plans": 0,
		"path_plans_deferred": 0,
		"l2_ticks_this_call": 0,
		"l1_ticks_this_call": 0,
		"last_tick_ms": 0.0,
		"max_tick_ms": 0.0,
	}


func set_budget(key: String, value: int) -> void:
	match key:
		"l2_actors":
			l2_actor_budget = maxi(1, value)
		"l1_tokens":
			l1_token_budget = maxi(1, value)
		"transitions":
			transition_budget = maxi(1, value)
		"path_plans":
			path_plan_budget = maxi(1, value)


func get_budgets() -> Dictionary:
	return {
		"l2_actors": l2_actor_budget,
		"l1_tokens": l1_token_budget,
		"transitions": transition_budget,
		"path_plans": path_plan_budget,
		"l2_tick_interval": L2_TICK_INTERVAL,
		"l1_tick_interval": L1_TICK_INTERVAL,
	}


## Начать физический тик: обнулить счётчики «за этот вызов» и запомнить время.
func begin_tick(delta: float) -> void:
	_tick_started_usec = Time.get_ticks_usec()
	metrics["tick_count"] = int(metrics.get("tick_count", 0)) + 1
	metrics["real_seconds"] = float(metrics.get("real_seconds", 0.0)) + maxf(0.0, delta)
	metrics["l2_ticks_this_call"] = 0
	metrics["l1_ticks_this_call"] = 0
	metrics["l2_actor_steps"] = 0
	metrics["l1_token_steps"] = 0
	metrics["l2_actor_skips"] = 0
	metrics["l1_token_skips"] = 0


## Завершить физический тик: замерить длительность (для бюджета/профиля).
func end_tick() -> void:
	if _tick_started_usec <= 0:
		return
	_last_tick_usec = maxi(0, Time.get_ticks_usec() - _tick_started_usec)
	_tick_started_usec = 0
	var ms: float = float(_last_tick_usec) / 1000.0
	metrics["last_tick_ms"] = ms
	metrics["max_tick_ms"] = maxf(float(metrics.get("max_tick_ms", 0.0)), ms)


## Сколько L2-тиков (10 Гц) накопилось за delta. Остаток переносится, но не больше MAX_TICKS_PER_CALL.
func take_l2_ticks(delta: float) -> int:
	_l2_accumulator += maxf(0.0, delta)
	var count: int = 0
	while _l2_accumulator >= L2_TICK_INTERVAL and count < MAX_TICKS_PER_CALL:
		_l2_accumulator -= L2_TICK_INTERVAL
		count += 1
	if _l2_accumulator > L2_TICK_INTERVAL * float(MAX_TICKS_PER_CALL):
		_l2_accumulator = 0.0
	if count > 0:
		metrics["l2_ticks"] = int(metrics.get("l2_ticks", 0)) + count
		metrics["l2_ticks_this_call"] = count
	return count


## Сколько L1-тиков (раз в 1.5 с) накопилось за delta.
func take_l1_ticks(delta: float) -> int:
	_l1_accumulator += maxf(0.0, delta)
	var count: int = 0
	while _l1_accumulator >= L1_TICK_INTERVAL and count < MAX_TICKS_PER_CALL:
		_l1_accumulator -= L1_TICK_INTERVAL
		count += 1
	if _l1_accumulator > L1_TICK_INTERVAL * float(MAX_TICKS_PER_CALL):
		_l1_accumulator = 0.0
	if count > 0:
		metrics["l1_ticks"] = int(metrics.get("l1_ticks", 0)) + count
		metrics["l1_ticks_this_call"] = count
	return count


## Честная ротация L2-акторов: выбрать не больше бюджета индексов из count, начиная с курсора.
## Возвращает {indices: Array[int], skipped: int, next_cursor: int}.
func select_l2_indices(count: int, budget: int = -1) -> Dictionary:
	var limit: int = l2_actor_budget if budget < 0 else maxi(0, budget)
	var indices: Array[int] = []
	if count <= 0:
		return {"indices": indices, "skipped": 0, "next_cursor": 0}
	var take: int = mini(limit, count)
	var cursor: int = posmod(_l2_cursor, count)
	for offset: int in range(take):
		indices.append((cursor + offset) % count)
	_l2_cursor = (cursor + take) % count
	return {"indices": indices, "skipped": maxi(0, count - take), "next_cursor": _l2_cursor}


## То же для L1-токенов отрядов.
func select_l1_indices(count: int, budget: int = -1) -> Dictionary:
	var limit: int = l1_token_budget if budget < 0 else maxi(0, budget)
	var indices: Array[int] = []
	if count <= 0:
		return {"indices": indices, "skipped": 0, "next_cursor": 0}
	var take: int = mini(limit, count)
	var cursor: int = posmod(_l1_cursor, count)
	for offset: int in range(take):
		indices.append((cursor + offset) % count)
	_l1_cursor = (cursor + take) % count
	return {"indices": indices, "skipped": maxi(0, count - take), "next_cursor": _l1_cursor}


func note_l2_step() -> void:
	metrics["l2_actor_steps"] = int(metrics.get("l2_actor_steps", 0)) + 1
	metrics["l2_actor_steps_total"] = int(metrics.get("l2_actor_steps_total", 0)) + 1


func note_l1_step() -> void:
	metrics["l1_token_steps"] = int(metrics.get("l1_token_steps", 0)) + 1
	metrics["l1_token_steps_total"] = int(metrics.get("l1_token_steps_total", 0)) + 1


func note_l2_skips(count: int) -> void:
	metrics["l2_actor_skips"] = int(metrics.get("l2_actor_skips", 0)) + maxi(0, count)


func note_l1_skips(count: int) -> void:
	metrics["l1_token_skips"] = int(metrics.get("l1_token_skips", 0)) + maxi(0, count)


func note_transition() -> void:
	metrics["transitions"] = int(metrics.get("transitions", 0)) + 1


func note_transition_deferred(count: int = 1) -> void:
	metrics["transitions_deferred"] = int(metrics.get("transitions_deferred", 0)) + maxi(0, count)


func note_path_plan() -> void:
	metrics["path_plans"] = int(metrics.get("path_plans", 0)) + 1


func note_path_deferred(count: int = 1) -> void:
	metrics["path_plans_deferred"] = int(metrics.get("path_plans_deferred", 0)) + maxi(0, count)


## Снимок для GM-консоли/тестов (копия, без служебных аккумуляторов).
func get_snapshot() -> Dictionary:
	var out: Dictionary = metrics.duplicate(true)
	out["budgets"] = get_budgets()
	return out


func reset_runtime() -> void:
	_l2_accumulator = 0.0
	_l1_accumulator = 0.0
	_l2_cursor = 0
	_l1_cursor = 0
	_tick_started_usec = 0
	_last_tick_usec = 0
