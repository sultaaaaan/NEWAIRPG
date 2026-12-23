class_name HeroRoster
extends RefCounted
## Серверный реестр героев партии: черновики создания, готовые герои и их снапшоты.
## Создаётся NetSession при старте сессии; клиенты присылают только намерения,
## все броски и изменения инвентаря выполняются здесь.

const DEFAULT_WEAPON_ID: String = "light_weapon"

var _dice: KnaveDice = null
var _drafts: Dictionary = {}    # int peer_id -> HeroCreationDraft
var _heroes: Dictionary = {}    # int peer_id -> KnaveHero
var _order: Array[int] = []


## Создать черновики для всех игроков. RNG один на сессию, seed = seed сессии.
func configure(participants: Array, seed_value: int) -> void:
	_drafts.clear()
	_heroes.clear()
	_order.clear()
	_dice = KnaveDice.new(seed_value)
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant
		if str(participant.get("role", "")) != SessionService.ROLE_PLAYER:
			continue
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id <= 0:
			continue
		var slot: int = int(participant.get("slot", 1))
		var display_name: String = str(participant.get("name", ""))
		var draft: HeroCreationDraft = KnaveHeroFactory.begin(peer_id, slot, display_name, _dice)
		draft.weapon_item_id = DEFAULT_WEAPON_ID
		_drafts[peer_id] = draft
		_order.append(peer_id)


func get_dice() -> KnaveDice:
	return _dice


func has_draft(peer_id: int) -> bool:
	return _drafts.has(peer_id)


func has_hero(peer_id: int) -> bool:
	return _heroes.has(peer_id)


func get_draft(peer_id: int) -> HeroCreationDraft:
	if not _drafts.has(peer_id):
		return null
	return _drafts[peer_id] as HeroCreationDraft


func get_hero(peer_id: int) -> KnaveHero:
	if not _heroes.has(peer_id):
		return null
	return _heroes[peer_id] as KnaveHero


func get_heroes() -> Array[KnaveHero]:
	var result: Array[KnaveHero] = []
	for peer_id: int in _order:
		if _heroes.has(peer_id):
			result.append(_heroes[peer_id] as KnaveHero)
	return result


func remove_player(peer_id: int) -> bool:
	_order.erase(peer_id)
	var removed_draft: bool = _drafts.erase(peer_id)
	var removed_hero: bool = _heroes.erase(peer_id)
	return removed_draft or removed_hero


func swap_abilities(peer_id: int, first: String, second: String) -> String:
	var draft: HeroCreationDraft = get_draft(peer_id)
	if draft == null:
		if _heroes.has(peer_id):
			return "Герой уже создан — характеристики зафиксированы"
		return "Игрок не найден в партии"
	return KnaveHeroFactory.swap_abilities(draft, first, second)


func set_gear_discarded(peer_id: int, key: String, discarded: bool) -> String:
	var draft: HeroCreationDraft = get_draft(peer_id)
	if draft == null:
		if _heroes.has(peer_id):
			return "Герой уже создан — снаряжение зафиксировано"
		return "Игрок не найден в партии"
	return KnaveHeroFactory.set_gear_discarded(draft, key, discarded)


func select_weapon(peer_id: int, item_id: String) -> String:
	var draft: HeroCreationDraft = get_draft(peer_id)
	if draft == null:
		if _heroes.has(peer_id):
			return "Герой уже создан — оружие зафиксировано"
		return "Игрок не найден в партии"
	return KnaveHeroFactory.select_weapon(draft, item_id)


## Подтвердить героя. Возвращает {ok, error, hero}; при успехе черновик заменяется героем.
func confirm_hero(peer_id: int) -> Dictionary:
	if _heroes.has(peer_id):
		return {"ok": false, "error": "Герой уже создан", "hero": _heroes[peer_id]}
	var draft: HeroCreationDraft = get_draft(peer_id)
	if draft == null:
		return {"ok": false, "error": "Игрок не найден в партии", "hero": null}
	var result: Dictionary = KnaveHeroFactory.confirm(draft)
	if not bool(result.get("ok", false)):
		return result
	var hero: KnaveHero = result["hero"] as KnaveHero
	_heroes[peer_id] = hero
	_drafts.erase(peer_id)
	return {"ok": true, "error": "", "hero": hero}


## Действия с готовым героем: hold / stow / wear / unwear.
func hero_item_action(peer_id: int, action: String, uid: int) -> String:
	if not _heroes.has(peer_id):
		if _drafts.has(peer_id):
			return "Сначала подтвердите создание героя"
		return "Герой не найден"
	var hero: KnaveHero = _heroes[peer_id] as KnaveHero
	match action:
		"hold":
			return hero.inventory.hold_item(uid)
		"stow":
			return hero.inventory.stow_item(uid)
		"wear":
			return hero.inventory.wear_item(uid)
		"unwear":
			return hero.inventory.unwear_item(uid)
		_:
			return "Неизвестное действие с предметом: %s" % action


## --- M1.7: сохранение/восстановление ростера ---

## JSON-совместимое состояние: порядок, черновики, герои (включая инвентари) и RNG/журнал бросков.
func export_state() -> Dictionary:
	var order_out: Array = []
	var drafts_out: Array = []
	var heroes_out: Array = []
	for peer_id: int in _order:
		order_out.append(peer_id)
		if _drafts.has(peer_id):
			drafts_out.append((_drafts[peer_id] as HeroCreationDraft).export_state())
		if _heroes.has(peer_id):
			heroes_out.append((_heroes[peer_id] as KnaveHero).to_dict())
	return {
		"order": order_out,
		"drafts": drafts_out,
		"heroes": heroes_out,
		"dice": _dice.export_state() if _dice != null else {},
	}


## Восстановить ростер из сохранения для ТЕКУЩИХ игроков-участников сессии:
## сохранённые герои/черновики возвращаются на свои места (peer_id + актуальный слот),
## для игроков, которых в сохранении нет, создаётся новый черновик; записи отсутствующих
## игроков отбрасываются. Возвращает "" или текст ошибки (при ошибке ростер не меняется).
func import_state(data: Dictionary, participants: Array, fallback_seed: int = 0) -> String:
	var new_dice: KnaveDice = KnaveDice.new(fallback_seed)
	var raw_dice: Variant = data.get("dice", {})
	if raw_dice is Dictionary and not (raw_dice as Dictionary).is_empty():
		new_dice.import_state(raw_dice as Dictionary)
	# Разбираем сохранённые записи по peer_id.
	var saved_drafts: Dictionary = {}
	var raw_drafts: Variant = data.get("drafts", [])
	if raw_drafts is Array:
		for draft_variant: Variant in raw_drafts as Array:
			if not (draft_variant is Dictionary):
				return "Повреждённые данные черновика героя"
			var draft_data: Dictionary = draft_variant as Dictionary
			var draft: HeroCreationDraft = HeroCreationDraft.import_state(draft_data)
			if draft.peer_id <= 0:
				continue
			saved_drafts[draft.peer_id] = draft
	var saved_heroes: Dictionary = {}
	var raw_heroes: Variant = data.get("heroes", [])
	if raw_heroes is Array:
		for hero_variant: Variant in raw_heroes as Array:
			if not (hero_variant is Dictionary):
				return "Повреждённые данные героя"
			var hero_data: Dictionary = hero_variant as Dictionary
			var saved_peer: int = int(hero_data.get("peer_id", 0))
			if saved_peer <= 0:
				continue
			var hero: KnaveHero = _hero_from_save(hero_data)
			if hero == null:
				return "Повреждённый инвентарь героя (peer %d)" % saved_peer
			saved_heroes[saved_peer] = hero
	# Собираем ростер под текущих игроков в порядке участников сессии.
	var new_drafts_map: Dictionary = {}
	var new_heroes_map: Dictionary = {}
	var new_order: Array[int] = []
	for participant_variant: Variant in participants:
		var participant: Dictionary = participant_variant as Dictionary
		if str(participant.get("role", "")) != SessionService.ROLE_PLAYER:
			continue
		var peer_id: int = int(participant.get("peer_id", 0))
		if peer_id <= 0:
			continue
		var slot: int = int(participant.get("slot", 1))
		var display_name: String = str(participant.get("name", ""))
		new_order.append(peer_id)
		if saved_heroes.has(peer_id):
			var hero: KnaveHero = saved_heroes[peer_id] as KnaveHero
			hero.peer_id = peer_id
			hero.slot = slot
			if hero.display_name.is_empty():
				hero.display_name = display_name
			new_heroes_map[peer_id] = hero
		elif saved_drafts.has(peer_id):
			var draft: HeroCreationDraft = saved_drafts[peer_id] as HeroCreationDraft
			draft.peer_id = peer_id
			draft.slot = slot
			if draft.display_name.is_empty():
				draft.display_name = display_name
			new_drafts_map[peer_id] = draft
		else:
			var fresh: HeroCreationDraft = KnaveHeroFactory.begin(peer_id, slot, display_name, new_dice)
			fresh.weapon_item_id = DEFAULT_WEAPON_ID
			new_drafts_map[peer_id] = fresh
	_dice = new_dice
	_order = new_order
	_drafts = new_drafts_map
	_heroes = new_heroes_map
	return ""


## Герой из сохранения с проверкой инвентаря (KnaveHero.from_dict при ошибке молча обнуляет инвентарь).
static func _hero_from_save(hero_data: Dictionary) -> KnaveHero:
	var raw_inventory: Variant = hero_data.get("inventory", {})
	if not (raw_inventory is Dictionary):
		return null
	var stacked: Variant = hero_data.get("abilities", {})
	var con_defense: int = 10
	if stacked is Dictionary:
		var con_value: Variant = (stacked as Dictionary).get(KnaveRules.ABILITY_CON, null)
		if con_value is Dictionary:
			con_defense = int((con_value as Dictionary).get("defense", 10))
	var probe: HeroInventory = HeroInventory.new(con_defense)
	if not probe.load_from_dict(raw_inventory as Dictionary):
		return null
	var hero: KnaveHero = KnaveHero.from_dict(hero_data)
	var raw_entries: Variant = (raw_inventory as Dictionary).get("entries", null)
	if not (raw_entries is Array) or hero.inventory.get_entries().size() != (raw_entries as Array).size():
		return null
	hero.inventory = probe
	return hero


func get_snapshot() -> Dictionary:
	var drafts_out: Dictionary = {}
	var heroes_out: Dictionary = {}
	for peer_id: int in _order:
		if _drafts.has(peer_id):
			var draft: HeroCreationDraft = _drafts[peer_id] as HeroCreationDraft
			drafts_out[peer_id] = draft.to_dict()
		if _heroes.has(peer_id):
			var hero: KnaveHero = _heroes[peer_id] as KnaveHero
			heroes_out[peer_id] = hero.to_dict()
	return {
		"drafts": drafts_out,
		"heroes": heroes_out,
	}
