#!/usr/bin/env python3
"""Генератор data/items/*.tres для M1.3 (Knave core v0) и M1.4 (книги заклинаний, дальность оружия).

Источник правил и цен: Knave 1st edition, Ben Milton (CC BY 4.0),
сверено с docs/RULES_KNAVE.md и официальными таблицами стартового снаряжения.
Запуск из корня проекта: python tools/generate_knave_items.py
"""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "data" / "items"

KIND_WEAPON = 0
KIND_ARMOR = 1
KIND_HELMET = 2
KIND_SHIELD = 3
KIND_GEAR = 4
KIND_FOOD = 5
KIND_SPELLBOOK = 7


def item(
    item_id: str,
    name: str,
    description: str,
    kind: int = KIND_GEAR,
    slots: int = 1,
    hands: int = 0,
    max_quality: int = 0,
    price: int = 0,
    armor_defense: int = 0,
    armor_bonus: int = 0,
    damage_sides: int = 0,
    attack_mode: str = "melee",
    range_cells: int = 0,
    spell_id: str = "",
) -> dict:
    return {
        "id": item_id,
        "display_name": name,
        "description": description,
        "kind": kind,
        "slots": slots,
        "hands": hands,
        "max_quality": max_quality,
        "price_copper": price,
        "armor_defense": armor_defense,
        "armor_bonus": armor_bonus,
        "damage_sides": damage_sides,
        "attack_mode": attack_mode,
        "range_cells": range_cells,
        "spell_id": spell_id,
    }


ITEMS = [
    # --- Фиксированная еда ---
    item("rations", "Паёк (1 день)", "Дневной паёк путешественника. Travel rations, 1 day. Занимает 1 слот.", KIND_FOOD, 1, 0, 0, 5),
    # --- Оружие (6 категорий Knave) ---
    item("light_weapon", "Лёгкое оружие", "Кинжал, дубина, серп или посох. Урон d6, 1 слот, 1 рука, качество 3.", KIND_WEAPON, 1, 1, 3, 5, 0, 0, 6, "melee", range_cells=1),
    item("medium_weapon", "Среднее оружие", "Копьё, меч, булава, топор или цеп. Урон d8, 2 слота, 1 рука, качество 3.", KIND_WEAPON, 2, 1, 3, 10, 0, 0, 8, "melee", range_cells=1),
    item("heavy_weapon", "Тяжёлое оружие", "Алебарда, боевой молот, длинный меч или боевой топор. Урон d10, 3 слота, 2 руки, качество 3.", KIND_WEAPON, 3, 2, 3, 20, 0, 0, 10, "melee", range_cells=1),
    item("sling", "Праща", "Дальнобойное оружие. Урон d4, 1 слот, 1 рука, качество 3.", KIND_WEAPON, 1, 1, 3, 5, 0, 0, 4, "ranged", range_cells=8),
    item("bow", "Лук", "Дальнобойное оружие. Урон d6, 2 слота, 2 руки, качество 3.", KIND_WEAPON, 2, 2, 3, 15, 0, 0, 6, "ranged", range_cells=16),
    item("crossbow", "Арбалет", "Дальнобойное оружие. Урон d8, 3 слота, 2 руки, качество 3.", KIND_WEAPON, 3, 2, 3, 60, 0, 0, 8, "ranged", range_cells=20),
    # --- Книги заклинаний M1.4 (книга = 1 слот, обе руки, 1 раз в день; не стартовое снаряжение) ---
    item("spellbook_sleep", "Книга заклинаний: Сон", "Одна цель в пределах 40 футов совершает спасбросок против защиты INT заклинателя; при провале засыпает и не действует, пока не получит урон. 1 слот, обе руки, 1 раз в день.", KIND_SPELLBOOK, 1, 2, 0, 300, 0, 0, 0, "melee", spell_id="sleep"),
    item("spellbook_ward", "Книга заклинаний: Оберег", "Одна цель в пределах 40 футов получает +2 к защите брони до конца боя. 1 слот, обе руки, 1 раз в день.", KIND_SPELLBOOK, 1, 2, 0, 300, 0, 0, 0, "melee", spell_id="ward"),
    item("spellbook_haste", "Книга заклинаний: Ускорение", "Одна цель в пределах 40 футов получает преимущество на броски атаки и двойную скорость до конца боя. 1 слот, обе руки, 1 раз в день.", KIND_SPELLBOOK, 1, 2, 0, 300, 0, 0, 0, "melee", spell_id="haste"),
    # --- Доспехи ---
    item("gambeson", "Стёганый доспех", "Gambeson. Защита брони 12, 1 слот, качество 3.", KIND_ARMOR, 1, 0, 3, 60, 12),
    item("brigandine", "Бригантина", "Brigandine. Защита брони 13, 2 слота, качество 4.", KIND_ARMOR, 2, 0, 4, 500, 13),
    item("chainmail", "Кольчуга", "Chain. Защита брони 14, 3 слота, качество 5.", KIND_ARMOR, 3, 0, 5, 1200, 14),
    item("half_plate", "Полулаты", "Half plate. Защита брони 15, 4 слота, качество 6.", KIND_ARMOR, 4, 0, 6, 4000, 15),
    item("full_plate", "Полные латы", "Full plate. Защита брони 16, 5 слотов, качество 7.", KIND_ARMOR, 5, 0, 7, 8000, 16),
    item("helmet", "Шлем", "Helmet. +1 к защите брони, 1 слот, качество 1. Надевается на голову, руки свободны.", KIND_HELMET, 1, 0, 1, 40, 0, 1),
    item("shield", "Щит", "Shield. +1 к защите брони, 1 слот, качество 1. Занимает одну руку.", KIND_SHIELD, 1, 1, 1, 40, 0, 1),
    # --- Снаряжение подземелий (d20, дважды) ---
    item("rope", "Верёвка (50 футов)", "Rope, 50ft. 1 слот.", price=10),
    item("pulleys", "Блоки и полиспаст", "Pulleys / block and tackle. 1 слот.", price=30),
    item("candles", "Свечи (5 шт.)", "Candles, 5. 1 слот.", price=5),
    item("chain", "Цепь (10 футов)", "Chain, 10ft. 1 слот.", price=10),
    item("chalk", "Мел (10 кусков)", "Chalk, 10 pieces. 1 слот.", price=1),
    item("crowbar", "Лом", "Crowbar. 1 слот.", price=10),
    item("tinderbox", "Трутница", "Tinderbox. 1 слот.", price=10),
    item("grappling_hook", "Крюк-кошка", "Grappling hook. 1 слот.", price=10),
    item("hammer", "Молоток", "Hammer. 1 слот.", price=10),
    item("waterskin", "Бурдюк", "Waterskin. 1 слот.", price=5),
    item("lantern", "Фонарь", "Lantern. 1 слот.", price=30),
    item("lamp_oil", "Ламповое масло", "Lamp oil, 4 hours. 1 слот.", price=5),
    item("padlock", "Замок с ключом", "Padlock and key. 1 слот.", price=20),
    item("manacles", "Кандалы", "Manacles. 1 слот.", price=10),
    item("mirror", "Зеркальце (серебряное)", "Mirror, small silver. 1 слот.", price=200),
    item("pole", "Шест (10 футов)", "Pole, 10ft. 1 слот.", price=5),
    item("sack", "Мешок", "Sack. 1 слот.", price=1),
    item("tent", "Палатка (личная)", "Tent, personal. 1 слот.", price=50),
    item("spikes", "Шипы (5 шт.)", "Spikes, 5. 1 слот.", price=25),
    item("torches", "Факелы (5 шт.)", "Torches, 5. 1 слот.", price=5),
    # --- Общее снаряжение 1 (d20) ---
    item("air_bladder", "Воздушный пузырь", "Air bladder. 1 слот.", price=5),
    item("bear_trap", "Медвежий капкан", "Bear trap. 1 слот.", price=20),
    item("shovel", "Лопата", "Shovel. 1 слот.", price=10),
    item("bellows", "Кузнечные мехи", "Bellows. 1 слот.", price=10),
    item("grease", "Чёрная смазка", "Black grease. 1 слот.", price=1),
    item("saw", "Пила", "Saw. 1 слот.", price=10),
    item("bucket", "Ведро", "Bucket. 1 слот.", price=5),
    item("caltrops", "Шипы-«чеснок» (мешочек)", "Caltrops, bag. 1 слот.", price=10),
    item("chisel", "Долото", "Chisel. 1 слот.", price=5),
    item("drill", "Дрель", "Drill. 1 слот.", price=10),
    item("fishing_rod", "Удочка", "Fishing rod and tackle. 1 слот.", price=10),
    item("marbles", "Стеклянные шарики (мешочек)", "Glass marbles, bag. 1 слот.", price=5),
    item("glue", "Клей (бутылочка)", "Glue, bottle. 1 слот.", price=1),
    item("pick", "Кирка", "Pick. 1 слот.", price=10),
    item("hourglass", "Песочные часы", "Hourglass. 1 слот.", price=300),
    item("net", "Сеть", "Net. 1 слот.", price=10),
    item("tongs", "Железные щипцы", "Iron tongs. 1 слот.", price=10),
    item("lockpicks", "Отмычки", "Lockpicks. 1 слот.", price=100),
    item("metal_file", "Напильник", "Metal file. 1 слот.", price=5),
    item("nails", "Гвозди (12 шт.)", "Nails, 12. 1 слот.", price=5),
    # --- Общее снаряжение 2 (d20) ---
    item("incense", "Благовония (пачка)", "Incense, packet. 1 слот.", price=10),
    item("sponge", "Большая губка", "Large sponge. 1 слот.", price=5),
    item("lens", "Линза", "Lens. 1 слот.", price=100),
    item("perfume", "Духи", "Perfume. 1 слот.", price=50),
    item("horn", "Охотничий рог", "Horn. 1 слот.", price=10),
    item("bottle", "Бутылка / флакон", "Bottle / vial. 1 слот.", price=1),
    item("soap", "Мыло", "Soap. 1 слот.", price=1),
    item("spyglass", "Подзорная труба", "Spyglass. 1 слот.", price=1000),
    item("tar_pot", "Дёготь (горшок)", "Tar, pot. 1 слот.", price=10),
    item("twine", "Бечёвка (300 футов)", "Twine, 300ft. 1 слот.", price=5),
    item("fake_jewels", "Поддельные драгоценности", "Fake jewels. 1 слот.", price=50),
    item("blank_book", "Пустая книга", "Blank book. 1 слот.", price=300),
    item("card_deck", "Колода карт с лишним тузом", "Cards with an extra ace. 1 слот.", price=5),
    item("dice_set", "Комплект игральных костей", "Set of loaded dice. 1 слот.", price=5),
    item("cook_pots", "Котелки", "Cookpots. 1 слот.", price=10),
    item("face_paint", "Грим", "Face paint / makeup. 1 слот.", price=10),
    item("whistle", "Свисток", "Whistle. 1 слот.", price=5),
    item("instrument", "Музыкальный инструмент", "Musical instrument. 1 слот.", price=200),
    item("quill_ink", "Перо и чернила", "Quill and ink. 1 слот.", price=1),
    item("small_bell", "Колокольчик", "Small bell. 1 слот.", price=20),
]


def escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def resource_text(entry: dict) -> str:
    lines = [
        '[gd_resource type="Resource" script_class="ItemData" load_steps=2 format=3]',
        "",
        '[ext_resource type="Script" path="res://src/actors/item_data.gd" id="1_item"]',
        "",
        "[resource]",
        'script = ExtResource("1_item")',
        f'id = "{escape(entry["id"])}"',
        f'display_name = "{escape(entry["display_name"])}"',
        f'description = "{escape(entry["description"])}"',
        f'kind = {entry["kind"]}',
        f'slots = {entry["slots"]}',
        f'hands = {entry["hands"]}',
        f'max_quality = {entry["max_quality"]}',
        f'price_copper = {entry["price_copper"]}',
        f'armor_defense = {entry["armor_defense"]}',
        f'armor_bonus = {entry["armor_bonus"]}',
        f'damage_sides = {entry["damage_sides"]}',
        f'attack_mode = "{entry["attack_mode"]}"',
        f'range_cells = {entry["range_cells"]}',
        f'spell_id = "{escape(entry["spell_id"])}"',
        "",
    ]
    return "\n".join(lines)


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    seen = set()
    for entry in ITEMS:
        assert entry["id"] not in seen, f"duplicate id {entry['id']}"
        seen.add(entry["id"])
        (OUT_DIR / f"{entry['id']}.tres").write_text(resource_text(entry), encoding="utf-8", newline="\n")
    print(f"Generated {len(ITEMS)} items in {OUT_DIR}")


if __name__ == "__main__":
    main()
