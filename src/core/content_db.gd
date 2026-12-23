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
const ACTORS_DIR: String = "res://data/actors"
const PROPS_DIR: String = "res://data/props"
const FACTIONS_DIR: String = "res://data/factions"
const SQUADS_DIR: String = "res://data/squads"
const REGIONS_DIR: String = "res://data/regions"

var _entries: Dictionary = {}


func _ready() -> void:
	reload_content()


## Полностью перечитать контент из data/. Возвращает число загруженных записей.
func reload_content() -> int:
	clear()
	var loaded: int = 0
	loaded += _load_resources_from_dir(ITEMS_DIR, "item")
	loaded += _load_resources_from_dir(ENEMIES_DIR, "enemy")
	loaded += _load_resources_from_dir(ENCOUNTERS_DIR, "encounter")
	loaded += _load_resources_from_dir(ACTORS_DIR, "npc")
	loaded += _load_resources_from_dir(PROPS_DIR, "prop")
	loaded += _load_resources_from_dir(FACTIONS_DIR, "faction")
	loaded += _load_resources_from_dir(SQUADS_DIR, "squad")
	loaded += _load_resources_from_dir(REGIONS_DIR, "region")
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


## --- M1.5: NPC мира (data/actors) и объекты для спавна (data/props) ---

func has_npc(npc_id: String) -> bool:
	return not npc_id.is_empty() and _entries.get(StringName(npc_id)) is NpcData


func get_npc(npc_id: String) -> NpcData:
	if npc_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(npc_id))
	if value is NpcData:
		return value as NpcData
	return null


func get_all_npcs() -> Array[NpcData]:
	var npcs: Array[NpcData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is NpcData:
			npcs.append(value_variant as NpcData)
	npcs.sort_custom(
		func(left: NpcData, right: NpcData) -> bool:
			return left.id < right.id
	)
	return npcs


func has_prop(prop_id: String) -> bool:
	return not prop_id.is_empty() and _entries.get(StringName(prop_id)) is PropData


func get_prop(prop_id: String) -> PropData:
	if prop_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(prop_id))
	if value is PropData:
		return value as PropData
	return null


func get_all_props() -> Array[PropData]:
	var props: Array[PropData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is PropData:
			props.append(value_variant as PropData)
	props.sort_custom(
		func(left: PropData, right: PropData) -> bool:
			return left.id < right.id
	)
	return props


## --- M1.6: A-Life контент (фракции, отряды, регионы) ---

func has_faction(faction_id: String) -> bool:
	return not faction_id.is_empty() and _entries.get(StringName(faction_id)) is FactionData


func get_faction(faction_id: String) -> FactionData:
	if faction_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(faction_id))
	if value is FactionData:
		return value as FactionData
	return null


func get_all_factions() -> Array[FactionData]:
	var factions: Array[FactionData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is FactionData:
			factions.append(value_variant as FactionData)
	factions.sort_custom(
		func(left: FactionData, right: FactionData) -> bool:
			return left.id < right.id
	)
	return factions


func has_squad(squad_id: String) -> bool:
	return not squad_id.is_empty() and _entries.get(StringName(squad_id)) is SquadData


func get_squad(squad_id: String) -> SquadData:
	if squad_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(squad_id))
	if value is SquadData:
		return value as SquadData
	return null


func get_all_squads() -> Array[SquadData]:
	var squads: Array[SquadData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is SquadData:
			squads.append(value_variant as SquadData)
	squads.sort_custom(
		func(left: SquadData, right: SquadData) -> bool:
			return left.id < right.id
	)
	return squads


func has_region(region_id: String) -> bool:
	return not region_id.is_empty() and _entries.get(StringName(region_id)) is RegionData


func get_region(region_id: String) -> RegionData:
	if region_id.is_empty():
		return null
	var value: Variant = _entries.get(StringName(region_id))
	if value is RegionData:
		return value as RegionData
	return null


func get_all_regions() -> Array[RegionData]:
	var regions: Array[RegionData] = []
	for value_variant: Variant in _entries.values():
		if value_variant is RegionData:
			regions.append(value_variant as RegionData)
	regions.sort_custom(
		func(left: RegionData, right: RegionData) -> bool:
			return left.id < right.id
	)
	return regions


## Регион по умолчанию (v0 — crossroads, первый по алфавиту id).
func get_default_region() -> RegionData:
	var regions: Array[RegionData] = get_all_regions()
	if regions.is_empty():
		return null
	return regions[0]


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
		"npc":
			if resource is NpcData:
				entry_id = (resource as NpcData).id
				expected_label = "NPC"
				if entry_id.is_empty():
					push_error("ContentDB: у NPC %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является NpcData" % resource_path)
				return false
		"prop":
			if resource is PropData:
				entry_id = (resource as PropData).id
				expected_label = "объекта"
				if entry_id.is_empty():
					push_error("ContentDB: у объекта %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является PropData" % resource_path)
				return false
		"faction":
			if resource is FactionData:
				entry_id = (resource as FactionData).id
				expected_label = "фракции"
				if entry_id.is_empty():
					push_error("ContentDB: у фракции %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является FactionData" % resource_path)
				return false
		"squad":
			if resource is SquadData:
				entry_id = (resource as SquadData).id
				expected_label = "отряда"
				if entry_id.is_empty():
					push_error("ContentDB: у отряда %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является SquadData" % resource_path)
				return false
		"region":
			if resource is RegionData:
				entry_id = (resource as RegionData).id
				expected_label = "региона"
				if entry_id.is_empty():
					push_error("ContentDB: у региона %s пустой id" % resource_path)
					return false
			else:
				push_warning("ContentDB: ресурс %s не является RegionData" % resource_path)
				return false
		_:
			push_error("ContentDB: неизвестный вид контента '%s'" % kind)
			return false
	if not register_entry(StringName(entry_id), resource):
		push_error("ContentDB: дублирующийся id %s '%s' (%s)" % [expected_label, entry_id, resource_path])
		return false
	return true
