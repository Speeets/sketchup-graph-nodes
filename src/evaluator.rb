# frozen_string_literal: true

# Исполнение графа с поддержкой Undo и главным потоком.
#
# Правила:
#   * все вызовы модели — только в главном потоке (иначе аксессор/фоновая нить
#     может уронить SketchUp). Фоновое допустимо для чистых вычислений;
#   * каждая пересборка — одна операция: Ctrl+Z откатывает результат целиком;
#   * при ошибке операция прерывается, частичный вывод в модели не остаётся.

module GN
  module Evaluator
    class << self
      def rebuild_all(model: Sketchup.active_model, operation: 'GraphNodes: Пересборка графов')
        graphs = Serializer.load(model)
        return report_no_graphs if graphs.empty?

        rebuild_graphs(model, graphs, operation)
      end

      def rebuild(graph, model: Sketchup.active_model, cache: nil)
        rebuild_graphs(model, [graph], "GraphNodes: #{graph.name}", cache: cache)
      end

      # Основной вход. Возвращает Hash-отчёт, исключения не выпускаем наружу —
      # их ожидает UI (меню, HtmlDialog) и тесты.
      def rebuild_graphs(model, graphs, operation, cache: nil)
        unless GN.main_thread?
          GN.defer { rebuild_graphs(model, graphs, operation, cache: cache) }
          return { 'ok' => false, 'deferred' => true, 'message' => 'пересборка отложена в главный поток' }
        end

        model.start_operation(operation, true)
        reports = []
        begin
          graphs.each { |graph| reports << run_graph(model, graph, cache) }
          model.commit_operation
          { 'ok' => true, 'graphs' => reports }
        rescue StandardError => e
          begin
            model.abort_operation
          rescue StandardError
            nil
          end
          {
            'ok'      => false,
            'error'   => e.class.name.split('::').last,
            'message' => e.message,
            'node'    => e.is_a?(GN::NodeError) ? e.node.id : nil,
            'graphs'  => reports
          }
        end
      end

      # Выполняет граф и пишет все его ноды-выходы.
      def run_graph(model, graph, cache = nil)
        graph.validate!
        run  = Run.new(graph, model, cache || {})
        out  = []
        graph.output_nodes.each do |node|
          outputs = run.node_outputs(node)
          outputs.each do |port, value|
            next unless value.is_a?(String) || value.is_a?(Geometry)

            out << { 'node' => node.id, 'port' => port, 'value' => summarize(value) }
          end
        end
        {
          'graph'    => graph.id,
          'name'     => graph.name,
          'nodes'    => run.evaluated.length,
          'evaluated'=> run.evaluated,
          'cache'    => run.stats,
          'outputs'  => out
        }
      end

      # Только вычисление, без записи в модель (для предпросмотра и тестов логики).
      def evaluate(graph, model: Sketchup.active_model, cache: nil)
        run = Run.new(graph, model, cache || {}, dry: true)
        graph.output_nodes.map { |node| run.node_outputs(node) }
      end

      # Собирает первую непустую геометрию из результатов графа (для Overlay).
      def collect_geometry(graph, model: Sketchup.active_model, cache: nil)
        collect_geometry_with_stats(graph, model: model, cache: cache).first
      end

      # То же, но вместе со статистикой кэша: нужно предпросмотру, чтобы UI
      # видел, сколько нод реально пересчиталось.
      def collect_geometry_with_stats(graph, model: Sketchup.active_model, cache: nil)
        run = Run.new(graph, model, cache || {}, dry: true)
        graph.output_nodes.each { |node| run.node_outputs(node) }
        values = run.outputs_values.flat_map { |outputs| outputs.is_a?(Hash) ? outputs.values : [outputs] }
        [values.find { |value| value.is_a?(Geometry) && !value.empty? }, run.stats]
      rescue StandardError
        [nil, nil]
      end

      def format_report(report)
        return report['message'] if report.nil?

        lines = []
        if report['ok']
          Array(report['graphs']).each do |g|
            line = "Граф «#{g['name']}»: нод выполнено #{g['nodes']}"
            cache = g['cache']
            line += " · кэш: #{cache['hits']} попаданий / #{cache['misses']} промахов" if cache
            lines << line
            Array(g['outputs']).each { |o| lines << "  #{o['node']} → #{o['value']}" }
          end
          lines.unshift('Пересборка выполнена') if lines.length.zero?
        else
          lines << "Ошибка: #{report['error']}"
          lines << (report['node'] ? "Нода: #{report['node']}" : nil)
          lines << report['message']
          lines << '(операция отменена, модель не изменена)'
        end
        lines.compact.join("\n")
      end

      private

      def summarize(value)
        return value if value.is_a?(String)

        summary = value.summary
        "точки #{summary['points']}, рёбра #{summary['edges']}, грани #{summary['faces']}, " \
          "экземпляры #{summary['instances']}, габарит #{fmt_bbox(summary['bbox_mm'])}"
      end

      def fmt_bbox(bb)
        return 'нет' if bb.nil?

        "#{bb['min'].map { |v| v.round(0) }.join('×')} → #{bb['max'].map { |v| v.round(0) }.join('×')} мм"
      end

      def report_no_graphs
        { 'ok' => false, 'error' => 'NoGraphs', 'message' => 'в модели нет графов GraphNodes', 'graphs' => [] }
      end
    end
  end
end
