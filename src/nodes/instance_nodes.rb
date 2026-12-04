# frozen_string_literal: true

# Трансформации и раскладка экземпляров — «мускулы» графа.

module GN
  module Nodes
    # Transform: translation/rotation/scale могут быть полями (на элемент).
    #
    # Инстансы: полная TRS-композиция поверх существующей трансформации.
    # Точки: применяется перенос; поворот/масштаб точек — только если явно
    # включён параметр rotate_points (вокруг параметра pivot), иначе они
    # осмысленны только для экземпляров и игнорируются с пометкой в notes.
    class Transform < GN::Node
      register 'gn.geometry.transform', label: 'Transform', category: 'Геометрия'

      input 'geometry', type: :geometry, required: true, label: 'Геометрия'
      input 'translation', type: :field_vector, default: [0, 0, 0], label: 'Перенос (поле), дюймы'
      input 'rotation', type: :field_vector, default: [0, 0, 0], label: 'Поворот (поле), °'
      input 'scale', type: :field_float, default: 1.0, label: 'Масштаб (поле)'
      output 'geometry', type: :geometry, label: 'Геометрия'

      def compute(ctx)
        source = ctx.geometry('geometry')
        move   = ctx.field('translation', GN::ZERO3)
        turn   = ctx.field('rotation', GN::ZERO3)
        size   = ctx.field('scale', 1.0)
        apply_to_points = param('transform_points', false).to_s =~ /\A(true|1|yes|да)/ ? true : false
        order  = param('order', 'zyx').to_s

        result = GN::Geometry.new
        result.attributes = source.attributes
        result.edges      = source.edges
        result.faces      = source.faces

        unless source.points.empty?
          if apply_to_points
            source.points.each_with_index do |point, index|
              context = ctx.sample(source, index)
              tr = GN.transformation(
                translation: GN.vec(move.sample(context)),
                rotation: GN.vec(turn.sample(context)),
                scale: sample_scale(size, context),
                order: order
              )
              result.add_point(GN.transform_point(tr.to_a, point))
            end
          else
            source.points.each_with_index do |point, index|
              offset = GN.vec(move.sample(ctx.sample(source, index)))
              result.add_point([point[0] + offset[0], point[1] + offset[1], point[2] + offset[2]])
            end
            result.notes << 'поворот/масштаб применены только к экземплярам; для точек включите transform_points' \
              if !turn.constant? || !size.constant?
          end
        end

        source.instances.each_with_index do |inst, index|
          context = ctx.sample(source, index)
          local   = GN.transformation(
            translation: GN.vec(move.sample(context)),
            rotation: GN.vec(turn.sample(context)),
            scale: sample_scale(size, context),
            order: order
          )
          result.instances << GN::Instance.new(inst.definition, inst.transformation * local, inst.name)
        end

        { 'geometry' => result }
      end

      private

      def sample_scale(field, context)
        value = field.sample(context)
        value.is_a?(Array) ? GN.vec(value, [1.0, 1.0, 1.0]) : GN.num(value, 1.0)
      end
    end

    # Instance on Points: главный генератор количества. Поля translation /
    # rotation / scale спрашиваются по разу на точку.
    class InstanceOnPoints < GN::Node
      register 'gn.instances.on_points', label: 'Instance on Points', category: 'Экземпляры',
        aliases: ['расстановка', 'копии', 'разместить'],
        description: 'Экземпляр компонента в каждой точке домена.'

      input 'instance', type: :component, default: '', label: 'Компонент'
      input 'points', type: :geometry, required: true, label: 'Точки'
      input 'translation', type: :field_vector, default: [0, 0, 0], label: 'Перенос (поле), дюймы'
      input 'rotation', type: :field_vector, default: [0, 0, 0], label: 'Поворот (поле), °'
      input 'scale', type: :field_float, default: 1.0, label: 'Масштаб (поле)'
      input 'selection', type: :field_bool, default: true, label: 'Выбор (маска)'
      input 'max_count', type: :int, default: 0, label: 'Лимит (0 = без лимита)', min: 0, max: 5000, step: 1, advanced: true
      output 'geometry', type: :geometry, label: 'Геометрия'
      output 'count', type: :int, label: 'Экземпляров'

      HARD_LIMIT = 50_000

      def compute(ctx)
        definition = ctx.component('instance')
        points     = ctx.geometry('points')
        move       = ctx.field('translation', GN::ZERO3)
        turn       = ctx.field('rotation', GN::ZERO3)
        size       = ctx.field('scale', 1.0)
        selection  = ctx.field_bool('selection', true)
        order      = param('order', 'zyx').to_s

        raw_total = points.element_count
        limit = ctx.integer('max_count', 0, 0, HARD_LIMIT)

        result = GN::Geometry.new
        skipped = 0
        index = 0
        while index < raw_total
          context = ctx.sample(points, index)
          index += 1
          unless GN.truthy?(selection.sample(context))
            skipped += 1
            next
          end
          break if limit.positive? && result.instances.length >= limit

          local = GN.transformation(
            translation: base_position(points, context) + GN.vec(move.sample(context)),
            rotation: GN.vec(turn.sample(context)),
            scale: sample_scale(size, context),
            order: order
          )
          result.instances << GN::Instance.new(definition, local, definition.name.to_s)
        end
        if limit.positive? && result.instances.length >= limit && (raw_total - skipped) > result.instances.length
          result.notes << "лимит экземпляров #{limit} меньше выбранных точек #{raw_total - skipped}"
        end

        { 'geometry' => result, 'count' => result.instances.length }
      end

      private

      # База = позиция точки; у чисто инстансной входящей геометрии базы нет,
      # тогда стартуем из начала координат.
      def base_position(points, context)
        context[:position] || GN::ZERO3
      end

      def sample_scale(field, context)
        value = field.sample(context)
        value.is_a?(Array) ? GN.vec(value, [1.0, 1.0, 1.0]) : GN.num(value, 1.0)
      end
    end

    # Convert Instances to Mesh: разворачивает экземпляры в меш (для булевых
    # операций и экспорта). Модель при этом не меняется — читаем определения.
    class RealizeInstances < GN::Node
      register 'gn.geometry.realize', label: 'Realize Instances', category: 'Геометрия'

      input 'geometry', type: :geometry, required: true, label: 'Геометрия'
      input 'max_depth', type: :int, default: 2, label: 'Глубина вложенности', min: 0, max: 6, step: 1, advanced: true
      output 'geometry', type: :geometry, label: 'Меш'

      def compute(ctx)
        source = ctx.geometry('geometry')
        depth  = ctx.integer('max_depth', 2, 0, 6)

        result = GN::Geometry.new
        result.points     = source.points.dup
        result.edges      = source.edges.dup
        result.faces      = source.faces.dup
        result.attributes = source.attributes

        cache = {}
        source.instances.each do |inst|
          next if inst.definition.nil?

          bag = cache[inst.definition] ||= begin
            per = GN::Geometry.new
            GN::Builder.read_entities(inst.definition.entities, Geom::Transformation.new, per, 0)
            per
          end
          append_realized(result, bag, inst.transformation, depth, cache, {})
        end
        result.notes << 'realize: вершины экземпляров объединяются уже средствами SketchUp при записи'

        { 'geometry' => result }
      end

      private

      # Рекурсивно раскрывает ComponentInstance внутри определений. Группы уже
      # развёрнуты Builder.read_entities; max_depth ограничивает именно вложенные
      # компоненты, seen защищает от циклических определений.
      def append_realized(result, bag, matrix, depth, cache, seen)
        offset = result.points.length
        bag.points.each { |point| result.add_point(GN.transform_point(matrix.to_a, point)) }
        bag.faces.each { |loop| result.faces << loop.map { |index| offset + index } }
        bag.edges.each { |(a, b)| result.edges << [offset + a, offset + b] }
        return if depth <= 0

        bag.instances.each do |inst|
          definition = inst.definition
          next if definition.nil? || seen[definition]

          child = cache[definition] ||= begin
            per = GN::Geometry.new
            GN::Builder.read_entities(definition.entities, Geom::Transformation.new, per, 0)
            per
          end
          append_realized(result, child, matrix * inst.transformation, depth - 1,
                          cache, seen.merge(definition => true))
        end
      end
    end
  end
end
