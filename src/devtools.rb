# frozen_string_literal: true

# Служебные команды для разработки: снапшоты, которые позволяют открывать
# интерфейс вне SketchUp и перечитывать отчёты без ручной сборки строк.

module GN
  module DevTools
    UI_DIR = File.expand_path('../../ui', __FILE__)
    SNAPSHOT = File.join(UI_DIR, 'mock_types.js').freeze

    class << self
      # Пишет ui/mock_types.js: дескрипторы типов нод + демо-граф.
      # Используется mock-режимом страницы (открытие редактора в браузере).
      # По умолчанию выбирает demo-scatter, чтобы снимок в репозитории был
      # воспроизводимым и не зависел от того, какой граф пользователь открыл
      # последним. Для показа конкретного графа: dump_snapshot(graph_id: 'graph-2').
      def dump_snapshot(model: Sketchup.active_model, graph_id: nil)
        types = visible_types
        graphs = GN::Serializer.load(model)
        graph = if graph_id
                  graphs.find { |g| g.id == graph_id.to_s }
                else
                  graphs.find { |g| g.id == 'demo-scatter' }
                end
        raise "граф для снапшота не найден: #{graph_id}" if graph_id && graph.nil?

        graph ||= GN.demo_graph(model: model)

        body = [
          '/* Сгенерировано: GN::DevTools.dump_snapshot',
          '   Снапшот типов нод и графа для mock-режима интерфейса.',
          "   Обновлять этим же вызовом после изменения портов. */",
          'window.GN_MOCK_TYPES = ' + ::JSON.generate(types) + ';',
          'window.GN_MOCK_GROUPS = ' + ::JSON.generate(GN::GroupLibrary.all.map(&:summary)) + ';',
          'window.GN_MOCK_GRAPH = ' + ::JSON.generate(graph.to_h) + ';'
        ].join("\n")

        File.binwrite(SNAPSHOT, body)
        { path: SNAPSHOT, bytes: File.size(SNAPSHOT), types: types.length, graph: graph.id }
      end

      # Полный JSON всех типов нод — для документации и проверки схемы портов.
      def dump_types(path = File.join(UI_DIR, 'node_types.json'))
        types = visible_types
        ::File.binwrite(path, ::JSON.pretty_generate(types))
        { path: path, bytes: ::File.size(path) }
      end

      # Служебные ноды подграфа не показываются в палитре и в моках: пользователь
      # создаёт их только через GroupBuilder.
      def visible_types
        GN::Node.registry.values.reject do |klass|
          %w[gn.group gn.group.input gn.group.output].include?(klass.type_id.to_s)
        end.map(&:descriptor)
      end

      # Быстрая самопроверка моста без окна: прогоняет команды Api по ролям.
      def api_selftest(graph_id: nil)
        api = GN::UI::Api
        steps = []
        reload = api.dispatch('reload', {})
        steps << ['reload', reload['ok'], reload['graphs']&.length]
        gid = graph_id || reload['active']
        add = api.dispatch('add_node', { 'graph' => gid, 'type' => 'gn.output.debug', 'x' => 900, 'y' => -120 })
        node_id = add['graph']['nodes'].map { |n| n['id'] }.last
        steps << ['add_node', add['ok'], node_id]
        link = api.dispatch('link', { 'graph' => gid, 'from' => { 'node' => 'inst', 'port' => 'geometry' },
                                      'to' => { 'node' => node_id, 'port' => 'geometry' } })
        steps << ['link', link['ok'], link['note']]
        bad = api.dispatch('link', { 'graph' => gid, 'from' => { 'node' => 'out', 'port' => 'status' },
                                     'to' => { 'node' => 'inst', 'port' => 'points' } })
        steps << ['bad_link_rejected', bad['ok'] == false && bad['error'] == 'PortError',
                  bad['error'] || bad['message']]
        param = api.dispatch('set_param', { 'graph' => gid, 'node' => 'grid', 'param' => 'count_x', 'value' => 4 })
        steps << ['set_param', param['ok'], nil]
        apply = api.dispatch('apply', { 'graph' => gid })
        steps << ['apply', apply['ok'], apply['state'] && apply['state']['managed']]
        remove = api.dispatch('remove_node', { 'graph' => gid, 'node' => node_id })
        steps << ['remove_node', remove['ok'], remove['graph']['nodes'].length]
        restore = api.dispatch('apply', { 'graph' => gid })
        steps << ['apply_restored', restore['ok'], restore['state'] && restore['state']['managed']]
        {
          'ok' => steps.all? { |row| row[1] },
          'steps' => steps.map { |row| { 'step' => row[0], 'ok' => row[1], 'detail' => row[2] } }
        }
      end
    end
  end
end
