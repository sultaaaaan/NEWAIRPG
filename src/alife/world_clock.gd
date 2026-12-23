class_name WorldClock
extends RefCounted
## Игровые часы A-Life (M1.6). Время идёт только когда симуляция не на паузе и не в бою.
## Минута дня [0, 1440); день начинается с 1. Скорость по умолчанию: 1 реальная секунда = 5 игровых минут
## (1 игровой час = 12 реальных секунд, сутки = 4.8 реальные минуты).

const MINUTES_PER_DAY: int = 1440
const DEFAULT_MINUTES_PER_REAL_SECOND: float = 5.0

var total_minutes: float = 0.0
var minutes_per_real_second: float = DEFAULT_MINUTES_PER_REAL_SECOND
var day: int = 1


func configure(start_hour: int = 8, start_minute: int = 0, p_minutes_per_real_second: float = DEFAULT_MINUTES_PER_REAL_SECOND) -> void:
	var start: int = posmod(start_hour * 60 + start_minute, MINUTES_PER_DAY)
	total_minutes = float(start)
	minutes_per_real_second = maxf(0.0, p_minutes_per_real_second)
	_recalculate_day()


func advance_real_seconds(delta: float) -> void:
	if delta <= 0.0 or minutes_per_real_second <= 0.0:
		return
	advance_minutes(delta * minutes_per_real_second)


func advance_minutes(minutes: float) -> void:
	if minutes <= 0.0:
		return
	total_minutes += minutes
	_recalculate_day()


func _recalculate_day() -> void:
	day = int(floor(total_minutes / float(MINUTES_PER_DAY))) + 1


## Минута внутри суток [0, 1440).
func minute_of_day() -> int:
	return posmod(int(floor(total_minutes)), MINUTES_PER_DAY)


func hour() -> int:
	return minute_of_day() / 60


func minute() -> int:
	return minute_of_day() % 60


## "08:05".
func time_text() -> String:
	return "%02d:%02d" % [hour(), minute()]


## "День 1, 08:05".
func full_text() -> String:
	return "День %d, %s" % [day, time_text()]


func to_dict() -> Dictionary:
	return {
		"total_minutes": total_minutes,
		"minutes_per_real_second": minutes_per_real_second,
		"day": day,
	}


func from_dict(data: Dictionary) -> void:
	total_minutes = maxf(0.0, float(data.get("total_minutes", 480.0)))
	minutes_per_real_second = maxf(0.0, float(data.get("minutes_per_real_second", DEFAULT_MINUTES_PER_REAL_SECOND)))
	_recalculate_day()


## Активен ли интервал расписания [start, end) в минутах суток. Поддерживает переход через полночь.
static func is_time_in_range(minute_of_day_value: int, start_minute: int, end_minute: int) -> bool:
	var now: int = posmod(minute_of_day_value, MINUTES_PER_DAY)
	var start: int = posmod(start_minute, MINUTES_PER_DAY)
	var end: int = posmod(end_minute, MINUTES_PER_DAY)
	if start == end:
		return true
	if start < end:
		return now >= start and now < end
	return now >= start or now < end
