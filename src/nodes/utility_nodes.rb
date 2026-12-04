# frozen_string_literal: true

# Небольшие вспомогательные ноды для читабельности и отладки графа.

module GN
  module Nodes
    # Reroute: проводит значение без изменений. Полезен как точка маршрутизации
    # длинной связи — аналог одноимённой ноды Blender Geometry Nodes.
    class Reroute < GN::Node
      register 'gn.utility.reroute', label: 'Reroute', category: 'Утилиты',
        aliases: ['маршрут', 'перенаправление', 'точка связи', 'провод'],
        description: 'Пропускает значение без изменений: помогает развести длинные связи.'

      input 'value', type: :any, default: nil, label: 'Вход'
      output 'value', type: :any, label: 'Выход'

      def compute(ctx)
        { 'value' => ctx.get('value') }
      end
    end
  end
end
