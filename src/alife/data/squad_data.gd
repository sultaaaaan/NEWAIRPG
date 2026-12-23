class_name SquadData
extends Resource
## Отряд-токен уровня L1 (M1.6, data/squads/*.tres).
## Абстрактно движется по маршруту клеток региона, пока его участники вне пузыря L2.
## Состав отряда задаётся полем NpcData.squad_id у архетипов.

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var faction_id: String = ""
## Маршрут токена по клеткам региона (по кругу).
@export var route_cells: Array[Vector2i] = []
## Стартовая позиция на маршруте (индекс).
@export var start_route_index: int = 0
## Метка занятия отряда для инспектора: патруль, караван, налёт...
@export var role_label: String = "Отряд"
