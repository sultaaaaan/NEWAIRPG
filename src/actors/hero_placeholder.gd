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
var _shake_tween: Tween = null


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


## --- Эффекты попадания (M1.5+) ---

## Вспышка капсулы и короткий крен-встряска при попадании. Внешний код управляет только rotation.y,
## поэтому наклон по Z безопасно анимировать здесь (по завершении возвращается в 0).
func play_hit_flash() -> void:
	if _body_material != null:
		var base_color: Color = _body_material.albedo_color
		var flash_color: Color = Color(1.0, 0.92, 0.86, base_color.a)
		var color_tween: Tween = create_tween()
		color_tween.tween_property(_body_material, "albedo_color", flash_color, 0.05)
		color_tween.tween_property(_body_material, "albedo_color", base_color, 0.28)
	if _name_label != null:
		var base_modulate: Color = _name_label.modulate
		var name_tween: Tween = create_tween()
		name_tween.tween_property(_name_label, "modulate", Color(1.0, 0.55, 0.45, base_modulate.a), 0.05)
		name_tween.tween_property(_name_label, "modulate", base_modulate, 0.3)
	if _shake_tween != null and _shake_tween.is_valid():
		_shake_tween.kill()
	rotation.z = 0.0
	_shake_tween = create_tween()
	_shake_tween.tween_property(self, "rotation:z", 0.24, 0.05)
	_shake_tween.tween_property(self, "rotation:z", -0.16, 0.08)
	_shake_tween.tween_property(self, "rotation:z", 0.09, 0.08)
	_shake_tween.tween_property(self, "rotation:z", 0.0, 0.1)


## Всплывающая над фигурой надпись («−4», «КРИТ!», «промах»): поднимается и тает, затем удаляется.
func spawn_float_text(text: String, color: Color = Color(1.0, 0.42, 0.34, 1.0), big: bool = false) -> void:
	var label: Label3D = Label3D.new()
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = false
	label.font_size = 96 if big else 72
	label.pixel_size = 0.0045
	label.outline_size = 14
	label.outline_modulate = Color(0.05, 0.03, 0.03, 1.0)
	label.modulate = color
	label.position = Vector3(0.0, 2.55, 0.0)
	add_child(label)
	var start_y: float = label.position.y
	var tween: Tween = create_tween()
	tween.set_parallel(true)
	tween.tween_property(label, "position:y", start_y + 1.15, 0.9).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tween.tween_property(label, "modulate:a", 0.0, 0.65).set_delay(0.3)
	tween.set_parallel(false)
	tween.tween_callback(label.queue_free)
