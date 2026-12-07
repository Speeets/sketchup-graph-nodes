# GraphNodes — правила для AI-агентов и разработчиков

Проект: нодовый генератор геометрии для SketchUp 2026. Ruby 3.2.2, vanilla JS,
C++ через stdlib `Fiddle`. Публичный репозиторий, Apache-2.0.

## Рабочий цикл

1. Изменяй код в `src/`, `ui/`, `native/`; `gn_nodes.rb` содержит явный список
   загружаемых Ruby-файлов — новый файл добавляй туда же коммитом.
2. Для JS выполни `node --check ui/app.js` и `node --check ui/mock_bridge.js`.
3. Проверяй Ruby/C++ только в живой SketchUp через MCP `eval_ruby`:
   `35 smoke + 29 UI` и `GN::UiTest.dom_verdict`. См. `docs/TESTING.md`.
4. После изменения registry нод перегенерируй `GN::DevTools.dump_snapshot` и
   `GN::DevTools.dump_types`; мок должен содержать канонический `demo-scatter`.
5. После C++ собери `native/build.ps1`. В живой сессии сначала закрой DLL,
   затем `GN::Native.reset!`. Обязательны exported symbols `GN_API`.

## Жёсткие ограничения SketchUp

- Модель меняется только в главном потоке и через `start_operation`; при ошибке —
  `abort_operation`. `Evaluator.evaluate`/preview — только `dry: true`.
- Не трогай геометрию и графы пользователя. Тестовые контейнеры имеют уникальные
  graph_id и удаляются; хранилище пользователя сохраняется/восстанавливается.
- Внутренние единицы — дюймы, внешние параметры/отчёты — мм; конверсия на границах.
- Не повторяй `alias_method :start_operation` поверх существующего wrapper.
  Для статуса используй `GN.set_status` (не удалённый `View#status_text=`).
- Не делай повторный `Fiddle::Handle#close` без rescue. Буферы — через
  `with_native_buffer` (`RUBY_FREE`), не голый `Pointer.malloc`.

## Стиль и данные

- Ruby и JS: два пробела, UTF-8, без внешних JS-библиотек и гемов.
- JSON schema = 1. Не меняй её версию вместе с версией расширения.
- Граф пользователя может содержать произвольные ID: в JS используй `textContent`
  и сравнение `dataset`, не HTML и не интерполяцию ID в CSS selectors.
- Ошибка команды `ok:false` останавливает цепочку через `ensureOk`.
- Генерация и экспорты — в `tmp/` (игнорируется). Примеры и пакеты в `examples/`
  являются исходниками и не удаляются как временные файлы.

Подробный план: `docs/IMPROVEMENT_PLAN.md`. История: `CHANGELOG.md`.
