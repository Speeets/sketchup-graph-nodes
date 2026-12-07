# Отчёт тестов GraphNodes

- Дата: 2026-12-07 20:25
- GraphNodes 1.3.0 / JSON schema 1
- SketchUp 26.2.243 / Ruby 3.2.2
- Модель: (без имени)
- Типов нод: registry 32 / палитра 29
- Команд интерфейса: 38
- Итог Ruby-проверок: ALL PASS (66/66)

## Смоук-тест ядра (GN::SmokeTest)

Итог: ALL PASS (36/36)

| Проверка | Результат | Детали |
| --- | --- | --- |
| 01_загрузка_и_типы | PASS | {"node_types":32} |
| 02_юниты_box_1000mm | PASS | {"bbox_mm":[1000.0,500.0,250.0]} |
| 03_поля_детерминированы | PASS | {"random":[0.8633,0.9153,0.8027],"mapped_0_5":1.0} |
| 04_json_roundtrip_файл | PASS | {"nodes":7,"links":6,"path":"C:\\Users\\user\\AppData\\Local\\Temp/gn_roundtrip.json"} |
| 05_хранение_в_модели | PASS | {"dict":"gn_nodes","key":"graphs_v1","bytes":2550,"graphs":2} |
| 06_пересборка_и_количество | PASS | {"instances":15,"status":"«GraphNodes · Демо массив»: экземпляров 15, точек 0, граней 0, габарит 0.0×0.0×0.0 → 1130.1×570.7×65.7 мм"} |
| 07_изоляция_липкой_геометрии | PASS | {"added_root_entities":0,"isolated_inside":15,"first_creation_growth":1,"user_geometry_untouched":true} |
| 08_идемпотентность_пересборки | PASS | {"containers":1,"instances":15} |
| 09_детерминизм_трансформаций | PASS | {"compared":15} |
| 10_кэш_однократного_выполнения | PASS | {"nodes_evaluated":7} |
| 10b_персистентный_кэш_грязных_веток | PASS | {"first_misses":7,"second_hits":1,"dirty_branch":["grid","inst","out"]} |
| 10c_маска_и_selection | PASS | {"kept_points":5,"masked_instances":3} |
| 10d_группы_подграф | PASS | {"points":6,"after_edit":15,"revision":null} |
| 10e_native_core | PASS | {"available":true,"dll":true,"noise_delta":0.0,"kept":46,"mode":"fiddle-c++"} |
| 10g_native_kdtree | PASS | {"queries":16,"points":64,"mode":"fiddle-c++"} |
| 10h_native_toposort | PASS | {"edges":4,"mode":"fiddle-c++"} |
| 10i_native_signature | PASS | {"nodes":4,"mode":"fiddle-c++"} |
| 10j_utility_reroute | PASS | {"number":2.5,"points":4,"field":"GN::Field"} |
| 10k_self_loop | PASS | {"error":"CycleError","message":"в графе есть цикл: tr → tr"} |
| 10l_output_lifecycle | PASS | {"dry_run_clean":true,"empty_removed":true,"component_instances":4} |
| 10m_join_attributes | PASS | {"attribute_values":[0.0,1.0,null,null,null]} |
| 10n_model_fingerprint | PASS | {"changed":true} |
| 10o_realize_depth | PASS | {"shallow_faces":0,"deep_faces":1,"z_mm":10.0} |
| 10p_group_interface_default | PASS | {"default":7,"customized":9,"external":4} |
| 10q_frame_node | PASS | {"outputs":{},"label":"Блок стены"} |
| 10r_furniture_bundle | PASS | {"stool_mm":[320.0,320.0,480.0],"table_mm":[2800.0,700.0,760.0],"nodes":6} |
| 10s_instance_origin | PASS | {"origin_mm":[10,20,30],"instance_faces":6,"cylinder_faces":18,"reused_definition":true} |
| 10f_примитивы_мебели | PASS | {"cyl_points":26,"join_faces":20,"bbox_mm":[[0.0,-25.0,0.0],[300.0,300.0,470.0]],"mixed_rejected":true} |
| 11_цикл_в_графе | PASS | {"message":"в графе есть цикл: tr_a → tr_b → tr_a"} |
| 12_несовместимый_порт | PASS | {"rejected":"несовместимые типы портов: val.float (float) → inst.points (geometry)"} |
| 13_ошибка_компонента | PASS | {"error":"нода comp: компонент «ЕТОГО_КОМПОНЕНТА_НЕТ» не найден в модели (доступны: GN_TEST_BRICK, GN component #t-output-comp-out"} |
| 14_undo_откатывает_всё | PASS | {"container_before":89295,"container_after_rebuild":89867,"restored_by_undo":89295} |
| 15_overlay_предпросмотр | PASS | {"shown":18,"enabled":true,"overlays_total":4} |
| 16_нагрузка_1000_экземпляров | PASS | {"instances":1000,"seconds":0.137,"cleaned":1} |
| 17_финальное_демо_в_модели | PASS | {"instances":18,"containers":["GraphNodes · Демо массив"]} |
| 18_очистка_предпросмотра | PASS | {"registered":false,"visible":false} |

## Тесты редактора (GN::UiTest)

Итог: ALL PASS (30/30)

| Проверка | Результат | Детали |
| --- | --- | --- |
| 01_реестр_команд | PASS | {"commands":38,"unknown_rejected":true} |
| 02_дескрипторы_палитры | PASS | {"types":29,"categories":7} |
| 03_чтение_модели_и_статус | PASS | {"graphs":2,"state_keys":["graphs","managed","model","preview","root_entities","selection","su"]} |
| 04_новый_граф | PASS | {"nodes":2,"links":1,"graphs":3} |
| 05_параметры_связи_и_типы | PASS | {"grid":[3,2],"port_error":"несовместимые типы портов: out.status (status) → grid.dx (le"} |
| 06_применение_из_ui | PASS | {"points":6,"bbox_mm":[500.0,250.0],"text":"Граф «Тест UI (переименован)»: нод выполнено 2 · кэш: 0 попаданий / 2 "} |
| 07_идемпотентность_apply | PASS | {"containers":1,"points":6} |
| 08_ошибка_ноды_откат | PASS | {"error":"Ошибка: UnknownComponentError","containers_left":0} |
| 09_связь_заменяет_связь | PASS | {"links_per_input":1,"faces_after_box":6,"problems_after_unlink":1} |
| 10_копия_графа | PASS | {"copy_id":"gn-ui-test-copy","graphs_after":3} |
| 11_экспорт_импорт_файла | PASS | {"bytes":772,"nodes":2,"identical":true} |
| 12_хранение_в_модели | PASS | {"bytes":2982,"graphs":3} |
| 13_предпросмотр_без_записи | PASS | {"shown":6,"root_delta":0} |
| 13b_кэш_предпросмотра | PASS | {"hits":1,"evaluated":1} |
| 13c_диапазоны_слайдеров | PASS | {"slider_ports":21} |
| 13d_тихий_set_param | PASS | {"quiet_payload":["ok"]} |
| 13e_создание_группы | PASS | {"group":"group","inputs":0,"outputs":1,"faces":6} |
| 13f_редактирование_группы | PASS | {"inner_nodes":3,"rename":"Группа (правка)","label":"Габарит","width_mm":200.0,"guards":5} |
| 13g_пакет_группы | PASS | {"path_written":true,"new_id":"group-1","faces":6} |
| 13h_каталог_групп | PASS | {"dir":"packages","entry":"example-grid","inputs":3,"duplicate":"example-grid-1"} |
| 13i_пакет_мебели | PASS | {"stool_id":"furniture-stool-1","faces":32,"bbox_mm":[320.0,320.0,480.0],"bbox_tall_mm":[320.0,320.0,520.0]} |
| 14_один_шаг_undo_на_apply | PASS | {"undone_containers":1,"rebuilt":1} |
| 15_окно_редактора | PASS | {"visible":true,"assets":5,"bridge_commands":50,"js_errors":0} |
| 16_изолированность_модели | PASS | {"root_delta":1,"inside_container":6,"user_geometry_untouched":true} |
| 16b_цикл_не_сохраняется | PASS | {"rejected":"CycleError","links_unchanged":true} |
| 16c_clipboard_history_labels | PASS | {"duplicate":"grid-1","paste_position":[400,500],"label":"Моя нода","params_isolated":true} |
| 16d_ungroup | PASS | {"expanded_nodes":4,"width_mm":200.0} |
| 16e_reroute_batch | PASS | {"reroute":"reroute","batch_positions":[[-400.0,100.0],[40.0,100.0]]} |
| 17_уборка_за_собой | PASS | {"root_after":2,"root_before":2,"graphs_left":2,"groups_left":2} |
| 18_удаление_последнего_графа | PASS | {"empty_after_remove":true,"empty_after_reload":true} |

## Состояние CEF-холста (реальное окно SketchUp)
Вердикт: PASS — страница в окне SketchUp реально отрисовала граф.

| Показатель | Значение |
| --- | --- |
| Нодов на холсте | 9 |
| Портов | 51 |
| Связей нарисовано | 4 |
| Полей ввода параметров | 69 |
| Слайдеров диапазонов | 23 |
| Пунктов палитры | 32 |
| Активный граф | demo-scatter |
| Масштаб холста | 0.383 |
| Команд через мост | 50 |
| JS-ошибок | 0 |

## Как воспроизвести

```ruby
load 'D:/test/gn_nodes/gn_nodes.rb'
load 'D:/test/gn_nodes/tests/smoke_test.rb'
load 'D:/test/gn_nodes/tests/ui_test.rb'
load 'D:/test/gn_nodes/tests/report.rb'
GN::Report.run
GN::Report.finish   # вторым вызовом, когда холст ответит
```

## Замечания по методике

- тесты не сохраняют модель и не меняют геометрию пользователя
  (сверяется отпечаток корневых сущностей до и после);
- изоляция измеряется дельтой корня внутри одного синхронного вызова,
  поэтому параллельная работа пользователя в модели не влияет;
- проверка Undo сравнивает число контейнеров сразу после собственной
  пересборки, а не факт «что-то исчезло»;
- предпросмотр и `collect_geometry` считаются в режиме `dry: true` —
  ноды выхода не пишут в модель, иначе предпросмотр оставлял бы
  контейнер в модели;
- тесты редактора вызывают ровно те же команды Api, что и JS-холст,
  поэтому окно нужно только для проверки моста и отрисовки.

