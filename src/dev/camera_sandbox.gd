extends Node3D
## Отладочный полигон M1: 3D-сетка 5 футов, фиксированная ортокамера, Follow/Free.
## Сетка — только разметка масштаба; вне боя герой ходит свободно 8 направлениями
## относительно камеры (FreeRoamController), без привязки к клеткам.


const CRATE_SCENE: PackedScene = preload("res://assets/art/environments/props/medieval_crate.glb")
const GRID_HALF_CELLS: int = 8
const HERO_CAPSULE_RADIUS: float = 0.38
const HERO_CAPSULE_HEIGHT: float = 1.7
const GROUND_LEVEL: float = 0.0
const GRID_LINE_Y: float = 0.02
const MODE_FOLLOW_TEXT: String = "FOLLOW"
const MODE_FREE_TEXT: String = "FREE"

@onready var _camera_rig: CameraRig = %CameraRig
@onready var _help_label: Label = %HelpLabel

var _hero: FreeRoamController
var _hero_limit: float = float(GRID_HALF_CELLS) * GridMetrics.CELL_METERS


func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_grid_lines()
	_build_props()
	_hero = _build_hero()
	_configure_camera()
	_camera_rig.mode_changed.connect(_on_camera_mode_changed)
	_refresh_help(_camera_rig.is_free_mode())


func _configure_camera() -> void:
	var half_extent: float = (float(GRID_HALF_CELLS) + 0.5) * GridMetrics.CELL_METERS
	_camera_rig.pan_bounds_min = Vector2(-half_extent, -half_extent)
	_camera_rig.pan_bounds_max = Vector2(half_extent, half_extent)
	_camera_rig.follow_focus_offset = Vector3(0.0, HERO_CAPSULE_HEIGHT * 0.5, 0.0)
	_camera_rig.set_follow_target(_hero, true)
	_hero.camera_rig = _camera_rig
	_hero.set_facing_direction(_camera_rig.get_ground_forward())


func _build_environment() -> void:
	var environment: Environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.055, 0.07, 0.1, 1.0)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.52, 0.6, 0.78, 1.0)
	environment.ambient_light_energy = 0.55
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_environment: WorldEnvironment = WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	add_child(world_environment)

	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	sun.light_color = Color(1.0, 0.93, 0.82, 1.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 60.0
	add_child(sun)


func _build_ground() -> void:
	var ground_side: float = float(GRID_HALF_CELLS * 2 + 1) * GridMetrics.CELL_METERS
	var plane_mesh: PlaneMesh = PlaneMesh.new()
	plane_mesh.size = Vector2(ground_side, ground_side)

	var ground_material: StandardMaterial3D = StandardMaterial3D.new()
	ground_material.albedo_color = Color(0.15, 0.18, 0.23, 1.0)
	ground_material.roughness = 0.95
	ground_material.metallic = 0.0
	plane_mesh.material = ground_material

	var ground: MeshInstance3D = MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = plane_mesh
	ground.position = Vector3(0.0, GROUND_LEVEL, 0.0)
	add_child(ground)


func _build_grid_lines() -> void:
	var half_extent: float = (float(GRID_HALF_CELLS) + 0.5) * GridMetrics.CELL_METERS
	var line_count: int = GRID_HALF_CELLS * 2 + 2

	var grid_material: StandardMaterial3D = StandardMaterial3D.new()
	grid_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	grid_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	grid_material.albedo_color = Color(0.62, 0.72, 0.86, 0.5)

	var grid_mesh: ImmediateMesh = ImmediateMesh.new()
	grid_mesh.surface_begin(Mesh.PRIMITIVE_LINES, grid_material)
	for index: int in range(line_count):
		var offset: float = (-float(GRID_HALF_CELLS) - 0.5 + float(index)) * GridMetrics.CELL_METERS
		grid_mesh.surface_add_vertex(Vector3(offset, GRID_LINE_Y, -half_extent))
		grid_mesh.surface_add_vertex(Vector3(offset, GRID_LINE_Y, half_extent))
		grid_mesh.surface_add_vertex(Vector3(-half_extent, GRID_LINE_Y, offset))
		grid_mesh.surface_add_vertex(Vector3(half_extent, GRID_LINE_Y, offset))
	grid_mesh.surface_end()

	var grid_instance: MeshInstance3D = MeshInstance3D.new()
	grid_instance.name = "GridLines"
	grid_instance.mesh = grid_mesh
	grid_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(grid_instance)


func _build_props() -> void:
	var stone_material: StandardMaterial3D = StandardMaterial3D.new()
	stone_material.albedo_color = Color(0.34, 0.37, 0.42, 1.0)
	stone_material.roughness = 0.88

	var props_root: Node3D = Node3D.new()
	props_root.name = "Props"
	add_child(props_root)

	_add_block(props_root, Vector2i(3, -2), Vector3(0.95, 2.4, 0.95), stone_material)
	_add_block(props_root, Vector2i(3, 2), Vector3(0.95, 2.4, 0.95), stone_material)
	_add_block(props_root, Vector2i(-3, -2), Vector3(0.95, 2.4, 0.95), stone_material)
	_add_block(props_root, Vector2i(-3, 2), Vector3(0.95, 2.4, 0.95), stone_material)
	_add_block(props_root, Vector2i(5, 0), Vector3(GridMetrics.CELL_METERS * 0.45, 2.0, GridMetrics.CELL_METERS * 2.0), stone_material)
	_add_block(props_root, Vector2i(-5, 0), Vector3(GridMetrics.CELL_METERS * 0.45, 2.0, GridMetrics.CELL_METERS * 2.0), stone_material)

	# Деревянные ящики вместо серых плейсхолдеров (размеры и повороты — как у блоков).
	_add_crate(props_root, Vector2i(1, 2), Vector3(0.96, 0.90, 0.96), 0.0)
	_add_crate(props_root, Vector2i(2, 2), Vector3(0.85, 0.69, 0.85), 12.0)
	_add_crate(props_root, Vector2i(-1, -3), Vector3(0.96, 0.97, 0.96), -18.0)
	_add_block(props_root, Vector2i(6, 4), Vector3(0.8, 1.4, 0.8), stone_material)
	_add_block(props_root, Vector2i(-6, -4), Vector3(0.8, 1.4, 0.8), stone_material)


func _add_crate(parent: Node3D, cell: Vector2i, crate_scale: Vector3, yaw_degrees: float) -> void:
	var crate: Node3D = CRATE_SCENE.instantiate() as Node3D
	if crate == null:
		push_error("CameraSandbox: не удалось создать сцену ящика medieval_crate.glb")
		return

	crate.name = "Crate_%d_%d" % [cell.x, cell.y]
	var center: Vector3 = GridMetrics.cell_center(cell)
	crate.position = Vector3(center.x, GROUND_LEVEL, center.z)
	crate.rotation_degrees = Vector3(0.0, yaw_degrees, 0.0)
	crate.scale = crate_scale
	parent.add_child(crate)


func _add_block(parent: Node3D, cell: Vector2i, size: Vector3, material: StandardMaterial3D) -> void:
	var box_mesh: BoxMesh = BoxMesh.new()
	box_mesh.size = size
	box_mesh.material = material

	var block: MeshInstance3D = MeshInstance3D.new()
	block.name = "Block_%d_%d" % [cell.x, cell.y]
	block.mesh = box_mesh
	var center: Vector3 = GridMetrics.cell_center(cell)
	block.position = Vector3(center.x, GROUND_LEVEL + size.y * 0.5, center.z)
	parent.add_child(block)


func _build_hero() -> FreeRoamController:
	var hero: FreeRoamController = FreeRoamController.new()
	hero.name = "Hero"
	hero.position = Vector3.ZERO
	hero.movement_bounds_half_extent = _hero_limit

	var capsule_mesh: CapsuleMesh = CapsuleMesh.new()
	capsule_mesh.radius = HERO_CAPSULE_RADIUS
	capsule_mesh.height = HERO_CAPSULE_HEIGHT
	capsule_mesh.radial_segments = 24
	capsule_mesh.rings = 8

	var hero_material: StandardMaterial3D = StandardMaterial3D.new()
	hero_material.albedo_color = Color(0.95, 0.6, 0.2, 1.0)
	hero_material.roughness = 0.5
	capsule_mesh.material = hero_material

	var body: MeshInstance3D = MeshInstance3D.new()
	body.name = "Body"
	body.mesh = capsule_mesh
	body.position = Vector3(0.0, HERO_CAPSULE_HEIGHT * 0.5, 0.0)
	hero.add_child(body)

	# Указатель направления «вперёд» (локальный -Z), чтобы 8-way разворот был виден.
	var marker_mesh: CylinderMesh = CylinderMesh.new()
	marker_mesh.top_radius = 0.0
	marker_mesh.bottom_radius = 0.1
	marker_mesh.height = 0.32
	marker_mesh.radial_segments = 12
	marker_mesh.rings = 1
	var marker_material: StandardMaterial3D = StandardMaterial3D.new()
	marker_material.albedo_color = Color(0.12, 0.16, 0.24, 1.0)
	marker_material.roughness = 0.45
	marker_mesh.material = marker_material

	var marker: MeshInstance3D = MeshInstance3D.new()
	marker.name = "FacingMarker"
	marker.mesh = marker_mesh
	marker.position = Vector3(0.0, 1.08, -0.47)
	marker.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	hero.add_child(marker)

	add_child(hero)
	return hero


func _on_camera_mode_changed(is_free: bool) -> void:
	_refresh_help(is_free)


func _refresh_help(is_free: bool) -> void:
	var mode_text: String = MODE_FREE_TEXT if is_free else MODE_FOLLOW_TEXT
	_help_label.text = (
		"Полигон камеры · M1 prototype · камера: %s\n"
		+ "Tab — Follow / Free · колесо мыши — зум (9–20 м)\n"
		+ "Follow: WASD — 8 направлений относительно камеры, отзывчиво и без привязки к клеткам\n"
		+ "Free: WASD или СКМ + движение мыши — панорамирование · угол обзора зафиксирован\n"
		+ "Сетка 5 футов — только разметка масштаба (1 клетка = 1,524 м); в исследовании движение свободное"
	) % mode_text
