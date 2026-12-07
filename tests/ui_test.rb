# frozen_string_literal: true

# Тесты слоя редактора (GN::UI::Api + окно). Запускается внутри SketchUp:
#
#   load 'D:/test/gn_nodes/gn_nodes.rb'
#   load 'D:/test/gn_nodes/tests/ui_test.rb'
#   puts JSON.pretty_generate(GN::UiTest.run)
#
# Тестирует ровно те же команды, которые шлёт JS-холст, поэтому окно для
# большинства проверок не нужно. Модель не сохраняется: в конце тесты удаляют
# свои графы из хранилища и свой вывод из модели.
#
# Проверка DOM-состояния страницы асинхронная (CEF грузится отдельно), она в
# GN::UiTest.dom_verdict — её вызывает GN::Report.write вторым шагом.

require 'json'

module GN
  module UiTest
    SCRATCH = 'gn-ui-test'.freeze

    class << self
      def run(model: Sketchup.active_model)
        results = []
        api = GN::UI::Api
        baseline = root_total(model)
        signature = user_geometry_signature(model)

        check(results, '01_реестр_команд') do
          unknown = api.dispatch('нет_такой_команды', {})
          raise 'неизвестная команда не отклонена' if unknown['ok'] || unknown['unknown'].to_s.empty?

          missing = GN::UI::Api::COMMANDS.reject { |cmd| api.respond_to?(cmd, true) }
          raise "команды нет в Api: #{missing.join(', ')}" unless missing.empty?

          declared = %w[node_types graphs graph state validate set_param add_node remove_node
                        move_node link unlink rename_graph new_graph duplicate_graph remove_graph
                        apply preview hide_preview save reload export import clear_output
                        groups create_group remove_group update_group export_group import_group
                        group_catalog rename_node paste_nodes duplicate_nodes undo redo ungroup
                        insert_reroute move_nodes]
          extra = GN::UI::Api::COMMANDS - declared
          raise "в списке команд есть лишнее: #{extra.join(', ')}" unless extra.empty?

          { 'commands' => GN::UI::Api::COMMANDS.length, 'unknown_rejected' => true }
        end

        check(results, '02_дескрипторы_палитры') do
          payload = api.dispatch('node_types', {})
          types = payload['types'] || []
          raise "типов меньше 20: #{types.length}" if types.length < 20

          ids = types.map { |t| t['type'] }
          raise 'дубли типов в палитре' if ids.uniq.length != ids.length

          broken = types.reject do |t|
            t['type'].to_s.start_with?('gn.') && !t['label'].to_s.empty? &&
              !t['category'].to_s.empty? && t['inputs'].is_a?(Array) && t['outputs'].is_a?(Array) &&
              (t['inputs'] + t['outputs']).all? { |p| p['name'] && p['label'] && p['type'] }
          end
          raise "битые дескрипторы: #{broken.map { |t| t['type'] }}" unless broken.empty?

          { 'types' => types.length, 'categories' => payload['categories'].length }
        end

        check(results, '03_чтение_модели_и_статус') do
          payload = api.dispatch('reload', {})
          raise 'reload не вернул графы' unless payload['graphs'].is_a?(Array)

          payload['graphs'].each do |graph|
            raise "граф без id/nodes/links: #{graph.keys}" unless graph['id'] && graph['nodes'] && graph['links']
          end

          state = payload['state'] || {}
          needed = %w[model su root_entities managed selection graphs preview]
          lack = needed - state.keys
          raise "в статусе нет полей: #{lack.join(', ')}" unless lack.empty?

          { 'graphs' => payload['graphs'].length, 'state_keys' => state.keys.sort }
        end

        scratch = nil
        check(results, '04_новый_граф') do
          payload = api.dispatch('new_graph', { 'name' => 'Тест UI' })
          raise 'new_graph не прошёл' unless payload['ok']
          raise 'граф не стал активным' unless payload['active'] == payload['graph']['id']
          raise 'проблемы у нового графа' unless payload['problems'].to_a.empty?
          raise 'в новом графе нет ноды выхода' unless payload['graph']['nodes'].any? { |n| n['type'] == 'gn.output.group' }
          raise 'связь grid → out не создана' if payload['graph']['links'].empty?

          scratch = api.send(:find_graph, payload['graph']['id'])
          scratch.id = SCRATCH
          { 'nodes' => payload['graph']['nodes'].length, 'links' => payload['graph']['links'].length,
            'graphs' => payload['graphs'].length }
        end

        check(results, '05_параметры_связи_и_типы') do
          set = api.dispatch('set_param', { 'graph' => SCRATCH, 'node' => 'grid', 'param' => 'count_x', 'value' => 3 })
          raise 'set_param count_x не прошёл' unless set['ok']
          set2 = api.dispatch('set_param', { 'graph' => SCRATCH, 'node' => 'grid', 'param' => 'count_y', 'value' => 2 })
          raise 'set_param count_y не прошёл' unless set2['ok']
          params = set2['graph']['nodes'].find { |n| n['id'] == 'grid' }['params']
          raise "параметры не применились: #{params.values_at('count_x', 'count_y')}" if params['count_x'] != 3 || params['count_y'] != 2

          bad = api.dispatch('link', { 'graph' => SCRATCH,
                                       'from' => { 'node' => 'out', 'port' => 'status' },
                                       'to' => { 'node' => 'grid', 'port' => 'dx' } })
          raise 'несовместимая ссылка не отклонена' if bad['ok']
          raise "ожидался PortError, получен #{bad['error']}" unless bad['error'] == 'PortError'

          move = api.dispatch('move_node', { 'graph' => SCRATCH, 'node' => 'grid', 'x' => -400, 'y' => 40 })
          raise 'move_node не прошёл' unless move['ok']
          raise 'позиция не сохранилась' unless move['graph']['nodes'].find { |n| n['id'] == 'grid' }['position'] == [-400, 40]

          rename = api.dispatch('rename_graph', { 'graph' => SCRATCH, 'name' => 'Тест UI (переименован)' })
          raise 'rename_graph не прошёл' unless rename['ok']

          { 'grid' => [params['count_x'], params['count_y']], 'port_error' => bad['message'].to_s[0, 60] }
        end

        check(results, '06_применение_из_ui') do
          applied = api.dispatch('apply', { 'graph' => SCRATCH })
          raise "apply не прошёл: #{applied['message'] || applied['error']}" unless applied['ok']

          containers = managed_containers(model, SCRATCH)
          raise "контейнеров не один: #{containers.length}" if containers.length != 1

          points = containers.first.entities.grep(Sketchup::ConstructionPoint).length
          raise "точек не 6: #{points}" if points != 6
          raise 'в отчёте нет числа 6' unless applied['text'].to_s.include?('6')
          raise 'state.managed не показывает контейнер' if applied['state']['managed'].empty?

          bb = containers.first.bounds
          sx = GN.to_mm(bb.max.x - bb.min.x)
          sy = GN.to_mm(bb.max.y - bb.min.y)
          raise "габарит не в мм: #{sx.round(1)}×#{sy.round(1)}" if (sx - 500).abs > 0.5 || (sy - 250).abs > 0.5

          { 'points' => points, 'bbox_mm' => [sx.round(1), sy.round(1)],
            'text' => applied['text'].to_s.lines.first.to_s.strip[0, 70] }
        end

        check(results, '07_идемпотентность_apply') do
          2.times { api.dispatch('apply', { 'graph' => SCRATCH }) }
          containers = managed_containers(model, SCRATCH)
          raise "контейнеров накопилось: #{containers.length}" if containers.length != 1
          raise 'контейнер не имеет entityID' if containers.first.entityID.zero?

          { 'containers' => containers.length,
            'points' => containers.first.entities.grep(Sketchup::ConstructionPoint).length }
        end

        check(results, '08_ошибка_ноды_откат') do
          error_id = 'gn-ui-test-err'
          created = api.dispatch('new_graph', { 'id' => error_id, 'name' => 'Тест ошибки' })
          raise 'тестовый граф ошибки не создан' unless created['ok']

          api.dispatch('add_node', { 'graph' => error_id, 'type' => 'gn.input.component', 'id' => 'comp', 'x' => -700, 'y' => 240 })
          api.dispatch('add_node', { 'graph' => error_id, 'type' => 'gn.instances.on_points', 'id' => 'inst', 'x' => -180, 'y' => 240 })
          api.dispatch('unlink', { 'graph' => error_id, 'node' => 'out', 'port' => 'geometry' })
          api.dispatch('set_param', { 'graph' => error_id, 'node' => 'comp', 'param' => 'name', 'value' => 'GN_НЕТ_ТАКОГО' })
          api.dispatch('link', { 'graph' => error_id, 'from' => { 'node' => 'comp', 'port' => 'component' },
                                 'to' => { 'node' => 'inst', 'port' => 'instance' } })
          api.dispatch('link', { 'graph' => error_id, 'from' => { 'node' => 'grid', 'port' => 'geometry' },
                                 'to' => { 'node' => 'inst', 'port' => 'points' } })
          api.dispatch('link', { 'graph' => error_id, 'from' => { 'node' => 'inst', 'port' => 'geometry' },
                                 'to' => { 'node' => 'out', 'port' => 'geometry' } })

          applied = api.dispatch('apply', { 'graph' => error_id })
          raise 'apply с битым компонентом должен упасть' if applied['ok']
          message = (applied['message'] || applied['text']).to_s
          raise 'в ответе нет текста ошибки' if message.empty?
          raise 'в отчёте нет имени ноды comp' unless message.include?('comp')
          raise 'частичный вывод остался в модели' if managed_containers(model, error_id).any?

          api.dispatch('remove_graph', { 'graph' => error_id })
          { 'error' => message.lines.first.to_s.strip[0, 90], 'containers_left' => managed_containers(model, error_id).length }
        end

        check(results, '09_связь_заменяет_связь') do
          box = api.dispatch('add_node', { 'graph' => SCRATCH, 'type' => 'gn.input.box', 'id' => 'box', 'x' => -700, 'y' => 0 })
          raise 'box не добавлен' unless box['ok']
          first = api.dispatch('link', { 'graph' => SCRATCH, 'from' => { 'node' => 'grid', 'port' => 'geometry' },
                                         'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'первая связь не создана' unless first['ok']
          second = api.dispatch('link', { 'graph' => SCRATCH, 'from' => { 'node' => 'box', 'port' => 'geometry' },
                                          'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'вторая связь не заменила первую' unless second['ok']

          into = second['graph']['links'].select { |l| l['to']['node'] == 'out' && l['to']['port'] == 'geometry' }
          raise "на входе больше одной связи: #{into.length}" if into.length != 1
          raise 'ссылка ведёт не на box' unless into.first['from']['node'] == 'box'

          applied = api.dispatch('apply', { 'graph' => SCRATCH })
          raise 'apply с box не прошёл' unless applied['ok']
          container = managed_containers(model, SCRATCH).first
          raise 'контейнер после box не найден' if container.nil?
          faces = container.entities.grep(Sketchup::Face).length
          raise "граней не 6: #{faces}" if faces != 6
          raise "мусор с сетки остался: #{container.entities.grep(Sketchup::ConstructionPoint).length}" if container.entities.grep(Sketchup::ConstructionPoint).length.positive?

          unlinked = api.dispatch('unlink', { 'graph' => SCRATCH, 'node' => 'out', 'port' => 'geometry' })
          raise 'unlink не сработал' unless unlinked['ok']
          raise 'связь осталась' if unlinked['graph']['links'].any? { |l| l['to']['node'] == 'out' }
          raise 'unlink не показал проблему обязательного входа' if unlinked['problems'].to_a.empty?

          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => 'box' })
          relinked = api.dispatch('link', { 'graph' => SCRATCH, 'from' => { 'node' => 'grid', 'port' => 'geometry' },
                                            'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'grid → out не восстановился' unless relinked['ok']
          raise 'граф снова невалиден' unless relinked['problems'].to_a.empty?

          { 'links_per_input' => into.length, 'faces_after_box' => faces,
            'problems_after_unlink' => unlinked['problems'].length }
        end

        copy = nil
        check(results, '10_копия_графа') do
          dup = api.dispatch('duplicate_graph', { 'graph' => SCRATCH })
          raise 'duplicate_graph не прошёл' unless dup['ok']
          raise 'id копии совпадает с оригиналом' if dup['graph']['id'] == SCRATCH
          raise 'копия не стала активной' unless dup['active'] == dup['graph']['id']
          raise 'в копии другое число нод' unless dup['graph']['nodes'].length == api.send(:find_graph, SCRATCH).nodes.length

          removed = api.dispatch('remove_graph', { 'graph' => dup['graph']['id'] })
          raise 'remove_graph копии не прошёл' unless removed['ok']
          raise 'копия осталась в хранилище' if removed['graphs'].any? { |g| g['id'] == dup['graph']['id'] }

          copy = dup['graph']['id']
          { 'copy_id' => copy, 'graphs_after' => removed['graphs'].length }
        end

        check(results, '11_экспорт_импорт_файла') do
          path = File.join(ENV['TEMP'] || Dir.tmpdir, 'gn_ui_graph.json')
          exported = api.dispatch('export', { 'graph' => SCRATCH, 'path' => path })
          raise 'экспорт не прошёл' unless exported['ok']
          raise 'файл пустой' if exported['size'].to_i < 100

          dumped = api.send(:find_graph, SCRATCH).to_h
          api.dispatch('remove_graph', { 'graph' => SCRATCH })
          imported = api.dispatch('import', { 'path' => path })
          raise 'импорт не прошёл' unless imported['ok']
          restored = imported['graphs'].find { |g| g['id'] == SCRATCH }
          raise 'граф не восстановился из файла' if restored.nil?
          raise 'round-trip изменил граф' unless restored == dumped

          scratch = api.send(:find_graph, SCRATCH)
          { 'bytes' => exported['size'], 'nodes' => restored['nodes'].length, 'identical' => true }
        end

        check(results, '12_хранение_в_модели') do
          saved = api.dispatch('save', {})
          raise 'save не прошёл' unless saved['ok']
          raw = model.attribute_dictionary(GN::DICT, false)
          raise "словарь #{GN::DICT} не создан" if raw.nil?
          payload = raw[GN::Serializer.key]
          raise "ключ #{GN::Serializer.key} пустой" if payload.to_s.empty?
          raise 'тестового графа нет в модели' unless payload.include?(SCRATCH)

          reloaded = api.dispatch('reload', {})
          raise 'после reload графа нет' unless reloaded['graphs'].any? { |g| g['id'] == SCRATCH }
          { 'bytes' => payload.to_s.length, 'graphs' => reloaded['graphs'].length }
        end

        check(results, '13_предпросмотр_без_записи') do
          before = root_total(model)
          shown = api.dispatch('preview', { 'graph' => SCRATCH })
          raise 'preview не прошёл' unless shown['ok']
          raise 'предпросмотр пустой' if shown['shown'].to_i.zero?
          raise 'preview записал в модель: %+d' % (root_total(model) - before) if root_total(model) != before
          raise 'оверлей не включён' unless GN::Preview.visible?

          hidden = api.dispatch('hide_preview', {})
          raise 'hide_preview не прошёл' unless hidden['ok']
          raise 'предпросмотр остался видимым' if GN::Preview.visible?

          { 'shown' => shown['shown'], 'root_delta' => 0 }
        end

        check(results, '13b_кэш_предпросмотра') do
          # Кэш прогрелся предыдущим preview: повторный прогон не должен
          # пересчитывать неизменившиеся ветки.
          again = api.dispatch('preview', { 'graph' => SCRATCH })
          raise 'повторный preview не прошёл' unless again['ok']
          stats = again['cache'] || {}
          raise "нет статистики кэша: #{again.keys}" if stats.empty?
          raise "повторный preview без попаданий: #{stats.inspect}" if stats['hits'].to_i.zero?
          raise "повторный preview пересчитал всё: #{stats.inspect}" if stats['evaluated'].to_i > 1

          api.dispatch('hide_preview', {})
          { 'hits' => stats['hits'], 'evaluated' => stats['evaluated'] }
        end

        check(results, '13c_диапазоны_слайдеров') do
          types = api.dispatch('node_types', {})['types']
          grid = types.find { |t| t['type'] == 'gn.points.grid' }
          port = grid && grid['inputs'].find { |p| p['name'] == 'count_x' }
          raise 'у grid.count_x нет min/max/step' unless port && port['min'] && port['max'] && port['step']

          box = types.find { |t| t['type'] == 'gn.input.box' }
          size = box && box['inputs'].find { |p| p['name'] == 'size_z' }
          raise 'у box.size_z нет диапазона' unless size && size['min'] == 1 && size['max'] == 5000

          sliders = types.sum { |t| (t['inputs'] || []).count { |p| p.key?('min') && p.key?('max') } }
          raise 'под слайдеры размечено меньше 12 портов' if sliders < 12

          { 'slider_ports' => sliders }
        end

        check(results, '13d_тихий_set_param') do
          quiet = api.dispatch('set_param', { 'graph' => SCRATCH, 'node' => 'grid',
                                              'param' => 'count_x', 'value' => 4, 'quiet' => true })
          raise 'quiet set_param не прошёл' unless quiet['ok']
          raise "quiet вернул полный граф: #{quiet.keys}" if quiet['graph'] || quiet['problems']

          full = api.dispatch('set_param', { 'graph' => SCRATCH, 'node' => 'grid',
                                             'param' => 'count_x', 'value' => 3 })
          params = full['graph']['nodes'].find { |n| n['id'] == 'grid' }['params']
          raise "quiet-значение не применилось: #{params['count_x']}" unless params['count_x'] == 3

          { 'quiet_payload' => quiet.keys }
        end

        group_id = nil
        grp_node = nil
        check(results, '13e_создание_группы') do
          box = api.dispatch('add_node', { 'graph' => SCRATCH, 'type' => 'gn.input.box',
                                           'id' => 'box_group', 'x' => -700, 'y' => 260 })
          raise 'box для группы не добавлен' unless box['ok']
          linked = api.dispatch('link', { 'graph' => SCRATCH,
                                          'from' => { 'node' => 'box_group', 'port' => 'geometry' },
                                          'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'box не подключён к выходу' unless linked['ok']

          created = api.dispatch('create_group', { 'graph' => SCRATCH, 'nodes' => ['box_group'],
                                                   'name' => 'Тестовая группа' })
          raise "create_group не прошёл: #{created['message'] || created['error']}" unless created['ok']

          group_id = created['group']['id']
          grp_node = created['graph']['nodes'].find do |node|
            node['type'] == 'gn.group' && node['params']['group'] == group_id
          end
          raise 'в group node нет ссылки на группу' if grp_node.nil?
          raise 'у группы нет выхода geometry' unless created['group']['outputs'].any? { |p| p['name'] == 'out_box_group_geometry' }

          listed = api.dispatch('groups', {})['groups']
          raise 'группа не появилась в groups' unless listed.any? { |g| g['id'] == group_id }

          applied = api.dispatch('apply', { 'graph' => SCRATCH })
          raise "apply через группу не прошёл: #{applied['message'] || applied['error']}" unless applied['ok']
          container = managed_containers(model, SCRATCH).first
          raise 'контейнер группы не найден' if container.nil?
          faces = container.entities.grep(Sketchup::Face).length
          raise "граней через группу: #{faces}, ожидалось 6" unless faces == 6

          cleared = api.dispatch('clear_output', { 'graph' => SCRATCH })
          raise 'clear_output после группы не прошёл' unless cleared['ok']
          raise 'контейнер группы не удалён' if managed_containers(model, SCRATCH).any?

          { 'group' => group_id, 'inputs' => created['group']['inputs'].length,
            'outputs' => created['group']['outputs'].length, 'faces' => faces }
        end

        check(results, '13f_редактирование_группы') do
          inner_id = "group:#{group_id}"

          inner = api.dispatch('graph', { 'graph' => inner_id })
          raise "подграф группы не открыт: #{inner['message'] || inner['error']}" unless inner['ok']
          ids = inner['graph']['nodes'].map { |n| n['id'] }
          raise "в подграфе нет нод: #{ids}" unless (ids - ['group_in', 'group_out', 'box_group']).empty?

          param = api.dispatch('set_param', { 'graph' => inner_id, 'node' => 'box_group',
                                              'param' => 'size_x', 'value' => 200.0 })
          raise "set_param в подграфе не прошёл: #{param['message'] || param['error']}" unless param['ok']
          changed = param['graph']['nodes'].find { |n| n['id'] == 'box_group' }['params']['size_x']
          raise "размер не применён: #{changed}" unless changed.to_f == 200.0

          renamed = api.dispatch('rename_graph', { 'graph' => inner_id, 'name' => 'Группа (правка)' })
          raise 'rename_graph подграфа не прошёл' unless renamed['ok']
          listed = api.dispatch('groups', {})['groups']
          entry = listed.find { |g| g['id'] == group_id }
          raise "группа не переименована: #{entry && entry['name']}" unless entry && entry['name'] == 'Группа (правка)'

          port_name = entry['outputs'].first['name']
          upd = api.dispatch('update_group', { 'group' => group_id,
                                               'outputs' => [{ 'name' => port_name, 'label' => 'Габарит' }] })
          raise "update_group не прошёл: #{upd['message'] || upd['error']}" unless upd['ok']
          label = upd['group']['outputs'].find { |p| p['name'] == port_name }['label']
          raise "подпись порта не обновлена: #{label}" unless label == 'Габарит'

          # Групповые ноды не управляются командами графа напрямую.
          %w[duplicate_graph remove_graph apply preview clear_output].each do |cmd|
            guarded = api.dispatch(cmd, { 'graph' => inner_id })
            raise "#{cmd} не защищён для подграфа" if guarded['ok']
          end

          # Изменения внутри подграфа видны родителю: apply даёт box 200×100×100.
          applied = api.dispatch('apply', { 'graph' => SCRATCH })
          raise "apply после правки подграфа: #{applied['message'] || applied['error']}" unless applied['ok']
          container = managed_containers(model, SCRATCH).first
          raise 'контейнер не найден' if container.nil?
          bbox = container.bounds
          dx_mm = GN.to_mm(bbox.width)
          raise "ширина через группу #{dx_mm.round(1)} мм вместо 200" unless (dx_mm - 200.0).abs < 0.01
          raise 'граней не 6' unless container.entities.grep(Sketchup::Face).length == 6

          cleared = api.dispatch('clear_output', { 'graph' => SCRATCH })
          raise 'clear_output после правки группы не прошёл' unless cleared['ok']

          { 'inner_nodes' => ids.length, 'rename' => entry['name'],
            'label' => label, 'width_mm' => dx_mm.round(1), 'guards' => 5 }
        end

        imported_id = nil
        check(results, '13g_пакет_группы') do
          path = File.join(ENV['TEMP'] || Dir.tmpdir, "gn_group_package_#{group_id}.json")

          exported = api.dispatch('export_group', { 'group' => group_id, 'path' => path })
          raise "export_group не прошёл: #{exported['message'] || exported['error']}" unless exported['ok']
          raise 'файл пакета не записан' unless File.exist?(path)

          imported = api.dispatch('import_group', { 'path' => path })
          raise "import_group не прошёл: #{imported['message'] || imported['error']}" unless imported['ok']
          imported_id = imported['imported'].first['id']
          raise "ожидан суффикс -1: #{imported_id}" unless imported_id == "#{group_id}-1"

          src = api.dispatch('groups', {})['groups'].find { |g| g['id'] == group_id }
          dst = imported['imported'].first
          raise 'интерфейс пакета не совпал' unless dst['inputs'] == src['inputs'] && dst['outputs'] == src['outputs']
          raise 'подпись порта потерялась' unless dst['outputs'].first['label'] == 'Габарит'

          inner = api.dispatch('graph', { 'graph' => "group:#{imported_id}" })
          raise 'подграф импортированной группы не открыт' unless inner['ok']
          raise "graph.id не синхронизирован: #{inner['graph']['id']}" unless inner['graph']['id'] == "group:#{imported_id}"

          # Импортированная группа рабочая: вторая Group-нода считает её подграф.
          usage = api.dispatch('add_node', { 'graph' => SCRATCH, 'type' => 'gn.group',
                                             'id' => 'grp_copy', 'x' => -700, 'y' => 480,
                                             'params' => { 'group' => imported_id } })
          raise 'Group-нода для пакета не добавлена' unless usage['ok']
          linked = api.dispatch('link', { 'graph' => SCRATCH,
                                          'from' => { 'node' => 'grp_copy', 'port' => dst['outputs'].first['name'] },
                                          'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'пакет не подключён к выходу' unless linked['ok']
          applied = api.dispatch('apply', { 'graph' => SCRATCH })
          raise "apply через пакет: #{applied['message'] || applied['error']}" unless applied['ok']
          faces = managed_containers(model, SCRATCH).first.entities.grep(Sketchup::Face).length
          raise "граней через пакет: #{faces}" unless faces == 6

          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => 'grp_copy' })
          # Возвращаем выход на исходную Group-ноду: remove_node снял бы
          # единственную связь out.geometry и следующий apply не прошёл бы.
          api.dispatch('unlink', { 'graph' => SCRATCH, 'node' => 'out', 'port' => 'geometry' })
          restored_link = api.dispatch('link', { 'graph' => SCRATCH,
                                                 'from' => { 'node' => grp_node['id'], 'port' => dst['outputs'].first['name'] },
                                                 'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'связь с исходной группой не восстановлена' unless restored_link['ok']
          cleared = api.dispatch('clear_output', { 'graph' => SCRATCH })
          raise 'clear_output после пакета не прошёл' unless cleared['ok']
          File.unlink(path) if File.exist?(path)
          { 'path_written' => true, 'new_id' => imported_id, 'faces' => faces }
        end

        check(results, '13h_каталог_групп') do
          # Самоочистка следов прерванных прогонов: id из примера не должен
          # висеть в библиотеке или модели.
          GN::GroupLibrary.all.map(&:id).grep(/\Aexample-grid(-\d+)?\z/).each do |id|
            api.dispatch('remove_group', { 'group' => id })
          end

          missing = api.dispatch('group_catalog', { 'dir' => File.join(SCRATCH, 'нет-такой-папки') })
          raise 'несуществующая папка не отклонена' if missing['ok']

          catalog = api.dispatch('group_catalog', {})
          raise "group_catalog не прошёл: #{catalog['message'] || catalog['error']}" unless catalog['ok']
          entry = catalog['packages'].find { |p| File.basename(p['file']) == 'example-grid.json' }
          raise "пример пакета не в каталоге: #{catalog['packages'].map { |p| p['file'] }}" if entry.nil?
          raise 'пакет помечен невалидным' unless entry['valid']
          raise "интерфейс каталога: #{entry['inputs'].length}/#{entry['outputs'].length}" unless entry['inputs'].length == 3 && entry['outputs'].length == 1
          raise "подграф в карточке: #{entry['nodes']}" unless entry['nodes'] == 3 && entry['links'] == 4

          imported = api.dispatch('import_group', { 'path' => entry['file'] })
          raise "импорт из каталога: #{imported['message'] || imported['error']}" unless imported['ok']
          new_id = imported['imported'].first['id']
          raise "ожидан id из файла: #{new_id}" unless new_id == 'example-grid'

          # Повторный импорт того же файла — суффикс, а не замена.
          again = api.dispatch('import_group', { 'path' => entry['file'] })
          raise 'повторный импорт не прошёл' unless again['ok']
          second_id = again['imported'].first['id']
          raise "дубликат каталога: #{second_id}" unless second_id == 'example-grid-1'

          [new_id, second_id].each do |id|
            removed = api.dispatch('remove_group', { 'group' => id })
            raise "remove_group #{id} не прошёл" unless removed['ok']
          end

          { 'dir' => File.basename(catalog['dir']), 'entry' => entry['id'],
            'inputs' => entry['inputs'].length, 'duplicate' => second_id }
        end

        check(results, '13i_пакет_мебели') do
          # Самоочистка следов прерванных прогонов.
          GN::GroupLibrary.all.map(&:id).grep(/\Afurniture-stool(-\d+)?\z/).each do |id|
            api.dispatch('remove_group', { 'group' => id })
          end

          catalog = api.dispatch('group_catalog', {})
          entry = catalog['packages'].find { |p| File.basename(p['file']) == 'furniture-stool.json' }
          raise 'пакет tables/stool не в каталоге' if entry.nil?
          raise 'пакет невалиден' unless entry['valid']
          raise "интерфейс табурета: #{entry['inputs'].length}" unless entry['inputs'].length == 5

          imported = api.dispatch('import_group', { 'path' => entry['file'] })
          raise "import_group: #{imported['message'] || imported['error']}" unless imported['ok']
          stool_id = imported['imported'].first['id']
          raise "импорт не создал табурет: #{stool_id}" unless stool_id.start_with?('furniture-stool')

          # Нода группы в рабочий граф: 4 ножки + сиденье -> one output.
          grp = api.dispatch('add_node', { 'graph' => SCRATCH, 'type' => 'gn.group',
                                           'params' => { 'group' => stool_id } })
          raise 'add_node группы не прошёл' unless grp['ok']
          grp_node = grp['graph']['nodes'].find { |n| n['type'] == 'gn.group' && n['params']['group'] == stool_id }
          raise 'нода группы не найдена в графе' if grp_node.nil?
          api.dispatch('unlink', { 'graph' => SCRATCH, 'node' => 'out', 'port' => 'geometry' })
          linked = api.dispatch('link', { 'graph' => SCRATCH,
                                          'from' => { 'node' => grp_node['id'], 'port' => 'geometry' },
                                          'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'связь с выходом не прошла' unless linked['ok']

          applied = api.dispatch('apply', { 'graph' => SCRATCH })
          raise "apply: #{applied['report'].inspect}" unless applied['ok']
          containers = managed_containers(model, SCRATCH)
          faces = containers.sum { |c| c.entities.grep(Sketchup::Face).length }
          # 5 боксов (сиденье + 4 ножки) = 30 граней; SketchUp склеивает
          # компланарные стыки ножек с сиденьем — допускаем ±5 граней.
          # Габарит 320x320x480 мм проверяется строго ниже.
          raise "граней табурета: #{faces}" unless (30..35).cover?(faces)
          bb = containers.first.bounds
          dims = [GN.to_mm(bb.max.x - bb.min.x), GN.to_mm(bb.max.y - bb.min.y), GN.to_mm(bb.max.z - bb.min.z)].map { |v| v.round(1) }
          raise "габарит: #{dims.inspect}" unless dims == [320.0, 320.0, 480.0]

          # Правка входа группы через подграф меняет габарит.
          inner = api.dispatch('set_param', { 'graph' => "group:#{stool_id}", 'node' => 'top',
                                              'param' => 'size_z', 'value' => 80.0 })
          raise 'set_param подграфа не прошёл' unless inner['ok']
          tall = api.dispatch('apply', { 'graph' => SCRATCH })
          raise 'apply после правки не прошёл' unless tall['ok']
          bb2 = managed_containers(model, SCRATCH).first.bounds
          dims2 = [GN.to_mm(bb2.max.x - bb2.min.x), GN.to_mm(bb2.max.y - bb2.min.y), GN.to_mm(bb2.max.z - bb2.min.z)].map { |v| v.round(1) }
          raise "габарит после правки: #{dims2.inspect}" unless dims2 == [320.0, 320.0, 520.0]

          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => grp_node['id'] })
          api.dispatch('unlink', { 'graph' => SCRATCH, 'node' => 'out', 'port' => 'geometry' })
          restored = api.dispatch('link', { 'graph' => SCRATCH,
                                            'from' => { 'node' => 'grid', 'port' => 'geometry' },
                                            'to' => { 'node' => 'out', 'port' => 'geometry' } })
          raise 'связь grid->out не восстановлена' unless restored['ok']
          cleared = api.dispatch('clear_output', { 'graph' => SCRATCH })
          raise 'clear_output не прошёл' unless cleared['ok']
          removed = api.dispatch('remove_group', { 'group' => stool_id })
          raise 'remove_group не прошёл' unless removed['ok']

          { 'stool_id' => stool_id, 'faces' => faces, 'bbox_mm' => dims, 'bbox_tall_mm' => dims2 }
        end

        check(results, '14_один_шаг_undo_на_apply') do
          api.dispatch('apply', { 'graph' => SCRATCH })
          before = managed_containers(model, SCRATCH).map(&:entityID)
          raise 'до отмены контейнера нет' if before.empty?

          Sketchup.undo
          after = managed_containers(model, SCRATCH)
          raise 'undo снял не нашу операцию: контейнеров осталось %d' % after.length unless after.empty?

          restored = api.dispatch('apply', { 'graph' => SCRATCH })
          raise 'повторный apply после undo не прошёл' unless restored['ok']
          { 'undone_containers' => before.length, 'rebuilt' => managed_containers(model, SCRATCH).length }
        end

        check(results, '15_окно_редактора') do
          dialog = GN::UI::Dialog.show
          raise 'окно не открылось' if dialog.nil? || !dialog.visible?
          raise 'файл интерфейса не найден' unless File.exist?(GN::UI::Dialog::HTML)

          assets = ['graph_editor.html', 'app.js', 'styles.css', 'mock_bridge.js', 'mock_types.js'].map do |file|
            [file, File.exist?(File.join(GN::UI::Dialog::UI_DIR, file))]
          end
          missing = assets.reject { |_file, exist| exist }.map(&:first)
          raise "нет файлов интерфейса: #{missing.join(', ')}" unless missing.empty?

          # Маркеры полировки холста: множественное выделение, рамка, drag связи.
          app = File.read(File.join(GN::UI::Dialog::UI_DIR, 'app.js'))
          html = File.read(File.join(GN::UI::Dialog::UI_DIR, 'graph_editor.html'))
          %w[state.sel marquee linkDraft completeLink TYPE_COLORS jsCompatible
             state.collapsed renderMinimap adv-toggle badge openNodeSearch autoLayout
             insertReroute link-hit scheduleSave].each do |marker|
            raise "app.js не содержит #{marker}" unless app.include?(marker)
          end
          raise 'нет div#marquee в разметке' unless html.include?('id="marquee"')
          raise 'нет Blender Add Node поиска' unless html.include?('id="node-search"')
          raise 'нет кнопки авто-раскладки' unless html.include?('id="btn-layout"')

          # Мок — generated-файл: он не должен отставать от registry или
          # случайно подменять каноническое демо последним графом пользователя.
          snapshot = File.read(File.join(GN::UI::Dialog::UI_DIR, 'mock_types.js'))
          types_json = snapshot[/window\.GN_MOCK_TYPES = (.*?);\nwindow\.GN_MOCK_(?:GROUPS|GRAPH)/m, 1]
          graph_json = snapshot[/window\.GN_MOCK_GRAPH = (.*);\s*\z/m, 1]
          raise 'mock_types.js не парсится' if types_json.nil? || graph_json.nil?
          expected = JSON.parse(JSON.generate(GN::DevTools.visible_types))
          raise 'mock_types.js отстал от реестра нод — перегенерируйте dump_snapshot' unless JSON.parse(types_json) == expected
          raise 'в mock попал не канонический demo-scatter' unless JSON.parse(graph_json)['id'] == 'demo-scatter'

          { 'visible' => true, 'assets' => assets.length,
            'bridge_commands' => GN::UI::Dialog.commands.length,
            'js_errors' => GN::UI::Dialog.client_errors.length }
        end

        check(results, '16_изолированность_модели') do
          containers = managed_containers(model, SCRATCH)
          inside = containers.sum { |container| container.entities.length }
          delta = root_total(model) - baseline
          raise "в корень попало лишнее: %+d при контейнерах %d" % [delta, containers.length] if delta > containers.length
          raise 'наша геометрия не спрятана в контейнер' if inside.zero?
          raise 'геометрия пользователя изменилась' unless user_geometry_signature(model) == signature

          { 'root_delta' => delta, 'inside_container' => inside, 'user_geometry_untouched' => true }
        end

        check(results, '16b_цикл_не_сохраняется') do
          added = api.dispatch('add_node', { 'graph' => SCRATCH, 'type' => 'gn.geometry.transform', 'id' => 'cycle-test' })
          raise 'нода для цикла не добавлена' unless added['ok']
          api.dispatch('link', { 'graph' => SCRATCH,
                                 'from' => { 'node' => 'grid', 'port' => 'geometry' },
                                 'to' => { 'node' => 'cycle-test', 'port' => 'geometry' } })
          before = api.dispatch('graph', { 'graph' => SCRATCH })['graph']['links'].length
          rejected = api.dispatch('link', { 'graph' => SCRATCH,
                                            'from' => { 'node' => 'cycle-test', 'port' => 'geometry' },
                                            'to' => { 'node' => 'cycle-test', 'port' => 'geometry' } })
          raise 'self-loop не отклонён' if rejected['ok'] || rejected['error'] != 'CycleError'
          after = api.dispatch('graph', { 'graph' => SCRATCH })['graph']['links'].length
          raise 'битая связь осталась в рабочем графе' unless after == before
          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => 'cycle-test' })

          { 'rejected' => rejected['error'], 'links_unchanged' => true }
        end

        check(results, '16c_clipboard_history_labels') do
          base = api.dispatch('graph', { 'graph' => SCRATCH })['graph']['nodes'].length
          duplicated = api.dispatch('duplicate_nodes', { 'graph' => SCRATCH, 'nodes' => ['grid'] })
          raise "duplicate_nodes: #{duplicated['message'] || duplicated['error']}" unless duplicated['ok']
          new_id = duplicated['new_ids'].first
          raise 'дубликат получил тот же id' if new_id == 'grid'
          raise 'дубликат не добавлен' unless duplicated['graph']['nodes'].length == base + 1

          undone = api.dispatch('undo', { 'graph' => SCRATCH })
          raise 'undo дубликата не прошёл' unless undone['ok'] && undone['graph']['nodes'].length == base
          redone = api.dispatch('redo', { 'graph' => SCRATCH })
          raise 'redo дубликата не прошёл' unless redone['ok'] && redone['graph']['nodes'].length == base + 1
          api.dispatch('undo', { 'graph' => SCRATCH })

          source = api.dispatch('graph', { 'graph' => SCRATCH })['graph']['nodes'].find { |n| n['id'] == 'grid' }
          pasted = api.dispatch('paste_nodes', { 'graph' => SCRATCH, 'nodes' => [source], 'links' => [],
                                                'x' => 400, 'y' => 500 })
          raise "paste_nodes: #{pasted['message'] || pasted['error']}" unless pasted['ok']
          pasted_id = pasted['new_ids'].first
          pasted_node = pasted['graph']['nodes'].find { |n| n['id'] == pasted_id }
          raise "позиция вставки: #{pasted_node['position']}" unless pasted_node['position'] == [400, 500]

          renamed = api.dispatch('rename_node', { 'graph' => SCRATCH, 'node' => pasted_id, 'name' => 'Моя нода' })
          label = renamed['graph']['nodes'].find { |n| n['id'] == pasted_id }['label']
          raise "label не сохранён: #{label}" unless label == 'Моя нода'
          api.dispatch('undo', { 'graph' => SCRATCH })
          api.dispatch('redo', { 'graph' => SCRATCH })
          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => pasted_id })

          # Параметры дубликата независимы от оригинала (Cylinder из bug-report).
          iso = api.dispatch('add_node', { 'graph' => SCRATCH, 'type' => 'gn.primitives.cylinder',
                                          'id' => 'iso_cyl', 'params' => { 'radius' => 30.0, 'origin' => [60, 60, 0] } })
          raise 'исходный Cylinder не добавлен' unless iso['ok']
          iso_dup = api.dispatch('duplicate_nodes', { 'graph' => SCRATCH, 'nodes' => ['iso_cyl'] })
          iso_id = iso_dup['new_ids'].first
          api.dispatch('set_param', { 'graph' => SCRATCH, 'node' => iso_id, 'param' => 'radius', 'value' => 45.0 })
          api.dispatch('set_param', { 'graph' => SCRATCH, 'node' => iso_id, 'param' => 'origin', 'value' => [1140, 60, 0] })
          nodes_now = api.dispatch('graph', { 'graph' => SCRATCH })['graph']['nodes']
          original_params = nodes_now.find { |n| n['id'] == 'iso_cyl' }['params']
          duplicate_params = nodes_now.find { |n| n['id'] == iso_id }['params']
          raise "оригинал изменился вслед за копией: #{original_params}" unless original_params['radius'] == 30.0 && original_params['origin'] == [60, 60, 0]
          raise "копия не изменилась: #{duplicate_params}" unless duplicate_params['radius'] == 45.0 && duplicate_params['origin'] == [1140, 60, 0]
          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => 'iso_cyl' })
          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => iso_id })

          { 'duplicate' => new_id, 'paste_position' => [400, 500], 'label' => label, 'params_isolated' => true }
        end

        check(results, '16d_ungroup') do
          added = api.dispatch('add_node', { 'graph' => SCRATCH, 'type' => 'gn.group',
                                            'params' => { 'group' => group_id } })
          raise 'group node для ungroup не добавлена' unless added['ok']
          node_id = added['graph']['nodes'].find { |n| n['type'] == 'gn.group' && n['params']['group'] == group_id }['id']
          api.dispatch('unlink', { 'graph' => SCRATCH, 'node' => 'out', 'port' => 'geometry' })
          api.dispatch('link', { 'graph' => SCRATCH, 'from' => { 'node' => node_id, 'port' => 'out_box_group_geometry' },
                                 'to' => { 'node' => 'out', 'port' => 'geometry' } })
          expanded = api.dispatch('ungroup', { 'graph' => SCRATCH, 'node' => node_id })
          raise "ungroup: #{expanded['message'] || expanded['error']}" unless expanded['ok']
          types = expanded['graph']['nodes'].map { |n| n['type'] }
          raise 'развёрнутая Group-нода осталась' if expanded['graph']['nodes'].any? { |n| n['id'] == node_id }
          raise 'внутренняя box-нода не восстановлена' unless expanded['graph']['nodes'].any? { |n| n['id'] == 'box_group' }

          applied = api.dispatch('apply', { 'graph' => SCRATCH })
          raise "apply после ungroup: #{applied['message'] || applied['error']}" unless applied['ok']
          container = managed_containers(model, SCRATCH).first
          width = GN.to_mm(container.bounds.width)
          raise "ширина после ungroup: #{width}" unless (width - 200.0).abs < 0.01
          api.dispatch('clear_output', { 'graph' => SCRATCH })

          { 'expanded_nodes' => types.length, 'width_mm' => width.round(1) }
        end

        check(results, '16e_reroute_batch') do
          before = api.dispatch('graph', { 'graph' => SCRATCH })['graph']['links'].length
          inserted = api.dispatch('insert_reroute', { 'graph' => SCRATCH,
                                                      'from' => { 'node' => 'grid', 'port' => 'geometry' },
                                                      'to' => { 'node' => 'out', 'port' => 'geometry' },
                                                      'x' => 40, 'y' => 80 })
          raise "insert_reroute: #{inserted['message'] || inserted['error']}" unless inserted['ok']
          reroute = inserted['new_ids'].first
          links = inserted['graph']['links']
          raise 'исходная связь не заменена' unless links.length == before + 1
          raise 'Reroute не стоит между grid и out' unless links.any? { |l| l['from']['node'] == 'grid' && l['to']['node'] == reroute } &&
                                                             links.any? { |l| l['from']['node'] == reroute && l['to']['node'] == 'out' }

          undone = api.dispatch('undo', { 'graph' => SCRATCH })
          raise 'undo Reroute не прошёл' unless undone['ok'] && undone['graph']['nodes'].none? { |n| n['id'] == reroute }
          api.dispatch('redo', { 'graph' => SCRATCH })

          moved = api.dispatch('move_nodes', { 'graph' => SCRATCH, 'moves' => [
            { 'node' => 'grid', 'x' => -400, 'y' => 100 },
            { 'node' => reroute, 'x' => 40, 'y' => 100 }
          ] })
          raise "move_nodes: #{moved['message'] || moved['error']}" unless moved['ok']
          grid_pos = moved['graph']['nodes'].find { |n| n['id'] == 'grid' }['position']
          rr_pos = moved['graph']['nodes'].find { |n| n['id'] == reroute }['position']
          raise 'batch positions не применены' unless grid_pos == [-400, 100] && rr_pos == [40, 100]
          api.dispatch('undo', { 'graph' => SCRATCH })
          api.dispatch('remove_node', { 'graph' => SCRATCH, 'node' => reroute })

          { 'reroute' => reroute, 'batch_positions' => [grid_pos, rr_pos] }
        end

        check(results, '17_уборка_за_собой') do
          removed = api.dispatch('remove_graph', { 'graph' => SCRATCH })
          raise 'remove_graph не прошёл' unless removed['ok']
          raise 'вывод графа не удалён' if managed_containers(model, SCRATCH).any?

          if group_id
            group_removed = api.dispatch('remove_group', { 'group' => group_id })
            raise "remove_group не прошёл: #{group_removed['message'] || group_removed['error']}" unless group_removed['ok']
            raise 'группа осталась в библиотеке' if group_removed['groups'].any? { |g| g['id'] == group_id }
          end
          if imported_id
            second = api.dispatch('remove_group', { 'group' => imported_id })
            raise "remove_group пакета не прошёл: #{second['message'] || second['error']}" unless second['ok']
            raise 'пакет остался в библиотеке' if second['groups'].any? { |g| g['id'] == imported_id }
          end

          left = api.dispatch('save', {})
          raise 'сохранение хранилища не прошлось' unless left['ok']
          still = GN::Serializer.load(model).map(&:id)
          raise "тестовый граф остался в модели: #{still}" if still.include?(SCRATCH)
          still_groups = GN::Serializer.load_groups(model).map(&:id)
          raise "тестовая группа осталась в модели: #{still_groups}" if group_id && still_groups.include?(group_id)
          raise 'корень не вернулся к исходному размеру: %+d' % (root_total(model) - baseline) if root_total(model) > baseline

          { 'root_after' => root_total(model), 'root_before' => baseline, 'graphs_left' => still.length,
            'groups_left' => still_groups.length }
        end

        check(results, '18_удаление_последнего_графа') do
          # Изолированно подменяем рабочий список Api; исходное хранилище
          # пользователя восстанавливается в ensure вместе с библиотекой.
          original_graphs = GN::Serializer.load(model)
          original_groups = GN::GroupLibrary.all
          begin
            api.instance_variable_set(:@graphs, [GN::Graph.new(id: 'gn-only-graph', name: 'Only')])
            removed = api.dispatch('remove_graph', { 'graph' => 'gn-only-graph' })
            raise "remove_graph не прошёл: #{removed['message'] || removed['error']}" unless removed['ok']
            raise 'пустой список снова загрузился из модели' unless removed['graphs'].empty?

            api.dispatch('save', {})
            reloaded = api.dispatch('reload', {})
            raise 'удалённый последний граф воскрес после reload' unless reloaded['graphs'].empty?
            { 'empty_after_remove' => true, 'empty_after_reload' => true }
          ensure
            GN::Serializer.dump(model, original_graphs)
            GN::Serializer.dump_groups(model, original_groups)
            GN::GroupLibrary.replace_all(original_groups)
            api.instance_variable_set(:@graphs, nil)
          end
        end

        failed = results.reject { |r| r['pass'] }
        {
          'pass'   => failed.empty?,
          'suite'  => 'ui',
          'checks' => results.length,
          'failed' => failed.map { |r| r['name'] },
          'model'  => {
            'title'    => (model.title || File.basename(model.path.to_s)),
            'su'       => Sketchup.version.to_s,
            'ruby'     => RUBY_VERSION,
            'entities' => model.entities.length
          },
          'results' => results
        }
      end

      # Вердикт по состоянию CEF-страницы. Асинхронный: вызывать вторым шагом,
      # после GN::UI::Dialog.probe, когда цикл событий обработает ответ холста.
      def dom_verdict
        reports = GN::UI::Dialog.dom_reports
        return { 'pass' => false, 'error' => 'холст ещё не отчитался: дождитесь dom_report' } if reports.empty?

        last = reports.last
        errors = GN::UI::Dialog.client_errors
        problems = []
        problems << "нодов на холсте: #{last['nodes']}" if last['nodes'].to_i.zero?
        problems << "связей на холсте: #{last['links']}" if last['links'].to_i.zero?
        problems << "палитра пуста: #{last['palette']}" if last['palette'].to_i.zero?
        problems << "редакторов параметров нет: #{last['editors']}" if last['editors'].to_i.zero?
        problems << "слайдеров диапазонов нет: #{last['sliders']}" if last['sliders'].to_i.zero?
        problems << "JS-ошибок: #{errors.length}: #{errors.map { |e| e['message'] }.uniq.join(' / ')}" unless errors.empty?
        problems << "graph не активен" if last['active'].to_s.empty?

        { 'pass' => problems.empty?, 'problems' => problems, 'report' => last,
          'commands' => GN::UI::Dialog.commands.length, 'js_errors' => errors.length }
      end

      private

      def check(results, name)
        payload = yield
        results << { 'name' => name, 'pass' => true, 'detail' => payload }
      rescue StandardError => e
        results << { 'name' => name, 'pass' => false,
                     'error' => "#{e.class}: #{e.message}",
                     'backtrace' => Array(e.backtrace).first(3) }
      end

      def managed_containers(model, graph_id)
        model.entities.select do |entity|
          GN::Serializer.managed?(entity) &&
            entity.get_attribute(GN::DICT, 'graph_id').to_s == graph_id.to_s
        end
      end

      def root_total(model)
        model.entities.length
      end

      # Отпечаток геометрии пользователя: только класс, число вложенных сущностей
      # и габарит в мм. Контейнеры графов исключены.
      def user_geometry_signature(model)
        model.entities.reject { |entity| GN::Serializer.managed?(entity) }.map do |entity|
          inner = entity.respond_to?(:entities) ? entity.entities.length : 0
          bounds = begin
            bb = entity.bounds
            bb.empty? ? nil : [
              GN.to_mm(bb.min.x).round(1), GN.to_mm(bb.min.y).round(1), GN.to_mm(bb.min.z).round(1),
              GN.to_mm(bb.max.x).round(1), GN.to_mm(bb.max.y).round(1), GN.to_mm(bb.max.z).round(1)
            ]
          rescue StandardError
            :no_bounds
          end
          [entity.class.name, inner, bounds]
        end
      end
    end
  end
end
