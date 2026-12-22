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


func _append_log(entry: Dictionary) -> void:
	_log.append(entry)
	_next_roll_id += 1
