extends Node
## Реестр data-driven контента.
## M1.3: при старте загружает ItemData из res://data/items/*.tres.
## M1.4: дополнительно EnemyData из res://data/enemies/*.tres и EncounterData из res://data/encounters/*.tres.
## Ключи — StringName (item.id / enemy.id / encounter.id); значения — ресурсы контента.
## Глобальные .tres не мутируем: runtime-состояние живёт в InventoryEntry/HeroInventory/Encounter.


signal entry_registered(id: StringName)

const ITEMS_DIR: String = "res://data/items"
const ENEMIES_DIR: String = "res://data/enemies"
const ENCOUNTERS_DIR: String = "res://data/encounters"

var _entries: Dictionary = {}


func _ready() -> void:
	reload_content()


## Полностью перечитать контент из data/. Возвращает число загруженных записей (предметы + противники + встречи).
func reload_content() -> int:
	clear()
	var loaded: int = 0
	loaded += _load_resources_from_dir(ITEMS_DIR, "item")
	loaded += _load_resources_from_dir(ENEMIES_DIR, "enemy")
	loaded += _load_resources_from_dir(ENCOUNTERS_DIR, "encounter")
	return loaded


func register_entry(id: StringName, value: Variant) -> bool:
	if id.is_empty():
		push_error("ContentDB: попытка зарегистрировать пустой id")
		return false
	if value == null:
		push_error("ContentDB: null для записи '%s'" % String(id))
		return false
	if _entries.has(id):
		push_warning("ContentDB: запись '%s' уже зарегистрирована" % String(id))
		return false
	_entries[id] = value
	entry_registered.emit(id)
	return true


func has_entry(id: StringName) -> bool:
	return _entries.has(id)


func get_entry(id: StringName, fallback: Variant = null) -> Variant:
	return _entries.get(id, fallback)


func get_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for key: Variant in _entries.keys():
		ids.append(StringName(key))
	return ids


func count() -> int:
	return _entries.size()


func clear() -> void:
	_entries.clear()


## --- Типизированный доступ к предметам (M1.3) ---

func has_item(item_id: String) -> bool:
	return _entries.has(StringName(item_id)) and _entries[StringName(item_id)] is ItemData


func get_item(item_id: String) -> ItemData:
	if item_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(item_id))
	if value is ItemData:
		return value as ItemData
	return null


func get_all_items() -> Array[ItemData]:
	var items: Array[ItemData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is ItemData:
			items.append(value_variant as ItemData)
	items.sort_custom(
		func(left: ItemData, right: ItemData) -> bool:
			return left.id < right.id
	)
	return items


## --- Типизированный доступ к противникам и встречам (M1.4) ---

func has_enemy(enemy_id: String) -> bool:
	return not enemy_id.is_empty() and _entries.get(StringName(enemy_id)) is EnemyData


func get_enemy(enemy_id: String) -> EnemyData:
	if enemy_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(enemy_id))
	if value is EnemyData:
		return value as EnemyData
	return null


func get_all_enemies() -> Array[EnemyData]:
	var enemies: Array[EnemyData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is EnemyData:
			enemies.append(value_variant as EnemyData)
	enemies.sort_custom(
		func(left: EnemyData, right: EnemyData) -> bool:
			return left.id < right.id
	)
	return enemies


func has_encounter(encounter_id: String) -> bool:
	return not encounter_id.is_empty() and _entries.get(StringName(encounter_id)) is EncounterData


func get_encounter(encounter_id: String) -> EncounterData:
	if encounter_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(encounter_id))
	if value is EncounterData:
		return value as EncounterData
	return null


func get_all_encounters() -> Array[EncounterData]:
	var encounters: Array[EncounterData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is EncounterData:
			encounters.append(value_variant as EncounterData)
	encounters.sort_custom(
		func(left: EncounterData, right: EncounterData) -> bool:
			return left.id < right.id
	)
	return encounters


## Первая встреча по алфавиту id — триггер мира по умолчанию (в v0 это goblin_patrol).
func get_default_encounter() -> EncounterData:
	var encounters: Array[EncounterData] = get_all_encounters()
	if encounters.is_empty():
		return null
	return encounters[0]


func _load_resources_from_dir(dir_path: String, kind: String) -> int:
	var loaded: int = 0
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		push_warning("ContentDB: каталог контента недоступен: %s" % dir_path)
		return 0
	dir.list_dir_begin()
	var file_name: String = dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir() and not file_name.begins_with("."):
			var extension: String = file_name.get_extension().to_lower()
			if extension == "tres" or extension == "res":
				var resource_path: String = "%s/%s" % [dir_path, file_name]
				var resource: Resource = load(resource_path) as Resource
				if _register_typed_resource(resource, resource_path, kind):
					loaded += 1
		file_name = dir.get_next()
	dir.list_dir_end()
	return loaded


func _register_typed_resource(resource: Resource, resource_path: String, kind: String) -> bool:
	var entry_id: String = ""
	var expected_label: String = kind
	match kind:
		"item":
			if resource is ItemData:
				entry_id = (resource as ItemData).id
				expected_label = "предмета"
				if entry_id.is_empty():
					push_error("ContentDB: у предмета %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является ItemData" % resource_path)
				return false
		"enemy":
			if resource is EnemyData:
				entry_id = (resource as EnemyData).id
				expected_label = "противника"
				if entry_id.is_empty():
					push_error("ContentDB: у противника %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является EnemyData" % resource_path)
				return false
		"encounter":
			if resource is EncounterData:
				entry_id = (resource as EncounterData).id
				expected_label = "встречи"
				if entry_id.is_empty():
					push_error("ContentDB: у встречи %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является EncounterData" % resource_path)
				return false
		_:
			push_error("ContentDB: неизвестный вид контента '%s'" % kind)
			return false
	if not register_entry(StringName(entry_id), resource):
		push_error("ContentDB: дублирующийся id %s '%s' (%s)" % [expected_label, entry_id, resource_path])
		return false
	return true
