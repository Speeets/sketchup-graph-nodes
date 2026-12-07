# Проверка GraphNodes

Тесты запускаются только в живой SketchUp: им нужны реальные `Sketchup::Model`,
`UI::HtmlDialog`, `Overlay`, Undo и Ruby 3.2.2.

## Полный прогон

Ruby Console:

```ruby
load 'D:/test/gn_nodes/gn_nodes.rb'
load 'D:/test/gn_nodes/tests/smoke_test.rb'
load 'D:/test/gn_nodes/tests/ui_test.rb'
load 'D:/test/gn_nodes/tests/report.rb'

GN::Native.reset! if GN::Native.available? # после пересборки DLL
GN::Report.run      # 35 smoke + 29 UI, затем запрос состояния CEF
GN::Report.finish   # вторым вызовом, когда CEF ответит
```

Отдельный быстрый результат:

```ruby
s = GN::SmokeTest.run
u = GN::UiTest.run
puts({ smoke: [s['pass'], s['checks']], ui: [u['pass'], u['checks']] }.to_json)
puts GN::UiTest.dom_verdict.to_json
```

JS до загрузки окна:

```powershell
node --check ui/app.js
node --check ui/mock_bridge.js
```

## Текущий эталон

- **35 smoke + 29 UI = 64/64 PASS**.
- CEF `dom_verdict`: граф отрисован, `js_errors: 0`.
- Native `10e_native_core` проверяет exported symbols, поэтому режим
  `fiddle-c++` больше не может быть молчаливым Ruby-fallback.

Отчёт: `docs/test_report.md` (генерируется `GN::Report`).

## Обязательная изоляция

- Проверки считают контейнеры **своего graph_id**, а не все графы модели.
- Пользовательские графы, вывод и `AttributeDictionary` не удаляются.
- Хранилище, изменяемое специальным тестом, сохраняется и восстанавливается
  в `ensure`; тестовые сущности получают уникальные имена/id.
- Модель не сохраняется на диск. Операции тестов закрываются commit/abort.

## Native C++

```powershell
powershell -ExecutionPolicy Bypass -File native/build.ps1
```

В живой сессии DLL сначала освобождается через Fiddle handle, затем после сборки
выполняется `GN::Native.reset!`. `10e` проверяет `fnv1a`, noise, mask и экспорты;
`10g/10h/10i` сверяют KD-tree, топосорт и подписи с Ruby-эталоном.

## Browser mock

`ui/graph_editor.html` можно открыть в браузере: `mock_bridge.js` меняет граф
в памяти страницы и подходит для визуальных UX-проверок. Это не доказательство
Ruby API, записи в модель или C++ — такие проверки обязательны в SketchUp.
`mock_types.js` генерируется `GN::DevTools.dump_snapshot` с `demo-scatter`.
