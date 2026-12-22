class_name HeroInventory
extends RefCounted
## Инвентарь героя по Knave: слоты = защита CON, предметы занимают 1..N слотов,
## у экземпляров своё качество, надетые доспех/шлем и взятые в руки предметы (2 руки).
## Контейнер слотов — RefCounted, не Resource: это runtime-состояние, а не контент.

signal inventory_changed

const MAX_HANDS: int = 2

var capacity_slots: int = 10

var _entries: Array[InventoryEntry] = []
var _next_uid: int = 1
var _worn_armor_uid: int = 0
var _worn_helmet_uid: int = 0
var _held_uids: Array[int] = []


func _init(capacity: int = 10) -> void:
	capacity_slots = maxi(0, capacity)


func set_capacity(value: int) -> void:
	var new_capacity: int = maxi(0, value)
	if new_capacity == capacity_slots:
		return
	capacity_slots = new_capacity
	inventory_changed.emit()


func get_capacity_slots() -> int:
	return capacity_slots


func get_used_slots() -> int:
	var used: int = 0
	for entry: InventoryEntry in _entries:
		used += entry.slots_used()
	return used


func get_free_slots() -> int:
	return maxi(0, capacity_slots - get_used_slots())


func get_entries() -> Array[InventoryEntry]:
	var result: Array[InventoryEntry] = []
	result.assign(_entries)
	return result


func get_entry(uid: int) -> InventoryEntry:
	for entry: InventoryEntry in _entries:
		if entry.uid == uid:
			return entry
	return null


func find_first_uid(item_id: String) -> int:
	for entry: InventoryEntry in _entries:
		if entry.item != null and entry.item.id == item_id:
			return entry.uid
	return 0


func count_item(item_id: String) -> int:
	var count: int = 0
	for entry: InventoryEntry in _entries:
		if entry.item != null and entry.item.id == item_id:
			count += entry.quantity
	return count


func can_add(item: ItemData, quantity: int = 1) -> bool:
	if item == null or quantity < 1:
		return false
	return get_used_slots() + item.slots_cost(quantity) <= capacity_slots


## Добавить предмет. Возвращает созданную запись или null, если не помещается.
## quality < 0 — новое качество равно максимуму предмета.
func add_item(item: ItemData, quantity: int = 1, quality: int = -1) -> InventoryEntry:
	if item == null or quantity < 1:
		push_error("HeroInventory.add_item: некорректный предмет или количество")
		return null
	if not can_add(item, quantity):
		return null
	var entry: InventoryEntry = InventoryEntry.new()
	entry.uid = _next_uid
	_next_uid += 1
	entry.item = item
	entry.quantity = quantity
	if item.has_quality():
		entry.quality = item.max_quality if quality < 0 else clampi(quality, 1, item.max_quality)
	else:
		entry.quality = 0
	_entries.append(entry)
	inventory_changed.emit()
	return entry


## Убрать предмет из инвентаря (выбросить/потерять/передать). Снимает его с рук и из экипировки.
func remove_entry(uid: int) -> bool:
	var entry: InventoryEntry = get_entry(uid)
	if entry == null:
		return false
	_clear_equipment_refs(uid)
	_entries.erase(entry)
	inventory_changed.emit()
	return true


## Надеть доспех или шлем. Предыдущий предмет того же типа снимается автоматически.
func wear_item(uid: int) -> String:
	var entry: InventoryEntry = get_entry(uid)
	if entry == null:
		return "Предмет не найден"
	if entry.item == null or not entry.item.is_wearable():
		return "Этот предмет нельзя надеть"
	if entry.item.kind == ItemData.Kind.ARMOR:
		if _worn_armor_uid == uid:
			return "Доспех уже надет"
		_worn_armor_uid = uid
	elif entry.item.kind == ItemData.Kind.HELMET:
		if _worn_helmet_uid == uid:
			return "Шлем уже надет"
		_worn_helmet_uid = uid
	else:
		return "Этот предмет нельзя надеть"
	inventory_changed.emit()
	return ""


## Снять доспех или шлем.
func unwear_item(uid: int) -> String:
	if _worn_armor_uid == uid:
		_worn_armor_uid = 0
		inventory_changed.emit()
		return ""
	if _worn_helmet_uid == uid:
		_worn_helmet_uid = 0
		inventory_changed.emit()
		return ""
	if get_entry(uid) == null:
		return "Предмет не найден"
	return "Предмет не надет"


## Взять предмет в руки (оружие или щит). Двуручный предмет требует обе свободные руки.
func hold_item(uid: int) -> String:
	var entry: InventoryEntry = get_entry(uid)
	if entry == null:
		return "Предмет не найден"
	if entry.item == null or not entry.item.is_holdable():
		return "Этот предмет нельзя взять в руки"
	if _held_uids.has(uid):
		return "Предмет уже в руках"
	if get_free_hands() < entry.item.hands:
		return "Недостаточно свободных рук"
	_held_uids.append(uid)
	inventory_changed.emit()
	return ""


## Убрать предмет из рук.
func stow_item(uid: int) -> String:
	if not _held_uids.has(uid):
		if get_entry(uid) == null:
			return "Предмет не найден"
		return "Предмет не в руках"
	_held_uids.erase(uid)
	inventory_changed.emit()
	return ""


func is_worn(uid: int) -> bool:
	return _worn_armor_uid == uid or _worn_helmet_uid == uid


func is_held(uid: int) -> bool:
	return _held_uids.has(uid)


func get_worn_armor_uid() -> int:
	return _worn_armor_uid


func get_worn_helmet_uid() -> int:
	return _worn_helmet_uid


func get_worn_armor() -> InventoryEntry:
	return get_entry(_worn_armor_uid)


func get_worn_helmet() -> InventoryEntry:
	return get_entry(_worn_helmet_uid)


func get_held_uids() -> Array[int]:
	var result: Array[int] = []
	result.assign(_held_uids)
	return result


func get_held_entries() -> Array[InventoryEntry]:
	var result: Array[InventoryEntry] = []
	for uid: int in _held_uids:
		var entry: InventoryEntry = get_entry(uid)
		if entry != null:
			result.append(entry)
	return result


func get_used_hands() -> int:
	var used: int = 0
	for entry: InventoryEntry in get_held_entries():
		if entry.item != null:
			used += entry.item.hands
	return used


func get_free_hands() -> int:
	return maxi(0, MAX_HANDS - get_used_hands())


## Защита брони: 11 без доспеха, иначе защита надетого доспеха, плюс надетый шлем и щит в руках.
func get_armor_class() -> int:
	var armor: InventoryEntry = get_worn_armor()
	var result: int = KnaveRules.BASE_ARMOR_DEFENSE
	if armor != null and armor.item != null and armor.item.armor_defense > 0:
		result = armor.item.armor_defense
	var helmet: InventoryEntry = get_worn_helmet()
	if helmet != null and helmet.item != null:
		result += helmet.item.armor_bonus
	for entry: InventoryEntry in get_held_entries():
		if entry.item != null and entry.item.kind == ItemData.Kind.SHIELD:
			result += entry.item.armor_bonus
	return result


## Уменьшить качество экземпляра (критический эффект). При качестве 0 предмет уничтожается.
## Возвращает {ok, error, destroyed, quality, uid, item_id}.
func damage_quality(uid: int, points: int = 1) -> Dictionary:
	var entry: InventoryEntry = get_entry(uid)
	if entry == null:
		return {"ok": false, "error": "Предмет не найден", "destroyed": false, "quality": 0, "uid": uid, "item_id": ""}
	if points <= 0:
		return {"ok": false, "error": "Урон качеству должен быть положительным", "destroyed": false, "quality": entry.quality, "uid": uid, "item_id": entry.item.id}
	if not entry.has_quality():
		return {"ok": false, "error": "У предмета нет качества", "destroyed": false, "quality": 0, "uid": uid, "item_id": entry.item.id}
	var new_quality: int = KnaveRules.quality_after_damage(entry.quality, points)
	var destroyed: bool = new_quality <= 0
	var item_id: String = entry.item.id
	if destroyed:
		_clear_equipment_refs(uid)
		_entries.erase(entry)
	else:
		entry.quality = new_quality
	inventory_changed.emit()
	return {
		"ok": true,
		"error": "",
		"destroyed": destroyed,
		"quality": new_quality,
		"uid": uid,
		"item_id": item_id,
	}


## Стоимость ремонта одного или нескольких пунктов качества (10% цены за пункт).
## Возвращает -1, если предмет не найден или не имеет качества.
func get_repair_cost(uid: int, points: int = 1) -> int:
	var entry: InventoryEntry = get_entry(uid)
	if entry == null or not entry.has_quality() or points <= 0:
		return -1
	return KnaveRules.repair_cost(entry.item.price_copper, points)


## Сериализация для снапшотов/сохранений: только id, uid, количество, качество и ссылки экипировки.
func to_dict() -> Dictionary:
	var entries_out: Array = []
	for entry: InventoryEntry in _entries:
		entries_out.append({
			"uid": entry.uid,
			"item_id": entry.item.id if entry.item != null else "",
			"quantity": entry.quantity,
			"quality": entry.quality,
		})
	var held_out: Array = []
	for uid: int in _held_uids:
		held_out.append(uid)
	return {
		"capacity_slots": capacity_slots,
		"entries": entries_out,
		"worn_armor_uid": _worn_armor_uid,
		"worn_helmet_uid": _worn_helmet_uid,
		"held_uids": held_out,
	}


## Восстановить инвентарь из словаря. Предметы ищутся через item_resolver(id) -> ItemData,
## по умолчанию — через ContentDB. При любой ошибке инвентарь остаётся пустым и возвращается false.
func load_from_dict(data: Dictionary, item_resolver: Callable = Callable()) -> bool:
	var new_capacity: int = maxi(0, int(data.get("capacity_slots", 10)))
	var entries_raw: Variant = data.get("entries", [])
	if not (entries_raw is Array):
		return false
	var loaded_entries: Array[InventoryEntry] = []
	var loaded_uids: Dictionary = {}
	var next_uid: int = 1
	for entry_variant: Variant in entries_raw:
		if not (entry_variant is Dictionary):
			return false
		var raw: Dictionary = entry_variant
		var item_id: String = str(raw.get("item_id", ""))
		var item: ItemData = _resolve_item(item_id, item_resolver)
		if item == null:
			return false
		var quantity: int = int(raw.get("quantity", 1))
		if quantity < 1:
			return false
		var uid: int = int(raw.get("uid", 0))
		if uid <= 0 or loaded_uids.has(uid):
			return false
		var entry: InventoryEntry = InventoryEntry.new()
		entry.uid = uid
		entry.item = item
		entry.quantity = quantity
		if item.has_quality():
			entry.quality = clampi(int(raw.get("quality", item.max_quality)), 1, item.max_quality)
		else:
			entry.quality = 0
		loaded_entries.append(entry)
		loaded_uids[uid] = true
		next_uid = maxi(next_uid, uid + 1)

	var loaded_armor: int = int(data.get("worn_armor_uid", 0))
	var loaded_helmet: int = int(data.get("worn_helmet_uid", 0))
	var loaded_held: Array[int] = []
	var held_hands: int = 0
	var held_raw: Variant = data.get("held_uids", [])
	if not (held_raw is Array):
		return false
	for uid_variant: Variant in held_raw:
		var held_uid: int = int(uid_variant)
		if not loaded_uids.has(held_uid) or loaded_held.has(held_uid):
			return false
		var held_entry: InventoryEntry = _find_in(loaded_entries, held_uid)
		if held_entry == null or held_entry.item == null or not held_entry.item.is_holdable():
			return false
		held_hands += held_entry.item.hands
		if held_hands > MAX_HANDS:
			return false
		loaded_held.append(held_uid)

	if loaded_armor != 0:
		var armor_entry: InventoryEntry = _find_in(loaded_entries, loaded_armor)
		if armor_entry == null or armor_entry.item == null or armor_entry.item.kind != ItemData.Kind.ARMOR:
			return false
	if loaded_helmet != 0:
		var helmet_entry: InventoryEntry = _find_in(loaded_entries, loaded_helmet)
		if helmet_entry == null or helmet_entry.item == null or helmet_entry.item.kind != ItemData.Kind.HELMET:
			return false

	var used_total: int = 0
	for entry: InventoryEntry in loaded_entries:
		used_total += entry.slots_used()
	if used_total > new_capacity:
		return false

	capacity_slots = new_capacity
	_entries = loaded_entries
	_next_uid = next_uid
	_worn_armor_uid = loaded_armor
	_worn_helmet_uid = loaded_helmet
	_held_uids = loaded_held
	inventory_changed.emit()
	return true


func _clear_equipment_refs(uid: int) -> void:
	if _worn_armor_uid == uid:
		_worn_armor_uid = 0
	if _worn_helmet_uid == uid:
		_worn_helmet_uid = 0
	_held_uids.erase(uid)


func _resolve_item(item_id: String, item_resolver: Callable) -> ItemData:
	if item_resolver.is_valid():
		return item_resolver.call(item_id) as ItemData
	return ContentDB.get_item(item_id)


func _find_in(entries: Array[InventoryEntry], uid: int) -> InventoryEntry:
	for entry: InventoryEntry in entries:
		if entry.uid == uid:
			return entry
	return null
