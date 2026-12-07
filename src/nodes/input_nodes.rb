# frozen_string_literal: true

# Ноды входа: выделение из модели, компонент по имени, примитивы, константы.

module GN
  module Nodes
    # Выделение / компонент из модели => Geometry.
    # Группы читаются как меш (без взрыва и без изменения модели), экземпляры
    # компонентов сохраняются как экземпляры.
    class ModelSelection < GN::Node
      register 'gn.input.selection', label: 'Selection (выделение)', category: 'Вход', model_dependent: true

      input 'use_selection', type: :bool, default: true, label: 'Брать выделение'
      input 'component', type: :component, default: '', label: 'Компонент (имя)'
      output 'geometry', type: :geometry, label: 'Геометрия'

      def compute(ctx)
        selection = ctx.model.selection
        if ctx.boolean('use_selection', true) && selection.length.positive?
          geometry = GN::Geometry.new
          GN::Builder.read_entities(selection.to_a, Geom::Transformation.new, geometry)
          return { 'geometry' => geometry } unless geometry.empty?
        end

        geometry = GN::Geometry.new
        definition = ctx.component('component')
        geometry.instances << GN::Instance.new(definition, Geom::Transformation.new, definition.name)
        { 'geometry' => geometry }
      end
    end

    # Компонент по имени => порт :component для Instance on Points.
    class ComponentInfo < GN::Node
      register 'gn.input.component', label: 'Component (по имени)', category: 'Вход', model_dependent: true,
        aliases: ['модель', 'кирпич', 'объект'],
        description: 'Компонент из модели по имени — источник экземпляров.'

      input 'name', type: :string, default: '', label: 'Имя компонента'
      output 'component', type: :component, label: 'Компонент'
      output 'name', type: :string, label: 'Имя'

      def compute(ctx)
        definition = ctx.component('name')
        { 'component' => definition, 'name' => definition.name.to_s }
      end
    end

    # Параметрический параллелепипед. Грани с внешней навигацией (CCW снаружи).
    class BoxPrimitive < GN::Node
      register 'gn.input.box', label: 'Box', category: 'Вход',
        aliases: ['кирпич', 'брус', 'панель', 'щит', 'куб'],
        description: 'Прямоугольный бокс — базовый примитив мебели (сиденье, царга, ножка).'

      input 'size_x', type: :length_mm, default: 100.0, label: 'Длина X, мм', min: 1, max: 5000, step: 1
      input 'size_y', type: :length_mm, default: 100.0, label: 'Ширина Y, мм', min: 1, max: 5000, step: 1
      input 'size_z', type: :length_mm, default: 100.0, label: 'Высота Z, мм', min: 1, max: 5000, step: 1
      input 'origin', type: :vector_mm, default: [0, 0, 0], label: 'Начало, мм'
      input 'instance', type: :bool, default: false, label: 'Как экземпляр'
      output 'geometry', type: :geometry, label: 'Геометрия'

      def side_effects?
        !!param('instance', false)
      end

      def compute(ctx)
        sx = ctx.length('size_x', 100.0)
        sy = ctx.length('size_y', 100.0)
        sz = ctx.length('size_z', 100.0)
        ox, oy, oz = ctx.vector('origin')
        sx = 1e-4 if sx.abs < 1e-4
        sy = 1e-4 if sy.abs < 1e-4
        sz = 1e-4 if sz.abs < 1e-4

        geometry = GN::Geometry.new
        [
          [ox,     oy,     oz], [ox + sx, oy,     oz], [ox + sx, oy + sy, oz], [ox,     oy + sy, oz],
          [ox,     oy,     oz + sz], [ox + sx, oy, oz + sz], [ox + sx, oy + sy, oz + sz], [ox, oy + sy, oz + sz]
        ].each { |point| geometry.add_point(point) }

        [
          [0, 3, 2, 1], # низ
          [4, 5, 6, 7], # верх
          [0, 1, 5, 4], # перед
          [1, 2, 6, 5], # право
          [2, 3, 7, 6], # зад
          [3, 0, 4, 7]  # лево
        ].each { |loop| geometry.add_face(loop) }

        { 'geometry' => instance_output(ctx, geometry, 'Box') }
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

    # Отдельная точка начала координат: подключается к origin примитивов.
    class OriginPoint < GN::Node
      register 'gn.input.origin', label: 'Origin (координаты)', category: 'Вход',
        aliases: ['начало', 'точка', 'position', 'origin', 'координаты', 'центр'],
        description: 'Точка начала координат X/Y/Z в мм для Box, Cylinder и других нод.'

      input 'x', type: :length_mm, default: 0.0, label: 'X, мм', min: -100_000, max: 100_000, step: 10
      input 'y', type: :length_mm, default: 0.0, label: 'Y, мм', min: -100_000, max: 100_000, step: 10
      input 'z', type: :length_mm, default: 0.0, label: 'Z, мм', min: -100_000, max: 100_000, step: 10
      output 'origin', type: :vector_mm, label: 'Начало, мм'

      def compute(ctx)
        # vector_mm передаёт миллиметры до границы входа Box/Cylinder;
        # ctx.length здесь не нужен — иначе получим двойную конверсию.
        { 'origin' => [ctx.number('x', 0.0), ctx.number('y', 0.0), ctx.number('z', 0.0)] }
      end
    end

    # Константа: число или вектор. Тип задаётся параметром, единицы — мм для вектора.
    class ValueConstant < GN::Node
      register 'gn.input.value', label: 'Value (число/вектор)', category: 'Вход'

      input 'number', type: :float, default: 0.0, label: 'Число'
      input 'vector', type: :vector_mm, default: [0, 0, 0], label: 'Вектор, мм'
      output 'float', type: :float, label: 'Число'
      output 'vector', type: :vector, label: 'Вектор (дюймы)'

      def compute(ctx)
        {
          'float'  => ctx.number('number', 0.0),
          'vector' => ctx.vector('vector')
        }
      end
    end
  end
end
