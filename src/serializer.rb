# frozen_string_literal: true

# Сериализация графа: JSON в AttributeDictionary модели + файлы .json для бэкапа
# и переноса между моделями.

module GN
  module Serializer
    class << self
      def key
        "graphs_v#{GN::SCHEMA}"
      end

      def groups_key
        "groups_v#{GN::SCHEMA}"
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
        GN.set_status("граф не прочитан — #{e.message}")
        []
      end

      def dump_groups(model, groups)
        dict = model.attribute_dictionary(GN::DICT, true)
        dict[groups_key] = ::JSON.generate(Array(groups).map(&:to_h))
        dict['updated_at'] = Time.now.utc.iso8601 rescue Time.now.utc.to_s
        Array(groups).length
      end

      def load_groups(model)
        dict = model.attribute_dictionary(GN::DICT, false)
        return [] if dict.nil?

        raw = dict[groups_key]
        return [] if raw.nil? || raw.to_s.empty?

        ::JSON.parse(raw.to_s).map { |h| NodeGroup.from_h(h) }
      rescue StandardError => e
        GN.set_status("группы не прочитаны — #{e.message}")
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
        bundle = {
          'schema' => GN::SCHEMA,
          'graphs' => graphs.map(&:to_h),
          'groups' => GroupLibrary.all.map(&:to_h)
        }
        File.binwrite(path, ::JSON.pretty_generate(bundle))
        graphs.length
      end

      # Файл может содержать один граф {...}, список [{}] или бандл
      # {schema, graphs, groups}. Для совместимости import_file возвращает
      # только графы; полный набор читает import_bundle.
      def import_file(path)
        import_bundle(path).first
      end

      def import_bundle(path)
        data = ::JSON.parse(File.binread(path))
        case data
        when Array
          [data.map { |h| Graph.from_h(h) }, []]
        when Hash
          if data.key?('graphs')
            [
              Array(data['graphs']).map { |h| Graph.from_h(h) },
              Array(data['groups']).map { |h| NodeGroup.from_h(h) }
            ]
          else
            [[Graph.from_h(data)], []]
          end
        else
          [[], []]
        end
      end

      # --- пакеты групп: одно определение в файл и обратно ---------------

      def save_group_file(path, group)
        bundle = { 'schema' => GN::SCHEMA, 'groups' => [group.to_h] }
        File.binwrite(path, ::JSON.pretty_generate(bundle))
        path
      end

      # Файл: бандл {schema, groups:[...]} или одиночное определение {id,...}.
      def load_group_files(path)
        data = ::JSON.parse(File.binread(path))
        list = data.is_a?(Hash) && data.key?('groups') ? Array(data['groups']) : [data]
        list.map { |h| NodeGroup.from_h(h) }
      end

      # Каталог папки с пакетами: карточка на файл без загрузки в библиотеку.
      # Кривой JSON не роняет каталог — файл помечается ошибкой.
      def catalog_groups(dir)
        return [] unless dir && Dir.exist?(dir)

        Dir.glob(File.join(dir, '*.json')).sort.map do |file|
          begin
            summary = load_group_files(file).first&.summary || {}
            summary.merge('file' => file, 'valid' => true)
          rescue StandardError => e
            { 'file' => file, 'valid' => false, 'error' => e.message }
          end
        end
      end

      # --- поиск графа, которому принадлежит выходной контейнер ----------

      def managed?(entity)
        return false unless entity.respond_to?(:get_attribute)

        !entity.get_attribute(GN::DICT, 'out_node').nil?
      end
    end
  end
end
