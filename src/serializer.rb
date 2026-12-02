# frozen_string_literal: true

# Сериализация графа: JSON в AttributeDictionary модели + файлы .json для бэкапа
# и переноса между моделями.

module GN
  module Serializer
    class << self
      def key
        "graphs_v#{GN::SCHEMA}"
      end

      # --- внутри модели --------------------------------------------------

      def dump(model, graphs)
        dict = model.attribute_dictionary(GN::DICT, true)
        dict[key] = ::JSON.generate(graphs.map(&:to_h))
        dict['updated_at'] = Time.now.utc.iso8601 rescue Time.now.utc.to_s
        graphs.length
      end

      def load(model)
        dict = model.attribute_dictionary(GN::DICT, false)
        return [] if dict.nil?

        raw = dict[key]
        return [] if raw.nil? || raw.to_s.empty?

        data = ::JSON.parse(raw.to_s)
        data.map { |h| Graph.from_h(h) }
      rescue StandardError => e
        model.active_view.status_text = "GraphNodes: граф не прочитан — #{e.message}"
        []
      end

      def add(model, graph, replace: true)
        graphs = load(model)
        graphs.reject! { |g| g.id == graph.id } if replace
        graphs << graph
        dump(model, graphs)
        graph
      end

      def remove(model, graph_id)
        graphs = load(model)
        graphs.reject! { |g| g.id == graph_id.to_s }
        dump(model, graphs)
      end

      # --- файлы ----------------------------------------------------------

      def save_json_file(path, graph)
        File.binwrite(path, ::JSON.pretty_generate(graph.to_h))
        path
      end

      def load_json_file(path)
        Graph.from_h(::JSON.parse(File.binread(path)))
      end

      def export_model(model, path)
        graphs = load(model)
        File.binwrite(path, ::JSON.pretty_generate(graphs.map(&:to_h)))
        graphs.length
      end

      # Файл может содержать один граф {...} или список [{}] — экспортируем мы
      # и так, и этак (export = один граф, export_model = список).
      def import_file(path)
        data = ::JSON.parse(File.binread(path))
        list = data.is_a?(Array) ? data : [data]
        list.map { |h| Graph.from_h(h) }
      end

      # --- поиск графа, которому принадлежит выходной контейнер ----------

      def managed?(entity)
        return false unless entity.respond_to?(:get_attribute)

        !entity.get_attribute(GN::DICT, 'out_node').nil?
      end
    end
  end
end
