# frozen_string_literal: true

# Запись геометрии в модель SketchUp.
#
# Ключевое правило «липкой» геометрии: весь вывод живёт в ОТДЕЛЬНОМ Group
# (или ComponentInstance), созданный заново на каждой пересборке. В корень
# модели попадает только этот контейнер — соседние грани пользователя не
# разрезаются. Объединение с окружением — отдельная операция/нода, не побочный
# эффект записи.

module GN
  module Builder
    MAX_DEPTH = 3 # глубина рекурсии при чтении вложенных групп/экземпляров

    class << self
      # Пишет геометрию в модель, предварительно удалив предыдущий вывод
      # этой же ноды. Возвращает созданный контейнер.
      def write(geometry, graph_id:, node_id:, name: 'GN Output', mode: 'group', layer: nil)
        model = Sketchup.active_model
        erase_previous(model, graph_id, node_id)

        container =
          if mode.to_s == 'component'
            model.entities.add_instance(unique_definition(model, graph_id, node_id, name),
                                        Geom::Transformation.new)
          else
            model.entities.add_group
          end

        container.name = name.to_s
        container.set_attribute(GN::DICT, 'graph_id', graph_id)
        container.set_attribute(GN::DICT, 'out_node', node_id)
        container.set_attribute(GN::DICT, 'written_at', Time.now.to_i)

        entities = container.is_a?(Sketchup::ComponentInstance) ? container.definition.entities : container.entities
        write_faces(entities, geometry)
        write_edges(entities, geometry)
        write_vertices(entities, geometry)
        write_instances(entities, geometry, graph_id: graph_id, node_id: node_id)

        apply_layer(container, layer)
        container
      end

      # Создаёт/переиспользует определение для instance-примитива и записывает
      # геометрию в него. Вызывается только при apply, не в dry-run.
      def definition_from_geometry(geometry, graph_id:, node_id:, name:)
        definition = unique_definition(Sketchup.active_model, graph_id, node_id, name)
        entities = definition.entities
        write_faces(entities, geometry)
        write_edges(entities, geometry)
        write_vertices(entities, geometry)
        write_instances(entities, geometry, graph_id: graph_id, node_id: node_id)
        definition
      end

      # Удаляет контейнеры, которые GraphNodes создал для этой пары (граф, нода).
      # Снимаем снимок до удаления: erase! может инвалидировать живой итератор
      # Entities, из-за чего часть контейнеров осталась бы в модели.
      def erase_previous(model, graph_id, node_id)
        removed = 0
        model.entities.to_a.each do |entity|
          next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
          next unless entity.get_attribute(GN::DICT, 'graph_id') == graph_id.to_s
          next unless entity.get_attribute(GN::DICT, 'out_node') == node_id.to_s

          entity.erase!
          removed += 1
        end
        removed
      end

      # Чтение геометрии из произвольного Entities-контекста (для ноды Selection
      # и Realize Instances). Только чтение, модель не меняется.
      def read_entities(entities, transformation, geometry, depth = 0)
        return geometry if depth > GN::Builder::MAX_DEPTH

        index_by_point = {}
        local_matrix   = transformation.to_a

        entities.each do |entity|
          case entity
          when Sketchup::Edge
            next unless entity.valid?

            ia = point_index(geometry, index_by_point, local_matrix, entity.start.position)
            ib = point_index(geometry, index_by_point, local_matrix, entity.end.position)
            geometry.edges << [ia, ib] if ia != ib
          when Sketchup::Face
            next unless entity.valid?

            loop_pts = entity.outer_loop.vertices.map do |vertex|
              point_index(geometry, index_by_point, local_matrix, vertex.position)
            end
            geometry.faces << loop_pts if loop_pts.length >= 3
          when Sketchup::ComponentInstance
            next unless entity.valid?

            world = transformation * entity.transformation
            geometry.instances << GN::Instance.new(entity.definition, world, entity.name.to_s)
          when Sketchup::Group
            next unless entity.valid?

            read_entities(entity.entities, transformation * entity.transformation, geometry, depth + 1)
          end
        end
        geometry
      end

      # ---- внутренние помощники ----

      private

      def point_key(point)
        point.map { |v| v.round(7) } # 1e-7" — существенно тоньше допуска SketchUp 1e-3"
      end

      # Кэш индексов точек: одна и та же координата => один индекс.
      def point_index(geometry, cache, matrix, position)
        key = point_key(GN.transform_point(matrix, position.to_a))
        cache[key] ||= begin
          geometry.add_point(key)
          geometry.points.length - 1
        end
      end

      def write_faces(entities, geometry)
        geometry.faces.each do |loop|
          pts = loop.map { |i| geometry.points[i] }
          next if pts.any?(&:nil?)
          next if pts.length < 3

          begin
            face = entities.add_face(pts)
            next if face.nil? || !face.valid?
          rescue StandardError
            next # вырожденная грань — пропускаем, а не роняем весь граф
          end
        end
      end

      def write_edges(entities, geometry)
        geometry.edges.each do |(ia, ib)|
          a = geometry.points[ia]
          b = geometry.points[ib]
          next if a.nil? || b.nil?
          next if (a[0] - b[0]).abs < 1e-6 && (a[1] - b[1]).abs < 1e-6 && (a[2] - b[2]).abs < 1e-6

          begin
            entities.add_line(a, b)
          rescue StandardError
            next
          end
        end
      end

      # Точки без рёбер/граней — это «облако точек»: рисуем вершины (add_cpoint),
      # они не создают липкой геометрии и служат визуальным маркером домена.
      def write_vertices(entities, geometry)
        used = {}
        geometry.edges.each { |(a, b)| used[a] = true; used[b] = true }
        geometry.faces.each { |loop| loop.each { |i| used[i] = true } }
        return if used.empty? && geometry.instances.any?

        geometry.points.each_with_index do |point, index|
          next if used[index]

          begin
            entities.add_cpoint(point)
          rescue StandardError
            next
          end
        end
      end

      def write_instances(entities, geometry, graph_id: nil, node_id: nil)
        geometry.instances.each do |inst|
          next if inst.definition.nil?

          begin
            instance = entities.add_instance(inst.definition, inst.transformation)
            instance.name = inst.name if inst.name && !inst.name.empty?
            if graph_id && node_id
              instance.set_attribute(GN::DICT, 'graph_id', graph_id)
              instance.set_attribute(GN::DICT, 'out_node', node_id)
            end
          rescue StandardError
            next
          end
        end
      end

      def apply_layer(container, layer)
        return if layer.nil? || layer.to_s.empty?

        model = Sketchup.active_model
        target = model.layers[layer.to_s] || model.layers.add(layer.to_s)
        container.layer = target
      rescue StandardError
        nil
      end

      def unique_definition(model, graph_id, node_id, name)
        base = "#{name} ##{graph_id}-#{node_id}"
        key  = "#{graph_id}:#{node_id}"
        definition = model.definitions[base] || model.definitions.add(base)
        owner = definition.get_attribute(GN::DICT, 'output_key')

        # Пользовательская копия разделяет определение с выводом. Не редактируем
        # её: текущему выводу выделяем собственную версию, копия остаётся как есть.
        # Контейнеры самого GraphNodes не считаются пользовательскими копиями.
        user_instances = definition.instances.reject { |inst| inst.get_attribute(GN::DICT, 'out_node') }
        if owner == key && user_instances.any?
          suffix = 2
          suffix += 1 while model.definitions["#{base} ##{suffix}"]
          definition = model.definitions.add("#{base} ##{suffix}")
          owner = nil
        end
        if owner && owner != key
          raise GraphError, "определение «#{base}» занято другим выводом GraphNodes"
        end

        # Переиспользуем только доказуемо наше определение и полностью
        # перезаписываем его содержимое — иначе повторный apply накапливает меш.
        definition.set_attribute(GN::DICT, 'output_key', key)
        entities = definition.entities
        entities.erase_entities(entities.to_a) unless entities.length.zero?
        definition
      end
    end
  end
end
