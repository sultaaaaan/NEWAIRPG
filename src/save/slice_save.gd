class_name SliceSave
extends RefCounted
## M1.7: полное сохранение/загрузка состояния вертикального среза.
## Конверт (user://saves/<slot>.json):
##   format  — "newairpg.slice"
##   version — версия конверта (2; v1 — legacy-файлы M1.6 только с A-Life-срезом)
##   meta    — метаданные сессии: world_id, world_seed, saved_at, trigger_consumed
##   alife   — AlifeSimulation.export_state() (собственная версия 1: часы, записи NPC L1/L2,
##             отряды-токены, smart objects, объекты Мастера)
##   roster  — HeroRoster.export_state() (черновики, герои с инвентарями, RNG/журнал бросков)
##   movement — MovementSimulation.export_state() (позиции/поворот героев)
##   encounter — Encounter.export_state() (активный/завершённый бой; {} — боя не было)
##   gm      — GmService.export_state() (пауза, журнал действий, реакция)
## Транспорт и игровые объекты сюда не входят: сборку/применение делает NetSession.

const FORMAT: String = "newairpg.slice"
const VERSION: int = 2


static func slot_path(slot: String) -> String:
	return AlifeSimulation.slot_path(slot)


static func make_envelope(
	meta: Dictionary,
	alife_state: Dictionary,
	roster_state: Dictionary,
	movement_state: Dictionary,
	encounter_state: Dictionary,
	gm_state: Dictionary
) -> Dictionary:
	return {
		"format": FORMAT,
		"version": VERSION,
		"meta": meta.duplicate(true),
		"alife": alife_state.duplicate(true),
		"roster": roster_state.duplicate(true),
		"movement": movement_state.duplicate(true),
		"encounter": encounter_state.duplicate(true),
		"gm": gm_state.duplicate(true),
	}


## Записать конверт в файл (создаёт каталог). Возвращает "" или текст ошибки.
static func write_file(path: String, state: Dictionary) -> String:
	if path.is_empty():
		return "Не указан путь сохранения"
	var dir_path: String = path.get_base_dir()
	if not dir_path.is_empty():
		var absolute_dir: String = ProjectSettings.globalize_path(dir_path)
		if not DirAccess.dir_exists_absolute(absolute_dir):
			var mkdir_error: Error = DirAccess.make_dir_recursive_absolute(absolute_dir)
			if mkdir_error != OK:
				return "Не удалось создать каталог сохранения: %s" % absolute_dir
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "Не удалось открыть файл сохранения на запись: %s" % path
	file.store_string(JSON.stringify(state, "\t", true, true))
	file.close()
	return ""


## Прочитать и нормализовать сохранение. Возвращает {error: String, data: Dictionary}.
## Legacy-файл M1.6 (AlifeSimulation.export_state, version 1 без конверта) принимается как
## сохранение с пустыми героями/боем: игроки получат свежие черновики, A-Life загрузится.
static func read_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"error": "Сохранение не найдено: %s" % path, "data": {}}
	var text: String = FileAccess.get_file_as_string(path)
	# JSON.new().parse не шумит ошибкой парсера в лог движка (в отличие от JSON.parse_string).
	var json: JSON = JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return {"error": "Повреждённый файл сохранения: %s" % path, "data": {}}
	return normalize(json.data as Dictionary)


## Проверить/нормализовать конверт. Возвращает {error: String, data: Dictionary}.
static func normalize(raw: Dictionary) -> Dictionary:
	var format_value: String = str(raw.get("format", ""))
	if format_value == FORMAT:
		var version: int = int(raw.get("version", 0))
		if version != VERSION:
			return {"error": "Неподдерживаемая версия сохранения: %d" % version, "data": {}}
		var meta_value: Variant = raw.get("meta", {})
		var data: Dictionary = {
			"meta": (meta_value as Dictionary).duplicate(true) if meta_value is Dictionary else {},
			"alife": _section(raw.get("alife", {})),
			"roster": _section(raw.get("roster", {})),
			"movement": _section(raw.get("movement", {})),
			"encounter": _section(raw.get("encounter", {})),
			"gm": _section(raw.get("gm", {})),
		}
		return {"error": "", "data": data}
	# Legacy M1.6: голый A-Life-срез (version 1, region_id/records на верхнем уровне).
	if int(raw.get("version", 0)) == AlifeSimulation.SAVE_VERSION and (raw.has("region_id") or raw.has("records")):
		var meta: Dictionary = {
			"legacy": true,
			"world_id": str(raw.get("region_id", "")),
			"world_seed": int(raw.get("seed", 0)),
			"saved_at": 0.0,
			"trigger_consumed": false,
		}
		return {
			"error": "",
			"data": {
				"meta": meta,
				"alife": raw.duplicate(true),
				"roster": {},
				"movement": {},
				"encounter": {},
				"gm": {},
			},
		}
	return {"error": "Повреждённый файл сохранения: неизвестный формат", "data": {}}


static func _section(value: Variant) -> Dictionary:
	if value is Dictionary:
		return (value as Dictionary).duplicate(true)
	return {}
