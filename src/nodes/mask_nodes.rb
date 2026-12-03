# frozen_string_literal: true

# Маски: фильтрация геометрии булевым полем. Delete Geometry удаляет элементы,
# для которых маска ложна; топология (рёбра/грани) и атрибуты пересчитываются
# на новые индексы, поэтому следующие ноды видят уже отфильтрованный домен.

module GN
  module Nodes
    class DeleteGeometry < GN::Node
      register 'gn.geometry.delete', label: 'Delete Geometry (маска)', category: 'Геометрия',
        aliases: ['удалить', 'обрезка', 'отсечь'],
        description: 'Удаляет элементы домена по булевой маске.'

      input 'geometry', type: :geometry, required: true, label: 'Геометрия'
      input 'selection', type: :field_bool, default: true, label: 'Выбор (маска)'
      input 'invert', type: :bool, default: false, label: 'Инвертировать'
      output 'geometry', type: :geometry, label: 'Геометрия'
      output 'count', type: :int, label: 'Осталось элементов'

      def compute(ctx)
        source = ctx.geometry('geometry')
        mask   = ctx.field_bool('selection', true)
        invert = ctx.boolean('invert', false)

        result = GN::Geometry.new
        result.notes = source.notes.dup
        result.attributes = {}

        # Домен — точки, если они есть, иначе экземпляры (как element_count).
        # Если в геометрии есть и то и другое, маска относится к точкам:
        # экземпляры — это уже готовый результат, его не разрываем.
        if source.points.any?
          keep = selected_indices(source, mask, invert) do |index|
            ctx.sample(source, index)
          end
          remap = {}
          keep.each_with_index do |old_index, new_index|
            remap[old_index] = new_index
            result.add_point(source.points[old_index])
          end
          result.attributes = filter_attributes(source.attributes, keep)

          source.edges.each do |a, b|
            result.edges << [remap[a], remap[b]] if remap.key?(a) && remap.key?(b)
          end
          source.faces.each do |loop_indices|
            mapped = loop_indices.map { |index| remap[index] }
            result.faces << mapped if mapped.all?
          end

          unless source.instances.empty?
            result.instances = source.instances.dup
            result.notes << 'маска применена к точкам; экземпляры источника сохранены'
          end
        else
          keep = selected_indices(source, mask, invert) do |index|
            ctx.sample(source, index)
          end
          result.instances = keep.map { |index| source.instances[index] }
          result.attributes = filter_attributes(source.attributes, keep)
        end

        removed = source.element_count - result.element_count
        result.notes << "маска удалила #{removed} элементов" if removed.positive?
        { 'geometry' => result, 'count' => result.element_count }
      end

      private

      def selected_indices(source, mask, invert)
        values = Array.new(source.element_count) do |index|
          GN.truthy?(mask.sample(yield(index))) ? 1 : 0
        end
        GN::Native.mask_filter(values, invert)
      end

      # Атрибуты выровнены по домену: после удаления индексы «съезжают»,
      # поэтому массивы фильтруются теми же keep-индексами.
      def filter_attributes(attributes, keep)
        attributes.each_with_object({}) do |(name, values), acc|
          next unless values.respond_to?(:[])

          acc[name.to_s] = keep.map { |index| values[index] }
        end
      end
    end
  end
end
