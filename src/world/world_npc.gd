class_name WorldNpc
extends RefCounted
## Runtime-состояние материализованного NPC мира (L2, M1.5 + M1.6). Владелец — WorldEntityRegistry (сервер).
## Поведение:
##  - possessed: ручной ввод Мастера (работает и на паузе);
##  - on_path: движение по рассчитанному A-Life пути к smart object/цели (по прибытии останавливается);
##  - activity == "patrol" (или старое поведение без activity): патруль по точкам маршрута;
##  - иначе стоит. Расписание и smart objects ведёт AlifeSimulation, а не WorldNpc.

const ARRIVE_EPSILON: float = 0.04
## Порог прибытия не меньше шага за текущий тик: иначе при крупном dt (0.1–1 с) NPC
## «перепрыгивает» точку маршрута и бесконечно осциллирует вокруг неё.
var _step_delta: float = 0.0
## Множитель скорости вселённого NPC (ручное ведение Мастера чуть быстрее патруля).
const MANUAL_SPEED_MULTIPLIER: float = 1.4

var id: String = ""
var archetype_id: String = ""
var display_name: String = ""
var description: String = ""
var hd: int = 1
var hp: int = 4
var max_hp: int = 4
var armor_class: int = 12
var attack_bonus: int = 1
var damage_sides: int = 6
var morale: int = 7
var move_speed: float = 3.0
var color: Color = Color(0.45, 0.62, 0.9, 1.0)
var tags: Array[String] = []

var position: Vector3 = Vector3.ZERO
var velocity: Vector3 = Vector3.ZERO
var yaw: float = 0.0
var patrol_points: Array[Vector3] = []
var patrol_index: int = 0
var patrol_direction: int = 1
var possessed: bool = false
var manual_input: Vector3 = Vector3.ZERO
var spawned_by_gm: bool = false

## --- M1.6: A-Life ---
var faction_id: String = ""
var squad_id: String = ""
## Текущее занятие: "patrol" | "use_object" | "idle" | "flee" | "combat" | "".
var activity: String = ""
var activity_label: String = ""
var smart_object_id: String = ""
## Участник активного боя: им управляет Encounter, а не A-Life.
var in_combat: bool = false
## Рассчитанный путь по клеткам (мировые центры). on_path = true, пока NPC идёт к последней точке.
var path_points: Array[Vector3] = []
var path_index: int = 0
var on_path: bool = false


func step(delta: float, ai_enabled: bool) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	if safe_delta <= 0.0:
		return
	_step_delta = safe_delta
	var desired_velocity: Vector3 = Vector3.ZERO
	if in_combat:
		# В бою позицией/скоростью управляет Encounter (синхронизирует NetSession).
		velocity = Vector3.ZERO
		return
	if possessed:
		# Ручное управление Мастера работает и на паузе симуляции.
		desired_velocity = manual_input * move_speed * MANUAL_SPEED_MULTIPLIER
	elif ai_enabled:
		if on_path:
			desired_velocity = _path_velocity()
		elif activity == "patrol" or activity.is_empty():
			desired_velocity = _patrol_velocity()
	velocity = desired_velocity
	if velocity.length_squared() > 0.000001:
		var next_position: Vector3 = position + velocity * safe_delta
		next_position.x = clampf(next_position.x, -HeroMotion.BOUNDS_HALF_EXTENT, HeroMotion.BOUNDS_HALF_EXTENT)
		next_position.z = clampf(next_position.z, -HeroMotion.BOUNDS_HALF_EXTENT, HeroMotion.BOUNDS_HALF_EXTENT)
		next_position.y = 0.0
		position = next_position
		yaw = atan2(-velocity.x, -velocity.z)


func _patrol_velocity() -> Vector3:
	if patrol_points.size() < 2:
		return Vector3.ZERO
	var target: Vector3 = patrol_points[clampi(patrol_index, 0, patrol_points.size() - 1)]
	var to_target: Vector3 = Vector3(target.x - position.x, 0.0, target.z - position.z)
	if to_target.length() <= _arrive_threshold():
		_advance_patrol_point()
		target = patrol_points[clampi(patrol_index, 0, patrol_points.size() - 1)]
		to_target = Vector3(target.x - position.x, 0.0, target.z - position.z)
	if to_target.length_squared() <= 0.000001:
		return Vector3.ZERO
	return to_target.normalized() * move_speed


func _path_velocity() -> Vector3:
	if path_points.is_empty() or path_index >= path_points.size():
		on_path = false
		return Vector3.ZERO
	var target: Vector3 = path_points[path_index]
	var to_target: Vector3 = Vector3(target.x - position.x, 0.0, target.z - position.z)
	# Дошли до промежуточной/конечной точки пути.
	while to_target.length() <= _arrive_threshold() and path_index < path_points.size():
		path_index += 1
		if path_index >= path_points.size():
			on_path = false
			return Vector3.ZERO
		target = path_points[path_index]
		to_target = Vector3(target.x - position.x, 0.0, target.z - position.z)
	if to_target.length_squared() <= 0.000001:
		return Vector3.ZERO
	return to_target.normalized() * move_speed


func _arrive_threshold() -> float:
	return maxf(ARRIVE_EPSILON, move_speed * _step_delta + 0.001)


func _advance_patrol_point() -> void:
	if patrol_points.size() < 2:
		return
	# Если точек ровно две — идём «туда-обратно»; для большего маршрута — по кругу.
	if patrol_points.size() == 2:
		patrol_index = 1 - clampi(patrol_index, 0, 1)
		return
	patrol_index = (patrol_index + patrol_direction + patrol_points.size()) % patrol_points.size()


## После освобождения NPC возвращается к ближайшей точке маршрута.
func resume_patrol_from_nearest() -> void:
	if patrol_points.size() < 2:
		return
	clear_path()
	var best_index: int = 0
	var best_distance: float = 1e20
	for index: int in range(patrol_points.size()):
		var point: Vector3 = patrol_points[index]
		var dist: float = Vector2(point.x - position.x, point.z - position.z).length_squared()
		if dist < best_distance:
			best_distance = dist
			best_index = index
	patrol_index = best_index


## Задать путь по клеткам (без стартовой клетки). Пустой путь — просто остановиться на месте.
func set_path_cells(cells: Array[Vector2i]) -> void:
	path_points.clear()
	path_index = 0
	on_path = false
	for cell: Vector2i in cells:
		path_points.append(GridMetrics.cell_center(cell))
	if not path_points.is_empty():
		on_path = true


func clear_path() -> void:
	path_points.clear()
	path_index = 0
	on_path = false


func path_finished() -> bool:
	return not on_path


func cell() -> Vector2i:
	return GridMetrics.world_to_cell(position)
