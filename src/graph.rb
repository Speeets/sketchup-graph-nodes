# frozen_string_literal: true

# DAG графа: ноды, ссылки, топологическая сортировка, детект циклов, валидация,
# и Run — выполнение с кэшем и разрешением входов.

module GN
  class Graph
    attr_reader :id, :name, :nodes, :links
    # id/name меняются только через UI (переименование графа и создание копии);
    # вывод в модели привязан к id атрибутами, поэтому смена id не ломает модель.
    attr_writer :id, :name

    def initialize(id: 'graph-1', name: 'Граф')
      @id    = id.to_s
      @name  = name.to_s
      @nodes = {}
      @links = []
    end

    def invalidate_order!
      @order = nil
      self
    end

    # --- построение -------------------------------------------------------

    def add_node(type, id: nil, params: {}, position: [0, 0], label: nil)
      klass = Node.registry[type.to_s]
      raise UnknownNodeError, "неизвестный тип ноды: #{type}" if klass.nil?

      node_id = unique_id(id || default_id(type))
      node = klass.new(id: node_id, graph: self, params: deep_copy(params || {}), position: position, label: label)
      @nodes[node_id] = node
      node
    end

    def remove_node(node_id)
      @nodes.delete(node_id.to_s)
      @links.reject! { |l| l['to']['node'] == node_id.to_s || l['from']['node'] == node_id.to_s }
      @order = nil
      self
    end

    def link(from_node, from_port, to_node, to_port)
      from = @nodes[from_node.to_s]
      to   = @nodes[to_node.to_s]
      raise GraphError, "нет ноды #{from_node}" if from.nil?
      raise GraphError, "нет ноды #{to_node}" if to.nil?

      from_out = from.output_def(from_port)
      raise GraphError, "у ноды #{from.id} нет выхода #{from_port}" if from_out.nil?

      to_in = to.input_def(to_port)
      raise GraphError, "у ноды #{to.id} нет входа #{to_port}" if to_in.nil?

      unless compatible?(from_out['type'], to_in['type'])
        raise PortError.new(
          "несовместимые типы портов: #{from.id}.#{from_port} (#{from_out['type']}) → " \
          "#{to.id}.#{to_port} (#{to_in['type']})",
          from_node: from.id, from_port: from_port.to_s, to_node: to.id, to_port: to_port.to_s
        )
      end

      # Один вход — одна ссылка: прежняя заменяется (как в Blender).
      @links.reject! { |l| l['to']['node'] == to.id && l['to']['port'] == to_port.to_s }
      @links << {
        'from' => { 'node' => from.id, 'port' => from_port.to_s, 'index' => 0 },
        'to'   => { 'node' => to.id, 'port' => to_port.to_s, 'index' => 0 }
      }
      @order = nil
      self
    end

    def unlink(node_id, port)
      @links.reject! { |l| l['to']['node'] == node_id.to_s && l['to']['port'] == port.to_s }
      @order = nil
      self
    end

    def input_link(node_id, port)
      node_id = node_id.to_s
      port    = port.to_s
      @links.find { |l| l['to']['node'] == node_id && l['to']['port'] == port }
    end

    def outgoing_links(node_id)
      node_id = node_id.to_s
      @links.select { |l| l['from']['node'] == node_id }
    end

    # --- обход ------------------------------------------------------------

    # Ноды-выходы: тип выхода :status (Group Output) либо ноды без исходящих ссылок.
    def output_nodes
      explicit = @nodes.values.select { |n| n.output_defs.any? { |d| d['type'] == :status } }
      return explicit unless explicit.empty?

      @nodes.values.reject { |n| outgoing_links(n.id).any? }
    end

    # Порядок Кahn + проверка циклов; кэшируется до изменения графа.
    def order
      @order ||= compute_order
    end

    def compute_order
      ids  = @nodes.keys
      idx  = {}
      ids.each_with_index { |id, i| idx[id] = i }
      y    = ids.map { |id| @nodes[id].position.to_a[1] || 0 }
      from = []
      to   = []
      @links.each do |link|
        f = idx[link['from']['node']]
        t = idx[link['to']['node']]
        next if f.nil? || t.nil?

        from << f
        to   << t
      end

      order = GN::Native.toposort(y, ids, from, to)
      if order.length != ids.length
        raise CycleError, "в графе есть цикл: #{cycle_path((ids - ids.values_at(*order)).first)}"
      end

      order.map { |i| ids[i] }
    end

    # Возвращает читаемый путь цикла: DFS с раскраской (open/done).
    def cycle_path(start_id)
      colors = {}
      path   = []
      visit = lambda do |id|
        colors[id] = :open
        path.push(id)
        outgoing_links(id).each do |link|
          nxt = link['to']['node']

          if colors[nxt].nil?
            found = visit.call(nxt)
            return found if found
          elsif colors[nxt] == :open
            return (path.drop(path.index(nxt)) + [nxt]).join(' → ')
          end
        end
        path.pop
        colors[id] = :done
        nil
      end
      visit.call(start_id) || "#{start_id} → … (замкнутый контур)"
    end

    # --- валидация (для UI: список проблем, а не исключение) ---------------

    def validate
      problems = []
      @nodes.each_value do |node|
        problems.concat(node.config_problems)
        node.input_defs.each do |defn|
          next unless defn['required']

          name = defn['name']
          linked = @links.any? { |l| l['to']['node'] == node.id && l['to']['port'] == name }
          next if linked

          provided = node.param(name)
          next unless provided.nil? || provided.to_s.empty?

          problems << "#{node.id}: не подключён обязательный вход «#{defn['label']}»"
        end
      end
      problems << 'в графе нет ноды выхода (Group Output)' if output_nodes.empty?
      begin
        order
      rescue CycleError => e
        problems << e.message
      end
      problems
    end

    def validate!
      # Цикл — отдельный класс ошибки: его ловит UI, чтобы подсветить ссылки.
      order
      problems = validate
      raise GraphError, problems.join('; ') unless problems.empty?

      self
    end

    def run(model: Sketchup.active_model, cache: {}, dry: false)
      Run.new(self, model, cache, dry: dry)
    end

    # --- сериализация ------------------------------------------------------

    def to_h
      {
        'schema'  => GN::SCHEMA,
        'id'      => @id,
        'name'    => @name,
        'nodes'   => @nodes.values.map(&:to_h),
        'links'   => @links.map { |l| { 'from' => l['from'].dup, 'to' => l['to'].dup } }
      }
    end

    def self.from_h(h)
      graph = new(id: h['id'] || h[:id] || 'graph-1', name: h['name'] || h[:name] || 'Граф')
      Array(h['nodes'] || h[:nodes]).each { |nh| graph.import_node(nh) }
      Array(h['links'] || h[:links]).each do |l|
        from = l['from'] || l[:from]
        to   = l['to']   || l[:to]
        graph.link(from['node'] || from[:node], from['port'] || from[:port],
                   to['node'] || to[:node], to['port'] || to[:port])
      end
      graph
    end

    def import_node(h)
      node = Node.from_h(h, self)
      @nodes[node.id] = node
      node
    end

    def dup_graph
      self.class.from_h(to_h)
    end

    private

    def unique_id(base)
      candidate = base
      suffix = 1
      while @nodes.key?(candidate)
        candidate = "#{base}-#{suffix}"
        suffix += 1
      end
      candidate
    end

    # Параметры нод — вложенные JSON-значения. Копируем их при создании,
    # чтобы Duplicate/Paste не связывал оригинал и копию общим Hash/Array.
    # Объекты SketchUp/GN::Geometry не дублируются: ноды только читают их.
    def deep_copy(value)
      case value
      when Hash
        value.each_with_object({}) { |(key, item), copy| copy[key] = deep_copy(item) }
      when Array
        value.map { |item| deep_copy(item) }
      else
        value
      end
    end

    def default_id(type)
      type.to_s.split('.').last.tr('-', '_')
    end

    # Совместимость портов: :any пропускает всё; :float принимает :int;
    # поле (:field_*) принимает константу того же базового типа.
    def compatible?(from_type, to_type)
      return true if from_type == to_type
      return true if from_type == :any || to_type == :any
      return true if [:float, :int].include?(from_type) && [:float, :int].include?(to_type)
      return true if to_type == :field_float && [:float, :int].include?(from_type)
      return true if to_type == :field_vector && [:vector, :vector_mm].include?(from_type)
      return true if to_type == :vector && from_type == :vector_mm
      return true if [:vector, :vector_mm].include?(to_type) && from_type == :float
      return true if to_type == :field_bool && from_type == :bool
      return true if to_type == :bool && from_type == :field_bool
      return true if to_type == :component && from_type == :geometry
      return true if to_type == :geometry && [:points, :mesh].include?(from_type)

      false
    end
  end

  # Персистентный кэш результатов нод (ключ — подпись из GN::Run).
  # Живёт в UI-сессии и переживает пересборки, пока граф и модель не изменились.
  class EvalCache
    LIMIT = 512

    def initialize(limit = LIMIT)
      @store = {}
      @limit = limit
    end

    def key?(key)
      @store.key?(key)
    end

    def [](key)
      @store[key]
    end

    def []=(key, value)
      @store.delete(key)
      @store[key] = value
      @store.delete(@store.keys.first) while @store.size > @limit
      value
    end

    def size
      @store.size
    end

    def clear
      @store.clear
      self
    end
  end

  # Выполнение графа: мемоизация выходов нод + детерминированный рандом.
  #
  # Кэш — персистентный и ключуется подписью ноды: тип + параметры + подписи
  # всех входов (рекурсивно). Поэтому правка параметра автоматически «пачкает»
  # только саму ноду и её потомков, а соседние ветки берутся из кэша. Ноды,
  # читающие модель, добавляют в подпись её отпечаток; ноды с записью в модель
  # (Group Output) не кэшируются вовсе.
  class Run
    attr_reader :graph, :model, :cache, :evaluated, :results

    # dry_run = true: вычисляем «на черновике», ноды выхода не пишут в модель.
    # Так работает предпросмотр и любые оценки ради отладки.
    #
    # overrides — значения нод, которые не надо вычислять: так Group Input
    # получает аргументы внешнего Group-нода, не зная о родительском графе.
    def initialize(graph, model = Sketchup.active_model, cache = {}, dry: false, overrides: {})
      @graph     = graph
      @model     = model
      @cache     = cache
      @overrides = overrides || {}
      @rands     = {}
      @evaluated = []
      @results   = {}
      @hits      = 0
      @misses    = 0
      @signatures = {}
      @dry       = !!dry
    end

    def dry?
      @dry
    end

    def stats
      {
        'hits'     => @hits,
        'misses'   => @misses,
        'evaluated'=> @evaluated.length,
        'cached'   => @cache.respond_to?(:size) ? @cache.size : nil
      }
    end

    # Все результаты текущего прогона (а не всего персистентного кэша).
    def outputs_values
      @results.values
    end

    def node_outputs(node)
      existing = @results[node.id]
      return existing unless existing.nil?

      if @overrides.key?(node.id)
        @results[node.id] = @overrides[node.id]
        return @results[node.id]
      end

      signature = cacheable?(node) ? signature_for(node) : nil
      if signature && @cache.key?(signature)
        @hits += 1
        @results[node.id] = @cache[signature]
        return @results[node.id]
      end

      begin
        # Дополнительная страховка помимо топосорта: самоссылка или цикл,
        # пришедший из испорченного JSON, не должен уходить в SystemStackError.
        @evaluating ||= {}
        raise CycleError, "цикл вычисления в ноде #{node.id}" if @evaluating[node.id]

        @evaluating[node.id] = true
        raw = node.compute(Ctx.new(self, node))
      rescue GN::Error
        raise
      rescue StandardError => e
        raise NodeError.new(node, e)
      ensure
        @evaluating.delete(node.id) if @evaluating
      end

      @evaluated << node.id
      @misses += 1
      outputs = normalize_outputs(node, raw)
      @results[node.id] = outputs
      @cache[signature] = outputs if signature
      outputs
    end

    def value(node, port)
      link = @graph.input_link(node.id, port)
      return nil if link.nil?

      source = @graph.nodes[link['from']['node']]
      raise GraphError, "ссылка ведёт на несуществующую ноду #{link['from']['node']}" if source.nil?

      outputs = node_outputs(source)
      key = link['from']['port']
      unless outputs.key?(key)
        raise PortError.new(
          "нода #{source.id} вернула выход без порта «#{key}»",
          from_node: source.id, from_port: key, to_node: node.id, to_port: port.to_s
        )
      end
      outputs[key]
    end

    # Детерминированный псевдослучай по (нода, элемент, канал, seed).
    def rand(node, index, channel)
      key = "#{node.id}|#{index}|#{channel}|#{GN.num(node.param('seed', 0)).to_i}"
      cached = @rands[key]
      return cached unless cached.nil?

      @rands[key] = GN.hashed_rand(key)
    end

    # Все подписи узлов графа id → подпись (ключ кэша EvalCache); батч
    # считается один раз на прогон (native C++ или Ruby-фолбэк).
    def signatures
      load_signatures
      @signatures
    end

    private

    def cacheable?(node)
      !node.side_effects?
    end

    # Подпись ноды: тип, params и рекурсивно подписи входов. Значения params
    # сортируются по имени, чтобы порядок ключей не влиял на ключ кэша.
    def signature_for(node)
      cached = @signatures[node.id]
      return cached if cached

      load_signatures
      @signatures[node.id]
    end

    # Префикс «graph|id|type|params[|model][|rev]» собирается на Ruby
    # (inspect params — Ruby-семантика), рекурсивная склейка
    # «порт<-источник.выход» — в GN::Native.signature (C++ или фолбэк).
    # Публично: тесты сверяют native и Ruby-фолбэк на одних входах.
    public

    def signature_inputs
      ids = @graph.nodes.keys
      idx = {}
      ids.each_with_index { |id, i| idx[id] = i }
      k = ids.map { |id| @graph.nodes[id].input_defs.length }.max.to_i
      bases = ids.map do |id|
        node  = @graph.nodes[id]
        parts = [@graph.id.to_s, id, node.class.type_id,
                 node.params.map { |key, value| "#{key}=#{value.inspect}" }.sort.join(',')]
        parts << "model=#{model_token}" if node.model_dependent?
        revision = node.cache_revision(self)
        parts << "rev=#{revision}" unless revision.nil?
        parts.join('|')
      end
      ports = []
      src   = []
      ids.each do |id|
        node = @graph.nodes[id]
        node.input_defs.each do |port|
          ports << port['name']
          link = @graph.input_link(id, port['name'])
          src << (link.nil? ? nil : [idx.fetch(link['from']['node']), link['from']['port']])
        end
        (k - node.input_defs.length).times { ports << ''; src << nil }
      end
      [ids, bases, ports, src]
    end

    def load_signatures
      return @signatures unless @signatures.empty?

      ids, bases, ports, src = signature_inputs
      sigs = GN::Native.signature(ids, bases, ports, src)
      ids.each_with_index { |id, i| @signatures[id] = sigs[i] }
      @signatures
    end

    # Отпечаток модели для нод, читающих её состояние. Включает не только
    # имена определений, но и их вершины/грани/экземпляры: правка меша внутри
    # компонента обязана инвалидировать кэш так же, как смена выделения.
    def model_token
      return @model_token if defined?(@model_token) && @model_token

      definitions = @model.definitions.map do |definition|
        [definition.name.to_s, definition_fingerprint(definition)]
      end.sort_by(&:first)
      selection = @model.selection.map { |entity| [entity.entityID, entity_fingerprint(entity)] }
      @model_token = [@model.entities.length, definitions.inspect, selection.inspect].join('|')
    rescue StandardError
      @model_token = "uncached:#{object_id}:#{Time.now.to_f}"
    end

    def definition_fingerprint(definition, depth = 0)
      entities_fingerprint(definition.entities, depth)
    end

    def entity_fingerprint(entity, depth = 0)
      case entity
      when Sketchup::ComponentInstance
        [entity.transformation.to_a.map { |v| v.to_f.round(6) },
         definition_fingerprint(entity.definition, depth + 1)]
      when Sketchup::Group
        [entity.transformation.to_a.map { |v| v.to_f.round(6) },
         entities_fingerprint(entity.entities, depth + 1)]
      else
        entities_fingerprint([entity], depth)
      end
    end

    def entities_fingerprint(entities, depth = 0)
      return 'depth-limit' if depth > 3

      parts = []
      entities.each do |entity|
        case entity
        when Sketchup::Face
          parts << ['f', entity.vertices.map { |v| v.position.to_a.map { |x| x.to_f.round(6) } }]
        when Sketchup::Edge
          parts << ['e', entity.start.position.to_a.map { |x| x.to_f.round(6) },
                    entity.end.position.to_a.map { |x| x.to_f.round(6) }]
        when Sketchup::ComponentInstance
          parts << ['i', entity.transformation.to_a.map { |v| v.to_f.round(6) },
                    definition_fingerprint(entity.definition, depth + 1)]
        when Sketchup::Group
          parts << ['g', entity.transformation.to_a.map { |v| v.to_f.round(6) },
                    entities_fingerprint(entity.entities, depth + 1)]
        end
      end
      GN.fnv1a(::JSON.generate(parts)).to_s(16)
    end

    def normalize_outputs(node, raw)
      names = node.output_defs.map { |d| d['name'] }
      case raw
      when Hash
        raw.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      when nil
        names.to_h { |name| [name, nil] }
      when Array
        raise PortError, "нода #{node.id} вернула массив вместоHash выходов" if names.length != raw.length

        names.each_with_index.to_h { |name, i| [name, raw[i]] }
      else
        raise PortError, "нода #{node.id} должна вернуть #{names.inspect}, получен #{raw.class}" if names.length != 1

        { names.first => raw }
      end
    end
  end

  # Контекст, который нода использует внутри compute.
  class Ctx
    attr_reader :run, :node, :model, :graph

    def initialize(run, node)
      @run   = run
      @node  = node
      @model = run.model
      @graph = node.graph
    end

    def id
      @node.id
    end

    def graph_id
      @graph ? @graph.id : ''
    end

    # true, когда граф считается «на черновике» (предпросмотр): ноды выхода
    # не должны ничего писать в модель.
    def dry_run?
      @run.dry?
    end

    def param(name, default = nil)
      @node.param(name, default)
    end

    # Сырое значение входа: ссылка → значение, иначе параметр/дефолт порта.
    def get(name)
      value = @run.value(@node, name)
      return value unless value.nil?

      return @node.param(name) if @node.has_param?(name)

      defn = @node.input_def(name)
      defn ? defn['default'] : nil
    end

    def number(name, default = 0.0)
      GN.num(get(name), default)
    end

    def integer(name, default = 0, min = nil, max = nil)
      value = GN.num(get(name), default).to_i
      value = min if min && value < min
      value = max if max && value > max
      value
    end

    def boolean(name, default = false)
      GN.truthy?(get(name), default)
    end

    def string(name, default = '')
      value = get(name)
      value.nil? ? default : value.to_s
    end

    # Вектор в дюймах; порт :vector_mm трактует вход как миллиметры.
    def vector(name, default = GN::ZERO3)
      defn = @node.input_def(name)
      raw  = get(name)
      return default.dup if raw.nil?
      return GN.vec(raw.sample(nil), default) if raw.is_a?(Field)

      out = GN.vec(raw, default)
      defn && defn['type'] == :vector_mm ? out.map { |v| GN.mm(v) } : out
    end

    def length(name, default = 0.0)
      defn = @node.input_def(name)
      raw  = get(name)
      return default if raw.nil?

      value = GN.num(raw, default)
      defn && defn['type'] == :length_mm ? GN.mm(value) : value
    end

    def geometry(name)
      value = get(name)
      case value
      when Geometry then value
      when nil
        defn = @node.input_def(name)
        raise PortError.new(
          "нода #{@node.id}: не подключён вход «#{(defn && defn['label']) || name}»",
          to_node: @node.id, to_port: name.to_s
        )
      else
        raise PortError.new("нода #{@node.id}: вход «#{name}» ждёт Geometry, получен #{value.class}",
                            to_node: @node.id, to_port: name.to_s)
      end
    end

    # Разрешает компонент по имени/объекту/выделению.
    def component(name)
      value = get(name)
      case value
      when Sketchup::ComponentDefinition then value
      when Sketchup::ComponentInstance   then value.definition
      when Geometry
        inst = value.instances.first
        raise UnknownComponentError, "нода #{@node.id}: в геометрии нет экземпляров компонента" if inst.nil?

        inst.definition
      else
        resolve_component_name(value.to_s)
      end
    end

    # Поле: константа оборачивается в Field, поле проходит как есть.
    def field(name, default = nil)
      value = get(name)
      return Field.constant(default) if value.nil?
      return value if value.is_a?(Field)

      defn = @node.input_def(name)
      if defn && defn['type'] == :field_vector
        Field.constant(GN.vec(value, GN::ZERO3))
      else
        Field.constant(GN.num(value, GN.num(default)))
      end
    end

    # Булево поле (маска): константа true/false или Field.
    def field_bool(name, default = true)
      value = get(name)
      return Field.constant(default) if value.nil?
      return value if value.is_a?(Field)

      Field.constant(GN.truthy?(value, default))
    end

    # Контекст для сэмплирования поля по элементу геометрии.
    def sample(geometry, index)
      {
        index:      index,
        count:      geometry.element_count,
        position:   geometry.points[index] || GN::ZERO3,
        attributes: geometry.attributes,
        geometry:   geometry,
        seed:       GN.num(@node.param('seed', 0)).to_i
      }
    end

    # Детерминированный рандом ноды для элемента.
    def rand(index, channel = 'rand')
      @run.rand(@node, index, channel)
    end

    def log(message)
      GN.set_status(message) if defined?(UI)
      message
    end

    private

    def resolve_component_name(name)
      name = name.to_s.strip
      picked = @model.selection.grep(Sketchup::ComponentInstance).first
      return picked.definition if name.empty? && picked

      if name.empty?
        raise UnknownComponentError,
              "нода #{@node.id}: имя компонента не задано и в выделении нет компонента"
      end

      found = @model.definitions.find { |d| d.name.to_s == name } ||
              @model.definitions.find { |d| d.name.to_s.casecmp?(name) } ||
              # SketchUp сам добавляет суффиксы #2, #3 при коллизиях имён.
              @model.definitions.find { |d| d.name.to_s.split('#').first.casecmp?(name) }
      return found if found

      raise UnknownComponentError,
            "нода #{@node.id}: компонент «#{name}» не найден в модели " \
            "(доступны: #{@model.definitions.map(&:name).first(8).join(', ')})"
    end
  end
end
