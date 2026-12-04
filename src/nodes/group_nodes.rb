# frozen_string_literal: true

# Ноды групп: внешний Group ссылается на определение из GroupLibrary, а внутри
# подграфа Group Input/Group Output переводят интерфейсные порты в обычный DAG.

module GN
  module Nodes
    class GroupNode < GN::Node
      register 'gn.group', label: 'Group (подграф)', category: 'Группы',
        aliases: ['нода группы', 'подграф', 'пресет', 'пакет'],
        description: 'Переиспользуемая группа нод с интерфейсом входов/выходов.'

      def group
        GN::GroupLibrary.find(param('group'))
      end

      def model_dependent?(seen = {})
        group ? group.model_dependent?(seen) : false
      end

      def side_effects?(seen = {})
        group ? group.side_effects?(seen) : false
      end

      def input_defs
        group ? group.inputs : []
      end

      def output_defs
        group ? group.outputs : []
      end

      def config_problems
        return [] unless param('group').to_s.empty? || group.nil?

        ["нода #{@id}: группа «#{param('group')}» не найдена"]
      end

      # Любая правка подграфа меняет revision группы, а значит и подпись
      # внешнего Group-нода: кэш не вернёт устаревший результат.
      def cache_revision(_run)
        group ? group.revision : nil
      end

      def compute(ctx)
        definition = group
        raise GraphError, "нода #{@id}: группа «#{param('group')}» не найдена" if definition.nil?

        input_node  = definition.graph.nodes.values.find { |node| node.class.type_id == 'gn.group.input' }
        output_node = definition.graph.nodes.values.find { |node| node.class.type_id == 'gn.group.output' }
        raise GraphError, "группа «#{definition.id}» не содержит Group Output" if output_node.nil?

        values = definition.inputs.each_with_object({}) do |port, acc|
          name = port['name']
          external = @graph.input_link(@id, name) || has_param?(name)
          targets = input_node ? definition.graph.links.select do |link|
            link['from']['node'] == input_node.id && link['from']['port'] == name
          end : []
          customized = targets.any? do |link|
            target_node = definition.graph.nodes[link['to']['node']]
            target_node && target_node.has_param?(link['to']['port'])
          end

          if external
            acc[name] = ctx.get(name)
          elsif customized
            # Прямая правка внутри подграфа важнее default интерфейса.
            acc[name] = nil
          else
            acc[name] = port['default']
          end
        end

        inner_run = GN::Run.new(definition.graph, ctx.model, {},
                                dry: ctx.dry_run?,
                                overrides: input_node ? { input_node.id => values } : {})
        outputs = inner_run.node_outputs(output_node)

        definition.outputs.each_with_object({}) do |port, acc|
          acc[port['name']] = outputs[port['name']]
        end
      end
    end

    class GroupInput < GN::Node
      register 'gn.group.input', label: 'Group Input', category: 'Группы'

      def group
        GN::GroupLibrary.find_by_graph(@graph)
      end

      def output_defs
        group ? group.inputs : []
      end

      def compute(_ctx)
        raise GraphError, "нода #{@id}: Group Input выполняется только через ноду Group"
      end
    end

    class GroupOutputNode < GN::Node
      register 'gn.group.output', label: 'Group Output', category: 'Группы'

      def group
        GN::GroupLibrary.find_by_graph(@graph)
      end

      def input_defs
        group ? group.outputs : []
      end

      def compute(ctx)
        input_defs.each_with_object({}) do |port, acc|
          acc[port['name']] = ctx.get(port['name'])
        end
      end
    end
  end
end
