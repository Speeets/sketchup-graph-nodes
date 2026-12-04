# frozen_string_literal: true

# Ноды выхода: единственная точка, где граф касается модели.
#
# Вывод всегда уходит в отдельный Group/ComponentInstance (см. GN::Builder),
# поэтому «липкая» геометрия SketchUp не срастается с моделью пользователя.

module GN
  module Nodes
    class GroupOutput < GN::Node
      register 'gn.output.group', label: 'Group Output', category: 'Выход', side_effects: true

      input 'geometry', type: :geometry, required: true, label: 'Геометрия'
      input 'name', type: :string, default: 'GN Output', label: 'Имя контейнера'
      input 'tag', type: :string, default: '', label: 'Слой/тег'
      output 'status', type: :status, label: 'Статус'
      output 'geometry', type: :geometry, label: 'Геометрия (транзит)'

      # Явные accessors важны при dev-перезагрузке: старая версия плагина могла
      # переопределить их на динамические порты Group Output подграфа.
      def input_defs
        self.class.inputs
      end

      def output_defs
        self.class.outputs
      end

      def compute(ctx)
        geometry = ctx.geometry('geometry')
        name     = ctx.string('name', 'GN Output')
        name     = "GraphNodes #{graph_id}" if name.strip.empty?

        if geometry.empty?
          # При переходе «непусто → пусто» прежний контейнер не должен
          # оставаться в модели. Dry-run ничего не удаляет.
          GN::Builder.erase_previous(ctx.model, graph_id, @id) unless ctx.dry_run?
          return {
            'status'   => "нода #{@id}: входная геометрия пуста — контейнер не создан",
            'geometry' => geometry
          }
        end

        summary = geometry.summary
        if ctx.dry_run?
          # Предпросмотр: считаем, но в модель не пишем.
          return {
            'status'   => "(предпросмотр) «#{name}»: экземпляров #{summary['instances']}, " \
                          "точек #{summary['points']}, граней #{summary['faces']}",
            'geometry' => geometry
          }
        end

        container = GN::Builder.write(
          geometry,
          graph_id: graph_id,
          node_id: @id,
          name: name,
          mode: param('mode', 'group'),
          layer: ctx.string('tag', '')
        )

        {
          'status'   => "«#{container.name}»: экземпляров #{summary['instances']}, " \
                        "точек #{summary['points']}, граней #{summary['faces']}, габарит #{bbox_text(summary)}",
          'geometry' => geometry
        }
      end

      private

      def graph_id
        @graph ? @graph.id : 'default'
      end

      def bbox_text(summary)
        bb = summary['bbox_mm']
        return 'нет' if bb.nil?

        "#{bb['min'].join('×')} → #{bb['max'].join('×')} мм"
      end
    end

    # Диогностический выход: ничего не пишет, только показывает сводку.
    # Полезен для отладки полей и масок без мусора в модели.
    class DebugOutput < GN::Node
      register 'gn.output.debug', label: 'Debug Output', category: 'Выход'

      input 'geometry', type: :geometry, label: 'Геометрия'
      input 'value', type: :any, default: '', label: 'Значение'
      output 'status', type: :status, label: 'Статус'

      def compute(ctx)
        lines = []
        geometry = ctx.get('geometry')
        lines << geometry.summary.inspect if geometry.is_a?(Geometry)
        value = ctx.get('value')
        lines << "value=#{value.is_a?(Field) ? 'Field' : value.inspect}" unless value.nil? || value.to_s.empty?
        message = lines.empty? ? 'пусто' : lines.join(' | ')
        GN.log(message)
        { 'status' => message }
      end
    end
  end
end
