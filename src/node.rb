# frozen_string_literal: true

# Базовый класс ноды + реестр типов + описание портов.

module GN
  class Node
    @registry = {}
    @inputs   = []
    @outputs  = []

    class << self
      attr_reader :registry

      # model_dependent — результат зависит от состояния модели, а не только от
      # параметров и входов (Selection, Component). Таким нодам в ключ кэша
      # добавляется «отпечаток» модели.
      # side_effects — compute пишет в модель (Group Output): такие ноды никогда
      # не переиспользуются из кэша, иначе запись была бы пропущена.
      # aliases/description — подсказки палитры в духе ComfyUI: синонимы для
      # поиска и tooltip-описание ноды.
      def register(type_id, label: nil, category: 'Общее', model_dependent: false, side_effects: false,
                   aliases: [], description: nil)
        @type_id  = type_id.to_s
        @label    = label || @type_id
        @category = category
        @model_dependent = model_dependent
        @side_effects    = side_effects
        @aliases    = Array(aliases).map(&:to_s)
        @description = description
        @inputs   = superclass.respond_to?(:port_defs) ? superclass.port_defs(:input).dup : []
        @outputs  = superclass.respond_to?(:port_defs) ? superclass.port_defs(:output).dup : []
        Node.registry[@type_id] = self
        self
      end

      attr_reader :type_id, :label, :category

      def aliases
        @aliases || []
      end

      def description
        @description
      end

      def model_dependent?
        !!@model_dependent
      end

      def side_effects?
        !!@side_effects
      end

      # type: :float :int :bool :string :vector :vector_mm :length_mm :angle_deg
      #       :geometry :component :field_float :field_vector :matrix :selection
      #
      # min/max/step — необязательный диапазон для числовых портов: редактор
      # рисует по нему слайдер, а живой предпросмотр пересобирает граф на
      # движении (см. ui/app.js). Без min/max остаётся обычное поле ввода.
      # advanced — редкий параметр: UI прячет его в секцию «доп.» (ComfyUI).
      def input(name, type:, default: nil, label: nil, field: false, required: false,
                min: nil, max: nil, step: nil, advanced: false)
        descriptor = {
          'name'     => name.to_s,
          'type'     => type.to_sym,
          'default'  => default,
          'label'    => label || name.to_s,
          'field'    => field,
          'required' => required
        }
        descriptor['min']  = min  unless min.nil?
        descriptor['max']  = max  unless max.nil?
        descriptor['step'] = step unless step.nil?
        descriptor['advanced'] = true if advanced
        @inputs << descriptor
      end

      def output(name, type:, label: nil)
        @outputs << { 'name' => name.to_s, 'type' => type.to_sym, 'label' => label || name.to_s }
      end

      def port_defs(kind)
        (kind == :input ? @inputs : @outputs) || []
      end

      def inputs
        @inputs || []
      end

      def outputs
        @outputs || []
      end

      def descriptor
        d = {
          'type'     => @type_id,
          'label'    => @label,
          'category' => @category,
          'inputs'   => @inputs,
          'outputs'  => @outputs
        }
        d['aliases']    = @aliases    unless @aliases.empty?
        d['description'] = @description if @description
        d
      end
    end

    attr_accessor :id, :params, :graph
    attr_reader :position, :label

    def initialize(id:, graph: nil, params: {}, position: [0, 0], label: nil)
      @id       = id
      @graph    = graph
      @params   = params || {}
      @position = position
      @label    = label
    end

    def label=(value)
      @label = value.to_s.empty? ? nil : value.to_s
    end

    def position=(value)
      @position = value
      @graph&.invalidate_order!
      @position
    end

    def input_defs
      self.class.inputs
    end

    def output_defs
      self.class.outputs
    end

    def model_dependent?
      self.class.model_dependent?
    end

    def side_effects?
      self.class.side_effects?
    end

    # Проблемы конфигурации для UI-валидации (например, не выбрана группа).
    # Переопределяется нодой; формат — массив строк.
    def config_problems
      []
    end

    # Строка, которая влияет на ключ кэша помимо params и входов. Нужна
    # ссылкам на внешние определения (Group): правка подграфа должна
    # инвалидировать кэш ноды. nil — обычная подпись.
    def cache_revision(_run)
      nil
    end

    def input_def(name)
      input_defs.find { |d| d['name'] == name.to_s }
    end

    def output_def(name)
      output_defs.find { |d| d['name'] == name.to_s }
    end

    # Параметры приходят из JSON (строковые ключи) и из Ruby (символьные).
    def param(name, default = nil)
      key = name.to_s
      return @params[key] if @params.key?(key)
      return @params[name] if @params.key?(name)

      default
    end

    def set_param(name, value)
      @params[name.to_s] = value
      self
    end

    def has_param?(name)
      @params.key?(name.to_s) || @params.key?(name)
    end

    # Переопределяется нодой. Обязан вернуть Hash: имя выхода => значение.
    def compute(_ctx)
      raise NotImplementedError, "#{self.class.type_id} не реализует compute"
    end

    def to_h
      data = {
        'id'       => @id,
        'type'     => self.class.type_id,
        'position' => @position,
        'params'   => @params
      }
      data['label'] = @label if @label
      data
    end

    def self.from_h(h, graph)
      type = (h['type'] || h[:type]).to_s
      klass = Node.registry[type]
      raise UnknownNodeError, "неизвестный тип ноды: #{type}" if klass.nil?

      klass.new(
        id: (h['id'] || h[:id]).to_s,
        graph: graph,
        params: (h['params'] || h[:params] || {}),
        position: (h['position'] || [0, 0]),
        label: (h['label'] || h[:label])
      )
    end
  end
end
