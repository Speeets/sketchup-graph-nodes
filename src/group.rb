# frozen_string_literal: true

# Node Groups: определение подграфа и глобальная библиотека групп модели.
#
# Группа — обычный Graph со специальным id 'group:<id>' и двумя служебными
# нодами: Group Input отдаёт аргументы от внешнего Group-нода, Group Output
# возвращает интерфейсные выходы. Сами ноды не дублируются: в родительском
# графе остаётся одна ссылка на группу.

module GN
  class NodeGroup
    attr_accessor :id, :name, :graph, :inputs, :outputs

    def initialize(id:, name: nil, inputs: [], outputs: [], graph: nil)
      @id      = id.to_s
      @name    = (name.nil? || name.to_s.empty? ? @id : name.to_s)
      @graph   = graph || Graph.new(id: "group:#{@id}", name: @name)
      @inputs  = normalize_ports(inputs)
      @outputs = normalize_ports(outputs)
    end

    def input_def(name)
      @inputs.find { |port| port['name'] == name.to_s }
    end

    def output_def(name)
      @outputs.find { |port| port['name'] == name.to_s }
    end

    # Правка определения из UI: имя и подписи портов. Машинные имена портов
    # не меняются, поэтому связи подграфа и внешних Group-нод не ломаются,
    # а revision пересчитается сам (внешний кэш сбросится).
    def update(name: nil, inputs: nil, outputs: nil)
      unless name.nil? || name.to_s.empty?
        @name = name.to_s
        @graph.name = @name
      end
      apply_labels(@inputs, inputs)
      apply_labels(@outputs, outputs)
      self
    end

    def to_h
      {
        'id'      => @id,
        'name'    => @name,
        'inputs'  => @inputs,
        'outputs' => @outputs,
        'graph'   => @graph.to_h
      }
    end

    def self.from_h(h)
      id = (h['id'] || h[:id]).to_s
      # Graph#from_h проверяет порты при построении связей, а выходы
      # Group Input читает из GroupLibrary по id графа. Временная регистрация
      # нужна только на парсинге: ноды мемоизируют ссылку на определение.
      placeholder = new(id: id, name: h['name'] || h[:name],
                        inputs: (h['inputs'] || h[:inputs] || []),
                        outputs: (h['outputs'] || h[:outputs] || []))
      previous = GroupLibrary.find(id)
      GroupLibrary.add(placeholder)
      begin
        graph = Graph.from_h(h['graph'] || h[:graph] || {})
      ensure
        # Убираем временную регистрацию, только если она не была заменена
        # самим Graph#from_h; прежнее определение возвращаем как было.
        current = GroupLibrary.find(id)
        if current.nil? || current.equal?(placeholder)
          previous ? GroupLibrary.add(previous) : GroupLibrary.remove(id)
        end
      end
      new(
        id:      id,
        name:    (h['name'] || h[:name]),
        inputs:  (h['inputs'] || h[:inputs] || []),
        outputs: (h['outputs'] || h[:outputs] || []),
        graph:   graph
      )
    end

    # Краткая карточка для палитры UI: интерфейса достаточно, весь подграф
    # в ответы node_types не тащим.
    def summary
      {
        'id'      => @id,
        'name'    => @name,
        'inputs'  => @inputs,
        'outputs' => @outputs,
        'nodes'   => @graph.nodes.length,
        'links'   => @graph.links.length
      }
    end

    # Транзитивные зависимости подграфа: если внутри есть Selection/Component
    # или вложенная группа с такими нодами, внешний Group тоже зависит от модели.
    def model_dependent?(seen = {})
      return false if seen[@id]

      seen[@id] = true
      @graph.nodes.values.any? do |node|
        node.is_a?(GN::Nodes::GroupNode) ? node.model_dependent?(seen) : node.model_dependent?
      end
    end

    def side_effects?(seen = {})
      return false if seen[@id]

      seen[@id] = true
      @graph.nodes.values.any? do |node|
        node.is_a?(GN::Nodes::GroupNode) ? node.side_effects?(seen) : node.side_effects?
      end
    end

    # Отпечаток интерфейса и подграфа: правка внутри группы меняет подпись
    # внешнего Group-нода и сбрасывает его кэш. Ревизии вложенных групп входят
    # отдельно, иначе правка второго уровня была бы незаметна.
    def revision
      nested = @graph.nodes.values.map { |node| node.cache_revision(nil) }
      payload = ::JSON.generate([@id, @name, @inputs, @outputs, @graph.to_h, nested])
      GN::Native.fnv1a(payload).to_s(16)
    end

    private

    def apply_labels(list, patch)
      return if patch.nil?

      Array(patch).each do |raw|
        next unless raw.is_a?(Hash)

        port = list.find { |p| p['name'] == raw['name'].to_s }
        next if port.nil? || raw['label'].nil? || raw['label'].to_s.empty?

        port['label'] = raw['label'].to_s
      end
    end

    def normalize_ports(list)
      Array(list).map do |raw|
        hash = raw.each_with_object({}) { |(key, value), acc| acc[key.to_s] = value }
        name = hash['name'].to_s
        {
          'name'     => name,
          'type'     => (hash['type'] || :any).to_sym,
          'default'  => hash['default'],
          'label'    => (hash['label'].to_s.empty? ? name : hash['label'].to_s),
          'field'    => !!hash['field'],
          'required' => !!hash['required']
        }
      end
    end
  end

  # Хранилище определений групп. В модели — отдельный ключ AttributeDictionary,
  # чтобы один и тот же подграф можно было переиспользовать в нескольких графах.
  module GroupLibrary
    class << self
      def groups
        @groups ||= {}
      end

      def all
        groups.values
      end

      def find(id)
        return nil if id.nil? || id.to_s.empty?

        groups[id.to_s]
      end

      # Внутренний граф знает свой id ('group:<id>'), поэтому ноды Group Input
      # и Group Output находят определение без дополнительных ссылок.
      def find_by_graph(graph)
        return nil if graph.nil?

        id = graph.id.to_s
        return find(id.sub(/\Agroup:/, '')) if id.start_with?('group:')

        groups.values.find { |group| group.graph.equal?(graph) }
      end

      def add(group)
        groups[group.id.to_s] = group
        @loaded = true
        group
      end

      def remove(id)
        groups.delete(id.to_s)
      end

      def replace_all(list)
        @groups = {}
        Array(list).each { |group| @groups[group.id.to_s] = group }
        @loaded = true
        all
      end

      def ensure_loaded(model = Sketchup.active_model)
        return all if @loaded

        replace_all(Serializer.load_groups(model))
      end

      def clear
        @groups = {}
        @loaded = false
        self
      end
    end

    # Перезагрузка плагина не должна наследовать группы прежней сессии.
    clear
  end

  # Построение группы из выделенного набора нод: внешние связи становятся
  # портами интерфейса, внутренние ссылки остаются внутри подграфа.
  module GroupBuilder
    class << self
      def create(graph, node_ids, name: nil, id: nil)
        ids = Array(node_ids).map(&:to_s).uniq
        raise GraphError, 'для группы нужна хотя бы одна нода' if ids.empty?

        nodes = ids.map do |node_id|
          found = graph.nodes[node_id]
          raise GraphError, "нода не найдена: #{node_id}" if found.nil?

          found
        end

        forbidden = nodes.find do |node|
          node.class.type_id == 'gn.output.group' || node.class.type_id.start_with?('gn.group.')
        end
        raise GraphError, "ноду «#{forbidden.id}» нельзя включать в группу" if forbidden

        outside_in  = []
        outside_out = []
        graph.links.each_with_index do |link, index|
          from_inside = ids.include?(link['from']['node'])
          to_inside   = ids.include?(link['to']['node'])
          outside_in  << [link, index] if !from_inside && to_inside
          outside_out << [link, index] if from_inside && !to_inside
        end

        group_id = unique_group_id(id || name)
        label = (name.nil? || name.to_s.empty?) ? group_id : name.to_s
        inputs, input_names = build_inputs(graph, outside_in)
        outputs, output_names = build_outputs(graph, outside_out)

        inner = Graph.new(id: "group:#{group_id}", name: label)
        group = NodeGroup.new(id: group_id, name: label,
                              inputs: inputs, outputs: outputs, graph: inner)
        GroupLibrary.add(group)

        positions = nodes.map { |node| node.position.to_a.map(&:to_f) }
        min_x = positions.map(&:first).min
        min_y = positions.map(&:last).min
        max_x = positions.map(&:first).max
        max_y = positions.map(&:last).max

        inner.add_node('gn.group.input', id: 'group_in', position: [min_x - 320, min_y])
        inner.add_node('gn.group.output', id: 'group_out', position: [max_x + 320, min_y])
        nodes.each { |node| inner.import_node(node.to_h) }

        graph.links.each do |link|
          next unless ids.include?(link['from']['node']) && ids.include?(link['to']['node'])

          inner.link(link['from']['node'], link['from']['port'], link['to']['node'], link['to']['port'])
        end

        outside_in.each_with_index do |(link, _index), position|
          inner.link('group_in', input_names[position], link['to']['node'], link['to']['port'])
        end
        outside_out.each_with_index do |(link, _index), position|
          inner.link(link['from']['node'], link['from']['port'], 'group_out', output_names[position])
        end

        ids.each { |node_id| graph.remove_node(node_id) }
        group_node = graph.add_node('gn.group', id: nil,
                                    params: { 'group' => group_id },
                                    position: [(min_x + max_x) / 2.0, (min_y + max_y) / 2.0])

        outside_in.each_with_index do |(link, _index), position|
          graph.link(link['from']['node'], link['from']['port'], group_node.id, input_names[position])
        end
        outside_out.each_with_index do |(link, _index), position|
          graph.link(group_node.id, output_names[position], link['to']['node'], link['to']['port'])
        end

        group
      end

      private

      def build_inputs(graph, outside_in)
        inputs = []
        names  = []
        used   = []

        outside_in.each do |link, _index|
          target = graph.nodes[link['to']['node']]
          defn   = target.input_def(link['to']['port'])
          name   = unique_port_name('in', target.id, link['to']['port'], used)
          used << name

          inputs << {
            'name'     => name,
            'type'     => (defn && defn['type']) || :any,
            'default'  => defn && defn['default'],
            'label'    => "#{target.id}.#{link['to']['port']}",
            'field'    => !!(defn && defn['field']),
            'required' => false
          }
          names << name
        end

        [inputs, names]
      end

      def build_outputs(graph, outside_out)
        outputs = []
        names   = []
        used    = []
        seen    = {}

        outside_out.each do |link, _index|
          source = graph.nodes[link['from']['node']]
          defn   = source.output_def(link['from']['port'])
          key    = "#{source.id}.#{link['from']['port']}"
          existing = seen[key]

          if existing
            names << outputs[existing]['name']
            next
          end

          name = unique_port_name('out', source.id, link['from']['port'], used)
          used << name
          seen[key] = outputs.length
          outputs << {
            'name'     => name,
            'type'     => (defn && defn['type']) || :any,
            'default'  => nil,
            'label'    => "#{source.id}.#{link['from']['port']}",
            'field'    => !!(defn && defn['field']),
            'required' => false
          }
          names << name
        end

        [outputs, names]
      end

      def unique_port_name(prefix, node_id, port, used)
        base = "#{prefix}_#{sanitize(node_id)}_#{sanitize(port)}"
        name = base
        index = 1
        while used.include?(name)
          name = "#{base}_#{index}"
          index += 1
        end
        name
      end

      def sanitize(value, fallback = 'port')
        cleaned = value.to_s.gsub(/[^A-Za-z0-9_]+/, '_').gsub(/\A_+|_+\z/, '')
        cleaned.empty? ? fallback : cleaned
      end

      def unique_group_id(name)
        base = name.nil? || name.to_s.empty? ? 'group' : sanitize(name, 'group')
        base = 'group' if base.empty?

        candidate = base
        index = 1
        while GroupLibrary.find(candidate)
          candidate = "#{base}-#{index}"
          index += 1
        end
        candidate
      end
    end
  end
end
