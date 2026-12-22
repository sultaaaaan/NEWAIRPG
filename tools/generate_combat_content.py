#!/usr/bin/env python3
"""Генератор контента боя v0 (M1.4): data/enemies/*.tres и data/encounters/*.tres.

Противники и встречи — data-driven ресурсы (EnemyData / EncounterData).
Запуск из корня проекта: python tools/generate_combat_content.py
"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ENEMIES_DIR = ROOT / "data" / "enemies"
ENCOUNTERS_DIR = ROOT / "data" / "encounters"


def escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


ENEMIES = [
    {
        "id": "goblin",
        "display_name": "Гоблин",
        "description": "Мелкий гоблин с кривой саблей. HD 1: HP 4, защита брони 12, атака +1, урон d6, мораль 7.",
        "hd": 1,
        "hp": 4,
        "armor_class": 12,
        "armor_quality": 2,
        "attack_bonus": 1,
        "damage_sides": 6,
        "attack_mode": "melee",
        "range_cells": 1,
        "speed_cells": 8,
        "morale": 7,
        "is_leader": False,
        "weapon_name": "кривая сабля",
        "weapon_quality": 3,
        "tags": ["goblinoid"],
    },
    {
        "id": "goblin_archer",
        "display_name": "Гоблин-лучник",
        "description": "Стрелок с коротким луком. HD 1: HP 4, защита брони 11, атака +1, урон d6 (дальность 12 клеток), мораль 6. В ближнем бою стрелять не может.",
        "hd": 1,
        "hp": 4,
        "armor_class": 11,
        "armor_quality": 1,
        "attack_bonus": 1,
        "damage_sides": 6,
        "attack_mode": "ranged",
        "range_cells": 12,
        "speed_cells": 8,
        "morale": 6,
        "is_leader": False,
        "weapon_name": "короткий лук",
        "weapon_quality": 3,
        "tags": ["goblinoid"],
    },
    {
        "id": "goblin_chief",
        "display_name": "Гоблин-вожак",
        "description": "Вожак патруля. HD 2: HP 9, защита брони 13, атака +2, урон d8, мораль 8. Гибель вожака вызывает проверку морали у всего отряда.",
        "hd": 2,
        "hp": 9,
        "armor_class": 13,
        "armor_quality": 3,
        "attack_bonus": 2,
        "damage_sides": 8,
        "attack_mode": "melee",
        "range_cells": 1,
        "speed_cells": 8,
        "morale": 8,
        "is_leader": True,
        "weapon_name": "тяжёлый тесак",
        "weapon_quality": 3,
        "tags": ["goblinoid"],
    },
]

ENCOUNTERS = [
    {
        "id": "goblin_patrol",
        "display_name": "Патруль гоблинов",
        "description": "У северной стены бродят трое гоблинов; у постамента оброненная кем-то книга заклинаний. Встреча срабатывает, когда сознательный герой входит в отмеченную зону.",
        "enemies": ["goblin_chief", "goblin", "goblin_archer"],
        "enemy_cells": [(0, -6), (-2, -5), (2, -5)],
        "trigger_cell": (0, -4),
        "trigger_radius": 1,
        "find_spellbooks": ["spellbook_sleep"],
        "one_shot": True,
    },
]


def enemy_text(entry: dict) -> str:
    tags = ", ".join(f'"{escape(tag)}"' for tag in entry["tags"])
    lines = [
        '[gd_resource type="Resource" script_class="EnemyData" load_steps=2 format=3]',
        "",
        '[ext_resource type="Script" path="res://src/combat/enemy_data.gd" id="1_enemy"]',
        "",
        "[resource]",
        'script = ExtResource("1_enemy")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f'hd = {entry["hd"]}',
        f'hp = {entry["hp"]}',
        f'armor_class = {entry["armor_class"]}',
        f'armor_quality = {entry["armor_quality"]}',
        f'attack_bonus = {entry["attack_bonus"]}',
        f'damage_sides = {entry["damage_sides"]}',
        f'attack_mode = "{entry["attack_mode"]}"',
        f'range_cells = {entry["range_cells"]}',
        f'speed_cells = {entry["speed_cells"]}',
        f'morale = {entry["morale"]}',
        f'is_leader = {"true" if entry["is_leader"] else "false"}',
        f'weapon_name = "{escape(entry["weapon_name"])}"',
        f'weapon_quality = {entry["weapon_quality"]}',
        f'tags = Array[String]([{tags}])',
        "",
    ]
    return "\n".join(lines)


def encounter_text(entry: dict) -> str:
    load_steps = 3 + len(entry["enemies"])
    lines = [
        f'[gd_resource type="Resource" script_class="EncounterData" load_steps={load_steps} format=3]',
        "",
        '[ext_resource type="Script" path="res://src/combat/encounter_data.gd" id="1_encounter"]',
        '[ext_resource type="Script" path="res://src/combat/enemy_data.gd" id="2_enemy_script"]',
    ]
    enemy_refs = []
    for index, enemy_id in enumerate(entry["enemies"]):
        ref_id = f"{3 + index}_enemy"
        lines.append(f'[ext_resource type="Resource" path="res://data/enemies/{enemy_id}.tres" id="{ref_id}"]')
        enemy_refs.append(f'ExtResource("{ref_id}")')
    cells_cpp = ", ".join(f"Vector2i({x}, {y})" for x, y in entry["enemy_cells"])
    books = ", ".join(f'"{escape(book)}"' for book in entry["find_spellbooks"])
    trigger_x, trigger_y = entry["trigger_cell"]
    lines += [
        "",
        "[resource]",
        'script = ExtResource("1_encounter")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f'enemies = Array[ExtResource("2_enemy_script")]([{", ".join(enemy_refs)}])',
        f'enemy_cells = Array[Vector2i]([{cells_cpp}])',
        f'trigger_cell = Vector2i({trigger_x}, {trigger_y})',
        f'trigger_radius = {entry["trigger_radius"]}',
        f'find_spellbooks = Array[String]([{books}])',
        f'one_shot = {"true" if entry["one_shot"] else "false"}',
        "",
    ]
    return "\n".join(lines)


def main() -> None:
    ENEMIES_DIR.mkdir(parents=True, exist_ok=True)
    ENCOUNTERS_DIR.mkdir(parents=True, exist_ok=True)
    seen: set[str] = set()
    for entry in ENEMIES:
        assert entry["id"] not in seen, f"duplicate enemy id {entry['id']}"
        seen.add(entry["id"])
        (ENEMIES_DIR / f"{entry['id']}.tres").write_text(enemy_text(entry), encoding="utf-8", newline="\n")
    for entry in ENCOUNTERS:
        (ENCOUNTERS_DIR / f"{entry['id']}.tres").write_text(encounter_text(entry), encoding="utf-8", newline="\n")
    print(f"Generated {len(ENEMIES)} enemies and {len(ENCOUNTERS)} encounters")


if __name__ == "__main__":
    main()
