# GraphNodes — узловой граф генерации геометрии для SketchUp 2026

Аналог Blender Geometry Nodes / Grasshopper поверх Ruby API SketchUp:
граф-даг хранится внутри `.skp`, пересобирается одной операцией (Ctrl+Z),
результат всегда изолирован в отдельном контейнере.

Рабочий разрез: `Component → Grid Points → Random → Map Range →
Instance on Points → Group Output` + окно редактора графа (`UI::HtmlDialog`,
свой холст нодов без внешних библиотек). **32 типа нод** (29 в палитре),
37 команд интерфейса, **66 автотестов**, 1000 экземпляров за ~0,09 с.
Горячие петли (хэш, шум, маски, KD-tree, топосорт и подписи кэша) — на C++
через `Fiddle`, с чистым Ruby-фолбэком без DLL.
Готовые пакеты мебели (`examples/packages`): табурет, стол, сетка.

---

## 1. Быстрый старт

```ruby
# Ruby Console SketchUp
load 'D:/test/gn_nodes/gn_nodes.rb'          # загрузить расширение
load 'D:/test/gn_nodes/install.rb'           # поставить бутстрап в Plugins (нужен перезапуск)
GN::UI::Dialog.show                          # окно редактора графа
GN::Evaluator.rebuild_all                    # пересобрать графы текущей модели

load 'D:/test/gn_nodes/tests/smoke_test.rb'  # тесты
load 'D:/test/gn_nodes/tests/ui_test.rb'
puts JSON.pretty_generate(GN::SmokeTest.run)
puts JSON.pretty_generate(GN::UiTest.run)
```

Меню: `Plugins ▸ GraphNodes`

| Пункт | Что делает |
| --- | --- |
| Открыть / Закрыть редактор графа | окно `UI::HtmlDialog` с холстом нодов, палитрой и параметрами |
| Пересобрать графы модели | выполняет все графы из `AttributeDictionary`, одна операция Undo |
| Создать демо-граф | собирает вертикальный срез на текущем выделенном компоненте |
| Предпросмотр точек (Overlay) | показывает результат через `Sketchup::Overlay`, без записи в модель |
| Показать графы (JSON) / Экспорт / Импорт | JSON-обмен между моделями и репозиторием |
| Удалить вывод графов из модели | сносит только контейнеры графа; графы остаются |

Загрузка намеренно идёт через `load`, а не `require`: правка `src/*` видна
сразу, без перезапуска SketchUp.

C++ ядро опционально: `powershell -ExecutionPolicy Bypass -File native/build.ps1`
собирает `native/gn_core.dll` (Visual Studio Build Tools), `GN::Native`
подхватывает её автоматически. Без DLL всё работает на чистом Ruby.

---

## 2. Архитектура: три уровня

```
gn_nodes.rb            точка входа, меню, список частей
src/core.rb            единицы (мм ↔ дюймы), ошибки, детерминированный RNG, шум, главный поток
src/field.rb           GN::Field — отложенное значение на элемент
src/geometry.rb        GN::Geometry — точки / рёбра / грани / экземпляры + атрибуты
src/node.rb            GN::Node — базовый класс, реестр типов, описание портов
src/graph.rb           GN::Graph (DAG, топосорт, цикл, валидация) + GN::Run + GN::Ctx + GN::EvalCache
src/serializer.rb      JSON в AttributeDictionary модели + файлы .json (графы и группы)
src/group.rb           GN::NodeGroup + GN::GroupLibrary + сборка группы из выделенных нод
src/builder.rb         запись в модель: изолированный Group, чтение чужой геометрии
src/evaluator.rb       исполнение: start_operation / commit / abort, отчёты
src/preview.rb         Sketchup::Overlay для живого предпросмотра
src/native.rb          Fiddle-мост к C++: fnv1a, noise, mask, KD-tree, топосорт, подписи
src/devtools.rb        снапшоты для разработки + самопроверка Api без окна
src/ui/api.rb          30 команд редактора (едины для окна, консоли и тестов)
src/ui/dialog.rb       UI::HtmlDialog, мост JS ↔ Ruby, журнал команд и JS-ошибок
src/nodes/*.rb         ноды: вход (Box, Cylinder), точки, математика, геометрия
                       (Transform, Join, Delete, Realize), маски, экземпляры, выход, группы
native/gn_core.cpp     C++ ядро: extern "C", те же константы, что в Ruby-эталоны
native/build.ps1       сборка gn_core.dll (MSVC x64) через Visual Studio BuildTools
ui/graph_editor.html   разметка окна
ui/app.js              холст: связи/Reroute, Shift+A, раскладка, палитра, marquee,
                       группы, камеры по графам, слайдеры с предпросмотром, autosave
ui/styles.css          тёмная тема
ui/mock_types.js       снимок типов нод + графа для работы вне SketchUp
ui/mock_bridge.js      in-memory версия Api: интерфейс открывается в браузере
tests/smoke_test.rb    36 проверок ядра внутри живой модели
tests/ui_test.rb       30 проверок слоя редактора
tests/report.rb        совместный markdown-отчёт обоих наборов
examples/              готовые графы (.json)
```

| Уровень | Реализация сейчас | Куда растёт |
| --- | --- | --- |
| Граф и UI | DAG + JSON в модели + окно `UI::HtmlDialog` со своим холстом (30 команд Api) | clipboard/Undo, Frame-ноды, частичный rendering |
| Ядро вычислений | Ruby + C++ через `Fiddle`: хэш, шум, маски, KD-tree, топосорт и подписи; 1000 экземпляров ≈ 0,09 с | batch-поля и ревизии модели через observers |
| Интеграция | Ruby API + `start_operation` + `Overlay` + `dry_run` оценки | Live C API для чтения, экспорт параметров в диалог |

---

## 3. Четыре подводных камня SketchUp и как они закрыты

**1. Единицы (внутри — дюймы).** Все параметры нод в JSON — в миллиметрах,
типы портов `:length_mm` / `:vector_mm` конвертируют на границе, ядро живёт
в дюймах, отчёты печатают мм. Проверка `02_юниты_box_1000mm`: бокс
1000×500×250 мм даёт габарит ровно `1000.0×500.0×250.0` мм, 6 граней.
`GN::Units.num` дополнительно понимает `"120mm"`, `"12cm"`, объекты `Length` и просто числа.

**2. «Липкая» геометрия.** Вывод нода всегда создаёт **новый** `Group`
(или `ComponentInstance`) в корне модели; внутрь пишутся только грани/рёбра/
вершины/экземпляры этого контейнера. В корень попадает ровно один объект.
Проверки `07_изоляция_липкой_геометрии`: дельта корня +1 при первом создании
и 0 при повторной пересборке (контейнер заменяется), а отпечаток геометрии
пользователя (класс, число вложенных сущностей, габарит) не меняется.
Объединение с окружением — отдельная явная операция, не побочный эффект.

**3. Главный поток.** `GN::MAIN_THREAD` фиксируется при загрузке;
`GN::Evaluator.rebuild_graphs` вне главного потока не трогает модель, а
откладывает работу через `UI.start_timer(0, false)`. `Model#entities` в 2026
возвращает корень даже при открытом контексте правки — запись детерминирована.

**4. Поля вместо проводов.** `GN::Field` — отложенное значение, которое
потребитель спрашивает по разу на элемент, передавая
`{ index:, count:, position:, attributes: }`. `Random Value`, `Noise`,
`Index`, `Position`, `Map Range` возвращают поле, а не массив на 10 000
элементов. Проверка `03_поля_детерминированы`: значения различаются по
индексам, стабильны между прогонами (seed + FNV-1a, без глобального `srand`),
`Map Range(0.5) → 1.0` точно.

---

## 4. Ноды

| Тип | Назначение |
| --- | --- |
| `gn.input.selection` | выделение / компонент из модели → геометрия |
| `gn.input.component` | компонент по имени → порт `:component` |
| `gn.input.box` | параметрический параллелепипед (мм); галочка «Как экземпляр» |
| `gn.input.value` | константа: число / вектор |
| `gn.input.origin` | отдельная точка начала координат X/Y/Z в мм для `origin` примитивов |
| `gn.points.line` | Mesh Line: точки + рёбра |
| `gn.points.grid` | сетка точек в плане, атрибуты `index/row/col/uv`, поле высоты |
| `gn.points.scatter` | случайные точки в прямоугольнике |
| `gn.points.nearest` | Nearest Point: ближайшая точка источника для каждой точки запроса (KD-tree на C++), поле `distance` |
| `gn.utility.reroute` | пропускает значение без изменений: маршрутизация длинных связей, вставка Alt+кликом по проводу |
| `gn.utility.frame` | визуальная рамка с resize и переносом содержимого; вычислений не выполняет |
| `gn.primitives.cylinder` | цилиндр n сегментов с крышками (мм); галочка «Как экземпляр» |
| `gn.geometry.join` | Join: склейка двух геометрий в один домен |
| `gn.math.math` | 20 операций, скаляр/вектор |
| `gn.math.combine_xyz`, `gn.math.split_xyz` | вектор ↔ компоненты |
| `gn.math.map_range` | пересчёт диапазона для числа, вектора и поля |
| `gn.math.random` | Random Value: поле `float` и поле `vector` |
| `gn.math.noise` | value-noise 2D по UV или позиции |
| `gn.math.index`, `gn.math.position` | поля индекса и позиции |
| `gn.math.compare` | Compare: сравнение двух числовых полей → маска `field_bool` |
| `gn.math.boolean` | Boolean: and / or / not / xor над масками |
| `gn.geometry.transform` | Transform: перенос/поворот/масштаб как поля |
| `gn.geometry.delete` | Delete Geometry: удаляет элементы, где маска ложна |
| `gn.geometry.realize` | экземпляры → меш |
| `gn.instances.on_points` | Instance on Points: поля translation/rotation/scale + вход `selection` |
| `gn.group` | Group: ссылка на подграф из библиотеки группы, динамические порты |
| `gn.group.input`, `gn.group.output` | служебные ноды внутри подграфа (создаёт `create_group`) |
| `gn.output.group` | Group Output: единственная запись в модель |
| `gn.output.debug` | сводка в строку состояния, без записи |

Готовые графы (`examples/graphs/brick-wall.json`): стена 3000×60×1980 мм
из 825 кирпичей 120×60×60 (`Grid → Transform → Instance on Points → Output`).
Для него нужен компонент `Kirpich 120`; для `examples/scatter_grid.json` —
`GN_TEST_BRICK` (его создаёт демо/тесты). Пакеты Box/Cylinder самодостаточны.
`examples/graphs/furniture-set.json` — стул и стол из пакетов `furniture-stool`
и `furniture-table`, со смещением стула через `Combine XYZ → Transform`.

Схема JSON и правила типов портов: [GRAPH_SCHEMA.md](GRAPH_SCHEMA.md).

---

## 5. Редактор графа (`Plugins ▸ GraphNodes ▸ Открыть редактор графа`)

Окно `UI::HtmlDialog` с самописным холстом: палитра из реестра нод, связи
безье, перетаскивание, зум колесом, «вписать граф», поля параметров прямо на
портах. Внешних JS-библиотек нет — страница работает офлайн внутри CEF.

Мост: JS шлёт `sketchup.gn({id, cmd, args})` → Ruby отвечает
`GNBridge.reply({id, result})`. Все команды живут в `GN::UI::Api` и доступны
одинаково из окна, Ruby Console и тестов:

```ruby
GN::UI::Api.dispatch('node_types', {})                       # палитра
GN::UI::Api.dispatch('new_graph', { 'name' => 'Фасад' })     # граф с grid → out
GN::UI::Api.dispatch('set_param', { 'graph' => 'graph-2', 'node' => 'grid',
                                    'param' => 'count_x', 'value' => 7 })
GN::UI::Api.dispatch('apply',   { 'graph' => 'graph-2' })    # запись в модель
GN::UI::Api.dispatch('preview', { 'graph' => 'graph-2' })    # только Overlay
```

| Команда | Назначение |
| --- | --- |
| `node_types`, `graphs`, `graph`, `state`, `validate` | чтение: палитра, список графов, проблемы |
| `new_graph`, `duplicate_graph`, `remove_graph`, `rename_graph` | графы: создание (сразу `grid → out`), копия, удаление вместе с выводом |
| `add_node`, `remove_node`, `move_node`, `link`, `unlink`, `set_param` | правка графа; одна ссылка на вход, несовместимый тип → `PortError` |
| `apply`, `preview`, `hide_preview`, `clear_output` | исполнение и предпросмотр |
| `save`, `reload`, `export`, `import` | `AttributeDictionary` модели и файлы `.json`; мутации UI автосохраняются |
| `groups`, `create_group`, `remove_group`, `update_group` | библиотека и редактирование Node Groups |
| `export_group`, `import_group`, `group_catalog` | пакеты групп и каталог `examples/packages` |

Что проверено в реальном окне (не только в Api): страница рисует живой граф,
правка числа в CEF уходит в `set_param`, `Применить` перестраивает геометрию,
`Предпросмотр` включает оверлей, не меняя число объектов в модели, закрытие
окна снимает оверлей, JS-ошибок ноль. Точные DOM-метрики текущего прогона —
в `docs/test_report.md`.

Отладка окна: `GN::UI::Dialog.commands` — журнал пришедших команд,
`GN::UI::Dialog.client_errors` — ошибки JS из CEF, `GN::UI::Dialog.probe` +
`GN::UI::Dialog.dom_reports` — состояние холста (в CEF своей консоли нет).

Интерфейс можно открыть и в обычном браузере: скопируйте `ui/*` в любую папку
и откройте `graph_editor.html` — сработает `ui/mock_bridge.js` (in-memory
версия тех же команд, данные из `ui/mock_types.js`, его перегенерирует
`GN::DevTools.dump_snapshot`). Смена портов без SketchUp проверяется так.

### Холст в духе Blender и ComfyUI

Визуальные и UX-механизмы заимствованы у `Comfy-Org/ComfyUI`, реализованы
с нуля на Ruby + vanilla JS без LiteGraph:

| Механизм ComfyUI | Как закрыто в GraphNodes |
| --- | --- |
| Цветные сокеты и связи по типу | `TYPE_COLORS` в `app.js` + CSS по `data-ptype`: geometry 🟢, числа 🟠, векторы 🔵, маски 🔴, component 🟣, `any` ⚪; провод окрашен в тип выходного порта исходной ноды |
| Подсветка совместимых входов | зеркало `Graph#compatible?` (`jsCompatible`): при drag выхода все подходящие входы получают ring-кольцо (`int→float`, `bool↔field_bool`, `geometry→component`, `any` ко всему) |
| Сворачиваемая шапка `▾` | `.fold` в заголовке: скрытие рядов параметров, порты остаются видны (якорь связи — край шапки) |
| Бейдж `#N` | порядковый номер ноды в заголовке |
| `SEARCH_ALIASES` / `DESCRIPTION` | `register ..., aliases: ['кирпич', 'брус'], description: '...'` — синонимы ищутся в палитре, описание уходит в tooltip шапки и палитры |
| `advanced: true` секция «доп.» | `input ..., advanced: true` — редкие параметры (`max_count`, `max_depth`, `use_position`) скрыты, кнопка «доп.» в шапке раскрывает |
| Миникарта `NodesMap` | `#minimap` справа снизу: прямоугольники нод + рамка видимой области, клик центрирует камеру |

| Blender UX | Как пользоваться |
| --- | --- |
| Add Node | `Shift+A` или двойной клик; при отпускании связи — только совместимые ноды с автоподключением |
| Reroute | `Alt+клик` по проводу: атомарный `insert_reroute` с одним undo; `ПКМ` — отсоединить |
| Миникарта | клик или тяга по minimap — непрерывная навигация камеры |
| Выделение | клик, Ctrl/Shift+клик, Shift+рамка, `Ctrl+A` — все ноды текущего графа |
| Группа | `Ctrl+G` из выделенных нод; двойной клик или `Tab` — войти/выйти; `Ctrl+Alt+G` — Ungroup |
| Буфер и история | `Ctrl+D` — Duplicate, `Ctrl+C/X/V` — Copy/Cut/Paste, `Ctrl+Z`/`Ctrl+Y` — graph-edit Undo/Redo |
| Frame и labels | `Ctrl+J` — Frame вокруг выделенного, `F2` — пользовательское имя ноды |
| Раскладка | `Ctrl+L` или меню «Вид»: слои по потоку слева направо |
| Fit / Save / Sidebar | `F` — выделенное, `Home` — всё; `Ctrl+S` — сохранить; `N` — боковая палитра |
| Категории | цветная полоса в шапке по назначению ноды; камера и выделение хранятся по графам |

Крестик `✕` ноды обрабатывается на `mousedown` (не `click`): drag пересоздаёт
DOM между нажатием и отпусканием, и `click` на старый узел не доходит —
классическая ловушка перерисовываемых списков.

---

## 6. Тесты

```ruby
load 'D:/test/gn_nodes/gn_nodes.rb'
load 'D:/test/gn_nodes/tests/smoke_test.rb'
load 'D:/test/gn_nodes/tests/ui_test.rb'
load 'D:/test/gn_nodes/tests/report.rb'
GN::Report.run      # оба набора + запрос состояния холста
GN::Report.finish   # вторым вызовом: дописывает раздел про CEF
```

Ядро, `GN::SmokeTest` — **36 проверок** в живой модели: единицы, поля и seed,
JSON round-trip в файл, хранение в `AttributeDictionary`, пересборка и число
экземпляров, изоляция, идемпотентность, детерминизм трансформаций,
однократное выполнение нод (кэш), персистентный кэш грязных веток,
маски, Node Groups и приоритеты их параметров, native-ядро с проверкой
exported symbols (`fnv1a`, noise, mask, KD-tree, топосорт и подписи),
Reroute и self-loop, component/dry-run/empty output lifecycle, атрибуты Join,
`model_token`, Realize depth, Frame и пользовательские labels, Origin + instance output,
примитивы мебели, цикл, несовместимый порт,
ошибка компонента + откат, Undo, Overlay, нагрузка 1000 экземпляров.

Редактор, `GN::UiTest` — **30 проверок**: реестр команд, целостность дескрипторов
палитры, чтение графов и статуса, новый граф, параметры/связи/типы/позиции,
применение и габарит в мм, идемпотентность `apply`, откат при битом компоненте
(ни одного лишнего контейнера), замена ссылки на входе, ошибка обязательного
входа после `unlink`, копия и удаление графа, экспорт/импорт файла,
хранение в модели, предпросмотр без записи (+0 объектов в корне), кэш
повторного `preview`, диапазоны слайдеров, тихий `set_param`, создание
`Group` из выделенных нод и `apply` через неё, дрелл-ин в подграф,
`rename_graph`/`update_group` и габарит 200 мм через правку группы, пакет
группы (`export_group`/`import_group` с суффиксом id и `apply` через импорт),
каталог пакетов (`group_catalog`: карточки файлов, импорт, дубликат `-1`),
пакет мебели (`furniture-stool`: 30–35 граней после склейки, габарит 320×320×480 мм,
правка толщины сиденья через подграф), один шаг Undo на `apply`, открытие
окна и файлы интерфейса (маркеры UX + синхронизация `mock_types.js`), атомарный
отказ self-loop, удаление последнего графа, clipboard/Duplicate/Paste и Undo/Redo,
пользовательские labels, Ungroup, атомарный `insert_reroute`, batch `move_nodes`, изоляция геометрии пользователя,
уборка графов и групп за собой.

Текущий прогон (SketchUp 26.2.243, Ruby 3.2.2): **66/66 PASS**.
Точное время нагрузки и CEF-метрики: `docs/test_report.md`. Методика: `docs/TESTING.md`.

Самописные правила: тесты не сохраняют модель и не трогают геометрию
пользователя; проверка Undo сравнивает число контейнеров сразу после
собственной пересборки; тесты удаляют свои графы из модели в конце.

---

## 7. Roadmap и история

Завершены этапы 4–12: маски, Node Groups, редактор и пакеты групп, каталог,
native C++, полировка холста, мебель, KD-tree, топосорт/подписи и этап
стабилизации 1.0.0 с первым Blender-блоком.

Этап 12 (текущий): исправлены экспорты DLL и Fiddle ownership, self-loop,
component/dry-run/empty output, последний граф, загрузка групп, атрибуты Join,
Realize depth, кэш модели; добавлены Reroute, Shift+A, авто-раскладка,
цвета категорий, autosave, камеры по графам и безопасные командные цепочки.

Подробный план следующих версий: [docs/IMPROVEMENT_PLAN.md](docs/IMPROVEMENT_PLAN.md).
История этапов: [CHANGELOG.md](CHANGELOG.md).
Правила разработки: [CONTRIBUTING.md](CONTRIBUTING.md) и [AGENTS.md](AGENTS.md).

---

## 8. Лицензия

Apache License 2.0 — см. [LICENSE](LICENSE). © 2026 Speeets.
