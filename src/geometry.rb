# frozen_string_literal: true

# Внутреннее представление геометрии. Координаты — дюймы (как в SketchUp).
#
# Домены элементов:
#   points    — массив [x, y, z] (позиции)
#   edges     — пары индексов точек
#   faces     — циклы индексов точек
#   instances — ссылки на ComponentDefinition + Geom::Transformation
#   attributes — поэлементные данные: { 'uv' => [[0,0], ...], 'rand' => [0.1, ...] }
#
# Индекс домена = индекс в points (или в instances, если точек нет). Атрибуты
# обязаны быть выровнены по этому индексу.

module GN
  Instance = Struct.new(:definition, :transformation, :name)

  class Geometry
    attr_accessor :points, :edges, :faces, :instances, :attributes, :notes

    def initialize
      @points     = []
      @edges      = []
      @faces      = []
      @instances  = []
      @attributes = {}
      @notes      = []
    end

    def self.from_points(list, attributes = {})
      g = new
      list.each { |v| g.add_point(v) }
      attributes.each { |k, vals| g.attributes[k.to_s] = vals.dup }
      g
    end

    def add_point(value)
      point = GN.vec(value)
      @points << point
      point
    end

    def add_face(index_loop)
      @faces << index_loop
      index_loop
    end

    def point_count
      @points.length
    end

    def instance_count
      @instances.length
    end

    # Размер домена для полей.
    def element_count
      return @points.length unless @points.empty?

      @instances.length
    end

    def empty?
      element_count.zero?
    end

    def set_attribute(name, values)
      @attributes[name.to_s] = values
      self
    end

    def attribute(name, index, default = nil)
      values = @attributes[name.to_s]
      return default if values.nil?

      value = values[index]
      value.nil? ? default : value
    end

    def transform!(transformation)
      matrix = transformation.to_a
      @points.map! { |point| GN.transform_point(matrix, point) }
      @instances.map! do |inst|
        Instance.new(inst.definition, transformation * inst.transformation, inst.name)
      end
      self
    end

    # [min, max] в дюймах или nil.
    def bounds
      pts = @points.map { |p| Geom::Point3d.new(p[0], p[1], p[2]) }
      @instances.each do |inst|
        next if inst.definition.nil?

        bb = inst.definition.bounds
        next if bb.empty?

        [bb.min, bb.max].each do |pt|
          world = pt.transform(inst.transformation)
          pts << world
        end
      end
      return nil if pts.empty?

      min = [pts.first.x, pts.first.y, pts.first.z]
      max = min.dup
      pts.each do |pt|
        [pt.x, pt.y, pt.z].each_with_index do |v, k|
          min[k] = v if v < min[k]
          max[k] = v if v > max[k]
        end
      end
      [min, max]
    end

    # Сводка для отчётов — в миллиметрах.
    def summary
      bb = bounds
      {
        'points'    => point_count,
        'edges'     => @edges.length,
        'faces'     => @faces.length,
        'instances' => instance_count,
        'bbox_mm'   => bb ? { 'min' => bb[0].map { |v| GN.to_mm(v).round(1) },
                              'max' => bb[1].map { |v| GN.to_mm(v).round(1) } } : nil,
        'notes'     => @notes.uniq.first(5)
      }
    end
  end
end
