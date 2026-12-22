extends Node
## Глобальная шина событий жизненного цикла.
## Правило: держим здесь меньше 15 сигналов; фичевые события — в локальных сигналах/шинах.
## Node-ссылки через шину не передаём: только id, ключи ролей, примитивы и словари.


signal session_started(session_info: Dictionary)
signal session_ended()
signal local_role_changed(role_key: StringName)
signal encounter_started(encounter_id: int)
signal encounter_ended(encounter_id: int, outcome: StringName)
signal region_changed(region_id: StringName)
signal simulation_pause_changed(is_paused: bool)
