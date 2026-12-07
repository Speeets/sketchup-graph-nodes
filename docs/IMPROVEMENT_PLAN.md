# План улучшения GraphNodes

Актуальная база: **1.3.0**, 32 зарегистрированных типа (29 в палитре),
37 команд Api, **66/66 PASS** и CEF без JS-ошибок. Документ отделяет уже
закрытые ошибки от следующих этапов, чтобы roadmap не превращался в список желаний.

## 1. Что исправлено в этом аудите

| Область | Закрытые проблемы |
| --- | --- |
| Native | `GN_API`/exports, `cap`, UTF-8, Fiddle `RUBY_FREE`, длины массивов, self-loop |
| Модель | component output и пользовательские копии, dry-run evaluate, empty output, открытые операции |
| Графы/группы | пустой store, двухфазный import/reload, default/override приоритеты, вложенные revision/model dependency |
| Вычисления | `Ctx#get['default']`, Join padding, Realize depth, NodeError message, move/order invalidation |
| Кэш модели | вершины/грани/экземпляры определений и содержимое выделенных групп в `model_token` |
| UI | снятое/чужое выделение, XSS через problems, failure chains, повторный вход в группу, graph activation, drag/blur |
| Blender workflow | тема Geometry Nodes, clipboard/Undo/Redo, labels, Ungroup, Frame, Fit Selected, N sidebar |
| Переносимость | нет зашитых `D:/test/...`, exports в `tmp/`, каталоги создаются, uninstall исправлен |
| Связи/навигация | атомарный `insert_reroute`, batch `move_nodes`, port-aware Add, minimap drag |
| Тесты | graph_id-изоляция, heavy id, исходный demo_graph, exported symbols, snapshot sync, 60/60 |

Остаточный риск: тайминг событий CEF и стоимость fingerprint на очень больших
моделях. Mock остаётся визуальным стендом, не доказательством Ruby API.

## 2. Blender-паритет: текущее состояние

| Возможность | Сейчас | Следующий шаг |
| --- | --- | --- |
| Добавление нод | Палитра + Shift+A/double-click, aliases, клавиатура | relevance/recents, поиск по совместимым портам |
| Связи | typed colors, drag, ПКМ unlink, Alt+Reroute | атомарный `insert_reroute`, typed compact point, reconnect |
| Группы | Ctrl+G, drill-in, breadcrumb, packages | Tab enter/exit и Ungroup реализованы; осталось имя при создании |
| Раскладка | Ctrl+L, Fit All, marquee, minimap | Fit Selected реализован; остались minimap drag, partial rendering |
| Правки | params/sliders/live preview/autosave | Duplicate/Copy/Paste и graph-edit Undo/Redo реализованы; осталось Mute |
| Организация | collapse, advanced, categories, badges | Frame и labels реализованы; остались comments/custom colors |

## 3. Приоритетные этапы

### Этап A — поведенческие тесты и производительность UI (v1.1)

1. Browser/CEF tests: Ctrl-deselect, A→B с общими ID, Group→parent→Group,
   XSS-ID, failure chain, Alt+Reroute, compatibility matrix, Fit/resize.
2. Атомарная Ruby-команда `insert_reroute` вместо трёх JS-вызовов; batch
   `move_nodes` вместо N запросов при group drag/autolayout — **выполнено**.
3. rAF и частичное обновление node transforms/link paths вместо полного DOM
   на каждый mousemove. Цель: 100 нод без заметного подвисания CEF.

**Критерий готовности:** сценарии воспроизводимы тестами, 100 нод/300 связей
рисуются без JS-ошибок, полный Ruby-набор остаётся PASS.

### Этап B — редактирование как в Blender (v1.2)

1. Duplicate/Copy/Paste: JSON-clipboard, новые ID и remap связей, вставка
   в cursor-world position.
2. Graph-edit Undo/Redo снапшотами Api отдельно от SketchUp geometry Undo.
3. Group naming, Tab enter/exit, Ungroup; компактный typed Reroute.
4. Port-aware search при отпускании draft-связи с автоподключением — **выполнено**.

**Критерий:** clipboard не создаёт коллизий ID/циклов; Undo не меняет геометрию
пользователя; группа и Reroute сохраняют типы и cache signatures.

### Этап C — большие графы (v1.3)

1. Frame-ноды (Ctrl+J), labels/comments/custom colors, Frame Selected (F).
2. Dynamic multi-input `Join Geometry` с ordered slots и миграцией старого `a/b`.
3. Minimap drag + resize — **выполнено**; сохранение UI/camera/collapsed в JSON per graph.

**Критерий:** старые JSON читаются без миграции вручную, multi-input не смешивает
домены без явного правила, UI-метаданные не меняют вычислительные signatures.

### Этап D — движок и выпуск

1. Batch-вычисления геометрии/полей в native и профилирование больших доменов.
2. Ревизии модели через observers вместо полного fingerprint при каждом Run.
3. Schema v2 с миграциями, UI для повреждённых записей и восстановления backup.
4. Проверка чистой установки через `install.rb`, release ZIP без DLL/артефактов.

**Критерий:** новая установка открывает примеры без абсолютных путей, fallback
без DLL проходит все проверки, миграции имеют round-trip тесты.

## 4. Что осознанно не делаем сейчас

- Внешние JS-фреймворки/LiteGraph: текущий offline-холст проще поддерживать в CEF.
- Несколько связей на каждый вход без явного `multi`: это ломает однозначность.
- Общий component-editing через произвольные пользовательские определения:
  GraphNodes перезаписывает только доказуемо свои определения.
