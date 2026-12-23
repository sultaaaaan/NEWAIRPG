class_name FactionData
extends Resource
## Фракция мира (M1.6, data/factions/*.tres).
## relations: id другой фракции (или синтетической стороны "heroes"/"enemies") -> -100..100,
## где положительное значение — дружелюбие, отрицательное — враждебность, 0 — нейтралитет.

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var color: Color = Color(0.6, 0.6, 0.65, 1.0)
@export var relations: Dictionary = {}


func relation_to(faction_id: String) -> int:
	if faction_id == id:
		return 100
	return clampi(int(relations.get(faction_id, 0)), -100, 100)
