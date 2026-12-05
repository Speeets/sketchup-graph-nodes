# frozen_string_literal: true

# Базовые типы, единицы, ошибки, детерминированный RNG.

module GN
  VERSION = '1.1.0'
  DICT    = 'gn_nodes' # имя AttributeDictionary, в котором живёт сериализованный граф
  SCHEMA  = 1

  MAIN_THREAD = Thread.current # расширение грузится в главном потоке SketchUp

  ZERO3 = [0.0, 0.0, 0.0].freeze

  class Error < StandardError; end

  # Ошибки графа как структуры (циклы, битые ссылки, неизвестные типы нод).
  class GraphError < Error; end
  class CycleError < GraphError; end
  class UnknownNodeError < GraphError; end
  class UnknownComponentError < GraphError; end

  # Ошибка несовпадения портов — отдельный класс, чтобы UI мог подсветить ссылку.
  class PortError < GraphError
    attr_reader :from_node, :from_port, :to_node, :to_port

    def initialize(message, from_node: nil, from_port: nil, to_node: nil, to_port: nil)
      super(message)
      @from_node = from_node
      @from_port = from_port
      @to_node   = to_node
      @to_port   = to_port
    end
  end

  # Оборачивает исключение внутри ноды: кто именно упал и почему.
  class NodeError < Error
    attr_reader :node

    def initialize(node, cause)
      @node = node
      super("нода #{node.id} (#{node.class.type_id}): #{cause.message}")
      set_backtrace(cause.backtrace) if cause.backtrace
    end
  end

  # --- Единицы ------------------------------------------------------------
  # SketchUp хранит длины в дюймах, независимо от единиц в интерфейсе.
  # Параметры нод и JSON — в миллиметрах; конверсия строго на границах.
  module Units
    MM_PER_INCH = 25.4

    def self.mm(value)
      num(value) / MM_PER_INCH
    end

    def self.cm(value)
      num(value) / 2.54
    end

    def self.m(value)
      num(value) * MM_PER_INCH / 100.0
    end

    def self.inch(value)
      num(value)
    end

    def self.to_mm(value)
      num(value) * MM_PER_INCH
    end

    def self.num(value, default = 0.0)
      case value
      when Numeric then value.to_f
      when nil     then default.to_f
      when Array   then value.empty? ? default.to_f : num(value.first, default)
      when Hash    then num(value.values.first, default)
      else
        str = value.to_s.strip
        return default.to_f if str.empty?

        # Поддержка "120mm", "12 cm", "1'", "2 1/2\"" и просто чисел.
        if defined?(Length) && str.match?(/\A[-+0-9.\/'"]+\z/)
          begin
            return Length.new(str.to_l).to_f
          rescue StandardError
            # падаем в обычный to_f
          end
        end
        factor = case str
                 when /mm\z/i then 1.0 / MM_PER_INCH
                 when /cm\z/i then 0.393_700_787
                 when /\Am\z/i then 39.370_079
                 else 1.0
                 end
        (str.to_f * factor)
      end
    rescue StandardError
      default.to_f
    end
  end

  class << self
    def num(value, default = 0.0)
      Units.num(value, default)
    end

    # Булево значение из JSON/Ruby: true/false, числа, строки «да/нет».
    # Маски (field_bool) хранят именно такие значения на элемент.
    def truthy?(value, default = false)
      case value
      when nil then default
      when true, false then value
      when Numeric then value != 0
      else
        %w[true 1 yes да on].include?(value.to_s.strip.downcase)
      end
    end

    def mm(value)
      Units.mm(value)
    end

    def to_mm(value)
      Units.to_mm(value)
    end

    def deg2rad(deg)
      GN.num(deg) * Math::PI / 180.0
    end

    def rad2deg(rad)
      GN.num(rad) * 180.0 / Math::PI
    end

    # Вектор/точка в дюймах: [x, y, z] из массива, Hash'а, Point3d или скаляра.
    def vec(value, default = ZERO3)
      case value
      when Array
        [num(value[0], default[0]), num(value[1], default[1]), num(value[2], default[2])]
      when Hash
        [num(value['x'] || value[:x], default[0]),
         num(value['y'] || value[:y], default[1]),
         num(value['z'] || value[:z], default[2])]
      when nil
        default.dup
      else
        if value.respond_to?(:x) && value.respond_to?(:y) && value.respond_to?(:z)
          [num(value.x), num(value.y), num(value.z)]
        elsif value.is_a?(Numeric)
          [num(value), 0.0, 0.0]
        else
          begin
            vec(::JSON.parse(value.to_s), default)
          rescue StandardError
            default.dup
          end
        end
      end
    end

    def transform_point(matrix, point)
      x, y, z = point
      [matrix[0] * x + matrix[4] * y + matrix[8]  * z + matrix[12],
       matrix[1] * x + matrix[5] * y + matrix[9]  * z + matrix[13],
       matrix[2] * x + matrix[6] * y + matrix[10] * z + matrix[14]]
    end

    # Euler-порядок в трансформацию. order перечисляет оси ОТ ПЕРВОГО применённого
    # поворота: 'zyx' = сначала Z, затем Y, затем X.
    def euler_transformation(rx, ry, rz, order = 'zyx')
      mats = {
        'x' => Geom::Transformation.rotation(Geom::Point3d.new(0, 0, 0), X_AXIS, deg2rad(rx)),
        'y' => Geom::Transformation.rotation(Geom::Point3d.new(0, 0, 0), Y_AXIS, deg2rad(ry)),
        'z' => Geom::Transformation.rotation(Geom::Point3d.new(0, 0, 0), Z_AXIS, deg2rad(rz))
      }
      order.to_s.downcase.chars.reverse.reduce(Geom::Transformation.new) do |acc, axis|
        mats.key?(axis) ? acc * mats[axis] : acc
      end
    end

    def transformation(translation:, rotation: ZERO3, scale: 1.0, order: 'zyx')
      sx = num(scale, 1.0)
      sx, sy, sz = scale.is_a?(Array) || scale.is_a?(Hash) ? vec(scale, [1.0, 1.0, 1.0]) : [sx, sx, sx]
      tr = Geom::Transformation.new(Geom::Point3d.new(*vec(translation)))
      tr = tr * euler_transformation(*vec(rotation, ZERO3), order)
      sx = 1e-9 if sx.abs < 1e-9
      sy = 1e-9 if sy.abs < 1e-9
      sz = 1e-9 if sz.abs < 1e-9
      tr * Geom::Transformation.scaling(sx, sy, sz)
    end

    def clamp(value, lo, hi)
      return lo if value < lo
      return hi if value > hi

      value
    end

    def remap(value, from_min, from_max, to_min, to_max, do_clamp = true)
      span = from_max - from_min
      span = 1e-9 if span.abs < 1e-9
      t = (value - from_min) / span
      t = clamp(t, 0.0, 1.0) if do_clamp
      to_min + t * (to_max - to_min)
    end

    # Детерминированный шум/рандом: не зависим от srand и глобального состояния RNG.
    def fnv1a(str)
      h = 0x811C_9DC5
      str.to_s.each_byte { |b| h = ((h ^ b) * 0x0100_0193) & 0xFFFF_FFFF }
      h
    end

    def hashed_rand(seed_string)
      v = fnv1a(seed_string)
      3.times { v = (v * 1_664_525 + 1_013_904_223) & 0xFFFF_FFFF }
      v / 4_294_967_296.0
    end

    # Значимый шум 2D (value noise) с билинейной интерполяцией.
    def value_noise(x, y, seed = 0)
      ix = x.floor
      iy = y.floor
      fx = x - ix
      fy = y - iy
      sx = fx * fx * (3.0 - 2.0 * fx)
      sy = fy * fy * (3.0 - 2.0 * fy)
      g = lambda do |a, b|
        hashed_rand("#{a},#{b},#{seed}")
      end
      v0 = g.call(ix, iy)     + sx * (g.call(ix + 1, iy)     - g.call(ix, iy))
      v1 = g.call(ix, iy + 1) + sx * (g.call(ix + 1, iy + 1) - g.call(ix, iy + 1))
      v0 + sy * (v1 - v0)
    end

    def main_thread?
      Thread.current == MAIN_THREAD
    end

    # Сообщение в строку состояния SketchUp (не окно, не прерывает работу).
    # В 26.2 у Sketchup::View нет status_text= — используем Sketchup.status_text=
    # с запасными вариантами, чтобы код работал на любых сборках.
    def set_status(message)
      if Sketchup.respond_to?(:status_text=)
        Sketchup.status_text = "GraphNodes: #{message}"
      else
        model = Sketchup.active_model
        view  = model && model.active_view
        view.status_text = "GraphNodes: #{message}" if view.respond_to?(:status_text=)
      end
    rescue StandardError
      nil
    end

    # Сообщение в строку состояния SketchUp (не окно, не прерывает работу).
    def log(message)
      set_status(message)
      message
    rescue StandardError
      message
    end

    # Перенос блока в главный поток SketchUp (для фоновых вычислений).
    def defer(&block)
      UI.start_timer(0, false) { block.call }
    end
  end
end
