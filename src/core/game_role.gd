class_name GameRole
extends RefCounted
## Роли участников сессии. GM-режим — роль в том же клиенте, а не отдельный форк.


enum Kind { PLAYER, GM, OBSERVER, SERVER }

const KEY_PLAYER: StringName = &"player"
const KEY_GM: StringName = &"gm"
const KEY_OBSERVER: StringName = &"observer"
const KEY_SERVER: StringName = &"server"


static func kind_from_key(key: StringName) -> Kind:
	match key:
		KEY_GM:
			return Kind.GM
		KEY_OBSERVER:
			return Kind.OBSERVER
		KEY_SERVER:
			return Kind.SERVER
		_:
			return Kind.PLAYER


static func key_from_kind(kind: Kind) -> StringName:
	match kind:
		Kind.GM:
			return KEY_GM
		Kind.OBSERVER:
			return KEY_OBSERVER
		Kind.SERVER:
			return KEY_SERVER
		_:
			return KEY_PLAYER


static func display_name(kind: Kind) -> String:
	match kind:
		Kind.GM:
			return "Мастер"
		Kind.OBSERVER:
			return "Наблюдатель"
		Kind.SERVER:
			return "Сервер"
		_:
			return "Игрок"


static func kind_from_cli_args(args: PackedStringArray) -> Kind:
	for arg: String in args:
		var normalized: String = arg.strip_edges().to_lower()
		if normalized in ["--server", "--dedicated", "--dedicated-server"]:
			return Kind.SERVER
		if normalized.begins_with("--role="):
			var value: String = normalized.trim_prefix("--role=")
			match value:
				"gm", "master", "dm":
					return Kind.GM
				"observer", "spectator":
					return Kind.OBSERVER
				"server", "dedicated":
					return Kind.SERVER
				"player":
					return Kind.PLAYER
	return Kind.PLAYER
