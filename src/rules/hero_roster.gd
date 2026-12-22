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
