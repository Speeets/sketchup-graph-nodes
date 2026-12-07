# frozen_string_literal: true

# Твердотельные примитивы и склейки геометрии — строительные блоки мебели:
# Box (gn.input.box), Cylinder, Join. Все размеры параметров — мм,
# внутренняя геометрия — дюймы.

module GN
  module Nodes
    # Цилиндр/призма: n сегментов, нижняя и верхняя крышки — полигоны,
    # боковина — квады. Тот же порядок обхода граней, что у Box.
    class Cylinder < GN::Node
      register 'gn.primitives.cylinder', label: 'Cylinder', category: 'Вход',
        aliases: ['цилиндр', 'круглая ножка', 'труба', 'столб'],
        description: 'Цилиндр с n сегментами и крышками — круглые ножки, ручки, опоры.'

      input 'radius',   type: :length_mm, default: 25.0,  label: 'Радиус, мм', min: 1, max: 5000, step: 1
      input 'height',   type: :length_mm, default: 100.0, label: 'Высота, мм', min: 1, max: 5000, step: 1
      input 'segments', type: :int,       default: 16,    label: 'Сегменты',   min: 3, max: 128,   step: 1
      input 'origin',   type: :vector_mm, default: [0, 0, 0], label: 'Начало, мм'
      input 'instance', type: :bool, default: false, label: 'Как экземпляр'
      output 'geometry', type: :geometry, label: 'Геометрия'

      def side_effects?
        !!param('instance', false)
      end

      def compute(ctx)
        r    = ctx.length('radius', 25.0)
        h    = ctx.length('height', 100.0)
        n    = ctx.integer('segments', 16, 3, 128)
        ox, oy, oz = ctx.vector('origin')

        geometry = GN::Geometry.new
        n.times do |i|
          a = 2.0 * Math::PI * i / n
          geometry.add_point([ox + r * Math.cos(a), oy + r * Math.sin(a), oz])
        end
        n.times do |i|
          a = 2.0 * Math::PI * i / n
          geometry.add_point([ox + r * Math.cos(a), oy + r * Math.sin(a), oz + h])
        end
        bottom_center = geometry.add_point([ox, oy, oz])
        top_center    = geometry.add_point([ox, oy, oz + h])
        _ = bottom_center && top_center

        n.times do |i|
          j = (i + 1) % n
          geometry.add_face([i, j, n + j, n + i])       # бок
        end
        geometry.add_face((0...n).to_a.reverse)          # низ
        geometry.add_face((n...(2 * n)).to_a)            # верх

        { 'geometry' => instance_output(ctx, geometry, 'Cylinder') }
      end

      private

      def instance_output(ctx, geometry, label)
        return geometry if ctx.dry_run? || !ctx.boolean('instance', false)

        definition = GN::Builder.definition_from_geometry(
          geometry, graph_id: ctx.graph_id, node_id: @id, name: label
        )
        result = GN::Geometry.new
        result.instances << GN::Instance.new(definition, Geom::Transformation.new, definition.name)
        result
      end
    end

    # Join: объединяет две геометрии в одну (точки/грани/экземпляры).
    # Индексы второй сдвигаются на число точек первой; атрибуты выравниваются
    # по общему домену. Смешивать точки и экземпляры нельзя — разный домен.
    class Join < GN::Node
      register 'gn.geometry.join', label: 'Join (склейка)', category: 'Геометрия',
        aliases: ['объединить', 'склеить', 'merge', 'сборка'],
        description: 'Объединяет две геометрии в одну: детали мебели в один контейнер.'

      input 'a', type: :geometry, required: true, label: 'Геометрия A'
      input 'b', type: :geometry, required: true, label: 'Геометрия B'
      output 'geometry', type: :geometry, label: 'Геометрия'

      def compute(ctx)
        a = ctx.geometry('a')
        b = ctx.geometry('b')

        if a.points.empty? != b.points.empty?
          raise GN::NodeError.new(self, StandardError.new('Join: нельзя смешать точки и экземпляры — используйте Realize'))
        end

        result  = GN::Geometry.new
        offset  = a.points.length
        shift   = a.points.empty? ? a.instances.length : offset

        a.points.each { |point| result.add_point(point) }
        b.points.each { |point| result.add_point(point) }
        a.faces.each     { |loop| result.add_face(loop) }
        b.faces.each     { |loop| result.add_face(loop.map { |i| i + offset }) }
        a.edges.each     { |pair| result.edges << pair }
        b.edges.each     { |pair| result.edges << [pair[0] + offset, pair[1] + offset] }
        result.instances.concat(a.instances).concat(b.instances)

        merge_attributes(result.attributes, a.attributes, b.attributes,
                         shift, b.points.empty? ? b.instances.length : b.points.length)

        { 'geometry' => result }
      end

      private

      # Значения атрибутов обеих геометрий склеиваются в один массив по
      # общему индексу домена; ключи берутся из union.
      def merge_attributes(target, a_attrs, b_attrs, a_count, b_count)
        keys = (a_attrs.keys + b_attrs.keys).uniq
        keys.each do |key|
          left  = a_attrs[key] || []
          right = b_attrs[key] || []
          pad_l = Array.new(a_count - left.length)  if left.length  < a_count
          pad_r = Array.new(b_count - right.length) if right.length < b_count
          target[key] = (pad_l || left) + (pad_r || right)
        end
      end
    end
  end
end
