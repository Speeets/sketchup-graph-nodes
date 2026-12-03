# frozen_string_literal: true

# Математика и поля. Полевые ноды (Index, Position, Random, Noise, Map Range)
# возвращают GN::Field — отложенное значение НА ЭЛЕМЕНТ, а не массив из 10 000
# значений. Потребитель (Transform / Instance on Points) спрашивает поле ровно
# один раз на элемент и передаёт контекст: index / count / position / attributes.

module GN
  module Nodes
    # Арифметика: скаляр скаляром, вектор вектором, вектор и скаляр — покомпонентно.
    class MathNode < GN::Node
      register 'gn.math.math', label: 'Math', category: 'Математика'

      input 'a', type: :any, default: 0.0, label: 'A'
      input 'b', type: :any, default: 0.0, label: 'B'
      output 'value', type: :any, label: 'Результат'

      OPS = %w[add subtract multiply divide min max power modulo average
               abs negate sqrt floor ceil round sin cos tan atan2 clamp].freeze

      def compute(ctx)
        op = param('operation', 'add').to_s
        raise GraphError, "нода #{@id}: неизвестная операция «#{op}»" unless OPS.include?(op)

        { 'value' => combine_vectors(ctx.get('a'), ctx.get('b'), op) }
      end

      private

      def combine_vectors(a, b, op)
        return scalar(op, a, b) unless a.is_a?(Array) || b.is_a?(Array)

        va = a.is_a?(Array) ? GN.vec(a) : [GN.num(a)] * 3
        vb = b.is_a?(Array) ? GN.vec(b) : [GN.num(b)] * 3
        [scalar(op, va[0], vb[0]), scalar(op, va[1], vb[1]), scalar(op, va[2], vb[2])]
      end

      def scalar(op, x, y)
        x = GN.num(x)
        y = GN.num(y)
        case op
        when 'add' then x + y
        when 'subtract' then x - y
        when 'multiply' then x * y
        when 'divide' then x / (y.abs < 1e-12 ? 1e-12 : y)
        when 'min' then [x, y].min
        when 'max' then [x, y].max
        when 'power' then (x.negative? ? -1.0 : 1.0) * (x.abs**y)
        when 'modulo' then x % (y.abs < 1e-12 ? 1e-12 : y)
        when 'average' then (x + y) / 2.0
        when 'abs' then x.abs
        when 'negate' then -x
        when 'sqrt' then Math.sqrt(x.abs)
        when 'floor' then x.floor.to_f
        when 'ceil' then x.ceil.to_f
        when 'round' then x.round.to_f
        when 'sin' then Math.sin(GN.deg2rad(x))
        when 'cos' then Math.cos(GN.deg2rad(x))
        when 'tan' then Math.tan(GN.deg2rad(x))
        when 'atan2' then GN.rad2deg(Math.atan2(x, y))
        when 'clamp' then GN.clamp(x, [y, 0.0].min, [y, 1.0].max)
        else raise GraphError, "нода #{@id}: операция «#{op}» не реализована"
        end
      end
    end

    class CombineXYZ < GN::Node
      register 'gn.math.combine_xyz', label: 'Combine XYZ', category: 'Математика'

      input 'x', type: :float, default: 0.0, label: 'X'
      input 'y', type: :float, default: 0.0, label: 'Y'
      input 'z', type: :float, default: 0.0, label: 'Z'
      input 'units_mm', type: :bool, default: true, label: 'Вход в мм'
      output 'vector', type: :vector, label: 'Вектор (дюймы)'

      def compute(ctx)
        values = [ctx.number('x'), ctx.number('y'), ctx.number('z')]
        values = values.map { |value| GN.mm(value) } if ctx.boolean('units_mm', true)
        { 'vector' => values }
      end
    end

    class SplitXYZ < GN::Node
      register 'gn.math.split_xyz', label: 'Split XYZ', category: 'Математика'

      input 'vector', type: :vector, default: [0, 0, 0], label: 'Вектор'
      input 'to_mm', type: :bool, default: false, label: 'Выход в мм'
      output 'x', type: :float, label: 'X'
      output 'y', type: :float, label: 'Y'
      output 'z', type: :float, label: 'Z'

      def compute(ctx)
        values = ctx.vector('vector')
        values = values.map { |value| GN.to_mm(value) } if ctx.boolean('to_mm', false)
        { 'x' => values[0], 'y' => values[1], 'z' => values[2] }
      end
    end

    # Пересчёт диапазона для скаляра, вектора или поля (покомпонентно).
    class MapRange < GN::Node
      register 'gn.math.map_range', label: 'Map Range', category: 'Математика'

      input 'value', type: :any, default: 0.0, label: 'Значение'
      input 'from_min', type: :float, default: 0.0, label: 'Из мин'
      input 'from_max', type: :float, default: 1.0, label: 'Из макс'
      input 'to_min', type: :float, default: 0.0, label: 'В мин'
      input 'to_max', type: :float, default: 1.0, label: 'В макс'
      input 'clamp', type: :bool, default: true, label: 'Ограничивать'
      output 'result', type: :any, label: 'Результат'
      output 'field', type: :field_float, label: 'Как поле'

      def compute(ctx)
        value    = ctx.get('value')
        from_min = ctx.number('from_min', 0.0)
        from_max = ctx.number('from_max', 1.0)
        to_min   = ctx.number('to_min', 0.0)
        to_max   = ctx.number('to_max', 1.0)
        do_clamp = ctx.boolean('clamp', true)

        remap = lambda do |raw|
          if raw.is_a?(Array)
            raw.map { |component| GN.remap(GN.num(component), from_min, from_max, to_min, to_max, do_clamp) }
          else
            GN.remap(GN.num(raw), from_min, from_max, to_min, to_max, do_clamp)
          end
        end

        if value.is_a?(Field)
          field = value.map { |raw, _context| remap.call(raw) }
          { 'result' => field, 'field' => field }
        else
          scalar = remap.call(value)
          { 'result' => scalar, 'field' => Field.constant(scalar) }
        end
      end
    end

    # Случайное значение на элемент. Детерминировано: (нода, индекс, канал, seed).
    class RandomValue < GN::Node
      register 'gn.math.random', label: 'Random Value', category: 'Математика'

      input 'min', type: :float, default: 0.0, label: 'Мин'
      input 'max', type: :float, default: 1.0, label: 'Макс'
      output 'value', type: :field_float, label: 'Поле (число)'
      output 'vector', type: :field_vector, label: 'Поле (вектор)'

      def compute(ctx)
        lo = ctx.number('min', 0.0)
        hi = ctx.number('max', 1.0)

        scalar = Field.new(lambda do |context|
          index = context ? (context[:index] || 0) : 0
          lo + ctx.rand(index, 'scalar') * (hi - lo)
        end)

        vector = Field.new(->(context) {
          index = context ? (context[:index] || 0) : 0
          %w[x y z].map { |channel| lo + ctx.rand(index, "vector.#{channel}") * (hi - lo) }
        })

        { 'value' => scalar, 'vector' => vector }
      end
    end

    # Value-noise 2D: по UV сетки (атрибут 'uv') или по XY позиции.
    class NoiseField < GN::Node
      register 'gn.math.noise', label: 'Noise (шум)', category: 'Математика'

      input 'scale', type: :float, default: 4.0, label: 'Частота'
      input 'amount', type: :float, default: 1.0, label: 'Амплитуда'
      input 'offset', type: :float, default: 0.0, label: 'Смещение UV', advanced: true
      input 'use_position', type: :bool, default: false, label: 'По позиции, не по UV', advanced: true
      output 'field', type: :field_float, label: 'Поле'

      def compute(ctx)
        freq   = ctx.number('scale', 4.0)
        freq   = 1e-6 if freq.abs < 1e-6
        amount = ctx.number('amount', 1.0)
        offset = ctx.number('offset', 0.0)
        by_position = ctx.boolean('use_position', false)
        seed   = GN.num(param('seed', 0)).to_i

        field = Field.new(lambda do |context|
          next 0.0 if context.nil?

          u, v = noise_uv(context, by_position, freq, offset)
          GN::Native.value_noise(u, v, seed) * amount
        end)

        { 'field' => field }
      end

      private

      def noise_uv(context, by_position, freq, offset)
        if by_position
          position = context[:position] || GN::ZERO3
          [position[0] / freq, position[1] / freq]
        else
          table = context[:attributes] && context[:attributes]['uv']
          uv = table ? table[context[:index] || 0] : nil
          uv = context[:uv] if uv.nil?
          uv = GN::ZERO3.first(2) if uv.nil?
          [uv[0] * freq + offset, uv[1] * freq + offset]
        end
      end
    end

    # Индекс элемента домена — базовый «поле-вход» для масок и чередований.
    class IndexField < GN::Node
      register 'gn.math.index', label: 'Index', category: 'Математика'

      input 'offset', type: :float, default: 0.0, label: 'Смещение'
      input 'stride', type: :float, default: 1.0, label: 'Шаг'
      output 'field', type: :field_float, label: 'Индекс'
      output 'count', type: :field_float, label: 'Всего элементов'

      def compute(ctx)
        offset = ctx.number('offset', 0.0)
        stride = ctx.number('stride', 1.0)
        {
          'field' => Field.new(->(context) { offset + stride * (context ? (context[:index] || 0) : 0) }),
          'count' => Field.new(->(context) { context ? (context[:count] || 0).to_f : 0.0 })
        }
      end
    end

    class PositionField < GN::Node
      register 'gn.math.position', label: 'Position', category: 'Математика'

      input 'to_mm', type: :bool, default: false, label: 'Выход в мм'
      output 'field', type: :field_vector, label: 'Позиция'

      def compute(ctx)
        to_mm = ctx.boolean('to_mm', false)
        field = Field.new(lambda do |context|
          position = context && context[:position] ? context[:position] : GN::ZERO3
          to_mm ? position.map { |value| GN.to_mm(value) } : position
        end)
        { 'field' => field }
      end
    end

    # Сравнение двух числовых полей → маска (field_bool). Основа фильтрации:
    # Delete Geometry и Selection-порты спрашивают маску по элементу.
    class CompareField < GN::Node
      register 'gn.math.compare', label: 'Compare (маска)', category: 'Математика'

      input 'a', type: :field_float, default: 0.0, label: 'A'
      input 'b', type: :field_float, default: 0.0, label: 'B'
      output 'mask', type: :field_bool, label: 'Маска'

      OPS = %w[greater less greater_equal less_equal equal not_equal].freeze

      def compute(ctx)
        operation = param('operation', 'greater').to_s
        raise GraphError, "нода #{@id}: неизвестное сравнение «#{operation}»" unless OPS.include?(operation)

        a = ctx.field('a', 0.0)
        b = ctx.field('b', 0.0)
        mask = Field.new(lambda do |context|
          left  = GN.num(a.sample(context))
          right = GN.num(b.sample(context))
          case operation
          when 'greater'       then left > right
          when 'less'          then left < right
          when 'greater_equal' then left >= right
          when 'less_equal'    then left <= right
          when 'equal'         then (left - right).abs < 1e-9
          else                      (left - right).abs >= 1e-9
          end
        end)
        { 'mask' => mask }
      end
    end

    # Логика над масками: and/or/not/xor. Позволяет собирать составные
    # условия из нескольких Compare, не плодя отдельные ноды на каждый случай.
    class BooleanMask < GN::Node
      register 'gn.math.boolean', label: 'Boolean (маска)', category: 'Математика'

      input 'a', type: :field_bool, default: true, label: 'A'
      input 'b', type: :field_bool, default: true, label: 'B'
      output 'mask', type: :field_bool, label: 'Маска'

      OPS = %w[and or not xor].freeze

      def compute(ctx)
        operation = param('operation', 'and').to_s
        raise GraphError, "нода #{@id}: неизвестная логическая операция «#{operation}»" unless OPS.include?(operation)

        a = ctx.field_bool('a', true)
        b = ctx.field_bool('b', true)
        mask = Field.new(lambda do |context|
          left  = GN.truthy?(a.sample(context))
          right = GN.truthy?(b.sample(context))
          case operation
          when 'and' then left && right
          when 'or'  then left || right
          when 'not' then !left
          else            left ^ right
          end
        end)
        { 'mask' => mask }
      end
    end
  end
end
