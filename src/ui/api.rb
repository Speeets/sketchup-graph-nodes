# frozen_string_literal: true

# API-слой редактора графа. Работает без UI: его же вызывают тесты и консоль.
#
# Каждый метод принимает Hash и возвращает Hash вида {ok: ..., ...}, который
# сериализуется в JSON для JS-холста. Работает с рабочими копиями графов
# (GN::UI::Api.graphs); источник истины — AttributeDictionary модели, туда
# пишет save/apply.

module GN
  module UI
    module Api
      MUTATING = %w[set_param add_node remove_node link unlink rename_graph move_node rename_node
                    new_graph duplicate_graph remove_graph paste_nodes duplicate_nodes undo redo ungroup
                    insert_reroute move_nodes create_group remove_group update_group import_group].freeze

      HISTORY = %w[set_param add_node remove_node move_node link unlink rename_node
                   paste_nodes duplicate_nodes ungroup insert_reroute move_nodes].freeze

      # Единственный список команд, которые мост пропускает к Api. Всё, чего
      # здесь нет, возвращается как ошибка, а не как NoMethodError.
      COMMANDS = %w[node_types graphs graph state validate
                    set_param add_node remove_node move_node link unlink
                    rename_graph new_graph duplicate_graph remove_graph
                    apply preview hide_preview save reload
                    export import clear_output
                    groups create_group remove_group update_group
                    export_group import_group group_catalog
                    rename_node paste_nodes duplicate_nodes undo redo ungroup
                    insert_reroute move_nodes].freeze

      class << self
        def dispatch(command, payload)
          payload = {} if payload.nil?
          payload = payload.transform_keys(&:to_s) if payload.is_a?(Hash)

          return fail(unknown: "неизвестная команда: #{command}") unless COMMANDS.include?(command.to_s)

          ensure_groups
          history_target = HISTORY.include?(command.to_s) ? find_graph(payload['graph']) : nil
          before = history_target&.to_h
          result = send(command.to_s, payload)
          record_history(history_target, before, result) if before
          result
        rescue GN::Error => e
          fail(error: e.class.name.split('::').last, message: e.message)
        rescue StandardError => e
          fail(error: e.class.name.split('::').last, message: e.message,
               backtrace: Array(e.backtrace).first(3))
        end

        # --- чтение -------------------------------------------------------

        def node_types(_payload = {})
          visible = GN::Node.registry.values.reject do |klass|
            %w[gn.group gn.group.input gn.group.output].include?(klass.type_id.to_s)
          end
          grouped = visible.group_by(&:category)
          {
            'ok' => true,
            'categories' => grouped.keys.sort,
            'types' => visible.map(&:descriptor),
            'groups' => GN::GroupLibrary.all.map(&:summary)
          }
        end

        def graphs(_payload = {})
          graphs_payload
        end

        def graphs_payload(_payload = {})
          {
            'ok' => true,
            'graphs' => store.map { |graph| graph.to_h },
            'active' => store.first&.id,
            'state' => state_payload
          }
        end

        def graph(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?

          { 'ok' => true, 'graph' => target.to_h, 'problems' => target.validate }
        end

        def state(_payload = {})
          { 'ok' => true, 'state' => state_payload }
        end

        def validate(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?

          problems = target.validate
          { 'ok' => problems.empty?, 'problems' => problems, 'graph' => target.to_h }
        end

        # --- изменение ----------------------------------------------------

        def set_param(payload)
          target = find_graph(payload['graph'])
          node   = target&.nodes&.[](payload['node'].to_s)
          return fail(unknown: "нода не найдена: #{payload['node']}") if node.nil?

          node.set_param(payload['param'].to_s, payload['value'])
          if payload['quiet']
            # Живой предпросмотр: полный граф и validate на каждое движение
            # слайдера не нужны — ответ должен быть дешёвым.
            return { 'ok' => true }
          end
          ok_payload(target, note: "параметр #{payload['param']} обновлён")
        end

        def move_node(payload)
          target = find_graph(payload['graph'])
          node   = target&.nodes&.[](payload['node'].to_s)
          return fail(unknown: "нода не найдена: #{payload['node']}") if node.nil?

          node.position = [GN.num(payload['x']), GN.num(payload['y'])]
          { 'ok' => true, 'graph' => target.to_h }
        end

        # --- буфер, labels и история -----------------------------------------

        def rename_node(payload)
          target = find_graph(payload['graph'])
          node = target&.nodes&.[](payload['node'].to_s)
          return fail(unknown: "нода не найдена: #{payload['node']}") if node.nil?

          node.label = payload['name'].to_s.strip
          ok_payload(target, note: "нода #{node.id} переименована")
        end

        def paste_nodes(payload)
          target = find_graph(payload['graph'])
          ids = insert_nodes(target, payload['nodes'], payload['links'],
                             x: payload['x'], y: payload['y'])
          ok_payload(target, note: "вставлено нод: #{ids.length}").merge('new_ids' => ids)
        end

        def duplicate_nodes(payload)
          target = find_graph(payload['graph'])
          ids = Array(payload['nodes']).map(&:to_s)
          return fail(message: 'не выбраны ноды для дублирования') if ids.empty?

          selected = ids.map { |id| target.nodes[id] }.compact
          return fail(unknown: 'выбранные ноды не найдены') if selected.empty?
          source_nodes = selected.map(&:to_h)
          selected_ids = selected.map(&:id)
          links = target.links.select do |link|
            selected_ids.include?(link['from']['node']) && selected_ids.include?(link['to']['node'])
          end
          new_ids = insert_nodes(target, source_nodes, links, offset: [40, 40])
          ok_payload(target, note: "дублировано нод: #{new_ids.length}").merge('new_ids' => new_ids)
        end

        def undo(payload)
          target = find_graph(payload['graph'])
          history = history_for(target)
          raise GraphError, 'нет операций для отмены' if history[:index].negative?

          entry = history[:entries][history[:index]]
          restore_graph_snapshot(target, entry[:before])
          history[:index] -= 1
          ok_payload(target, note: 'отмена правки графа')
        end

        def redo(payload)
          target = find_graph(payload['graph'])
          history = history_for(target)
          raise GraphError, 'нет операций для повтора' if history[:index] + 1 >= history[:entries].length

          entry = history[:entries][history[:index] + 1]
          restore_graph_snapshot(target, entry[:after])
          history[:index] += 1
          ok_payload(target, note: 'повтор правки графа')
        end

        def ungroup(payload)
          target = find_graph(payload['graph'])
          group_node = target&.nodes&.[](payload['node'].to_s)
          return fail(unknown: "нода не найдена: #{payload['node']}") if group_node.nil?
          return fail(message: 'Ungroup доступен только для Group-ноды') unless group_node.class.type_id == 'gn.group'

          definition = group_node.group
          return fail(message: "группа не найдена: #{group_node.param('group')}") if definition.nil?

          before = target.to_h
          begin
            inner = definition.graph
            input_node = inner.nodes.values.find { |n| n.class.type_id == 'gn.group.input' }
            output_node = inner.nodes.values.find { |n| n.class.type_id == 'gn.group.output' }
            internal = inner.nodes.values.reject { |n| %w[gn.group.input gn.group.output].include?(n.class.type_id) }
            internal_ids = internal.map(&:id)
            links = inner.links.select do |link|
              internal_ids.include?(link['from']['node']) && internal_ids.include?(link['to']['node'])
            end
            external_in = target.links.select { |link| link['to']['node'] == group_node.id }
            external_out = target.links.select { |link| link['from']['node'] == group_node.id }
            mapped = insert_nodes(target, internal.map(&:to_h), links, offset: [0, 0])
            id_map = internal_ids.zip(mapped).to_h

            external_in.each do |outer|
              inner.links.each do |link|
                next unless input_node && link['from']['node'] == input_node.id &&
                            link['from']['port'] == outer['to']['port']

                target.link(outer['from']['node'], outer['from']['port'],
                            id_map[link['to']['node']], link['to']['port'])
              end
            end
            external_out.each do |outer|
              inner.links.each do |link|
                next unless output_node && link['to']['node'] == output_node.id &&
                            link['to']['port'] == outer['from']['port']

                target.link(id_map[link['from']['node']], link['from']['port'],
                            outer['to']['node'], outer['to']['port'])
              end
            end
            target.remove_node(group_node.id)
            target.order
          rescue StandardError
            restore_graph_snapshot(target, before)
            raise
          end
          ok_payload(target, note: "группа #{definition.id} развёрнута")
        end

        def move_nodes(payload)
          target = find_graph(payload['graph'])
          before = target.to_h
          begin
            Array(payload['moves']).each do |move|
              node = target.nodes[move['node'].to_s]
              raise GraphError, "нода не найдена: #{move['node']}" if node.nil?

              node.position = [GN.num(move['x']), GN.num(move['y'])]
            end
          rescue StandardError
            restore_graph_snapshot(target, before)
            raise
          end
          ok_payload(target, note: "перемещено нод: #{Array(payload['moves']).length}")
        end

        # Атомарная вставка Reroute в существующую связь: один вызов и один
        # шаг истории, без промежуточного состояния «вторая связь не создана».
        def insert_reroute(payload)
          target = find_graph(payload['graph'])
          from = payload['from'] || {}
          to = payload['to'] || {}
          before = target.to_h
          begin
            node = target.add_node('gn.utility.reroute',
                                   position: [GN.num(payload['x']), GN.num(payload['y'])])
            target.link(from['node'], from['port'], node.id, 'value')
            target.link(node.id, 'value', to['node'], to['port'])
            target.order
            ok_payload(target, note: 'Reroute вставлен').merge('new_ids' => [node.id])
          rescue StandardError
            restore_graph_snapshot(target, before)
            raise
          end
        end

        def add_node(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?

          node = target.add_node(payload['type'].to_s,
                                 id: payload['id'],
                                 params: payload['params'] || {},
                                 position: [GN.num(payload['x']), GN.num(payload['y'])])
          ok_payload(target, note: "нода #{node.id} добавлена")
        end

        def remove_node(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?

          target.remove_node(payload['node'].to_s)
          ok_payload(target, note: "нода #{payload['node']} удалена")
        end

        def link(payload)
          target = find_graph(payload['graph'])
          from   = payload['from'] || {}
          to     = payload['to'] || {}
          old_links = Marshal.load(Marshal.dump(target.links))
          begin
            target.link(from['node'], from['port'], to['node'], to['port'])
            target.order # цикл отклоняем атомарно: в модель он не попадёт
          rescue GN::CycleError
            target.instance_variable_set(:@links, old_links)
            target.invalidate_order!
            raise
          end
          ok_payload(target, note: "связь #{from['node']}.#{from['port']} → #{to['node']}.#{to['port']}")
        end

        def unlink(payload)
          target = find_graph(payload['graph'])
          target.unlink(payload['node'], payload['port'])
          ok_payload(target, note: "вход #{payload['node']}.#{payload['port']} освобождён")
        end

        def rename_graph(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?

          target.name = payload['name'].to_s
          # Для подграфа группы имя живёт в определении: синхронизируем его,
          # иначе палитра и Group-нода покажут старую подпись.
          group = GN::GroupLibrary.find_by_graph(target)
          group.name = target.name unless group.nil?
          persist unless group.nil?
          ok_payload(target, note: 'граф переименован')
        end

        # Новый граф: сразу с сеткой точек и выходом, чтобы кнопка «Применить»
        # дала результат без ручных связей.
        def new_graph(payload)
          name  = payload['name'].to_s
          name  = 'Новый граф' if name.empty?
          index = store.length + 1
          id    = (payload['id'].to_s.empty? ? "graph-#{index}" : payload['id'].to_s)
          id = "#{id}-#{index}" while store.any? { |graph| graph.id == id }

          graph = GN::Graph.new(id: id, name: name)
          grid  = graph.add_node('gn.points.grid', id: 'grid', position: [-260, 0],
                                 params: { 'count_x' => 4, 'count_y' => 4, 'dx' => 250.0, 'dy' => 250.0 })
          graph.add_node('gn.output.group', id: 'out', position: [180, 0],
                         params: { 'name' => "GraphNodes · #{name}", 'mode' => 'group' })
          graph.link('grid', 'geometry', 'out', 'geometry')
          store << graph
          { 'ok' => true, 'graph' => graph.to_h, 'graphs' => store.map(&:to_h), 'active' => graph.id,
            'problems' => graph.validate, 'note' => "граф #{graph.id} создан" }
        end

        def duplicate_graph(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?
          return fail(message: 'подграф группы нельзя дублировать как граф — дублируйте ноду Group') if target.id.to_s.start_with?('group:')

          copy = target.dup_graph
          base = "#{target.id}-copy"
          index = 1
          copy_id = base
          while store.any? { |graph| graph.id == copy_id }
            copy_id = "#{base}-#{index += 1}"
          end
          copy.id   = copy_id
          copy.name = "#{target.name} (копия)"
          store << copy
          { 'ok' => true, 'graph' => copy.to_h, 'graphs' => store.map(&:to_h), 'active' => copy.id,
            'note' => "копия #{copy.id}" }
        end

        # Удаляет граф из хранилища и его вывод из модели — одной операцией Undo.
        def remove_graph(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?
          return fail(message: 'подграф группы удаляется командой remove_group') if target.id.to_s.start_with?('group:')

          model   = Sketchup.active_model
          removed = 0
          model.start_operation('GraphNodes: удаление графа', true)
          begin
            target.nodes.each_value { |node| removed += GN::Builder.erase_previous(model, target.id, node.id) }
            store.delete(target)
            @caches&.delete(target.id)
            persist
            model.commit_operation
          rescue StandardError
            begin
              model.abort_operation
            rescue StandardError
              nil
            end
            @graphs = nil # перечитаем фактическое хранилище, не расходимся с ним
            raise
          end
          { 'ok' => true, 'removed_nodes' => removed, 'graphs' => store.map(&:to_h),
            'active' => store.first&.id, 'state' => state_payload,
            'note' => "граф #{target.id} удалён, контейнеров снято: #{removed}" }
        end

        # --- группы -------------------------------------------------------

        def groups(_payload = {})
          { 'ok' => true, 'groups' => GN::GroupLibrary.all.map(&:summary) }
        end

        # Создаёт Node Group из набора нод текущего графа: внешние входы/выходы
        # становятся портами интерфейса, а на холсте остаётся одна нода Group.
        def create_group(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?

          ids = Array(payload['nodes']).map(&:to_s)
          group = GN::GroupBuilder.create(target, ids,
                                         name: payload['name'], id: payload['id'])
          persist
          { 'ok' => true, 'graph' => target.to_h, 'problems' => target.validate,
            'group' => group.summary, 'groups' => GN::GroupLibrary.all.map(&:summary),
            'note' => "группа #{group.id} создана из #{ids.length} нод" }
        end

        def remove_group(payload)
          id = payload['group'].to_s
          group = GN::GroupLibrary.find(id)
          return fail(unknown: "группа не найдена: #{id}") if group.nil?

          used = store.select do |graph|
            graph.nodes.values.any? { |node| node.class.type_id == 'gn.group' && node.param('group').to_s == id }
          end
          return fail(message: "группа используется графами: #{used.map(&:id).join(', ')}") unless used.empty?

          GN::GroupLibrary.remove(id)
          @caches&.delete("group:#{id}")
          persist
          { 'ok' => true, 'groups' => GN::GroupLibrary.all.map(&:summary),
            'note' => "группа #{id} удалена" }
        end

        # Правка определения группы: имя и подписи интерфейсных портов.
        # Машинные имена портов не меняются — связи внутри подграфа и у
        # внешних Group-нод остаются валидными.
        def update_group(payload)
          group = GN::GroupLibrary.find(payload['group'])
          return fail(unknown: "группа не найдена: #{payload['group']}") if group.nil?

          group.update(name: payload['name'], inputs: payload['inputs'], outputs: payload['outputs'])
          persist
          { 'ok' => true, 'group' => group.summary, 'graph' => group.graph.to_h,
            'groups' => GN::GroupLibrary.all.map(&:summary),
            'note' => "группа #{group.id} обновлена" }
        end

        # Пакет группы: одно определение в JSON — для переиспользования
        # между моделями и обменом раскладками/фасадами.
        def export_group(payload)
          group = GN::GroupLibrary.find(payload['group'])
          return fail(unknown: "группа не найдена: #{payload['group']}") if group.nil?

          path = payload['path'].to_s
          return fail(message: 'не указан путь для экспорта') if path.empty?

          GN::Serializer.save_group_file(path, group)
          { 'ok' => true, 'path' => path, 'note' => "группа #{group.id} сохранена в #{path}" }
        end

        # Импорт пакета: id конфликтующей группы получает суффикс -1, -2...,
        # id внутреннего графа синхронизируется (group:<id>).
        def import_group(payload)
          path = payload['path'].to_s
          return fail(message: 'не указан файл') if path.empty? || !File.exist?(path)

          imported = GN::Serializer.load_group_files(path).map { |group| adopt_group(group) }
          persist
          { 'ok' => true, 'imported' => imported.map(&:summary),
            'groups' => GN::GroupLibrary.all.map(&:summary),
            'note' => "импортировано групп: #{imported.length}" }
        end

        # Каталог папки с пакетами групп: карточки файлов для UI
        # (имя, интерфейс, размер подграфа) без импорта в модель.
        def group_catalog(payload)
          dir = payload['dir'].to_s
          dir = File.join(GN::ROOT, 'examples', 'packages') if dir.empty?
          return fail(message: "папка не найдена: #{dir}") unless Dir.exist?(dir)

          { 'ok' => true, 'dir' => dir,
            'packages' => GN::Serializer.catalog_groups(dir) }
        end

        # --- выполнение ---------------------------------------------------

        def apply(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?
          return fail(message: 'подграф группы применяет родительский граф — нажмите Применить в нём') if target.id.to_s.start_with?('group:')

          target.validate!
          # Persist ДО пересборки: в 26.2 записи AttributeDictionary вне
          # start_operation создают собственные шаги Undo. Если сохранять после
          # commit, «один шаг Undo» снимет persist, а не контейнер. Граф уже
          # прошёл validate!, так что в модель не уходит невалидное состояние.
          persist
          report = GN::Evaluator.rebuild(target, cache: cache_for(target))
          { 'ok' => !!report['ok'], 'report' => report, 'text' => GN::Evaluator.format_report(report),
            'graph' => target.to_h, 'state' => state_payload }
        end

        def preview(payload)
          target = find_graph(payload['graph'])
          return fail(unknown: "граф не найден: #{payload['graph']}") if target.nil?
          return fail(message: 'подграф группы показывает родительский граф') if target.id.to_s.start_with?('group:')

          count, stats = GN::Preview.show_graph_with_stats(target, cache: cache_for(target))
          { 'ok' => true, 'shown' => count, 'cache' => stats,
            'text' => "Предпросмотр: #{count} элементов без записи в модель" }
        end

        def hide_preview(_payload = {})
          GN::Preview.hide
          { 'ok' => true, 'text' => 'Предпросмотр выключен' }
        end

        def clear_output(payload)
          target = find_graph(payload['graph'])
          return fail(message: 'у подграфа группы нет собственного вывода в модели') if target && target.id.to_s.start_with?('group:')
          model  = Sketchup.active_model
          model.start_operation('GraphNodes: удаление вывода', true)
          begin
            removed = target ? target.nodes.values.sum do |node|
                              GN::Builder.erase_previous(model, target.id, node.id)
                            end : 0
            model.commit_operation
          rescue StandardError
            begin
              model.abort_operation
            rescue StandardError
              nil
            end
            raise
          end
          { 'ok' => true, 'removed' => removed, 'state' => state_payload,
            'text' => "Удалено контейнеров: #{removed}" }
        end

        # --- хранение -----------------------------------------------------

        def save(_payload = {})
          count = persist
          { 'ok' => true, 'saved' => count, 'text' => "Графов сохранено в модели: #{count}" }
        end

        def reload(_payload = {})
          # Порядок важен: сначала новые определения, затем родительские графы.
          # GroupNode делает lookup без долгоживущей мемоизации, поэтому старые
          # подграфы не остаются привязанными к прежним объектам библиотеки.
          GN::GroupLibrary.clear
          GN::GroupLibrary.ensure_loaded(Sketchup.active_model)
          @graphs = GN::Serializer.load(Sketchup.active_model)
          @caches = {}
          @history = {}
          graphs_payload
        end

        def export(payload)
          path = payload['path'].to_s
          return fail(message: 'не указан путь для экспорта') if path.empty?

          graph = find_graph(payload['graph'])
          if graph
            GN::Serializer.save_json_file(path, graph)
          else
            GN::Serializer.export_model(Sketchup.active_model, path)
          end
          { 'ok' => true, 'path' => path, 'size' => (File.size(path) rescue nil) }
        end

        def import(payload)
          path = payload['path'].to_s
          return fail(message: 'не указан файл') if path.empty? || !File.exist?(path)

          graphs, groups = GN::Serializer.import_bundle(path)
          @caches = {}
          graphs.each do |graph|
            index = store.index { |existing| existing.id == graph.id }
            index ? store[index] = graph : store << graph
          end
          groups.each { |group| GN::GroupLibrary.add(group) }
          persist
          { 'ok' => true, 'graphs' => store.map(&:to_h), 'active' => store.first&.id,
            'state' => state_payload, 'groups' => GN::GroupLibrary.all.map(&:summary) }
        end

        private

        def history_for(target)
          @history ||= {}
          @history[target.id] ||= { entries: [], index: -1 }
        end

        def record_history(target, before, result)
          return unless result['ok']

          history = history_for(target)
          history[:entries] = history[:index] >= 0 ? history[:entries][0..history[:index]] : []
          after = target.to_h
          return if before == after

          history[:entries] << { before: before, after: after }
          history[:entries] = history[:entries].last(50)
          history[:index] = history[:entries].length - 1
        end

        def restore_graph_snapshot(target, snapshot)
          restored = Graph.from_h(snapshot)
          target.instance_variable_set(:@nodes, restored.nodes)
          target.instance_variable_set(:@links, restored.links)
          target.name = restored.name
          target.invalidate_order!
          target
        end

        def insert_nodes(target, source_nodes, source_links, x: nil, y: nil, offset: [40, 40])
          items = Array(source_nodes).map { |h| h.transform_keys(&:to_s) }
          raise GraphError, 'буфер пуст: нет нод для вставки' if items.empty?
          if items.any? { |nh| %w[gn.group.input gn.group.output].include?(nh['type'].to_s) }
            raise GraphError, 'служебные Group Input/Output копируются только через группу'
          end

          positions = items.map { |nh| nh['position'] || [0, 0] }
          min_x = positions.map { |p| GN.num(p[0]) }.min
          min_y = positions.map { |p| GN.num(p[1]) }.min
          mapping = {}
          items.each do |nh|
            position = nh['position'] || [0, 0]
            px = x.nil? ? GN.num(position[0]) + offset[0] : GN.num(x) + GN.num(position[0]) - min_x
            py = y.nil? ? GN.num(position[1]) + offset[1] : GN.num(y) + GN.num(position[1]) - min_y
            created = target.add_node(nh['type'], id: nh['id'], params: nh['params'] || {},
                                      position: [px.round, py.round], label: nh['label'])
            mapping[nh['id'].to_s] = created.id
          end
          Array(source_links).each do |link|
            from = link['from'] || link[:from]
            to = link['to'] || link[:to]
            next unless mapping[from['node'].to_s] && mapping[to['node'].to_s]

            target.link(mapping[from['node'].to_s], from['port'], mapping[to['node'].to_s], to['port'])
          end
          mapping.values
        end

        def store
          @graphs = GN::Serializer.load(Sketchup.active_model) if @graphs.nil?
          @graphs
        end

        def find_graph(id)
          return store.first if id.nil? || id.to_s.empty?

          key = id.to_s
          # group:<id> — внутренний граф Node Group: все команды редактирования
          # (set_param/link/move_node) работают с подграфом без дублирования.
          return GN::GroupLibrary.find(key.sub(/\Agroup:/, ''))&.graph if key.start_with?('group:')

          store.find { |graph| graph.id == key }
        end

        def persist
          if GN::Serializer.last_errors.any? || GN::Serializer.last_group_errors.any?
            raise GraphError, 'хранилище графов/групп повреждено — persist запрещён, исправьте JSON или восстановите копию'
          end

          count = GN::Serializer.dump(Sketchup.active_model, store)
          GN::Serializer.dump_groups(Sketchup.active_model, GN::GroupLibrary.all)
          count
        end

        # Группы читаются из модели один раз за сессию UiApi. Прямые тесты могут
        # добавить определение в GroupLibrary до первого dispatch — флаг loaded
        # уже стоит, поэтому хранилище не перезатрётся.
        def ensure_groups
          GN::GroupLibrary.ensure_loaded(Sketchup.active_model)
        end

        # Вписывает импортированное определение в библиотеку: при конфликте id
        # подбирает свободный суффикс и правяет id внутреннего графа.
        def adopt_group(group)
          base = group.id.to_s
          id   = base
          index = 1
          while GN::GroupLibrary.find(id)
            id = "#{base}-#{index}"
            index += 1
          end
          group.id = id
          group.graph.id = "group:#{id}"
          GN::GroupLibrary.add(group)
          group
        end

        # Персистентный кэш вычислений на граф: переносим его между preview и
        # apply, чтобы перетаскивание слайдера пересчитывало только «грязную»
        # ветку, а не весь граф.
        def cache_for(graph)
          @caches ||= {}
          @caches[graph.id] ||= GN::EvalCache.new
        end

        def ok_payload(target, note: nil)
          { 'ok' => true, 'graph' => target.to_h, 'problems' => target.validate, 'note' => note }
        end

        def state_payload
          model = Sketchup.active_model
          {
            'model' => File.basename((model.path rescue '').to_s),
            'su' => Sketchup.version.to_s,
            'root_entities' => model.entities.length,
            'managed' => model.entities.select { |entity| GN::Serializer.managed?(entity) }.map do |entity|
              { 'name' => entity.name.to_s,
                'instances' => (entity.entities.grep(Sketchup::ComponentInstance).length rescue 0) }
            end,
            'selection' => model.selection.length,
            'graphs' => store.map { |graph| { 'id' => graph.id, 'name' => graph.name,
                                              'nodes' => graph.nodes.length, 'links' => graph.links.length } },
            'preview' => GN::Preview.visible?
          }
        end

        def fail(extra)
          { 'ok' => false }.merge(extra.transform_keys(&:to_s))
        end
      end
    end
  end
end
