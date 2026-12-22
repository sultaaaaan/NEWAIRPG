class_name HeroPlaceholder
extends Node3D
## Визуальный placeholder героя: капсула цвета слота, маркер направления и имя.
## M1.4: этот же узел используется для противников в бою (setup_enemy — красная капсула).
## Сцена: scenes/actors/hero_placeholder.tscn.

const ENEMY_COLOR: Color = Color(0.8, 0.27, 0.22, 1.0)
const ENEMY_DOWNED_COLOR: Color = Color(0.36, 0.3, 0.3, 1.0)

@onready var _body: MeshInstance3D = %Body
@onready var _facing_marker: MeshInstance3D = %FacingMarker
@onready var _name_label: Label3D = %NameLabel

var peer_id: int = 0
var player_slot: int = 0
var display_name: String = ""

var _body_material: StandardMaterial3D
var _marker_material: StandardMaterial3D


func _ready() -> void:
	_facing_marker.position = Vector3(0.0, 1.08, -0.47)
	_facing_marker.rotation_degrees = Vector3(-90.0, 0.0, 0.0)

	_marker_material = StandardMaterial3D.new()
	_marker_material.albedo_color = Color(0.1, 0.13, 0.2, 1.0)
	_marker_material.roughness = 0.45
	_facing_marker.material_override = _marker_material

	_body_material = StandardMaterial3D.new()
	_body_material.roughness = 0.5
	_body.material_override = _body_material


## Заполнить героя по записи участника из снапшота. Вызывать после add_child().
func setup(participant: Dictionary) -> void:
	peer_id = int(participant.get("peer_id", 0))
	player_slot = int(participant.get("slot", 1))
	display_name = str(participant.get("name", "Игрок"))
	var color: Color = HeroPalette.player_color(player_slot)
	if _body_material == null:
		return
	_body_material.albedo_color = color
	_name_label.text = "%s · игрок %d" % [display_name, player_slot]
	_name_label.modulate = color.lightened(0.25)


## Настроить узел как противника (бой M1.4): красная капсула и имя, без привязки к игроку.
func setup_enemy(enemy_id: String, enemy_name: String, is_leader: bool = false) -> void:
	peer_id = 0
	player_slot = 0
	display_name = enemy_name
	if _body_material == null:
		return
	_body_material.albedo_color = ENEMY_COLOR
	_name_label.text = ("★ %s" % enemy_name) if is_leader else enemy_name
	_name_label.modulate = Color(1.0, 0.82, 0.76, 1.0)


## Настроить узел как актора мира (NPC Мастера, M1.5): свой цвет и имя, без привязки к игроку.
func setup_world_actor(actor_id: String, actor_name: String, actor_color: Color) -> void:
	peer_id = 0
	player_slot = 0
	display_name = actor_name
	if _body_material == null:
		return
	_body_material.albedo_color = actor_color
	_name_label.text = actor_name
	_name_label.modulate = actor_color.lightened(0.35)


## Обновить подпись/цвет актора мира (например, пометить вселение Мастера).
func update_world_actor_view(label_text: String, actor_color: Color, possessed: bool) -> void:
	if _name_label != null:
		_name_label.text = label_text if not possessed else "%s · Мастер" % label_text
	if _body_material != null:
		_body_material.albedo_color = actor_color.lightened(0.25) if possessed else actor_color


## Обновить подпись и вид противника по боевому снапшоту (HP, сознание, бегство).
func update_enemy_view(label_text: String, downed: bool, hidden: bool) -> void:
	visible = not hidden
	if _name_label != null:
		_name_label.text = label_text
	if _body_material != null:
		_body_material.albedo_color = ENEMY_DOWNED_COLOR if downed else ENEMY_COLOR


func set_facing_direction(direction: Vector3) -> void:
	var flat_direction: Vector3 = Vector3(direction.x, 0.0, direction.z)
	if flat_direction.length_squared() <= 0.000001:
		return
	flat_direction = flat_direction.normalized()
	rotation = Vector3(0.0, atan2(-flat_direction.x, -flat_direction.z), 0.0)
