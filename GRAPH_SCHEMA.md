# Схема графа GraphNodes (schema 1)

Граф — это сериализуемый DAG. Одна запись = один граф; в модели может быть
несколько графов. Хранение: `model.attribute_dictionary('gn_nodes')['graphs_v1']`
(JSON-массив таких объектов). Резервные копии и перенос между моделями — файлы
`.json` (`GN::Serializer.export_model` / `import_file`).

```json
{
  "schema": 1,
  "id": "demo-scatter",
  "name": "Демо: массив на сетке",
  "nodes": [
    { "id": "comp", "type": "gn.input.component",
      "position": [-520, -120],
      "params": { "name": "Кирпич 100x50x30" } },
    { "id": "grid", "type": "gn.points.grid",
      "position": [-520, 120],
      "params": { "count_x": 6, "count_y": 4, "dx": 260.0, "dy": 260.0,
                  "origin": [25045.0, 0.0, 0.0], "angle": 0.0 } },
    { "id": "rot",  "type": "gn.math.random",
      "params": { "min": -18.0, "max": 18.0, "seed": 7 } },
    { "id": "rnd",  "type": "gn.math.random",
      "params": { "min": 0.0, "max": 1.0, "seed": 11 } },
    { "id": "map",  "type": "gn.math.map_range",
      "params": { "from_min": 0.0, "from_max": 1.0, "to_min": 0.7, "to_max": 1.3 } },
    { "id": "inst", "type": "gn.instances.on_points", "params": { "order": "zyx" } },
    { "id": "out",  "type": "gn.output.group",
      "params": { "name": "GraphNodes · Демо массив", "mode": "group" } }
  ],
  "links": [
    { "from": { "node": "comp", "port": "component", "index": 0 },
      "to":   { "node": "inst", "port": "instance",  "index": 0 } },
    { "from": { "node": "grid", "port": "geometry",  "index": 0 },
      "to":   { "node": "inst", "port": "points",    "index": 0 } },
    { "from": { "node": "rot",  "port": "vector",    "index": 0 },
      "to":   { "node": "inst", "port": "rotation",  "index": 0 } },
    { "from": { "node": "rnd",  "port": "value",     "index": 0 },
      "to":   { "node": "map",  "port": "value",     "index": 0 } },
    { "from": { "node": "map",  "port": "field",     "index": 0 },
      "to":   { "node": "inst", "port": "scale",     "index": 0 } },
    { "from": { "node": "inst", "port": "geometry",  "index": 0 },
      "to":   { "node": "out",  "port": "geometry",  "index": 0 } }
  ]
}
```

## Правила

- `id` нод уникальны внутри графа; `position` — координаты в холсте. На
  детерминированный порядок обхода влияет только `(position.y, id)`, X не участвует.
- Один вход = одна ссылка: повторная ссылка на тот же вход заменяет прежнюю
  (как в Geometry Nodes). Цикл и самоссылка отклоняются до сохранения через Api.
- Если `:status`-нод нет, выполняются ноды без исходящих ссылок.
- `params` — только JSON-совместимые значения. Ключ `seed` (число) делает
  рандом и шум воспроизводимыми.
- Нода с выходом типа `:status` считается точкой вывода. Запись в модель делает
  только side-effect нода `gn.output.group`; `gn.output.debug` лишь сообщает статус.
- Цикл — ошибка `GN::CycleError` с читаемым путём `tr_a → tr_b → tr_a`.
  Проверка выполняется до любых изменений модели.
- Несовместимая ссылка — `GN::PortError` с указанием обоих портов;
  граф не сохраняется в невалидном виде.

## Типы портов

| Тип | Значение в Ruby | Единицы |
| --- | --- | --- |
| `:float`, `:int` | `Float` / `Integer` | — |
| `:bool` | `true` / `false` | — |
| `:string` | `String` | — |
| `:vector` | `[x, y, z]` | дюймы (внутренние) |
| `:vector_mm` | `[x, y, z]` | вход в мм, конверсия на границе |
| `:length_mm` | `Float` | вход в мм |
| `:geometry` | `GN::Geometry` | дюймы |
| `:component` | `Sketchup::ComponentDefinition` | — |
| `:field_float`, `:field_vector` | `GN::Field` | как у базового типа |
| `:field_bool` | `GN::Field` (`true`/`false` на элемент) — маска | — |
| `:status` | `String` (отчёт для UI) | — |
| `:any` | что угодно | — |

Совместимость (`Graph#compatible?` и JS `GN_COERCE`): одинаковый тип;
`:any` пропускает всё; `int ↔ float`; `float|int → field_float`;
`vector|vector_mm → field_vector`; `bool ↔ field_bool` (константа маски
оборачивается в `Field.constant`); `vector_mm → vector`;
`float → vector|vector_mm` (константа по всем осям);
`geometry → component` (берётся первый экземпляр);
legacy `points|mesh → geometry`. Специального `length_mm → float` нет.

## Модель данных геометрии

`GN::Geometry` — домены и атрибуты, всё в дюймах:

- `points` — `[[x, y, z], ...]`
- `edges` — `[[i, j], ...]`
- `faces` — `[[i, j, k, ...], ...]` (индексные циклы; совпадающие вершины
  SketchUp склеит сам при записи, наш допуск дедупликации 1e-7)
- `instances` — `{ definition, Geom::Transformation, name }`
- `attributes` — `{'uv' => [[u, v], ...], 'row' => [...], ...}`, выровнены по
  индексу домена
- `notes` — предупреждения, которые нода добавляет честно
  (например, «поворот применён только к экземплярам»)

Размер домена для полей: `points.length`, либо `instances.length`, если точек
нет. Поле получает `{ index:, count:, position:, attributes: }`.

## Что происходит при пересборке

1. `GN::Evaluator.rebuild_graphs` проверяет главный поток, иначе откладывает
   через `UI.start_timer(0, false)`.
2. `model.start_operation('GraphNodes: …', true)` — один шаг Undo на вызов
   (`rebuild_all` объединяет все графы в одну операцию).
3. Топосорт, вычисление нод с мемоизацией в пределах `GN::Run`.
4. `GN::Builder.write` удаляет предыдущий контейнер этой же пары
   `(graph_id, node_id)` и создаёт новый Group/ComponentInstance с
   атрибутами `gn_nodes:graph_id`, `gn_nodes:out_node`, `gn_nodes:written_at`.
5. Ошибка в любой ноде → `model.abort_operation`, частичный вывод в модели не
   остаётся; отчёт содержит класс ошибки и id ноды.

В 26.2 записи `AttributeDictionary` вне `start_operation` создают собственные
шаги Undo, поэтому `UiApi#apply` вызывает `persist` до пересборки: порядок
шагов «сохранение JSON → запись геометрии», и `Ctrl+Z` после `apply` снимает
именно контейнер, а не persist. Строка состояния пишется через
`GN.set_status` (`Sketchup.status_text=` — в 26.2 у `Sketchup::View` больше
нет `status_text=`).

## Dry-run: предпросмотр ничего не пишет

`GN::Run.new(..., dry: true)` (и `graph.run(dry: true)`) помечает вычисление
как черновик: `ctx.dry_run?` внутри ноды возвращает `true`, и `gn.output.group`
считает сводку, но не создаёт контейнер. Так работают `Preview.show_graph` и
`GN::Evaluator.collect_geometry`. Проверка `13_предпросмотр_без_записи`
считает число корневых объектов до и после: дельта обязана быть нулевой.

Хранилище графов в UI (`GN::UI::Api`) — рабочий список, загруженный из
`AttributeDictionary`; команды редактора автосохраняются с debounce, а `apply`
вызывает `persist` до пересборки. `new_graph`
создаёт граф сразу со связной парой `gn.points.grid → gn.output.group`,
`duplicate_graph` копирует граф под новым id, `remove_graph` удаляет граф и
его контейнеры одной операцией Undo.

## Reroute и приоритеты Group Input

`gn.utility.reroute` (`any → any`) возвращает вход без изменений и служит
точкой маршрутизации связи. В UI Alt+клик по проводу вставляет её в разрыв,
ПКМ по проводу снимает связь; тип вычисляется из исходного выхода.

Для Group Input приоритет значений: внешняя связь/param внешней Group-ноды →
ручной param целевой ноды внутри подграфа → default интерфейса. Поэтому прямая
правка `top.size_z` не теряется, а default порта применяется, когда ни внешнего,
ни внутреннего значения нет. Ревизия группы включает вложенные группы, а её
model/side-effect зависимости распространяются на внешнюю ноду.

## Frame, labels и clipboard

`gn.utility.frame` не имеет портов и не выполняет вычислений; `width`/`height`
в params задают рамку в координатах холста, перенос Frame перемещает ноды по
геометрическому пересечению. Пользовательский `label` хранится на ноде отдельно
от `params` и **не входит в подпись кэша**; JSON round-trip сохраняет его.

`duplicate_nodes`/`paste_nodes` создают новые ID и remap внутренних связей.
`move_nodes` перемещает набор нод одной командой. `insert_reroute` атомарно
вставляет Reroute в существующую связь и откатывается при ошибке.
`undo`/`redo` используют снапшоты Api, отдельные от SketchUp geometry Undo.
При отпускании связи на пустом холсте Add показывает только ноды с совместимым
входом и подключает выбранную автоматически.
`ungroup` разворачивает Group-ноду и восстанавливает внешние связи по интерфейсу.

## Node Groups

Определения групп лежат в том же `AttributeDictionary` под ключом
`groups_v1` — массив объектов `{id, name, inputs, outputs, graph}`. Внутренний
`graph` имеет id `group:<id>` и две служебные ноды: `gn.group.input`
(отдаёт словарь значений интерфейсных входов через `Run#overrides`) и
`gn.group.output` (собирает значения интерфейсных выходов).

Внешняя нода `gn.group` хранит только `params.group` — ссылку на определение;
её `input_defs`/`output_defs` динамические, их берёт `GroupLibrary`.
`cache_revision` ноды — FNV-1a от интерфейса и всего подграфа, поэтому любая
правка внутри группы меняет подпись и сбрасывает кэш в родительском графе.
`create_group` строит группу из выделенных нод (внешние связи становятся
портами `in_<node>_<port>` / `out_<node>_<port>`), `remove_group` удаляет
определение, только если его ни один граф не использует.

`find_graph` резолвит `group:<id>` во внутренний граф, поэтому `set_param`,
`link`, `move_node` и `validate` работают с подграфом из UI без отдельных
команд (дрелл-ин по двойному клику). `rename_graph` синхронизирует имя
определения, `update_group` правит имя и подписи портов — машинные имена
портов не меняются, связи остаются валидными. `apply`/`preview`/
`duplicate_graph`/`remove_graph`/`clear_output` на `group:<id>` отклоняются:
подграф выполняет и удаляет родительский граф.

Пакет группы — тот же бандл `{schema, groups:[...]}` в файле:
`export_group` пишет одно определение, `import_group` при конфликте id
подбирает суффикс `-1`, `-2...` и синхронизирует `graph.id`
(`group:<новый id>`). `apply` родителя через импортированную ноду даёт
тот же результат, кэш `group:<id>` изолирован по id.
`group_catalog` сканирует папку (`examples/packages` по умолчанию) и
возвращает карточки `{file, id, name, inputs, outputs, nodes, links,
valid}` без импорта; кривой JSON помечается `valid: false`, а не роняет
каталог. UI показывает карточки в палитре, клик импортирует пакет.

Готовые пакеты мебели в `examples/packages`: `furniture-stool` (сиденье +
4 ножки из `Box`, интерфейс: ширина/глубина/толщина сиденья, высота/сечение
ножек) и `furniture-table` (столешница + цилиндрические ножки). Все входы —
`length_mm`; `apply` пишет один контейнер с габаритом ровно по параметрам.

## Origin и instance-примитивы

`gn.input.origin` возвращает `vector_mm` в миллиметрах и подключается к
`origin` Box/Cylinder. `instance = true` у Box/Cylinder превращает apply в
один `ComponentInstance` с определением примитива; dry-run preview остаётся
mesh и не создаёт определений. Повторный apply переиспользует определение,
а экземпляры помечаются `graph_id`/`out_node`. Пользовательские копии
определений не перезаписываются — для них создаётся отдельная версия.

## Твердотельные примитивы и склейка

`gn.input.box` и `gn.primitives.cylinder` — замкнутые твердотельные домены
(грани с согласованным обходом); `gn.geometry.join` объединяет две
геометрии: точки конкатенируются, индексы граней/рёбер второй сдвигаются на
`points.length` первой, экземпляры склеиваются, атрибуты выравниваются по
общему индексу домена. Смешать домены точек и экземпляров в `Join` нельзя —
ошибка `NodeError` («используйте Realize»).

## Native-ядро (C++ + Fiddle)

`native/gn_core.cpp` — компактное `extern "C"` ядро без зависимостей от
SketchUp API: `gn_fnv1a`, `gn_value_noise` (одиночный и пакетный
`gn_value_noise_batch`), `gn_mask_filter`, `gn_kdtree_build` /
`gn_kdtree_nearest`, `gn_toposort`, `gn_signature`. Сборка — `native/build.ps1`
(MSVC x64 через Visual Studio Build Tools, без сторонних гемов); артефакты
`*.dll/*.lib/*.obj` в `.gitignore`.

`GN::Native` (stdlib `fiddle`) маршаллит строки и массивы `double`/`int8`
указателями и детерминированно повторяет Ruby-эталон из `src/core.rb`.
Публичные функции экспортируются `GN_API` (`__declspec(dllexport)`), буферы
освобождаются блоковым `Fiddle::Pointer.malloc(..., RUBY_FREE)`, входные
размеры проверяются до вызова C++. `cache_revision` групп, `NoiseField`,
`Delete Geometry`, KD-tree, топосорт и подписи вызывают native,
если `gn_core.dll` рядом; без неё `GN::Native.available? == false` и
работает чистый Ruby. Smoke-тест `10e_native_core` сверяет хэш (ASCII и
кириллица), шум (сетка с отрицательными значениями, допуск 1e-12) и
фильтр маски (keep/invert) — при отсутствии DLL проверка фиксирует
`mode: pure-ruby fallback`.

## KD-tree и `gn.points.nearest`

`gn_kdtree_build` + `gn_kdtree_nearest` в `gn_core.cpp` — неявный KD-tree
на перестановке индексов: сборка детерминирована (подотрезок сортируется
стабильно по `(координата, индекс)`, медиана `(lo+hi)/2` делит
`[lo, mid)` / `(mid, hi]`), обход поиска — near→far с отсечением по
`diff² <= best²`. При равенстве расстояний выигрывает меньший индекс —
то же правило в Ruby-фолбэке `kdtree_nearest_ruby`. Нода
`gn.points.nearest` (входы `points`/`query`, `max_distance` в `advanced`)
отдаёт домен ближайших точек с атрибутом `index` и полем `distance` (мм);
выходная геометрия повторяет размер домена запроса. Тест `10g_native_kdtree`
сверяет native, фолбэк и перебор `O(n·m)` на дублях и ties.

## Топосорт и подписи кэша в native

`Graph#order` строится `gn_toposort` (Кан со стабильной очередью по
`(position.y, id)`; петли и кратные рёбра `from,to` считаются один раз —
для графов, где один источник связан с двумя портами одной ноды, раньше
возникал ложный `CycleError`). `Run#signatures` считает все подписи
за один вызов `gn_signature`: префикс `graph|id|type|params[|model][|rev]`
собирается на Ruby (`value.inspect` — Ruby-семантика), рекурсивная
склейка `|порт<-подпись_источника.выход` с маркером `cycle:id` — в C++
через NUL-пулы строк и int32-смещения. Ключи `EvalCache` не изменились;
тесты `10h_native_toposort` / `10i_native_signature` сверяют native,
`toposort_ruby` / `signature_ruby` и точные ожидаемые строки.
