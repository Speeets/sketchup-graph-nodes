# frozen_string_literal: true

# Поле (Field) — значение, вычисляемое для каждого элемента множества.
#
# Это то, что отличает Geometry Nodes от «провода на каждый элемент»:
# нода Random Value не порождает 10 000 значений, она возвращает отложенный
# замыкающий объект, который потребитель (Instance on Points) спрашивает
# по одному разу на элемент, передавая контекст:
#   { index:, count:, position:, attributes:, geometry: }

module GN
  class Field
    attr_reader :fn

    def initialize(fn = nil, &block)
      @fn = fn || block
      raise ArgumentError, 'Field требует вызываемый объект' unless @fn.respond_to?(:call)
    end

    def self.constant(value)
      v = value
      new(-> { v })
    end

    def self.vector(x = 0.0, y = 0.0, z = 0.0)
      v = [x, y, z]
      new(-> { v })
    end

    def constant?
      arity.zero?
    end

    def arity
      f = @fn
      f.lambda? ? f.arity : (f.parameters.empty? ? 0 : 1)
    end

    def sample(ctx = nil)
      arity.zero? ? @fn.call : @fn.call(ctx)
    end

    # Новое поле = применение блока к результату этого поля (цепочка полей).
    def map(&block)
      parent = @fn
      a = arity
      Field.new(->(ctx) { block.call(a.zero? ? parent.call : parent.call(ctx), ctx) })
    end

    def to_s
      '#<GN::Field>'
    end
    alias inspect to_s
  end
end
