class_name EncounterData
extends Resource
## Описание встречи (read-only контент из data/encounters/*.tres).
## Встреча запускается, когда сознательный герой входит в зону триггера (Манхэттен ≤ trigger_radius),
## либо принудительно через NetSession.start_encounter (хост; позже — GM-консоль).

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
## Противники по порядку; i-й противник встаёт на i-ю клетку enemy_cells (или ближайшую свободную).
@export var enemies: Array[EnemyData] = []
@export var enemy_cells: Array[Vector2i] = []
@export var trigger_cell: Vector2i = Vector2i(0, -4)
@export_range(0, 10, 1) var trigger_radius: int = 1
## Книги заклинаний, лежащие у места встречи: при старте достаются героям по порядку ростера,
## если книга помещается в свободный слот (книги — находка, а не стартовое снаряжение).
@export var find_spellbooks: Array[String] = []
## true — встреча срабатывает один раз за сессию.
@export var one_shot: bool = true
## Фракция противников для матрицы отношений (M1.6): к какой стороне присоединятся NPC.
@export var enemy_faction_id: String = "goblins"


func is_cell_in_trigger(cell: Vector2i) -> bool:
	return GridMetrics.manhattan_distance(cell, trigger_cell) <= trigger_radius


func trigger_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for x: int in range(trigger_cell.x - trigger_radius, trigger_cell.x + trigger_radius + 1):
		for y: int in range(trigger_cell.y - trigger_radius, trigger_cell.y + trigger_radius + 1):
			var cell: Vector2i = Vector2i(x, y)
			if is_cell_in_trigger(cell) and ArenaLayout.is_in_bounds(cell):
				cells.append(cell)
	return cells
