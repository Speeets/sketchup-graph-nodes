# frozen_string_literal: true

# Демо-граф вертикального среза:
#   Component → Grid Points → Random(поворот) / Random+Map Range(масштаб)
#   → Instance on Points → Group Output
# Используется меню, тестами и примером JSON.

module GN
  module BuilderHelpers
    DEMO_GRAPH_ID = 'demo-scatter'
    DEMO_NODE_ID  = 'out'

    class << self
      def demo_graph(model: Sketchup.active_model, component_name: nil, origin_mm: [0, 0, 0],
                     cols: 5, rows: 3, step_mm: 250.0)
        name = component_name || GN.default_component_name(model)

        graph = Graph.new(id: DEMO_GRAPH_ID, name: 'Демо: массив на сетке')

        comp = graph.add_node('gn.input.component', id: 'comp', params: { 'name' => name.to_s },
                              position: [-520, -120])
        grid = graph.add_node('gn.points.grid', id: 'grid',
                              params: { 'count_x' => cols, 'count_y' => rows,
                                        'dx' => step_mm, 'dy' => step_mm,
                                        'origin' => origin_mm },
                              position: [-520, 120])
        rot  = graph.add_node('gn.math.random', id: 'rot',
                              params: { 'min' => -18.0, 'max' => 18.0, 'seed' => 7 },
                              position: [-260, 40])
        rnd  = graph.add_node('gn.math.random', id: 'rnd',
                              params: { 'min' => 0.0, 'max' => 1.0, 'seed' => 11 },
                              position: [-260, 220])
        map  = graph.add_node('gn.math.map_range', id: 'map',
                              params: { 'from_min' => 0.0, 'from_max' => 1.0,
                                        'to_min' => 0.7, 'to_max' => 1.3 },
                              position: [-20, 220])
        inst = graph.add_node('gn.instances.on_points', id: 'inst', position: [240, 60])
        out  = graph.add_node('gn.output.group', id: DEMO_NODE_ID,
                              params: { 'name' => 'GraphNodes · Демо массив' },
                              position: [520, 60])

        graph.link('comp', 'component', 'inst', 'instance')
        graph.link('grid', 'geometry', 'inst', 'points')
        graph.link('rot', 'vector', 'inst', 'rotation')
        graph.link('rnd', 'value', 'map', 'value')
        graph.link('map', 'field', 'inst', 'scale')
        graph.link('inst', 'geometry', 'out', 'geometry')

        graph
      end

      # Точка, где демо не накладывается на существующую геометрию: правее
      # габарита модели. Контейнеры, созданные графом, в расчёт не берутся.
      #
      # Geom::BoundingBox#add(entity) в 2026-м бросает исключение на части типов,
      # поэтому габарит собирается вручную по entity.bounds (мир для верхнего уровня).
      def clear_origin_mm(model, offset_mm = 1000.0)
        max_x = nil
        model.entities.each do |entity|
          next if GN::Serializer.managed?(entity)

          bounds = begin
            entity.bounds
          rescue StandardError
            next
          end
          next if bounds.nil? || bounds.empty?

          value = GN.to_mm(bounds.max.x)
          max_x = value if max_x.nil? || value > max_x
        end
        return [0.0, 0.0, 0.0] if max_x.nil?

        [max_x + offset_mm, 0.0, 0.0]
      end

      # Вспомогательный компонент-кирпичик для тестов: 100×50×30 мм, низ на Z=0.
      #
      # Определение не удаляем: ComponentDefinition#erase! падает, если
      # определение где-то использовано, и SketchUp сам дописывает суффиксы #N.
      # Поэтому определение ищем по базовому имени и при необходимости
      # перестраиваем его содержимое.
      def ensure_brick(model, name = 'GN_TEST_BRICK')
        definition = model.definitions.find { |d| d.name.to_s.split('#').first.casecmp?(name.to_s) }
        definition ||= model.definitions.add(name)

        entities = definition.entities
        return definition if entities.grep(Sketchup::Face).length >= 6

        entities.erase_entities(entities.to_a) unless entities.length.zero?
        sx = GN.mm(100.0)
        sy = GN.mm(50.0)
        sz = GN.mm(30.0)
        face = entities.add_face([0, 0, 0], [sx, 0, 0], [sx, sy, 0], [0, sy, 0])
        face.reverse! if face.normal.z < 0
        face.pushpull(sz)
        definition
      end
    end
  end
end
