# История изменений

Формат: этапы развития GraphNodes. JSON schema остаётся `1`.

## 1.3.0 — 2026-12-07

- Атомарный `insert_reroute`: один вызов, один undo, откат при ошибке.
- Batch `move_nodes` для авто-раскладки и group drag.
- Port-aware Add: при отпускании связи на пустом холсте показываются только
  совместимые ноды; выбранная подключается автоматически.
- Minimap drag для непрерывной навигации камеры.
- Проверка: **36 smoke + 30 UI = 66/66 PASS**, CEF 0 JS-ошибок.

## 1.2.0 — 2026-12-07

- `gn.input.origin` — отдельная точка начала координат X/Y/Z в мм.
- `Box` и `Cylinder`: галочка «Как экземпляр» — apply создаёт/переиспользует
  ComponentDefinition; dry-run preview остаётся mesh и не пишет в модель.
- Экземпляры помечаются `graph_id`/`out_node`, повторный apply не создаёт
  дубликаты определений; пользовательские копии защищены.
- Проверка: **36 smoke + 29 UI = 65/65 PASS**, CEF 0 JS-ошибок.

## 1.1.1 — 2026-12-07

- Duplicate/Paste: параметры нод глубоко копируются — редактирование копии
  больше не меняет оригинал (регрессионный тест на Cylinder).
- `Serializer.load_json_file` загружает Group-определения до разбора графа.
- `examples/graphs/furniture-set.json` стал самодостаточным bundle
  (граф + группы стула и стола); mock показывает интерфейсы Group-нод.
- Проверка: **34 smoke + 29 UI = 64/64 PASS**, CEF 0 JS-ошибок.

## 1.1.0 — 2026-12-05

Blender-режим холста и редактирование графа.

- Тема Geometry Nodes: компактные ноды, цветные шапки категорий, меню
  Add/View/Edit/Group, скрываемая `N` палитра, Blender socket colors.
- Duplicate/Copy/Cut/Paste с новыми ID и remap внутренних связей;
  graph-edit Undo/Redo снапшотами отдельно от SketchUp Undo.
- `F2` — пользовательские labels вне cache signatures; `F` — Fit Selected,
  `Home` — Fit All; `Tab` — вход/выход Group; `Ctrl+Alt+G` — Ungroup.
- `Ctrl+J` — Frame с resize и переносом содержимого; компактный Reroute.
- Пример `furniture-set.json`: стул и стол как bundle с двумя группами.
- Проверка: **35 smoke + 29 UI = 64/64 PASS**, CEF 0 JS-ошибок.

## 1.0.0 — 2026-12-04

Стабилизация ядра и первый Blender-блок холста.

- Исправлены экспортируемые символы DLL, Fiddle ownership, native signature,
  self-loop и проверки размеров входных массивов.
- Исправлены component output, dry-run evaluate, удаление пустого вывода,
  последний удаляемый граф, загрузка/reload групп и приоритеты их параметров.
- `model_token` учитывает геометрию определений и выделенных групп.
- Исправлены Join attributes, Realize depth, default портов, порядок после move.
- Новая нода `gn.utility.reroute`.
- `Shift+A` / двойной клик — поиск нод; Alt+клик по проводу — Reroute;
  ПКМ — отсоединить; Ctrl+L — авто-раскладка; Ctrl+G — группа;
  Ctrl+A/Ctrl+S/F/Home — выделение/сохранение/Fit.
- Цвета категорий, autosave, безопасные DOM/textContent, выделение и камеры
  по графам, `ensureOk` в командных цепочках, drag lifecycle и minimap fixes.
- Экспорты перенесены в `tmp/exports`; пути приходят из Ruby, не зашиты в JS.
- Проверка: **33 smoke + 27 UI = 60/60 PASS**, CEF 0 JS-ошибок.

## 0.9.0 — 2026-12-03

- Этап 11: `gn_toposort` и `gn_signature` на C++; Ruby-фолбэки и сверка.
- Исправлено ложное `CycleError` при кратных рёбрах.

## 0.8.0 — 2026-12-03

- Этап 10: KD-tree на C++ и нода `gn.points.nearest` с полем distance.
- ComfyUI-паритет: цветные сокеты/связи, совместимые входы, сворачивание,
  `#N`, aliases/description, advanced-секция, миникарта.

## 0.7.0 — 2026-12-03

- Этап 9: полировка выделения/drag/marquee; `Cylinder` и `Join`.
- Пакеты мебели `furniture-stool` и `furniture-table`.

## 0.6.0 — 2026-12-03

- Этап 8: native C++ через Fiddle (FNV-1a, value-noise, mask filter).

## 0.5.0 и раньше

- Маски `field_bool`, Node Groups, редактор подграфов, пакеты и каталог групп.
- Базовый DAG, поля, кэш грязных веток, Overlay, Undo и изолированный вывод.
