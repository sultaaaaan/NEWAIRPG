class_name HeroInput
extends RefCounted
## Перевод экранного ввода (x — вправо, y — вниз) в горизонтальное мировое направление
## относительно осей камеры. Общий код для локального контроллера и сетевого предсказания.


static func camera_relative_direction(camera_rig: CameraRig, input_vector: Vector2) -> Vector3:
	if camera_rig == null:
		return Vector3.ZERO
	return from_ground_axes(camera_rig.get_ground_right(), camera_rig.get_ground_forward(), input_vector)


static func from_ground_axes(
	ground_right: Vector3, ground_forward: Vector3, input_vector: Vector2
) -> Vector3:
	if input_vector.length_squared() <= 0.000001:
		return Vector3.ZERO
	var world_direction: Vector3 = ground_right * input_vector.x - ground_forward * input_vector.y
	world_direction.y = 0.0
	if world_direction.length_squared() <= 0.000001:
		return Vector3.ZERO
	return world_direction.normalized()
