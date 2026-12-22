#!/usr/bin/env python3
"""Генератор контента мира v0 (M1.5): data/actors/npc_*.tres и data/props/*.tres.

NPC (NpcData) и объекты для спавна Мастером (PropData) — data-driven ресурсы.
Запуск из корня проекта: python tools/generate_world_content.py
"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ACTORS_DIR = ROOT / "data" / "actors"
PROPS_DIR = ROOT / "data" / "props"


def escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def color_text(color: tuple[float, float, float]) -> str:
    return f"Color({color[0]}, {color[1]}, {color[2]}, 1)"


NPCS = [
    {
        "id": "npc_guard",
        "display_name": "Стражник перекрёстка",
        "description": "Патрульный стражник западной стороны площади. Ходит между точками маршрута; Мастер может вселиться в него и вести вручную.",
        "hd": 1,
        "hp": 5,
        "armor_class": 13,
        "attack_bonus": 1,
        "damage_sides": 6,
        "morale": 8,
        "move_speed": 2.4,
        "color": (0.36, 0.56, 0.86),
        "spawn_cell": (-5, -3),
        "patrol_cells": [(-5, -3), (-5, 3)],
        "tags": ["guard", "crossroads"],
    },
    {
        "id": "npc_merchant",
        "display_name": "Торговец",
        "description": "Стоит у восточных ящиков и присматривает за товаром. Никуда не ходит; Мастер может вселиться и сдвинуть его с места.",
        "hd": 1,
        "hp": 4,
        "armor_class": 11,
        "attack_bonus": 1,
        "damage_sides": 4,
        "morale": 6,
        "move_speed": 3.0,
        "color": (0.88, 0.7, 0.32),
        "spawn_cell": (4, 3),
        "patrol_cells": [],
        "tags": ["merchant", "crossroads"],
    },
]

PROPS = [
    {
        "id": "crate",
        "display_name": "Ящик",
        "description": "Деревянный ящик. Занимает клетку и непроходим в бою.",
        "shape": "box",
        "size": (0.9, 0.9, 0.9),
        "color": (0.48, 0.32, 0.19),
        "blocking": True,
    },
    {
        "id": "barrel",
        "display_name": "Бочка",
        "description": "Дубовая бочка. Занимает клетку и непроходима в бою.",
        "shape": "cylinder",
        "size": (0.42, 1.0, 0.42),
        "color": (0.36, 0.24, 0.15),
        "blocking": True,
    },
    {
        "id": "pillar",
        "display_name": "Колонна",
        "description": "Каменная колонна. Занимает клетку и непроходима в бою.",
        "shape": "box",
        "size": (0.95, 2.4, 0.95),
        "color": (0.34, 0.37, 0.42),
        "blocking": True,
    },
]


def npc_text(entry: dict) -> str:
    tags = ", ".join(f'"{escape(tag)}"' for tag in entry["tags"])
    patrol = ", ".join(f"Vector2i({x}, {y})" for x, y in entry["patrol_cells"])
    spawn_x, spawn_y = entry["spawn_cell"]
    lines = [
        '[gd_resource type="Resource" script_class="NpcData" load_steps=2 format=3]',
        "",
        '[ext_resource type="Script" path="res://src/world/npc_data.gd" id="1_npc"]',
        "",
        "[resource]",
        'script = ExtResource("1_npc")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f'hd = {entry["hd"]}',
        f'hp = {entry["hp"]}',
        f'armor_class = {entry["armor_class"]}',
        f'attack_bonus = {entry["attack_bonus"]}',
        f'damage_sides = {entry["damage_sides"]}',
        f'morale = {entry["morale"]}',
        f'move_speed = {entry["move_speed"]}',
        f'color = {color_text(entry["color"])}',
        f"spawn_cell = Vector2i({spawn_x}, {spawn_y})",
        f"patrol_cells = Array[Vector2i]([{patrol}])",
        f"tags = Array[String]([{tags}])",
        "",
    ]
    return "\n".join(lines)


def prop_text(entry: dict) -> str:
    sx, sy, sz = entry["size"]
    lines = [
        '[gd_resource type="Resource" script_class="PropData" load_steps=2 format=3]',
        "",
        '[ext_resource type="Script" path="res://src/world/prop_data.gd" id="1_prop"]',
        "",
        "[resource]",
        'script = ExtResource("1_prop")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f'shape = "{entry["shape"]}"',
        f"size = Vector3({sx}, {sy}, {sz})",
        f'color = {color_text(entry["color"])}',
        f'blocking = {"true" if entry["blocking"] else "false"}',
        "",
    ]
    return "\n".join(lines)


def main() -> None:
    ACTORS_DIR.mkdir(parents=True, exist_ok=True)
    PROPS_DIR.mkdir(parents=True, exist_ok=True)
    seen: set[str] = set()
    for entry in NPCS:
        assert entry["id"] not in seen, f"duplicate npc id {entry['id']}"
        seen.add(entry["id"])
        (ACTORS_DIR / f"{entry['id']}.tres").write_text(npc_text(entry), encoding="utf-8", newline="\n")
    seen.clear()
    for entry in PROPS:
        assert entry["id"] not in seen, f"duplicate prop id {entry['id']}"
        seen.add(entry["id"])
        (PROPS_DIR / f"{entry['id']}.tres").write_text(prop_text(entry), encoding="utf-8", newline="\n")
    print(f"Generated {len(NPCS)} NPCs and {len(PROPS)} props")


if __name__ == "__main__":
    main()
