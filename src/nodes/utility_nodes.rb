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

    # Frame: визуальная рамка для организации графа, вычислений не выполняет.
    # Размеры хранятся в params (width/height в координатах холста), подпись —
    # в отдельном Node#label и не входит в cache signature.
    class FrameNode < GN::Node
      register 'gn.utility.frame', label: 'Frame', category: 'Утилиты',
        aliases: ['рамка', 'группа нод', 'комментарий'],
        description: 'Визуальная рамка вокруг нод; вычислений не выполняет.'

      def compute(_ctx)
        {}
      end
    end
  end
end
