# NETWORK_PROTOCOL — сессия, роли, движение, герои и бой (M1.1–M1.4)

> Статус: реализовано и проверено (M1.1 — лобби/роли, M1.2 — сетевое движение, M1.3 — герои/инвентарь, M1.4 — бой v0). Транспорт — ENet, сервер авторитетен.
> Код: `src/net/session_service.gd` (доменная логика лобби), `src/net/net_session.gd` (autoload `/root/NetSession`: транспорт, RPC, серверная симуляция движения, команды героев и боя), `src/world/movement_simulation.gd`, `src/actors/hero_motion.gd`, `src/actors/local_hero_predictor.gd`, `src/rules/hero_roster.gd`, `src/rules/knave_hero_factory.gd`, `src/rules/knave_dice.gd`, `src/combat/encounter.gd`, `src/combat/combatant.gd`, `src/combat/combat_grid.gd`, `src/combat/arena_layout.gd`.
> UI: `scenes/main_menu.tscn`, `scenes/lobby.tscn`, `scenes/world.tscn` + `src/ui/hero/hero_panel.gd`, `src/ui/combat/combat_panel.gd`.

## 1. Модель

- **Listen-сервер:** один из участников хостит игру из главного меню (кнопка «Создать игру»). Он же — peer 1 и локальный участник лобби. Тот же серверный код позже запускается headless как dedicated (сцена dedicated-сервера — следующий этап).
- **Клиенты:** подключаются по IP и порту (по умолчанию `24565`), выбирают желаемую роль. Все запросы валидируются на сервере.
- **Роли участников:** `player` (до 4, слоты 1–4), `gm` (до 1), `observer` (занимает оставшееся место). Всего участников — до 5. Хост тоже занимает место и имеет одну из этих ролей; он может сменить её в лобби, если место свободно.
- **Фазы:** `lobby` → `in_session`. В `in_session` роли не меняются, новые участники не принимаются (подключение только в лобби). Повторное подключение после разрыва в M1.1 не поддерживается.
- **ENet max clients = 8** при лимите участников 5: лишние подключения получают причину отказа по RPC и отключаются.
- **Сеть не участвует в игровой логике напрямую:** `NetSession` вызывает `SessionService`, получает снапшот и рассылает его. Клиенты не меняют состояние сами.

## 2. Снапшот (`NetSession.snapshot`)

```gdscript
{
    "phase": "lobby" | "in_session",
    "host_peer_id": 1,
    "max_players": 4,
    "max_gm": 1,
    "max_participants": 5,
    "min_players": 1,
    "participants": [
        {
            "peer_id": 1,            # int; хост всегда 1
            "name": "Хранитель",     # строка, очищена сервером, до 24 символов
            "role": "player" | "gm" | "observer",
            "slot": 1,               # 1..4 для player, 0 для gm/observer
            "ready": true,           # хост всегда true; observer всегда false
            "is_host": true,
        },
        ...
    ],
    "connected_count": 4,
    "player_count": 3,
    "gm_count": 1,
    "observer_count": 0,
    "can_start": false,          # lobby && есть игрок && все не-хосты кроме observer готовы
    "world_seed": 0,             # заполняется при старте (int)
    "world_id": "",              # "crossroads" после старта
}
```

Снапшот — полная копия состояния; сервер рассылает его после каждого изменения. UI и `Scene`-слой читают только снапшот и сигналы `NetSession`.

## 3. Правила лобби

- Имя очищается: управляющие символы заменяются пробелами, обрезаются края, длина ≤ 24; пустое имя заменяется на `Хозяин` (хост) или `Странник` (гость).
- Слот игрока = наименьший свободный из 1..4.
- Роль `player` недоступна, если заняты все 4 слота; роль `gm` — если Мастер уже есть; `observer` доступен, пока участников меньше 5.
- Смена роли сбрасывает `ready` у не-хоста.
- `set_ready` для хоста всегда оставляет `true`; для наблюдателя — `false` (наблюдатели не требуются для старта).
- Старт разрешён, если `player_count ≥ 1` и все не-хост-участники с ролью `player`/`gm` имеют `ready = true`.
- При старте сервер генерирует `world_seed` (`randi()`), ставит `world_id = "crossroads"`, переводит фазу в `in_session` и рассылает снапшот.
- Отключение клиента: сервер удаляет его запись, освобождает слот/роль и рассылает снапшот (в лобби и в активной сессии). Если отключается хост — сервер закрывается, клиенты получают `server_disconnected`.

## 4. RPC (на autoload `/root/NetSession`)

### Клиент → сервер (`any_peer`, `call_remote`, `reliable`)

| Метод | Payload | Валидация |
|---|---|---|
| `_rpc_request_join(display_name, requested_role)` | имя, роль | только сервер; `peer_id = multiplayer.get_remote_sender_id()`; `SessionService.handle_join_request` |
| `_rpc_request_role(role_key)` | роль | только сервер; `SessionService.set_role(sender, role)` |
| `_rpc_set_ready(is_ready)` | bool | только сервер; `SessionService.set_ready(sender, ready)` |

### Сервер → клиенты (`authority`, `call_remote`, `reliable`)

| Метод | Payload | Действие клиента |
|---|---|---|
| `_rpc_sync_snapshot(new_snapshot)` | полный снапшот | обновить `snapshot`/`phase`; `state_changed`; при переходе в `in_session` — `session_started` |
| `_rpc_join_rejected(reason)` | причина | сбросить соединение, `session_ended(reason, true)` |
| `_rpc_action_error(message)` | текст ошибки | `error_occurred(message)` (лобби показывает ошибку, соединение сохраняется) |

Сервер вызывает `rpc_id(peer_id, ...)` только для участников из актуального снапшота. Клиент не может назначить себя хостом или изменить чужую запись: все `any_peer`-запросы проверяют `mode` сервера и берут отправителя из `get_remote_sender_id()`.

## 5. Последовательность

```text
Хост                           Сервер (SessionService)             Клиент
 │ host_session(name, role, port)                                  │
 │────────────────────────────────────────────────────────────────>│
 │ локально add_host(1, name, role) → snapshot(lobby)               │
 │ UI: MainMenu → Lobby                                             │ join_session(ip, port, name, role)
 │                                                                  │── create_client ──►
 │                                connected_to_server ◄─────────────│
 │◄──────── _rpc_request_join(name, role) ──────────────────────────│
 │ handle_join_request(sender, ...)                                 │
 │   ok  → _rpc_sync_snapshot(all) ────────────────────────────────►│ state_changed → Lobby
 │   err → _rpc_join_rejected(reason) ─────────────────────────────►│ reset, session_ended(err, true) → MainMenu
 │         (отключение отклонённого через 0.25 с)                    │
 │ ... request_role / set_ready → snapshot(all) ...                 │
 │ start_session() → can_start? → world_seed + in_session           │
 │   → _rpc_sync_snapshot(all), локально state_changed+session_started│ state_changed+session_started
 │ UI: Lobby → World (heroes по player-участникам)                  │ Lobby → World (те же герои)
 │ leave_session() / закрытие сервера ─────────────────────────────►│ server_disconnected → session_ended → MainMenu
```

## 6. Синхронизация движения (M1.2)

### 6.1. Модель

- **Сервер авторитетен для движения.** При старте сессии создаётся `MovementSimulation`: для каждого `player`-участника — состояние `HeroMotionState` (позиция, скорость, yaw) в точке спавна его слота (`HeroSpawnLayout`, 4 клетки вокруг центра). GM и наблюдатели героев не имеют.
- **Симуляция** идёт в `NetSession._physics_process` на сервере с частотой физики 60 Гц: `MovementSimulation.step(delta)` применяет к каждому герою последнее принятое направление ввода через `HeroMotion.step`. Скорость (6 м/с), ускорение (80 м/с²), торможение (100 м/с²), доворот (1080°/с) и границы арены (±12,192 м = 8 клеток) заданы только в `HeroMotion` и не передаются клиентом.
- **Клиентский ввод** — направление в мировых координатах XZ (не более единичной длины) + монотонный `input_seq`. Клиент вычисляет направление из 8-way экранного ввода относительно осей камеры (`HeroInput.camera_relative_direction`). Сервер проверяет отправителя через `get_remote_sender_id()`, отбрасывает `seq <= last_seq`, нормализует вектор длиннее 1 и применяет его к герою этого peer. Ввод вне сессии, от неизвестного peer или для GM/наблюдателя игнорируется.
- **Снапшоты мира** рассылаются сервером с частотой ≈20 Гц (каждые 3 физических тика) и содержат состояние всех героев и `ack` — последний применённый `input_seq` каждого игрока.
- **Клиентская отзывчивость.** Для локального игрока `LocalHeroPredictor` каждый физический тик:
  1. читает 8-way ввод (в Free-камере ввод нулевой);
  2. применяет `HeroMotion.step` к локальному предсказанию;
  3. сохраняет в историю `(seq, direction, state)` и отправляет ввод серверу (60 Гц);
  4. при получении снапшота: берёт авторитетное состояние своего героя, находит в истории `ack`, применяет состояние сервера и переигрывает локальные вводы с `seq > ack` (`HeroMotion.reconcile_prediction`). Если `ack` не найден в истории (долгий RTT) — принимает состояние сервера и очищает историю;
  5. обновляет позицию/yaw героя. Итог: ноль задержки на собственное управление при исправных предсказаниях и автоматическая коррекция при расхождении.
- **Удалённые герои** на клиенте плавно интерполируются к последнему снапшоту экспоненциальным сглаживанием (коэффициент 14/с) по позиции и `lerp_angle` по yaw. GM и наблюдатель видят всех героев как удалённых; их камера свободна.
- **Камера** не синхронизируется: у каждого клиента своя `CameraRig`, которая следует за его предсказанным героем (или свободна у GM/наблюдателя). Угол камеры фиксирован.

### 6.2. Транспорт и RPC

| Направление | Метод | Режим | Канал | Payload |
|---|---|---|---|---|
| Клиент → сервер | `_rpc_move_input(input_seq: int, direction: Vector2)` | `unreliable_ordered`, `any_peer` | 1 | seq, направление XZ |
| Сервер → клиенты | `_rpc_world_snapshot(world_snapshot: Dictionary)` | `unreliable_ordered`, `authority` | 2 | tick + герои |

ENet создаётся с 4 каналами (`ENET_CHANNELS = 4`): канал 0 — надёжные RPC лобби/сессии, 1 — ввод движения, 2 — снапшоты мира. На хосте (listen-сервер) ввод локального игрока применяется к `MovementSimulation` напрямую (без сети), а `world_state_changed` испускается локально; клиенты получают снапшоты по RPC. Сигнал `NetSession.world_state_changed(world_snapshot)` и свойство `NetSession.latest_world_snapshot` доступны и хосту, и клиентам; мир читает последний снапшот сразу при загрузке сцены, поэтому снапшоты, пришедшие до готовности `World`, не теряются.

### 6.3. Формат снапшота движения

```gdscript
{
    "tick": 246,                       # номер физического тика симуляции сервера
    "heroes": {
        1: { "p": Vector3, "v": Vector3, "yaw": float, "ack": 245 },
        1504465488: { "p": Vector3, "v": Vector3, "yaw": float, "ack": 244 },
    },
}
```

`p` — позиция (y всегда 0), `v` — скорость, `yaw` — поворот, `ack` — последний применённый `input_seq` этого игрока. При отключении игрока сервер удаляет его героя из симуляции и из следующих снапшотов; мира-сцена удаляет его визуального героя по обновлению лобби-снапшота.

### 6.4. Ограничения M1.2

- Нет коллизий с объектами и других героев: колонны/стены/ящики на арене — декор, герои проходят сквозь них и друг друга.
- Нет анимации походки/поворотов кроме поворота capsule-модели по yaw.
- Нет проверки линии видимости/интереса (interest management): всем участникам шлётся полный снапшот (4 героя — мелочь для M1.2).
- При потере пакетов ввод не переотправляется (unreliable_ordered); следующая посылка через 1/60 с содержит актуальное направление, поэтому потеря отдельного пакета не критична. Нулевой ввод также шлётся постоянно, пока игрок стоит.

### 6.5. Герои и инвентарь (M1.3)

**Модель.** При `start_session()` сервер создаёт `HeroRoster` и один `KnaveDice` с `seed = world_seed`. Для каждого `player` (в порядке слотов) сразу бросается черновик: 6×3d6, 1d8 HP, броня, шлем/щит, дважды снаряжение подземелий, общее снаряжение 1 и 2. Фиксированные 2 пайка и оружие по умолчанию (`light_weapon`) входят в расчёт слотов. RNG, броски, проверки слотов, экипировка и качество — только на сервере; клиент присылает намерения и показывает полный снапшот.

**Снапшот (`NetSession.latest_hero_roster`):**

```gdscript
{
    "drafts": { peer_id: { ...черновик HeroCreationDraft.to_dict()... } },
    "heroes": { peer_id: { ...лист KnaveHero.to_dict()... } },
}
```

- Черновик: `peer_id`, `slot`, `display_name`, `ability_rolls` (3d6 по каждой характеристике), `abilities` (`bonus`/`defense`), `hp_roll`/`hp`/`max_hp`, `abilities_swapped`, `swap`, `gear_rolls`, `gear_choices` (плоский список `{key, table, roll, item_id, discarded}`), `discarded_gear_keys`, `weapon_item_id`, `weapon_choices`, `slots_capacity`, `slots_required`, `over_capacity`.
- Лист героя: `peer_id`, `slot`, `display_name`, `abilities`, `hp`, `max_hp`, `level`, `xp`, вычисленные `armor_class`, `slots_used`, `slots_capacity`, `hands_used`, `hands_free`, `inventory` (`capacity_slots`, `entries: [{uid, item_id, quantity, quality}]`, `worn_armor_uid`, `worn_helmet_uid`, `held_uids`).
- После подтверждения черновик игрока исчезает из `drafts` и появляется в `heroes`. Мастер и наблюдатель в ростере отсутствуют (своих героев у них нет).

**RPC (все — `reliable`, канал 0):**

| Направление | Метод | Payload | Валидация/действие |
|---|---|---|---|
| Клиент → сервер | `_rpc_hero_swap_abilities(first, second)` | две характеристики | только `player`; один обмен за черновик; ошибки → `_rpc_action_error` |
| Клиент → сервер | `_rpc_hero_set_gear_discarded(key, discarded)` | ключ строки снаряжения, bool | ключ должен быть среди выданных предметов; пересчёт `slots_required`/`over_capacity` |
| Клиент → сервер | `_rpc_hero_select_weapon(item_id)` | id оружия | только 6 стартовых категорий из контента |
| Клиент → сервер | `_rpc_hero_confirm()` | — | отклоняется, пока `over_capacity > 0`; создаёт `KnaveHero`, переносит черновик в герои |
| Клиент → сервер | `_rpc_hero_item_action(action, uid)` | `hold`/`stow`/`wear`/`unwear`, uid | uid принадлежит инвентарю этого героя; руки/экипировка проверяются на сервере |
| Сервер → клиенты | `_rpc_sync_hero_roster(roster_snapshot)` | полный снапшот `{drafts, heroes}` | после старта сессии и каждого успешного действия; при отключении игрока |

Публичные методы `NetSession`: `swap_hero_abilities`, `set_hero_gear_discarded`, `select_hero_weapon`, `confirm_hero`, `hero_item_action`. На хосте они вызывают серверные обработчики напрямую, у клиентов — шлют RPC. Отправитель на сервере берётся из `multiplayer.get_remote_sender_id()`, поэтому клиент не может действовать за чужого героя; Мастер/наблюдатель/неизвестный peer получают ошибку «Игрок не найден в партии». Ошибки доставляются существующим сигналом `error_occurred` (`_report_local_error` хосту, `_rpc_action_error` клиенту).

**Порядок при старте:** сервер рассылает `_rpc_sync_snapshot(in_session)`, затем `_rpc_sync_hero_roster(initial)`. Оба надёжные и идут по каналу 0, поэтому клиент сначала узнаёт фазу, затем получает ростера; `World` читает `NetSession.latest_hero_roster`, даже если RPC пришёл до готовности сцены. При выходе/отключении игрока сервер удаляет его черновик/героя и рассылает новый ростер.

**UI.** `HeroPanel` (`src/ui/hero/hero_panel.gd`) добавляется в HUD мира, клавиша `C` скрывает/показывает панель. Игрок видит экран создания (характеристики, 3d6, обмен, HP, слоты, снаряжение с «Выбросить», выбор оружия, подтверждение), затем лист героя (характеристики, защита брони, слоты, руки, экипировка, инвентарь с кнопками «Надеть/Снять» и «Взять в руки/Убрать из рук»). Мастер и наблюдатель видят сводку партии. Панель не считает правила: она отображает снапшот и вызывает методы `NetSession`.

**Границы M1.3:** нет файлового сохранения, выброса предметов из готового инвентаря, боевых проверок/урона, магии, торговли и ремонта за деньги (стоимость ремонта вычисляется, но списание средств появится с экономикой). Журнал бросков хранится на сервере в `KnaveDice`; сетевая выдача журнала и панель арбитра — M1.5.

## 7. Клиентские сигналы `NetSession`

- `state_changed(snapshot: Dictionary)` — пришёл новый снапшот (лобби или сессия).
- `session_started(info: Dictionary)` — переход в `in_session`; `info = {world_seed, world_id, local_peer_id, local_role}`.
- `session_ended(reason: String, was_error: bool)` — выход, отказ подключения, закрытие сервера, таймаут.
- `error_occurred(message: String)` — нефатальная ошибка (роль занята, старт невозможен); показывается в лобби.
- `world_state_changed(world_snapshot: Dictionary)` — снапшот движения (≈20 Гц); на хосте испускается локально после шага симуляции, у клиентов — после `_rpc_world_snapshot`.
- `hero_roster_changed(hero_roster: Dictionary)` — снапшот партии (черновики/герои); на хосте испускается локально после изменения/старта, у клиентов — после `_rpc_sync_hero_roster`; последний снапшот хранится в `latest_hero_roster`.
- `encounter_changed(encounter_snapshot: Dictionary)` — снапшот боя (M1.4, см. §11); на хосте испускается локально после каждого изменения боя, у клиентов — после `_rpc_sync_encounter`; последний снапшот хранится в `latest_encounter` (пустой словарь, пока боёв не было; `status`: `idle`/`active`/`ended`).

Таймаут подключения — 6 секунд (ожидание `connected_to_server` и первого снапшота). При отказе/таймауте `NetSession` сбрасывает peer, очищает симуляцию/снапшоты движения и возвращает локальную роль в `player`.

## 8. UI-потоки

- **MainMenu:** имя, блок «Создать игру» (роль, порт), блок «Подключиться» (адрес, порт, роль). При `host_session` или первом снапшоте `lobby` — переход в `Lobby`; при ошибке подключения — сообщение, кнопки снова активны. Настройки клиента сохраняются в `user://client.cfg`.
- **Lobby:** список участников (имя, роль/слот, метки «ХОСТ»/«ВЫ», готовность), сводка `Игроки x/4 · Мастер ... · Участники x/5`, кнопки смены роли, переключатель «Я готов», кнопка «Начать игру» только у хоста, подсказки об условиях старта, выход/закрытие сессии. При `session_started` — переход в `World`; при `session_ended` — возврат в `MainMenu`.
- **World (M1.2):** greybox-арена `crossroads`, сетка 5 футов (визуальная разметка), placeholder-герои для всех `player`-участников (цвет слота, имя, маркер направления). Локальный игрок: `LocalHeroPredictor` + 8-way ввод относительно камеры (в Free-камере ввод нулевой); удалённые герои плавно интерполируются к снапшотам. Камера следует за героем локального игрока; Мастер и наблюдатель получают свободную камеру без героя. При изменении лобби-снапшота герои добавляются/удаляются. При выходе/закрытии сервера — возврат в меню.
- **GM/наблюдатель:** собственного героя и предсказания нет; все герои — удалённые; камера свободна (WASD / СКМ + мышь, колесо — зум). Панель `C` показывает сводку партии: черновики и готовые листы героев.
- **Игрок (M1.3):** панель `C` слева ведёт через создание героя к листу героя и инвентарю; действия отправляются через `NetSession` и подтверждаются снапшотом ростера.
- **Бой (M1.4):** при старте встречи слева скрывается `HeroPanel`, справа появляется `CombatPanel`: раунд/инициатива/таймер, карточки противников (HP, ЗЩ, клетка, состояния, оружие) и героев, кнопки действий локального героя («Атака», «Сбить с ног», «Обезоружить», «Толкнуть», кнопка заклинания из книги в руках, «Второе перемещение», «Завершить ход») и журнал боя. В мире появляются красные фигурки противников; клик по подсвеченной (достижимой) клетке — перемещение (`WorldScene.request_move_click`). В свой ход игрок может открыть `C` панель героя и поменять экипировку (например, убрать оружие и взять книгу в обе руки) до совершения действия. После боя панель показывает итог и журнал; свободное движение и камера возвращаются.

## 9. Ограничения M1.2–M1.4

- Нет коллизий с объектами и между героями; декор арены не блокирует движение.
- Нет dedicated-сцены и подключения к серверу без UI-хоста; listen-сервер уже использует тот же `NetSession`/`SessionService`, так что dedicated добавляется обвязкой.
- Нет позднего подключения и реконнекта в активную сессию.
- Нет чата, голоса, аутентификации, шифрования; защита от читов ограничена серверной валидацией ролей/запросов и тем, что скорость/ускорение/границы движения считает только сервер.
- GM-консоль и её сетевые команды — M1.5; пока Мастер только наблюдает за миром в свободной камере, видит партию в панели `C` и бой на панели справа. Принудительно начать встречу может только хост (`start_encounter`).
- M1.3: нет файлового сохранения, выброса предметов из готового инвентаря, торговли.
- M1.4 (бой v0): нет лечения/отдыха, нового героя после гибели, трупов/лута/последствий в мире, реакций 2d6, идеального оружия, произвольных трюков и ручных модификаторов Мастера; журнал бросков боя приходит в составе снапшота боя (`rolls`), отдельного RPC запроса журнала пока нет. Звука и анимаций боя нет.

## 10. Проверка

```powershell
# 1. Юнит- и локальные smoke-тесты (1608 проверок: SessionService, NetSession, MovementSimulation,
#    reconcile_prediction, камера, 8-way ввод, KnaveRules, KnaveDice, предметы, HeroInventory,
#    создание героя, HeroRoster, геройские команды NetSession, бой v0: сетка/контент, Encounter,
#    атака/крит/качество, трюки, заклинания, мораль, ИИ, таймер, триггер встречи через NetSession):
.\tools\run_smoke_tests.ps1

# 2. Реальный ENet-тест в нескольких процессах: хост-Мастер + 4 игрока + отклонённый 5-й:
.\tools\run_net_integration.ps1 -Port 24641

# 3. E2E синхронизации движения через реальные UI-сцены (хост-игрок + клиент-игрок):
.\tools\run_movement_integration.ps1 -Port 24691

# 4. E2E M1.3: создание героя и инвентарь через UI-панель + реальный ENet:
.\tools\run_hero_integration.ps1 -Port 24695

# 5. E2E M1.4: бой v0 через UI-панели CombatPanel/HeroPanel + реальный ENet (хост-мечник с книгой «Сон» + клиент-лучник):
.\tools\run_combat_integration.ps1 -Port 24697
```

- `run_net_integration.ps1` запускает `tests/net_driver.tscn` отдельными headless-процессами и проверяет: все 4 игрока вошли и отметили готовность, хост стартовал сессию, у всех одинаковые `world_id`/`world_seed` и 4 игрока, лишний клиент получил `session_ended(was_error=true)`, все процессы завершились с кодом 0.
- `run_movement_integration.ps1` запускает `tests/ui_movement_driver.gd` в двух headless-процессах: оба проходят MainMenu → Lobby → World, хост жмёт `D`, клиент жмёт `W`. Каждый процесс проверяет через `SYNC_OK=true`: оба героя сдвинулись, визуальные позиции совпадают со снапшотами сервера (≤ 0.2 м), предсказание локального героя совпадает с сервером (≤ 0.15 м), после выхода — возврат в меню и `mode=0`.
- `run_hero_integration.ps1` запускает `tests/hero_sync_driver.gd` в двух headless-процессах (хост-игрок + клиент-игрок). Оба проходят MainMenu → Lobby → World, затем через кнопки/чекбоксы/OptionButton панели `HeroPanel` меняют характеристики, выбирают оружие (хост — тяжёлое, клиент — лук), выбрасывают минимум один предмет снаряжения, подтверждают героя; хост кнопками листа убирает и снова берёт оружие. Проверяется `HERO_SYNC_OK=true`: у обоих по 2 героя, панель показывает «Лист героя», `hands_used=2`, а SHA-256 отпечаток нормализованного ростера (`digest=...`) совпадает у хоста и клиента. После выхода — возврат в меню и `mode=0`.
- `run_combat_integration.ps1` запускает `tests/combat_sync_driver.gd` в двух headless-процессах (хост-игрок с тяжёлым оружием, клиент-игрок с луком; обоим на время теста выдаётся запас 40 HP, чтобы случайные криты не обрывали сценарий). После подтверждения героев хост запускает `goblin_patrol`; оба процесса видят `CombatPanel` и три фигурки противников, хост (если получил книгу-находку) открывает `HeroPanel`, убирает оружие, берёт книгу «Сон» в обе руки, нажимает «Сон» на карточке противника, завершает ход и в следующих раундах возвращает оружие; клиент стреляет из лука по карточкам противников (при необходимости отходит от врага кликом по клетке); ходы завершаются кнопкой «Завершить ход», ИИ и мораль разрешают фазу противников. Проверяется `COMBAT_SYNC_OK=true` (бой завершился победой/поражением, есть броски атаки и урона, хост отыграл ход и при наличии книги скастовал заклинание), а SHA-256 отпечаток нормализованного снапшота боя (участники, броски, лог, исход; без таймера) совпадает у хоста и клиента. После выхода — возврат в меню и `mode=0`.

## 11. Бой v0 (M1.4)

### 11.1. Модель

- **Сервер владеет боем.** При старте встречи сервер создаёт `Encounter` (`src/combat/encounter.gd`) и связывает его с `HeroRoster` и журналом `KnaveDice` (тот же RNG сессии). Все правила, броски, состояния, мораль и исход считает только `Encounter`; клиенты присылают намерения и показывают полный снапшот. Подробности правил — `RULES_KNAVE.md` §13, решения — `adr/0003-combat-v0.md`.
- **Триггер.** В `NetSession._physics_process` (хост) после шага `MovementSimulation` сервер проверяет клетку каждого сознательного героя с созданным листом; вход в зону триггера встречи по умолчанию (`ContentDB.get_default_encounter()`, `goblin_patrol`: крест радиуса 1 вокруг клетки (0, −4)) запускает бой. Встреча одноразовая за сессию. Хост также может запустить встречу принудительно: `NetSession.start_encounter(encounter_id = "")` (задел под GM-консоль M1.5; клиентам недоступно).
- **Пауза исследования.** Пока `Encounter.is_active()`, `MovementSimulation.step()` не вызывается, а ввод движения от игроков обнуляется с подтверждением `seq` (`ack` растёт) — клиентское предсказание на паузе. Сервер переставляет героев в центры их боевых клеток (`MovementSimulation.place_hero`) и сразу рассылает снапшот мира; обычные снапшоты мира (≈20 Гц) продолжают приходить с замороженными позициями.
- **Конец боя.** При статусе `ended` сервер возвращает героев в исследование на их боевые клетки (павшие/без сознания остаются на месте), сбрасывает накопленный ввод (`MovementSimulation.reset_inputs`), снимает паузу и рассылает снапшот мира, затем снапшот боя и ростер героев (HP, разрушенное оружие/броня, книги). Клиентский `LocalHeroPredictor` возобновляется по первому пост-боевому снапшоту мира (`resync_from_snapshot`); герой с HP ≤ 0 в исследовании не двигается (сервер обнуляет его ввод, предсказание остаётся на паузе).
- **Глобальные события.** `EventBus.encounter_started(encounter_id)`, `EventBus.encounter_ended(encounter_id, outcome)` и `EventBus.simulation_pause_changed(true/false)` испускаются сервером/хостом при старте и конце боя (id — `hash(encounter_id)`).
- **Отключение игрока.** Если участник отключается во время активного боя, его герой помечается сбежавшим (`fled`), бой продолжается; если героев не осталось — поражение. При отключении меняются `latest_encounter`, ростер и следующий снапшот мира.

### 11.2. RPC и публичные методы

| Направление | Метод | Режим | Канал | Payload |
|---|---|---|---|---|
| Клиент → сервер | `_rpc_combat_action(action: String, payload: Dictionary)` | `reliable`, `any_peer` | 0 | намерение героя; отправитель — `get_remote_sender_id()` |
| Сервер → клиенты | `_rpc_sync_encounter(encounter_snapshot: Dictionary)` | `reliable`, `authority` | 0 | полный снапшот боя |

`action` и `payload`: `move {to: Vector2i}`, `attack {target: String}`, `stunt {stunt: "prone"|"disarm"|"push", target: String}`, `cast {uid: int, target: String}`, `second_move {}`, `end_turn {}`. Цели — id участников вида `"enemy:0"` (противники по порядку в `EncounterData`) и `"hero:<peer_id>"`.

Публичные методы `NetSession` (хост вызывает серверные обработчики напрямую, клиент шлёт RPC): `start_encounter(encounter_id = "") -> bool`, `is_in_combat() -> bool`, `combat_move(cell)`, `combat_attack(target_id)`, `combat_stunt(stunt, target_id)`, `combat_cast(spell_uid, target_id)`, `combat_second_move()`, `combat_end_turn()`. Ошибки валидации (не ваш ход, цель не в досягаемости, действие уже использовано, нет книги в руках, экипировку менять нельзя и т. п.) доставляются существующим сигналом `error_occurred` («Сейчас нет активного боя», «Сейчас ходят противники», «Ход уже завершён», «Не хватает перемещения: нужно N, осталось M», «Стрелок вовлечён в ближний бой и не может стрелять», «Цель слишком далеко (дальность N клеток, до цели M)», «Это заклинание уже использовано сегодня», «После действия экипировку менять нельзя» и др.). Неудачные намерения не меняют состояние и не рассылают снапшот.

`hero_item_action` (`hold`/`stow`/`wear`/`unwear`) во время активного боя разрешён только в фазу героев, своему герою, до совершения действия (`Encounter.validate_equipment_change`); после успешной смены экипировки сервер рассылает и ростер, и снапшот боя (меняются профиль оружия/заклинания и защита брони).

### 11.3. Формат снапшота боя (`NetSession.latest_encounter`)

```gdscript
{
    "status": "active",                 # "idle" | "active" | "ended"; "idle" — пустая встреча (до первого боя)
    "outcome": "",                      # "" | "victory" | "defeat" | "stalemate"
    "encounter_id": "goblin_patrol",
    "display_name": "Патруль гоблинов",
    "round": 1,
    "initiative_roll": 5,               # d6 текущего раунда: 1–3 — противники, 4–6 — герои
    "active_side": "heroes",            # "heroes" | "enemies" | ""
    "turn_time_left": 60.0,             # таймер фазы героев (сетевое дополнение, лимит 60 с)
    "turn_time_limit": 60.0,
    "half_extent": 10,                  # клетки арены: -10..10 по обеим осям
    "blocked_cells": [Vector2i, ...],   # статичные препятствия арены (ArenaLayout)
    "order": ["enemy:0", "enemy:1", "enemy:2", "hero:1", ...],
    "combatants": {
        "hero:1": {
            "id": "hero:1", "kind": "hero", "team": "heroes", "peer_id": 1, "index": -1,
            "name": "Хост", "cell": Vector2i(-2, 0), "yaw": 0.0,
            "hp": 6, "max_hp": 6, "armor_class": 13,
            "speed_cells": 8, "movement_left": 8, "action_used": false, "finished": false,
            "conscious": true, "alive": true, "fled": false,
            "asleep": false, "prone": false, "disarmed": false, "hasted": false, "ward_bonus": 0,
            "is_leader": false, "morale": 0, "hd": 1,
            "weapon": {                     # профиль оружия в руках (у героя — из инвентаря; без оружия — d2)
                "item_id": "heavy_weapon", "name": "Тяжёлое оружие", "damage_sides": 10,
                "attack_mode": "melee", "range_cells": 1, "ability": "str",
                "quality": 3, "max_quality": 3, "armed": true,
            },
            "spell": {                      # книга заклинаний героя ({} — книги нет)
                "uid": 9, "spell_id": "sleep", "name": "Сон",
                "used": false, "in_hands": false,   # in_hands — книга взята в обе руки, можно колдовать
            },
            "reachable": [Vector2i, ...],   # достижимые клетки (только у героев, которые могут ходить в эту фазу; своя клетка — если сбит с ног и может встать)
            "can_act": true,                # фаза героев, герой сознателен, не завершил ход
        },
        "enemy:0": { "id": "enemy:0", "kind": "enemy", "team": "enemies", "peer_id": 0, "index": 0, "name": "Гоблин-вожак", "cell": Vector2i(0, -6), ... },
        ...
    },
    "log": [                            # последние 80 записей журнала боя
        { "seq": 3, "round": 1, "kind": "attack_hit", "text": "Хост: d20 [14] +3 = 17 > 13 (успех) — попадание, урон 7 (d10 [7] = 7).", "actor": "hero:1", "target": "enemy:0", "roll_ids": [2, 3] },
        ...
    ],
    "log_total": 12,                    # общее число записей журнала (seq монотонен)
    "rolls": [ ...копии записей KnaveDice за эту встречу (attack, damage, stunt, spell_save, morale, initiative)... ],
}
```

Виды записей `log[].kind`: `start`, `find`/`find_skip` (книги-находки), `initiative`, `move`, `second_move`, `attack_hit`, `attack_crit`, `attack_miss`, `stunt_success`, `stunt_fail`, `spell`, `spell_resist`, `wake`, `unconscious`, `death`, `morale`, `fled`, `skip` (сторона не может действовать), `timeout` (истёк таймер хода), `turn_end`, `outcome`. Тексты записей и бросков — на русском, готовы к показу в UI (включая будущую панель арбитра).

Запись `rolls[]` — формат `KnaveDice` (см. `RULES_KNAVE.md` §12): `roll_id`, `kind`, `actor` (`peer:N` для героя, `enemy:i` для противника, `encounter` для инициативы), `label`, `mode` (`normal`/`advantage`/`disadvantage`), `sides`, `dice`, `kept`, `bonus`, `modifier`, `total`, `target`, `success`, `natural`, `is_natural_20`, `is_natural_1`, `seed`, `state_before`, `meta` (attacker/target/ability/attack_mode/weapon_item_id/target_armor_class/stunt/defend_ability/caster/spell_id/critical/damage_sides/enemy/reason/morale_rating/round).

### 11.4. Содержимое и данные

- `data/enemies/*.tres` (`EnemyData`): `goblin`, `goblin_archer`, `goblin_chief`. Поля: `id`, `display_name`, `description`, `hd`, `hp`, `armor_class`, `armor_quality`, `attack_bonus`, `damage_sides`, `attack_mode`, `range_cells`, `speed_cells`, `morale`, `is_leader`, `weapon_name`, `weapon_quality`, `tags`.
- `data/encounters/goblin_patrol.tres` (`EncounterData`): `id`, `display_name`, `description`, `enemies` (ссылки на `EnemyData`), `enemy_cells`, `trigger_cell`, `trigger_radius`, `find_spellbooks`, `one_shot`.
- `data/items/spellbook_{sleep,ward,haste}.tres`: `ItemData.Kind.SPELLBOOK` (7), `slots = 1`, `hands = 2`, `max_quality = 0`, `price_copper = 300`, `spell_id` (`sleep`/`ward`/`haste`). В `ItemData` также добавлены `range_cells` (праща 8, лук 16, арбалет 20; ближнее оружие 1) и `spell_id`.
- `ContentDB.reload_content()` теперь возвращает 81 запись: 77 предметов (`data/items`), 3 противника (`data/enemies`), 1 встреча (`data/encounters`). Доступ: `has_enemy`/`get_enemy`/`get_all_enemies`, `has_encounter`/`get_encounter`/`get_all_encounters`/`get_default_encounter`.
- Генераторы контента: `tools/generate_knave_items.py` (предметы и книги), `tools/generate_combat_content.py` (противники и встречи).
