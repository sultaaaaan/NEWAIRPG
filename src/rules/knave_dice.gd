class_name KnaveDice
extends RefCounted
## Детерминированный генератор бросков Knave с журналом (для сервера и будущей панели арбитра).
## Все броски логируются: кто, что, кости, модификатор, цель, итог, успех, seed и состояние RNG до броска.
## M1.3: d20-проверки с преимуществом/помехой, обычные кости (3d6, 1d8, d20 таблиц).


const D20_SIDES: int = 20

var initial_seed: int = 0

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _log: Array[Dictionary] = []
var _next_roll_id: int = 1


func _init(seed_value: int = 0) -> void:
	initial_seed = seed_value
	_rng.seed = seed_value


## Бросить count костей с sides гранями. Один вызов = одна запись журнала.
func roll_dice(
	sides: int,
	count: int = 1,
	kind: String = "dice",
	actor: String = "",
	label: String = "",
	extra: Dictionary = {}
) -> Array[int]:
	if sides < 1 or count < 1:
		push_error("KnaveDice.roll_dice: sides и count должны быть >= 1")
		return []
	var state_before: int = _rng.state
	var dice: Array[int] = []
	var total: int = 0
	for _index: int in range(count):
		var rolled: int = _rng.randi_range(1, sides)
		dice.append(rolled)
		total += rolled
	var entry: Dictionary = {
		"roll_id": _next_roll_id,
		"kind": kind,
		"actor": actor,
		"label": label,
		"mode": KnaveRules.MODE_NORMAL,
		"sides": sides,
		"dice": dice,
		"kept": total,
		"bonus": 0,
		"modifier": 0,
		"total": total,
		"target": -1,
		"has_target": false,
		"success": false,
		"natural": 0,
		"is_natural_20": false,
		"is_natural_1": false,
		"seed": initial_seed,
		"state_before": state_before,
		"meta": extra.duplicate(true),
	}
	_append_log(entry)
	return dice


## Проверка/спасбросок/атака по d20: итог = выбранная d20 + bonus + modifier; успех строго > target.
## mode: normal (1d20), advantage (2d20, большая), disadvantage (2d20, меньшая).
func roll_check(
	bonus: int,
	target: int,
	mode: String = KnaveRules.MODE_NORMAL,
	kind: String = "check",
	actor: String = "",
	label: String = "",
	modifier: int = 0,
	extra: Dictionary = {}
) -> Dictionary:
	var normalized_mode: String = KnaveRules.normalize_mode(mode)
	var state_before: int = _rng.state
	var dice_count: int = 1 if normalized_mode == KnaveRules.MODE_NORMAL else 2
	var dice: Array[int] = []
	for _index: int in range(dice_count):
		dice.append(_rng.randi_range(1, D20_SIDES))
	var kept: int = dice[0]
	if dice.size() > 1:
		if normalized_mode == KnaveRules.MODE_ADVANTAGE:
			kept = maxi(dice[0], dice[1])
		else:
			kept = mini(dice[0], dice[1])
	var total: int = KnaveRules.check_total(kept, bonus, modifier)
	var success: bool = KnaveRules.is_success(total, target)
	var entry: Dictionary = {
		"roll_id": _next_roll_id,
		"kind": kind,
		"actor": actor,
		"label": label,
		"ability": str(extra.get("ability", "")),
		"mode": normalized_mode,
		"sides": D20_SIDES,
		"dice": dice,
		"kept": kept,
		"bonus": bonus,
		"modifier": modifier,
		"total": total,
		"target": target,
		"has_target": true,
		"success": success,
		"natural": kept,
		"is_natural_20": kept == D20_SIDES,
		"is_natural_1": kept == 1,
		"seed": initial_seed,
		"state_before": state_before,
		"meta": extra.duplicate(true),
	}
	_append_log(entry)
	return entry.duplicate(true)


func log_size() -> int:
	return _log.size()


func get_log() -> Array[Dictionary]:
	return _log.duplicate(true)


func get_last_roll() -> Dictionary:
	if _log.is_empty():
		return {}
	return (_log[_log.size() - 1] as Dictionary).duplicate(true)


func clear_log() -> void:
	_log.clear()
	_next_roll_id = 1


## Внутренний доступ к состоянию RNG — для диагностики и будущего сохранения/воспроизведения.
func get_rng_state() -> int:
	return _rng.state


func set_rng_state(state: int) -> void:
	_rng.state = state


## --- M1.7: сохранение состояния RNG и журнала бросков (JSON-совместимо) ---

## Снять состояние генератора и журнала для сохранения среза. 64-битное состояние RNG
## хранится строкой, чтобы не потерять точность при прохождении через JSON.
func export_state() -> Dictionary:
	var log_out: Array = []
	for entry: Dictionary in _log:
		log_out.append(encode_roll(entry))
	return {
		"initial_seed": initial_seed,
		"rng_state": str(_rng.state),
		"next_roll_id": _next_roll_id,
		"log": log_out,
	}


## Восстановить генератор и журнал из сохранения (дальнейшие броски детерминированно продолжаются).
func import_state(data: Dictionary) -> void:
	initial_seed = int(data.get("initial_seed", 0))
	_rng.seed = initial_seed
	var state_text: String = str(data.get("rng_state", ""))
	if not state_text.is_empty():
		_rng.state = int(state_text)
	_next_roll_id = maxi(1, int(data.get("next_roll_id", 1)))
	_log.clear()
	var raw_log: Variant = data.get("log", [])
	if raw_log is Array:
		for raw_variant: Variant in raw_log as Array:
			if raw_variant is Dictionary:
				_log.append(decode_roll(raw_variant as Dictionary))


## Запись журнала → JSON-совместимая копия (state_before — строкой).
static func encode_roll(entry: Dictionary) -> Dictionary:
	var out: Dictionary = entry.duplicate(true)
	out["state_before"] = str(int(entry.get("state_before", 0)))
	return out


## JSON-совместимая копия → запись журнала с целочисленными полями (JSON читает числа как float).
static func decode_roll(raw: Dictionary) -> Dictionary:
	var out: Dictionary = raw.duplicate(true)
	for key: String in ["roll_id", "sides", "kept", "bonus", "modifier", "total", "target", "natural", "seed"]:
		if out.has(key):
			out[key] = int(out[key])
	if out.has("state_before"):
		out["state_before"] = int(str(out["state_before"]))
	if out.has("dice") and out["dice"] is Array:
		var dice_out: Array = []
		for die_variant: Variant in out["dice"] as Array:
			dice_out.append(int(die_variant))
		out["dice"] = dice_out
	for key: String in ["has_target", "success", "is_natural_20", "is_natural_1"]:
		if out.has(key):
			out[key] = bool(out[key])
	for key: String in ["kind", "actor", "label", "mode", "ability"]:
		if out.has(key):
			out[key] = str(out[key])
	return out


func _append_log(entry: Dictionary) -> void:
	_log.append(entry)
	_next_roll_id += 1
