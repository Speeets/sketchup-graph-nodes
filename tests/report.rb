# frozen_string_literal: true

# Прогон обоих наборов тестов с записью markdown-отчёта в docs/test_report.md.
#
#   load 'D:/test/gn_nodes/gn_nodes.rb'
#   load 'D:/test/gn_nodes/tests/smoke_test.rb'
#   load 'D:/test/gn_nodes/tests/ui_test.rb'
#   load 'D:/test/gn_nodes/tests/report.rb'
#   GN::Report.run      # шаг 1: тесты + открытие окна + запрос состояния холста
#   GN::Report.finish   # шаг 2: дописывает раздел про CEF, когда тот ответит
#
# Шаг 2 нужен потому, что страница HtmlDialog живёт в CEF и отвечает через
# action_callback только когда цикл событий SketchUp свободен.

require 'json'
require 'fileutils'

module GN
  module Report
    PATH = File.expand_path('../docs/test_report.md', __dir__)

    class << self
      def run(model: Sketchup.active_model)
        @suites = []
        @suites << ['Смоук-тест ядра (GN::SmokeTest)', GN::SmokeTest.run(model: model)] if defined?(GN::SmokeTest)
        @suites << ['Тесты редактора (GN::UiTest)', GN::UiTest.run(model: model)] if defined?(GN::UiTest)

        # Просим холст отчитаться: ответ придёт между вызовами.
        GN::UI::Dialog.probe('report') if defined?(GN::UI::Dialog)
        write
        summary
      end

      # Второй шаг: перечитывает отчёт холста и перезаписывает файл.
      def finish
        @suites ||= []
        write
        summary
      end

      def write
        FileUtils.mkdir_p(File.dirname(PATH))
        File.binwrite(PATH, render)
        PATH
      end

      def render
        parts = []
        parts << "# Отчёт тестов GraphNodes\n"
        parts << <<~MD
          - Дата: #{Time.now.strftime('%Y-%m-%d %H:%M')}
          - GraphNodes #{GN::VERSION} / JSON schema #{GN::SCHEMA}
          - SketchUp #{Sketchup.version} / Ruby #{RUBY_VERSION}
          - Модель: #{model_label}
          - Типов нод: registry #{GN.graph_types.length} / палитра #{GN::DevTools.visible_types.length}
          - Команд интерфейса: #{GN::UI::Api::COMMANDS.length}
          - Итог Ruby-проверок: #{overall_pass ? 'ALL PASS' : 'ЕСТЬ ПАДЕНИЯ'} (#{passed_total}/#{checks_total})
        MD

        @suites.each do |title, report|
          parts << "## #{title}\n"
          parts << "Итог: #{report['pass'] ? 'ALL PASS' : 'FAILED'} (#{count_pass(report)}/#{report['checks']})\n"
          parts << "| Проверка | Результат | Детали |"
          parts << '| --- | --- | --- |'
          report['results'].each do |row|
            detail = row['pass'] ? clean(safe_json(row['detail']))[0, 190] : clean(row['error'])[0, 190]
            parts << "| #{row['name']} | #{row['pass'] ? 'PASS' : 'FAIL'} | #{detail} |"
          end
          parts << ''
        end

        parts << dom_section
        parts << how_to_reproduce
        parts << notes
        parts.join("\n") + "\n"
      end

      private

      def dom_section
        verdict = defined?(GN::UiTest) ? GN::UiTest.dom_verdict : { 'pass' => false, 'error' => 'UiTest не загружен' }
        head = "## Состояние CEF-холста (реальное окно SketchUp)\n"
        unless verdict['pass']
          return head + "\nПока не подтверждено: #{clean(verdict['problems'].to_a.join('; ') || verdict['error'])}\n" \
                        'Вызовите `GN::UI::Dialog.probe` и затем `GN::Report.finish`.\n'
        end

        report = verdict['report']
        head + <<~MD
          Вердикт: PASS — страница в окне SketchUp реально отрисовала граф.

          | Показатель | Значение |
          | --- | --- |
          | Нодов на холсте | #{report['nodes']} |
          | Портов | #{report['ports']} |
          | Связей нарисовано | #{report['links']} |
          | Полей ввода параметров | #{report['editors']} |
          | Слайдеров диапазонов | #{report['sliders']} |
          | Пунктов палитры | #{report['palette']} |
          | Активный граф | #{report['active']} |
          | Масштаб холста | #{report['scale'].to_f.round(3)} |
          | Команд через мост | #{verdict['commands']} |
          | JS-ошибок | #{verdict['js_errors']} |
        MD
      end

      def how_to_reproduce
        <<~MD
          ## Как воспроизвести

          ```ruby
          load '#{File.expand_path('../gn_nodes.rb', __dir__)}'
          load '#{File.expand_path('smoke_test.rb', __dir__)}'
          load '#{File.expand_path('ui_test.rb', __dir__)}'
          load '#{File.expand_path('report.rb', __dir__)}'
          GN::Report.run
          GN::Report.finish   # вторым вызовом, когда холст ответит
          ```
        MD
      end

      def notes
        <<~MD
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
        MD
      end

      def summary
        {
          'written' => PATH,
          'pass'    => overall_pass,
          'checks'  => checks_total,
          'passed'  => passed_total,
          'failed'  => @suites.flat_map { |_title, report| Array(report['failed']) },
          'dom'     => (defined?(GN::UiTest) ? GN::UiTest.dom_verdict['pass'] : false)
        }
      end

      def overall_pass
        @suites.all? { |_title, report| report['pass'] }
      end

      def checks_total
        @suites.sum { |_title, report| report['checks'].to_i }
      end

      def passed_total
        @suites.sum { |_title, report| count_pass(report) }
      end

      def count_pass(report)
        Array(report['results']).count { |row| row['pass'] }
      end

      def model_label
        path = (Sketchup.active_model.path rescue '').to_s
        path.empty? ? '(без имени)' : File.basename(path)
      end

      def safe_json(value)
        JSON.generate(value)
      rescue StandardError
        value.to_s
      end

      def clean(text)
        text.to_s.tr("\r\n", '  ').gsub('|', '/')
      end
    end
  end
end
