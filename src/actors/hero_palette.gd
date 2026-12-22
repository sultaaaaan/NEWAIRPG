class_name HeroPalette
extends RefCounted
## Единые цвета ролей и слотов игроков для лобби и мира.


const ROLE_PLAYER: String = "player"
const ROLE_GM: String = "gm"
const ROLE_OBSERVER: String = "observer"


static func player_color(slot: int) -> Color:
	match slot:
		1:
			return Color(0.95, 0.62, 0.24, 1.0)  # золото/оранжевый
		2:
			return Color(0.25, 0.72, 0.82, 1.0)  # бирюзовый
		3:
			return Color(0.67, 0.48, 0.92, 1.0)  # фиолетовый
		4:
			return Color(0.44, 0.76, 0.43, 1.0)  # зелёный
		_:
			return Color(0.76, 0.78, 0.82, 1.0)


static func role_color(role: String, slot: int) -> Color:
	match role:
		ROLE_PLAYER:
			return player_color(slot)
		ROLE_GM:
			return Color(0.92, 0.85, 0.6, 1.0)
		ROLE_OBSERVER:
			return Color(0.58, 0.64, 0.74, 1.0)
		_:
			return Color(0.7, 0.7, 0.7, 1.0)
