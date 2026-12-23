class_name RelationshipMatrix
extends RefCounted
## Матрица отношений для втягивания NPC в ауру боя (M1.6, PLAN.md §4.1).
## Сторона конфликта для NPC определяется по приоритетам:
##   1) личная симпатия/вражда с конкретными участниками боя (NpcData.personal_relations);
##   2) прямое нападение/угроза от стороны (threat_by: команда атаковала этого NPC);
##   3) фракционная принадлежность (FactionData.relations, своя фракция = +100);
##   4) репутация (NpcData.reputation).
## Первый уровень, на котором стороны различаются, решает исход. Если ни один уровень не дал
## различия — NPC нейтрален и в очередь боя не входит (пугается/уходит по поведению L2).
## Ключи personal_relations/reputation: id участника ("hero:1"), "faction:<faction_id>" или
## "team:heroes"/"team:enemies". Значения — целые -100..100 (плюс — к стороне, минус — против).

const SIDE_HEROES: String = "heroes"
const SIDE_ENEMIES: String = "enemies"
const SIDE_NEUTRAL: String = "neutral"
const TEAMS: Array[String] = [SIDE_HEROES, SIDE_ENEMIES]


## Собрать участников по сторонам из активного Encounter: {team: [{id, faction_id}, ...]}.
## Выбывшие (мертвы/без сознания/сбежали) не учитываются.
static func participants_from_encounter(encounter: Encounter) -> Dictionary:
	var result: Dictionary = {SIDE_HEROES: [], SIDE_ENEMIES: []}
	if encounter == null:
		return result
	for c: Combatant in encounter.get_combatants():
		if c.is_out() or not result.has(c.team):
			continue
		var entry: Dictionary = {
			"id": c.id,
			"faction_id": c.faction_id if not c.faction_id.is_empty() else c.team,
			# Ядро стороны: герои и исходные противники встречи. Втянутые NPC учитываются в личных
			# отношениях/угрозе, но их фракции не должны каскадно менять сторону нейтральных фракций.
			"core": c.is_hero() or c.is_enemy(),
		}
		(result[c.team] as Array).append(entry)
	return result


## Определить сторону NPC. Возвращает {side, reason, personal, threat, faction, reputation},
## где side — "heroes"/"enemies"/"neutral", reason — сработавший уровень приоритета.
static func resolve_side(npc_data: NpcData, threat_by: Dictionary, participants: Dictionary) -> Dictionary:
	var info: Dictionary = {
		"side": SIDE_NEUTRAL,
		"reason": "none",
		"personal": {SIDE_HEROES: 0, SIDE_ENEMIES: 0},
		"threat": {SIDE_HEROES: false, SIDE_ENEMIES: false},
		"faction": {SIDE_HEROES: 0, SIDE_ENEMIES: 0},
		"reputation": {SIDE_HEROES: 0, SIDE_ENEMIES: 0},
	}
	# 1. Личная симпатия/вражда с участниками.
	var personal: Dictionary = npc_data.personal_relations if npc_data != null else {}
	for team: String in TEAMS:
		(info["personal"] as Dictionary)[team] = _score_personal(personal, team, participants)
	var personal_side: String = _decide(info["personal"] as Dictionary)
	if not personal_side.is_empty():
		info["side"] = personal_side
		info["reason"] = "personal"
		return info
	# 2. Прямое нападение/угроза от стороны: атаковавшая сторона — враг, NPC встаёт против неё.
	var threatened_heroes: bool = _has_threat(threat_by, SIDE_HEROES)
	var threatened_enemies: bool = _has_threat(threat_by, SIDE_ENEMIES)
	(info["threat"] as Dictionary)[SIDE_HEROES] = threatened_heroes
	(info["threat"] as Dictionary)[SIDE_ENEMIES] = threatened_enemies
	if threatened_heroes and not threatened_enemies:
		info["side"] = SIDE_ENEMIES
		info["reason"] = "threat"
		return info
	if threatened_enemies and not threatened_heroes:
		info["side"] = SIDE_HEROES
		info["reason"] = "threat"
		return info
	# 3. Фракционная принадлежность.
	var own_faction: FactionData = ContentDB.get_faction(npc_data.faction_id) if npc_data != null else null
	for team: String in TEAMS:
		(info["faction"] as Dictionary)[team] = _score_faction(own_faction, team, participants)
	var faction_side: String = _decide(info["faction"] as Dictionary)
	if not faction_side.is_empty():
		info["side"] = faction_side
		info["reason"] = "faction"
		return info
	# 4. Репутация.
	var reputation: Dictionary = npc_data.reputation if npc_data != null else {}
	for team: String in TEAMS:
		(info["reputation"] as Dictionary)[team] = _score_reputation(reputation, team, participants)
	var reputation_side: String = _decide(info["reputation"] as Dictionary)
	if not reputation_side.is_empty():
		info["side"] = reputation_side
		info["reason"] = "reputation"
		return info
	return info


static func _decide(scores: Dictionary) -> String:
	var heroes_score: int = int(scores.get(SIDE_HEROES, 0))
	var enemies_score: int = int(scores.get(SIDE_ENEMIES, 0))
	if heroes_score > enemies_score:
		return SIDE_HEROES
	if enemies_score > heroes_score:
		return SIDE_ENEMIES
	return ""


static func _score_personal(personal: Dictionary, team: String, participants: Dictionary) -> int:
	if personal.is_empty():
		return 0
	var score: int = 0
	var seen_faction_keys: Dictionary = {}
	var team_key: String = "team:%s" % team
	if personal.has(team_key):
		score += int(personal[team_key])
	var list: Array = participants.get(team, []) as Array
	for entry_variant: Variant in list:
		var entry: Dictionary = entry_variant
		var actor_id: String = str(entry.get("id", ""))
		if personal.has(actor_id):
			score += int(personal[actor_id])
			continue
		var faction_key: String = "faction:%s" % str(entry.get("faction_id", ""))
		if personal.has(faction_key) and not seen_faction_keys.has(faction_key):
			seen_faction_keys[faction_key] = true
			score += int(personal[faction_key])
	return score


static func _has_threat(threat_by: Dictionary, team: String) -> bool:
	if bool(threat_by.get(team, false)):
		return true
	for key_variant: Variant in threat_by.keys():
		var key: String = str(key_variant)
		if key.begins_with("team:") and key == "team:%s" % team and bool(threat_by[key_variant]):
			return true
	return false


static func _score_faction(own_faction: FactionData, team: String, participants: Dictionary) -> int:
	var score: int = 0
	var seen: Dictionary = {}
	var list: Array = participants.get(team, []) as Array
	for entry_variant: Variant in list:
		var entry: Dictionary = entry_variant
		if not bool(entry.get("core", true)):
			continue
		var faction_id: String = str(entry.get("faction_id", ""))
		if faction_id.is_empty() or seen.has(faction_id):
			continue
		seen[faction_id] = true
		if own_faction == null:
			continue
		if own_faction.id == faction_id:
			score += 100
		else:
			score += own_faction.relation_to(faction_id)
	return score


static func _score_reputation(reputation: Dictionary, team: String, participants: Dictionary) -> int:
	if reputation.is_empty():
		return 0
	var score: int = 0
	var seen: Dictionary = {}
	var team_key: String = "team:%s" % team
	if reputation.has(team_key):
		score += int(reputation[team_key])
		seen[team_key] = true
	var list: Array = participants.get(team, []) as Array
	for entry_variant: Variant in list:
		var entry: Dictionary = entry_variant
		if not bool(entry.get("core", true)):
			continue
		var actor_id: String = str(entry.get("id", ""))
		if reputation.has(actor_id) and not seen.has(actor_id):
			seen[actor_id] = true
			score += int(reputation[actor_id])
		var faction_key: String = "faction:%s" % str(entry.get("faction_id", ""))
		if reputation.has(faction_key) and not seen.has(faction_key) and not reputation.has(actor_id):
			seen[faction_key] = true
			score += int(reputation[faction_key])
	return score


## Короткая подпись причины для журнала боя/инспектора.
static func reason_label(reason: String) -> String:
	match reason:
		"personal":
			return "личное отношение"
		"threat":
			return "прямая угроза"
		"faction":
			return "фракция"
		"reputation":
			return "репутация"
		_:
			return "нейтралитет"
