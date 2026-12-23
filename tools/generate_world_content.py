#!/usr/bin/env python3
"""Генератор контента мира (M1.5 + M1.6): NPC, объекты, фракции, отряды и регион Crossroads.

NPC (NpcData) — data/actors/npc_*.tres (8 архетипов с расписанием/фракцией/отрядом).
Объекты Мастера (PropData) — data/props/*.tres.
Фракции (FactionData) — data/factions/*.tres.
Отряды-токены L1 (SquadData) — data/squads/*.tres.
Регион (RegionData) — data/regions/crossroads.tres (население, отряды, smart objects).
Запуск из корня проекта: python tools/generate_world_content.py
"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ACTORS_DIR = ROOT / "data" / "actors"
PROPS_DIR = ROOT / "data" / "props"
FACTIONS_DIR = ROOT / "data" / "factions"
SQUADS_DIR = ROOT / "data" / "squads"
REGIONS_DIR = ROOT / "data" / "regions"


def escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def color_text(color: tuple[float, float, float]) -> str:
    return f"Color({color[0]}, {color[1]}, {color[2]}, 1)"


def schedule_entry(start: str, end: str, activity: str, object_kind: str, label: str) -> dict:
    def minutes(text: str) -> int:
        hours, mins = text.split(":")
        return int(hours) * 60 + int(mins)

    return {
        "start": minutes(start),
        "end": minutes(end),
        "activity": activity,
        "object_kind": object_kind,
        "label": label,
    }


SMART_OBJECTS = [
    {
        "id": "smart_bed_guard", "name": "Койка стражи", "kind": "bed", "cell": (-8, 7), "capacity": 1,
        "description": "Походная койка в казарме у северо-западной стены.",
    },
    {
        "id": "smart_bed_west", "name": "Общая койка (запад)", "kind": "bed", "cell": (-6, 7), "capacity": 3,
        "description": "Нары для работников и поселенцев западной стороны.",
    },
    {
        "id": "smart_bed_merchant", "name": "Тюфяк торговца", "kind": "bed", "cell": (7, 7), "capacity": 1,
        "description": "Тюфяк в торговом углу за рынком.",
    },
    {
        "id": "smart_bed_east", "name": "Общая койка (восток)", "kind": "bed", "cell": (8, 7), "capacity": 3,
        "description": "Нары для караванщиков и гостей восточной стороны.",
    },
    {
        "id": "smart_campfire_west", "name": "Костёр у казармы", "kind": "campfire", "cell": (-8, 4), "capacity": 2,
        "description": "Костёр, у которого трактирщица готовит похлёбку.",
    },
    {
        "id": "smart_campfire_east", "name": "Костёр у рынка", "kind": "campfire", "cell": (6, 5), "capacity": 2,
        "description": "Костёр, где греются селяне и караванщики.",
    },
    {
        "id": "smart_workbench_blacksmith", "name": "Верстак кузнеца", "kind": "workbench", "cell": (8, 4), "capacity": 1,
        "description": "Наковальня и верстак у восточной стены.",
    },
    {
        "id": "smart_market_stall", "name": "Торговое место", "kind": "market_stall", "cell": (7, 5), "capacity": 2,
        "description": "Прилавок у восточных ящиков.",
    },
]


NPCS = [
    {
        "id": "npc_guard",
        "display_name": "Стражник перекрёстка",
        "description": "Патрульный стражник западной стороны площади. Днём ходит по маршруту, ночью отдыхает на койке; Мастер может вселиться в него и вести вручную.",
        "hd": 1, "hp": 5, "armor_class": 13, "attack_bonus": 1, "damage_sides": 6, "morale": 8,
        "move_speed": 2.4, "color": (0.36, 0.56, 0.86),
        "faction_id": "crossroads_guard", "squad_id": "guard_patrol",
        "spawn_cell": (-7, 4), "patrol_cells": [(-7, 4), (-7, 6)],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("06:00", "22:00", "patrol", "", "Дневной патруль"),
            schedule_entry("22:00", "06:00", "object", "bed", "Отдых в казарме"),
        ],
        "tags": ["guard", "crossroads"],
    },
    {
        "id": "npc_merchant",
        "display_name": "Торговец",
        "description": "Держит торговое место у восточных ящиков. Днём стоит за прилавком, ночью уходит на тюфяк; Мастер может вселиться и сдвинуть его с места.",
        "hd": 1, "hp": 4, "armor_class": 11, "attack_bonus": 1, "damage_sides": 4, "morale": 6,
        "move_speed": 3.0, "color": (0.88, 0.7, 0.32),
        "faction_id": "merchants_guild", "squad_id": "merchant_caravan",
        "spawn_cell": (7, 5), "patrol_cells": [],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("08:00", "20:00", "object", "market_stall", "Торговля у ящиков"),
            schedule_entry("20:00", "08:00", "object", "bed", "Ночлег торговца"),
        ],
        "tags": ["merchant", "crossroads"],
    },
    {
        "id": "npc_blacksmith",
        "display_name": "Кузнец",
        "description": "Работает за верстаком у восточной стены. Держится в стороне от чужих распрей; ночью спит в общей койке.",
        "hd": 1, "hp": 5, "armor_class": 12, "attack_bonus": 1, "damage_sides": 6, "morale": 7,
        "move_speed": 2.6, "color": (0.72, 0.42, 0.28),
        "faction_id": "villagers", "squad_id": "",
        "spawn_cell": (8, 4), "patrol_cells": [],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("07:00", "19:00", "object", "workbench", "Работа в кузнице"),
            schedule_entry("19:00", "07:00", "object", "bed", "Сон в общей койке"),
        ],
        "tags": ["blacksmith", "villager", "crossroads"],
    },
    {
        "id": "npc_innkeeper",
        "display_name": "Трактирщица",
        "description": "Хлопочет у западного костра: днём варит похлёбку, ночью отдыхает. К конфликтам героев и гоблинов относится нейтрально.",
        "hd": 1, "hp": 4, "armor_class": 11, "attack_bonus": 1, "damage_sides": 4, "morale": 6,
        "move_speed": 2.8, "color": (0.85, 0.55, 0.45),
        "faction_id": "villagers", "squad_id": "",
        "spawn_cell": (-8, 3), "patrol_cells": [],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("06:00", "22:00", "object", "campfire", "Готовит похлёбку"),
            schedule_entry("22:00", "06:00", "object", "bed", "Сон в общей койке"),
        ],
        "tags": ["innkeeper", "villager", "crossroads"],
    },
    {
        "id": "npc_hunter",
        "display_name": "Охотник",
        "description": "Следопыт из отряда стражи. Днём обходит северо-западный угол, ночью отдыхает; при нападении гоблинов встанет на сторону героев.",
        "hd": 1, "hp": 5, "armor_class": 12, "attack_bonus": 1, "damage_sides": 6, "morale": 7,
        "move_speed": 2.8, "color": (0.38, 0.62, 0.42),
        "faction_id": "crossroads_guard", "squad_id": "guard_patrol",
        "spawn_cell": (-8, 6), "patrol_cells": [(-8, 6), (-6, 6)],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("06:00", "20:00", "patrol", "", "Обход северо-западного угла"),
            schedule_entry("20:00", "06:00", "object", "bed", "Отдых охотника"),
        ],
        "tags": ["hunter", "guard", "crossroads"],
    },
    {
        "id": "npc_villager",
        "display_name": "Селянин",
        "description": "Греется у восточного костра и обсуждает новости. Нейтрален к любой стороне боя: при стычке пугается и уходит.",
        "hd": 1, "hp": 4, "armor_class": 11, "attack_bonus": 1, "damage_sides": 4, "morale": 6,
        "move_speed": 2.7, "color": (0.7, 0.62, 0.45),
        "faction_id": "villagers", "squad_id": "",
        "spawn_cell": (6, 6), "patrol_cells": [],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("08:00", "20:00", "object", "campfire", "Судачит у костра"),
            schedule_entry("20:00", "08:00", "object", "bed", "Сон в общей койке"),
        ],
        "tags": ["villager", "neutral", "crossroads"],
    },
    {
        "id": "npc_caravan_guard",
        "display_name": "Охранник каравана",
        "description": "Сопровождает караван гильдии: днём патрулирует восточный угол, ночью спит в общей койке.",
        "hd": 1, "hp": 6, "armor_class": 13, "attack_bonus": 1, "damage_sides": 6, "morale": 8,
        "move_speed": 2.6, "color": (0.62, 0.5, 0.3),
        "faction_id": "merchants_guild", "squad_id": "merchant_caravan",
        "spawn_cell": (6, 7), "patrol_cells": [(6, 7), (7, 7), (8, 7)],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("07:00", "21:00", "patrol", "", "Сопровождает караван"),
            schedule_entry("21:00", "07:00", "object", "bed", "Ночлег караванщика"),
        ],
        "tags": ["guard", "caravan", "crossroads"],
    },
    {
        "id": "npc_goblin_scout",
        "display_name": "Гоблин-разведчик",
        "description": "Затаился в юго-западном углу площади и высматривает добычу. При стычке с героями встанет на сторону гоблинов.",
        "hd": 1, "hp": 4, "armor_class": 12, "attack_bonus": 1, "damage_sides": 6, "morale": 7,
        "move_speed": 3.2, "color": (0.42, 0.68, 0.3),
        "faction_id": "goblins", "squad_id": "",
        "spawn_cell": (-8, -8), "patrol_cells": [],
        "reputation": {}, "personal_relations": {},
        "schedule": [
            schedule_entry("00:00", "00:00", "idle", "", "Затаился в юго-западном углу"),
        ],
        "tags": ["goblin", "scout", "crossroads"],
    },
]

PROPS = [
    {
        "id": "crate", "display_name": "Ящик",
        "description": "Деревянный ящик. Занимает клетку и непроходим в бою.",
        "shape": "box", "size": (0.9, 0.9, 0.9), "color": (0.48, 0.32, 0.19), "blocking": True,
    },
    {
        "id": "barrel", "display_name": "Бочка",
        "description": "Дубовая бочка. Занимает клетку и непроходима в бою.",
        "shape": "cylinder", "size": (0.42, 1.0, 0.42), "color": (0.36, 0.24, 0.15), "blocking": True,
    },
    {
        "id": "pillar", "display_name": "Колонна",
        "description": "Каменная колонна. Занимает клетку и непроходима в бою.",
        "shape": "box", "size": (0.95, 2.4, 0.95), "color": (0.34, 0.37, 0.42), "blocking": True,
    },
]

FACTIONS = [
    {
        "id": "crossroads_guard", "display_name": "Стража Перекрёстка", "color": (0.36, 0.56, 0.86),
        "description": "Патруль и ополчение Перекрёстка. Дружелюбна к героям и поселенцам, враждебна к гоблинам.",
        "relations": {"heroes": 30, "goblins": -90, "merchants_guild": 20, "villagers": 40},
    },
    {
        "id": "merchants_guild", "display_name": "Гильдия торговцев", "color": (0.88, 0.7, 0.32),
        "description": "Караванщики и лавочники. Строго нейтральны к сторонам боя: при стычке пугаются и уходят, не вставая в очередь ходов.",
        "relations": {"heroes": 0, "goblins": 0, "crossroads_guard": 20, "villagers": 15},
    },
    {
        "id": "villagers", "display_name": "Поселенцы", "color": (0.7, 0.62, 0.45),
        "description": "Мирные жители Перекрёстка. Строго нейтральны к сторонам боя: пугаются и уходят.",
        "relations": {"heroes": 0, "goblins": 0, "crossroads_guard": 20, "merchants_guild": 10},
    },
    {
        "id": "goblins", "display_name": "Гоблины", "color": (0.42, 0.68, 0.3),
        "description": "Разрозненные гоблинские шайки. Враждебны всем оседлым фракциям и героям.",
        "relations": {"heroes": -70, "crossroads_guard": -90, "merchants_guild": -50, "villagers": -40},
    },
]

SQUADS = [
    {
        "id": "guard_patrol", "display_name": "Патруль стражи", "faction_id": "crossroads_guard",
        "description": "Абстрактный отряд L1: обходит западную и северную стороны Перекрёстка.",
        "route_cells": [(-8, 3), (-8, 6), (-6, 6), (-6, 3)], "start_route_index": 0,
        "role_label": "Патруль",
    },
    {
        "id": "merchant_caravan", "display_name": "Караван гильдии", "faction_id": "merchants_guild",
        "description": "Абстрактный отряд L1: возит товары по восточной стороне площади.",
        "route_cells": [(8, 3), (8, 5), (6, 6), (6, 3)], "start_route_index": 0,
        "role_label": "Караван",
    },
]

REGION = {
    "id": "crossroads",
    "display_name": "Перекрёсток",
    "description": "Торговый перекрёсток на краю обжитых земель: площадь с колоннами, казарма стражи, рынок и караванный угол. Первый регион A-Life seed v0.",
    "npc_ids": [n["id"] for n in NPCS],
    "squad_ids": [s["id"] for s in SQUADS],
    "start_hour": 8, "start_minute": 0,
    "l2_inner_radius_cells": 14, "l2_outer_radius_cells": 17,
    "game_minutes_per_real_second": 5.0,
}


def npc_text(entry: dict) -> str:
    tags = ", ".join(f'"{escape(tag)}"' for tag in entry["tags"])
    patrol = ", ".join(f"Vector2i({x}, {y})" for x, y in entry["patrol_cells"])
    spawn_x, spawn_y = entry["spawn_cell"]
    schedule = ", ".join(
        "{ \"start\": %d, \"end\": %d, \"activity\": \"%s\", \"object_kind\": \"%s\", \"label\": \"%s\" }" % (
            item["start"], item["end"], escape(item["activity"]), escape(item["object_kind"]), escape(item["label"])
        )
        for item in entry["schedule"]
    )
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
        f'faction_id = "{escape(entry["faction_id"])}"',
        f'squad_id = "{escape(entry["squad_id"])}"',
        f"schedule = Array[Dictionary]([{schedule}])",
        "reputation = {}",
        "personal_relations = {}",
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


def faction_text(entry: dict) -> str:
    relations = ", ".join(f'"{escape(key)}": {value}' for key, value in entry["relations"].items())
    lines = [
        '[gd_resource type="Resource" script_class="FactionData" load_steps=2 format=3]',
        "",
        '[ext_resource type="Script" path="res://src/alife/data/faction_data.gd" id="1_faction"]',
        "",
        "[resource]",
        'script = ExtResource("1_faction")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f'color = {color_text(entry["color"])}',
        f"relations = {{ {relations} }}",
        "",
    ]
    return "\n".join(lines)


def squad_text(entry: dict) -> str:
    route = ", ".join(f"Vector2i({x}, {y})" for x, y in entry["route_cells"])
    lines = [
        '[gd_resource type="Resource" script_class="SquadData" load_steps=2 format=3]',
        "",
        '[ext_resource type="Script" path="res://src/alife/data/squad_data.gd" id="1_squad"]',
        "",
        "[resource]",
        'script = ExtResource("1_squad")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f'faction_id = "{escape(entry["faction_id"])}"',
        f"route_cells = Array[Vector2i]([{route}])",
        f'start_route_index = {entry["start_route_index"]}',
        f'role_label = "{escape(entry["role_label"])}"',
        "",
    ]
    return "\n".join(lines)


def region_text(entry: dict) -> str:
    load_steps = 3 + len(SMART_OBJECTS)
    lines = [
        f'[gd_resource type="Resource" script_class="RegionData" load_steps={load_steps} format=3]',
        "",
        '[ext_resource type="Script" path="res://src/alife/data/region_data.gd" id="1_region"]',
        '[ext_resource type="Script" path="res://src/alife/data/smart_object_data.gd" id="2_smart"]',
        "",
    ]
    for index, obj in enumerate(SMART_OBJECTS, start=1):
        x, y = obj["cell"]
        lines.extend([
            f'[sub_resource type="Resource" id="SmartObject_{index}"]',
            'script = ExtResource("2_smart")',
            f'id = "{escape(obj["id"])}"',
            f'display_name = "{escape(obj["name"])}"',
            f'description = "{escape(obj["description"])}"',
            f'kind = "{escape(obj["kind"])}"',
            f"cell = Vector2i({x}, {y})",
            f'capacity = {obj["capacity"]}',
            "tags = Array[String]([])",
            "",
        ])
    npc_ids = ", ".join(f'"{escape(npc_id)}"' for npc_id in entry["npc_ids"])
    squad_ids = ", ".join(f'"{escape(squad_id)}"' for squad_id in entry["squad_ids"])
    smart_refs = ", ".join(f'SubResource("SmartObject_{index}")' for index in range(1, len(SMART_OBJECTS) + 1))
    lines.extend([
        "[resource]",
        'script = ExtResource("1_region")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f"npc_ids = Array[String]([{npc_ids}])",
        f"squad_ids = Array[String]([{squad_ids}])",
        f'smart_objects = Array[ExtResource("2_smart")]([{smart_refs}])',
        f'start_hour = {entry["start_hour"]}',
        f'start_minute = {entry["start_minute"]}',
        f'l2_inner_radius_cells = {entry["l2_inner_radius_cells"]}',
        f'l2_outer_radius_cells = {entry["l2_outer_radius_cells"]}',
        f'game_minutes_per_real_second = {entry["game_minutes_per_real_second"]}',
        "",
    ])
    return "\n".join(lines)


def main() -> None:
    for directory in (ACTORS_DIR, PROPS_DIR, FACTIONS_DIR, SQUADS_DIR, REGIONS_DIR):
        directory.mkdir(parents=True, exist_ok=True)
    seen: set[str] = set()
    for entry in NPCS:
        assert entry["id"] not in seen, f"duplicate npc id {entry['id']}"
        seen.add(entry["id"])
        (ACTORS_DIR / f"{entry['id']}.tres").write_text(npc_text(entry), encoding="utf-8", newline="\n")
    for label, entries, directory, writer in [
        ("prop", PROPS, PROPS_DIR, prop_text),
        ("faction", FACTIONS, FACTIONS_DIR, faction_text),
        ("squad", SQUADS, SQUADS_DIR, squad_text),
    ]:
        seen.clear()
        for entry in entries:
            assert entry["id"] not in seen, f"duplicate {label} id {entry['id']}"
            seen.add(entry["id"])
            (directory / f"{entry['id']}.tres").write_text(writer(entry), encoding="utf-8", newline="\n")
    (REGIONS_DIR / f"{REGION['id']}.tres").write_text(region_text(REGION), encoding="utf-8", newline="\n")
    print(f"Generated {len(NPCS)} NPCs, {len(PROPS)} props, {len(FACTIONS)} factions, {len(SQUADS)} squads, 1 region")


if __name__ == "__main__":
    main()
