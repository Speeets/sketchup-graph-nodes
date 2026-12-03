# frozen_string_literal: true

# Смоук-тест вертикального среза. Запускается внутри SketchUp:
#
#   load 'D:/test/gn_nodes/gn_nodes.rb'
#   require 'json'
#   puts JSON.pretty_generate(GN::SmokeTest.run)
#
# Возвращает Hash-отчёт (JSON-совместимый), ничего не печатает сам.
# Модель не сохраняет. Финальное состояние: один демонстрационный контейнер,
# всё остальное отменено через model.undo.

require 'json'
require 'tempfile'

module GN
  module SmokeTest
    BRICK = 'GN_TEST_BRICK'

    class << self
      def run(model: Sketchup.active_model)
        results = []

        check(results, '01_загрузка_и_типы') do
          types = GN.graph_types
          raise "типов нод меньше 12: #{types.length}" if types.length < 12

          { 'node_types' => types.length }
        end

        check(results, '02_юниты_box_1000mm') do
          graph = Graph.new(id: 't-units', name: 't-units')
          box = graph.add_node('gn.input.box', id: 'box', params: { 'size_x' => 1000.0, 'size_y' => 500.0, 'size_z' => 250.0 })
          graph.add_node('gn.output.debug', id: 'dbg')
          graph.link('box', 'geometry', 'dbg', 'geometry')
          geometry = GN::Evaluator.collect_geometry(graph, model: model)
          raise 'box не дал геометрии' if geometry.nil?

          min, max = geometry.bounds
          sx = GN.to_mm(max[0] - min[0])
          sy = GN.to_mm(max[1] - min[1])
          sz = GN.to_mm(max[2] - min[2])
          unless (sx - 1000).abs < 0.01 && (sy - 500).abs < 0.01 && (sz - 250).abs < 0.01
            raise "габарит не в мм: #{sx.round(3)}×#{sy.round(3)}×#{sz.round(3)}"
          end

          raise "граней не 6: #{geometry.faces.length}" if geometry.faces.length != 6
          { 'bbox_mm' => [sx.round(2), sy.round(2), sz.round(2)] }
        end

        check(results, '03_поля_детерминированы') do
          graph = GN.demo_graph(model: model, component_name: ensure_brick_name(model))
          first  = sample_fields(graph, model)
          second = sample_fields(graph, model)
          raise "поле random не различается по индексам: #{first['random'].first(4)}" if first['random'].uniq.length < 5
          raise "random не детерминирован: #{first['random'].first(3)} vs #{second['random'].first(3)}" if first['random'] != second['random']
          raise "map range 0.5 → #{first['mapped']}" if (first['mapped'] - 1.0).abs > 1e-9
          raise 'шум не детерминирован' if first['noise'] != second['noise']

          { 'random' => first['random'].first(3).map { |v| v.round(4) }, 'mapped_0_5' => first['mapped'] }
        end

        check(results, '04_json_roundtrip_файл') do
          graph = GN.demo_graph(model: model, component_name: ensure_brick_name(model))
          path = File.join(ENV['TEMP'] || Dir.tmpdir, 'gn_roundtrip.json')
          GN::Serializer.save_json_file(path, graph)
          back = GN::Serializer.load_json_file(path)
          raise 'to_h не совпал после round-trip' unless back.to_h == graph.to_h

          rebuilt = Graph.from_h(::JSON.parse(::JSON.generate(graph.to_h)))
          raise 'round-trip через JSON.parse не совпал' unless rebuilt.to_h == graph.to_h

          { 'nodes' => back.nodes.length, 'links' => back.links.length, 'path' => path }
        end

        check(results, '05_хранение_в_модели') do
          graph = GN.demo_graph(model: model, component_name: ensure_brick_name(model))
          GN::Serializer.dump(model, [graph])
          loaded = GN::Serializer.load(model)
          raise "графов прочитано #{loaded.length}" if loaded.length != 1
          raise 'атрибут-словарь вернул другой граф' unless loaded.first.to_h == graph.to_h

          { 'dict' => GN::DICT, 'key' => GN::Serializer.key, 'bytes' => model.attribute_dictionary(GN::DICT)[GN::Serializer.key].to_s.length }
        end

        graph = GN.demo_graph(model: model,
                              component_name: BRICK,
                              origin_mm: GN::BuilderHelpers.clear_origin_mm(model))
        ensure_brick_definition(model)

        check(results, '06_пересборка_и_количество') do
          report = GN::Evaluator.rebuild(graph, model: model)
          raise "отчёт не ok: #{report.inspect}" unless report['ok']

          count = managed_instance_count(model)
          raise "экземпляров #{count}, ожидалось 15" if count != 15

          { 'instances' => count, 'status' => Array(report.dig('graphs', 0, 'outputs')).first&.dig('value') }
        end

        check(results, '07_изоляция_липкой_геометрии') do
          # Замер «до/после» внутри одного вызова: пользователь не может менять
          # модель посреди синхронного выполнения Ruby, значит дельта — только наша.
          before_total = root_total(model)
          before_user  = user_geometry_signature(model)
          before_containers = managed_containers(model).length

          report = GN::Evaluator.rebuild(graph, model: model)
          raise "пересборка упала: #{report.inspect}" unless report['ok']

          after_total = root_total(model)
          # Первый запуск добавляет контейнер (+1), повторный заменяет его (0):
          # лишнего мусора в корне быть не должно в обоих случаях.
          expected_growth = before_containers.zero? ? 1 : 0
          grew = after_total - before_total
          if grew != expected_growth
            raise "дельта корня #{grew} вместо #{expected_growth} (контейнеров до: #{before_containers})"
          end

          containers = managed_containers(model)
          raise "контейнеров #{containers.length}" if containers.length != 1

          inside = containers.first.entities
          inside_count = inside.length
          stray = inside.count { |e| !e.is_a?(Sketchup::ComponentInstance) }
          raise "внутри контейнера есть не-инстансы: #{stray}" if stray.positive?

          unchanged = user_geometry_signature(model) == before_user
          raise 'геометрия пользователя изменилась (слипание/разрезание)' unless unchanged

          # Второй сценарий: контейнера нет вовсе -> пересборка обязана добавить ровно один.
          model.start_operation('GraphNodes: тестовая очистка', true)
          GN::Builder.erase_previous(model, graph.id, GN::BuilderHelpers::DEMO_NODE_ID)
          model.commit_operation
          empty_base = root_total(model)
          GN::Evaluator.rebuild(graph, model: model)
          grew_first = root_total(model) - empty_base
          raise "первое создание добавило #{grew_first} вместо 1" unless grew_first == 1

          { 'added_root_entities' => grew, 'isolated_inside' => inside_count,
            'first_creation_growth' => grew_first, 'user_geometry_untouched' => true }
        end

        check(results, '08_идемпотентность_пересборки') do
          before = managed_containers(model).length
          report = GN::Evaluator.rebuild(graph, model: model)
          raise 'вторая пересборка упала' unless report['ok']

          containers = managed_containers(model)
          raise "контейнеров стало #{containers.length} (было #{before})" if containers.length != before
          count = managed_instance_count(model)
          raise "экземпляров после повторной пересборки: #{count}" if count != 15

          { 'containers' => containers.length, 'instances' => count }
        end

        check(results, '09_детерминизм_трансформаций') do
          first = instance_matrices(model)
          GN::Evaluator.rebuild(graph, model: model)
          second = instance_matrices(model)
          raise 'трансформации экземпляров поменялись без изменения параметров' if first.sort != second.sort

          { 'compared' => first.length }
        end

        check(results, '10_кэш_однократного_выполнения') do
          run = Run.new(graph, model)
          graph.output_nodes.each { |node| run.node_outputs(node) }
          first = run.evaluated.dup
          graph.output_nodes.each { |node| run.node_outputs(node) }
          raise 'повторный вызов перевыполнил ноды' if run.evaluated.length != first.length
          raise "выполнено #{first.length} нод при #{graph.nodes.length}" if first.length != graph.nodes.length

          { 'nodes_evaluated' => first.length }
        end

        check(results, '10b_персистентный_кэш_грязных_веток') do
          cache = GN::EvalCache.new
          first = Run.new(graph, model, cache, dry: true)
          graph.output_nodes.each { |node| first.node_outputs(node) }
          raise "первый прогон целиком из кэша: #{first.stats.inspect}" if first.stats['misses'].zero?

          second = Run.new(graph, model, cache, dry: true)
          graph.output_nodes.each { |node| second.node_outputs(node) }
          # Group Output пишет в модель и не кэшируется — он единственный,
          # кто обязан выполниться повторно.
          extra = second.evaluated - ['out']
          raise "повтор пересчитал лишнее: #{extra.inspect}" unless extra.empty?
          raise "не было попаданий: #{second.stats.inspect}" if second.stats['hits'].zero?

          graph.nodes['grid'].set_param('count_x', 6)
          third = Run.new(graph, model, cache, dry: true)
          graph.output_nodes.each { |node| third.node_outputs(node) }
          changed = third.evaluated
          raise "правка count_x не задела grid: #{changed.inspect}" unless changed.include?('grid')
          raise "правка count_x не задела inst: #{changed.inspect}" unless changed.include?('inst')
          raise "правка count_x пересчитала comp: #{changed.inspect}" if changed.include?('comp')

          { 'first_misses' => first.stats['misses'], 'second_hits' => second.stats['hits'],
            'dirty_branch' => changed }
        end

        check(results, '10c_маска_и_selection') do
          mask_graph = Graph.new(id: 't-mask', name: 't-mask')
          mask_graph.add_node('gn.points.grid', id: 'grid',
                              params: { 'count_x' => 4, 'count_y' => 3, 'dx' => 100.0, 'dy' => 100.0 })
          mask_graph.add_node('gn.math.index', id: 'idx')
          mask_graph.add_node('gn.math.compare', id: 'cmp', params: { 'operation' => 'less' })
          mask_graph.add_node('gn.input.value', id: 'lim', params: { 'number' => 5.0 })
          mask_graph.add_node('gn.geometry.delete', id: 'del')
          mask_graph.add_node('gn.output.debug', id: 'dbg')
          mask_graph.link('idx', 'field', 'cmp', 'a')
          mask_graph.link('lim', 'float', 'cmp', 'b')
          mask_graph.link('grid', 'geometry', 'del', 'geometry')
          mask_graph.link('cmp', 'mask', 'del', 'selection')
          mask_graph.link('del', 'geometry', 'dbg', 'geometry')

          run = Run.new(mask_graph, model, dry: true)
          outputs = run.node_outputs(mask_graph.nodes['del'])
          raise "маска оставила #{outputs['count']} точек вместо 5" unless outputs['count'] == 5

          filtered = outputs['geometry']
          raise "точек после маски: #{filtered.points.length}" unless filtered.points.length == 5
          raise "атрибут index не отфильтрован: #{filtered.attributes['index']}" unless filtered.attributes['index'] == [0, 1, 2, 3, 4]
          raise "атрибут col не отфильтрован: #{filtered.attributes['col']}" unless filtered.attributes['col'] == [0, 1, 2, 3, 0]

          # Selection-порт Instance on Points: экземпляры только на выбранных точках.
          inst_graph = Graph.new(id: 't-mask-inst', name: 't-mask-inst')
          inst_graph.add_node('gn.points.grid', id: 'grid', params: { 'count_x' => 2, 'count_y' => 2 })
          inst_graph.add_node('gn.math.index', id: 'idx')
          inst_graph.add_node('gn.math.compare', id: 'cmp', params: { 'operation' => 'less' })
          inst_graph.add_node('gn.input.value', id: 'lim', params: { 'number' => 3.0 })
          inst_graph.add_node('gn.input.component', id: 'comp', params: { 'name' => BRICK })
          inst_graph.add_node('gn.instances.on_points', id: 'inst')
          inst_graph.link('idx', 'field', 'cmp', 'a')
          inst_graph.link('lim', 'float', 'cmp', 'b')
          inst_graph.link('cmp', 'mask', 'inst', 'selection')
          inst_graph.link('grid', 'geometry', 'inst', 'points')
          inst_graph.link('comp', 'component', 'inst', 'instance')

          inst_run = Run.new(inst_graph, model, dry: true)
          inst_out = inst_run.node_outputs(inst_graph.nodes['inst'])
          raise "экземпляров по маске: #{inst_out['count']} вместо 3" unless inst_out['count'] == 3
          raise "геометрия дала #{inst_out['geometry'].instances.length} экземпляров" unless inst_out['geometry'].instances.length == 3

          { 'kept_points' => filtered.points.length, 'masked_instances' => inst_out['count'] }
        end

        check(results, '10d_группы_подграф') do
          group = NodeGroup.new(id: 't-group', name: 'Тест группы',
                                inputs: [{ 'name' => 'count_x', 'type' => :int, 'default' => 3, 'label' => 'Столбцов' }],
                                outputs: [{ 'name' => 'geometry', 'type' => :geometry, 'label' => 'Точки' }])
          GroupLibrary.add(group)
          inner = group.graph
          inner.add_node('gn.group.input', id: 'group_in', position: [-200, 0])
          inner.add_node('gn.points.grid', id: 'grid', params: { 'count_x' => 3, 'count_y' => 2 }, position: [0, 0])
          inner.add_node('gn.group.output', id: 'group_out', position: [240, 0])
          inner.link('group_in', 'count_x', 'grid', 'count_x')
          inner.link('grid', 'geometry', 'group_out', 'geometry')

          parent = Graph.new(id: 't-group-parent', name: 't-group-parent')
          parent.add_node('gn.group', id: 'grp', params: { 'group' => 't-group' }, position: [0, 0])
          parent.add_node('gn.output.debug', id: 'dbg')
          parent.link('grp', 'geometry', 'dbg', 'geometry')

          run = Run.new(parent, model, dry: true)
          outputs = run.node_outputs(parent.nodes['grp'])
          raise "группа вернула #{outputs['geometry'].points.length} точек вместо 6" unless outputs['geometry'].points.length == 6

          round = NodeGroup.from_h(::JSON.parse(::JSON.generate(group.to_h)))
          raise 'round-trip группы не совпал' unless round.to_h == group.to_h

          inner.nodes['grid'].set_param('count_y', 5)
          second = Run.new(parent, model, dry: true)
          second_outputs = second.node_outputs(parent.nodes['grp'])
          raise "правка подграфа не применилась: #{second_outputs['geometry'].points.length}" unless second_outputs['geometry'].points.length == 15

          group_node = parent.nodes['grp']
          before_revision = group_node.cache_revision(nil)
          inner.nodes['grid'].set_param('count_y', 7)
          after_revision = group_node.cache_revision(nil)
          raise 'revision группы не меняется при правке подграфа' if before_revision == after_revision

          GroupLibrary.remove('t-group')
          { 'points' => outputs['geometry'].points.length, 'after_edit' => second_outputs['geometry'].points.length,
            'revision' => group_node.cache_revision(nil) }
        end

        check(results, '10e_native_core') do
          skip_info = { 'available' => GN::Native.available?, 'dll' => File.exist?(GN::Native::DLL) }
          raise "dll есть, но не загрузилась: #{skip_info}" if skip_info['dll'] && !skip_info['available']
          next skip_info.merge('mode' => 'pure-ruby fallback') unless skip_info['available']

          # FNV-1a: эталон и C++ совпадают на ASCII и кириллице.
          ['', 'grid', 'demo-scatter|out', 'тест-группа-€'].each do |s|
            raise "fnv1a(#{s.inspect}) разошёлся" unless GN::Native.fnv1a(s) == GN.fnv1a(s)
          end

          # value noise: сетка с отрицательными координатами и seed, допуск 1e-12.
          xs = (0...64).map { |i| i * 0.37 - 5.5 }
          ys = (0...64).map { |i| -((i % 7) * 1.13) }
          ruby  = xs.each_with_index.map { |x, i| GN.value_noise(x, ys[i], 13) }
          batch = GN::Native.value_noise_batch(xs, ys, 13)
          single = xs.each_with_index.map { |x, i| GN::Native.value_noise(x, ys[i], 13) }
          delta = ruby.each_with_index.map { |v, i| (v - batch[i]).abs }.max
          raise "noise batch расходится: #{delta}" unless delta < 1e-12
          raise 'noise single расходится' unless single.each_with_index.all? { |v, i| (v - ruby[i]).abs < 1e-12 }

          # Фильтр маски: keep/invert совпадают с Ruby-эталон.
          mask = Array.new(100) { |i| (i * 37 % 11 > 4) ? 1 : 0 }
          ruby_keep  = mask.each_with_index.select { |v, _i| v.zero? }.map(&:last)
          native_inv = GN::Native.mask_filter(mask, true)
          raise 'mask_filter invert разошёлся' unless native_inv == ruby_keep
          raise 'mask_filter разошёлся' unless GN::Native.mask_filter(mask, false) ==
                                              mask.each_with_index.reject { |v, _i| v.zero? }.map(&:last)

          # DeleteGeometry использует нативный фильтр: маска оставляет 5 из 12.
          graph = Graph.new(id: 't-native-del', name: 't-native-del')
          graph.add_node('gn.points.grid', id: 'grid', params: { 'count_x' => 4, 'count_y' => 3 })
          graph.add_node('gn.math.index', id: 'idx')
          graph.add_node('gn.math.compare', id: 'cmp', params: { 'operation' => 'less' })
          graph.add_node('gn.input.value', id: 'lim', params: { 'number' => 5.0 })
          graph.add_node('gn.geometry.delete', id: 'del')
          graph.link('idx', 'field', 'cmp', 'a')
          graph.link('lim', 'float', 'cmp', 'b')
          graph.link('grid', 'geometry', 'del', 'geometry')
          graph.link('cmp', 'mask', 'del', 'selection')
          outputs = Run.new(graph, model, dry: true).node_outputs(graph.nodes['del'])
          raise "native delete: #{outputs['count']}" unless outputs['count'] == 5

          skip_info.merge('noise_delta' => delta, 'kept' => native_inv.length, 'mode' => 'fiddle-c++')
        end

        check(results, '10g_native_kdtree') do
          # KD-tree: native, чистый Ruby-фолбэк и перебор совпадают на
          # псевдослучайных координатах (отрицательные, дубли, ties).
          pts = (0...64).map do |i|
            [((i * 37) % 23) * 57.5 - 600, ((i * 53) % 19) * 41.25 - 200, (i % 5) * 90.0]
          end
          pts[7] = pts[3] # дубликат точки: tie-break должен дать меньший индекс
          qry = (0...16).map { |i| [i * 83.0 - 700, ((i * 17) % 13) * 60.0, 45.0] }
          brute = qry.map do |q|
            best_i, best_d = -1, Float::INFINITY
            pts.each_with_index do |p, k|
              d = (p[0] - q[0])**2 + (p[1] - q[1])**2 + (p[2] - q[2])**2
              best_i, best_d = k, d if d < best_d || (d == best_d && k < best_i)
            end
            best_i
          end

          fallback = GN::Native.kdtree_nearest_ruby(pts, qry)
          raise "kdtree fallback разошёлся с перебором: #{fallback}" unless fallback == brute
          if GN::Native.available?
            native = GN::Native.kdtree_nearest(pts, qry)
            raise "kdtree native разошёлся: #{native}" unless native == brute
          end
          raise 'kdtree пустой источник' unless GN::Native.kdtree_nearest([], [[0, 0, 0]]) == [-1]

          # Нода: query-углы вокруг grid 4x3 -> индексы ближайших узлов сетки.
          graph = Graph.new(id: 't-kdtree', name: 't-kdtree')
          graph.add_node('gn.points.grid', id: 'grid',
                         params: { 'count_x' => 4, 'count_y' => 3, 'dx' => 300.0, 'dy' => 200.0 })
          graph.add_node('gn.points.line', id: 'q',
                         params: { 'start' => [40, 40, 0], 'end' => [940, 440, 0], 'count' => 5 })
          graph.add_node('gn.points.nearest', id: 'near')
          graph.link('grid', 'geometry', 'near', 'points')
          graph.link('q', 'geometry', 'near', 'query')
          outputs = Run.new(graph, model, dry: true).node_outputs(graph.nodes['near'])
          geo = outputs['geometry']
          got = (0...geo.points.length).map { |i| geo.attribute('index', i) }
          # grid 4x3 (dx 300, dy 200); query (40,40)..(940,440) шагом:
          # (40,40)->0, (265,140)->5, (490,240)->6, (715,340)->10, (940,440)->11
          raise "nearest: #{got}" unless got == [0, 5, 6, 10, 11]
          d0 = outputs['distance'].sample(Struct.new(:index).new(0))
          raise "distance[0]: #{d0}" unless (d0 - Math.sqrt(40.0**2 + 40.0**2)).abs < 1e-9

          { 'queries' => qry.length, 'points' => pts.length,
            'mode' => GN::Native.available? ? 'fiddle-c++' : 'pure-ruby fallback' }
        end

        check(results, '10h_native_toposort') do
          ids = %w[a b c]
          # Кратные рёбра a→b (разные порты) считаются один раз: без ложного
          # CycleError, как в исправленном Ruby-эталоне.
          order = GN::Native.toposort([0.0, 10.0, 5.0], ids, [0, 0, 1], [1, 1, 2])
          raise "toposort: #{order}" unless order == [0, 1, 2]
          fb = GN::Native.toposort_ruby([0.0, 10.0, 5.0], ids, [0, 0, 1], [1, 1, 2])
          raise "toposort fallback: #{fb}" unless fb == order

          # Стабильность: по y возраст., затем по id (strcmp).
          stable = GN::Native.toposort([5.0, 5.0, -1.0], %w[z a m], [], [])
          raise "стабильность: #{stable}" unless stable == [2, 1, 0] # m(-1), a(5,'a'), z(5,'z')

          # Цикл: частичный порядок (< n) — Graph поднимает CycleError как раньше.
          cyc = GN::Native.toposort([0.0, 0.0], %w[a b], [0, 1], [1, 0])
          raise 'цикл не обнаружен' unless cyc.length < 2

          # Граф уровня Api: value→on_points по двум портам (кратное ребро).
          graph = Graph.new(id: 't-order', name: 't-order')
          graph.add_node('gn.points.grid', id: 'grid', params: { 'count_x' => 2, 'count_y' => 2 })
          graph.add_node('gn.input.value', id: 'val', params: { 'number' => 2.0 })
          graph.add_node('gn.instances.on_points', id: 'ins')
          graph.add_node('gn.output.group', id: 'out')
          graph.link('grid', 'geometry', 'ins', 'points')
          graph.link('val', 'float', 'ins', 'scale')
          graph.link('val', 'vector', 'ins', 'translation')
          graph.link('ins', 'geometry', 'out', 'geometry')
          raise "graph.order: #{graph.order}" unless graph.order == %w[grid val ins out]

          { 'edges' => 4, 'mode' => GN::Native.available? ? 'fiddle-c++' : 'pure-ruby fallback' }
        end

        check(results, '10i_native_signature') do
          graph = Graph.new(id: 'sig', name: 'sig')
          graph.add_node('gn.input.value', id: 'v', params: { 'number' => 1.5, 'vector' => [1, 2, 3] })
          graph.add_node('gn.input.component', id: 'c', params: { 'name' => 'кирпич a' })
          graph.add_node('gn.instances.on_points', id: 'i')
          graph.add_node('gn.output.group', id: 'o', params: { 'name' => 'GN Out' })
          graph.link('v', 'float', 'i', 'scale')
          graph.link('c', 'component', 'i', 'instance')
          graph.link('i', 'geometry', 'o', 'geometry')

          run  = Run.new(graph, model, dry: true)
          sigs = run.signatures
          raise "v: #{sigs['v']}" unless sigs['v'] == 'sig|v|gn.input.value|number=1.5,vector=[1, 2, 3]'
          raise "c: #{sigs['c']}" unless sigs['c'].start_with?('sig|c|gn.input.component|name="кирпич a"|model=')
          expected_i = "sig|i|gn.instances.on_points||instance<-#{sigs['c']}.component|scale<-#{sigs['v']}.float"
          raise "i: #{sigs['i']}" unless sigs['i'] == expected_i
          expected_o = "sig|o|gn.output.group|name=\"GN Out\"|geometry<-#{sigs['i']}.geometry"
          raise "o: #{sigs['o']}" unless sigs['o'] == expected_o

          ids, bases, ports, src = run.signature_inputs
          if GN::Native.available?
            ruby = GN::Native.signature_ruby(ids, bases, ports, src)
            raise 'signature fallback разошёлся' unless ruby == sigs.values
          end
          { 'nodes' => ids.length, 'mode' => GN::Native.available? ? 'fiddle-c++' : 'pure-ruby fallback' }
        end

        check(results, '10f_примитивы_мебели') do
          # Cylinder: 12 сегментов -> 26 точек (2*12 + 2 центра), 14 граней
          # (12 боковых + 2 крышки); габарит в мм детерминирован.
          graph = Graph.new(id: 't-solid', name: 't-solid')
          graph.add_node('gn.primitives.cylinder', id: 'cyl',
                         params: { 'radius' => 25.0, 'height' => 440.0, 'segments' => 12, 'origin' => [100, 0, 0] })
          graph.add_node('gn.input.box', id: 'box',
                         params: { 'size_x' => 300.0, 'size_y' => 300.0, 'size_z' => 30.0, 'origin' => [0, 0, 440] })
          graph.add_node('gn.geometry.join', id: 'join')
          graph.add_node('gn.output.debug', id: 'dbg')
          graph.link('cyl', 'geometry', 'join', 'a')
          graph.link('box', 'geometry', 'join', 'b')
          graph.link('join', 'geometry', 'dbg', 'geometry')
          run = Run.new(graph, model, dry: true)
          cyl = run.node_outputs(graph.nodes['cyl'])['geometry']
          raise "cylinder points: #{cyl.points.length}" unless cyl.points.length == 26
          raise "cylinder faces: #{cyl.faces.length}"    unless cyl.faces.length == 14

          outputs = run.node_outputs(graph.nodes['join'])
          geometry = outputs['geometry']
          raise "join faces: #{geometry.faces.length}"   unless geometry.faces.length == 20
          raise "join points: #{geometry.points.length}" unless geometry.points.length == 34

          summary = geometry.summary
          bb = summary['bbox_mm']
          raise "габарит min: #{bb['min']}" unless bb['min'].map { |v| v.round(3) } == [0.0, -25.0, 0.0]
          raise "габарит max: #{bb['max']}" unless bb['max'].map { |v| v.round(3) } == [300.0, 300.0, 470.0]

          # Смешанный домен (экземпляры + точки) отклонён явной ошибкой.
          ensure_brick_definition(model)
          mixed = Graph.new(id: 't-join-mixed', name: 't-join-mixed')
          mixed.add_node('gn.points.grid', id: 'grid')
          mixed.add_node('gn.instances.on_points', id: 'inst', params: { 'instance' => BRICK })
          mixed.add_node('gn.input.box', id: 'box')
          mixed.add_node('gn.geometry.join', id: 'join')
          mixed.link('grid', 'geometry', 'inst', 'points')
          mixed.link('inst', 'geometry', 'join', 'a')
          mixed.link('box', 'geometry', 'join', 'b')
          report = GN::Evaluator.rebuild(mixed, model: model)
          raise 'смешанный Join не отклонён' if report['ok']
          raise "ожидался NodeError, получен #{report['error']}" unless report['error'] == 'NodeError'

          { 'cyl_points' => 26, 'join_faces' => geometry.faces.length,
            'bbox_mm' => [bb['min'], bb['max']], 'mixed_rejected' => true }
        end

        check(results, '11_цикл_в_графе') do
          cyclic = Graph.new(id: 't-cycle', name: 't-cycle')
          cyclic.add_node('gn.geometry.transform', id: 'tr_a')
          cyclic.add_node('gn.geometry.transform', id: 'tr_b')
          cyclic.add_node('gn.output.group', id: 'out')
          cyclic.link('tr_b', 'geometry', 'tr_a', 'geometry')
          cyclic.link('tr_a', 'geometry', 'tr_b', 'geometry')
          cyclic.link('tr_b', 'geometry', 'out', 'geometry')
          report = GN::Evaluator.rebuild(cyclic, model: model)
          raise "цикл не пойман: #{report.inspect}" if report['ok']
          raise "ожидался CycleError, получен #{report['error']}" if report['error'] != 'CycleError'

          { 'message' => report['message'] }
        end

        check(results, '12_несовместимый_порт') do
          bad = Graph.new(id: 't-bad', name: 't-bad')
          bad.add_node('gn.input.value', id: 'val')
          bad.add_node('gn.instances.on_points', id: 'inst')
          begin
            bad.link('val', 'float', 'inst', 'points')
            raise 'link не отклонил float → geometry'
          rescue GN::PortError => e
            raise 'PortError не содержит привязку к портам' unless e.to_node == 'inst' && e.from_port == 'float'

            { 'rejected' => e.message }
          end
        end

        check(results, '13_ошибка_компонента') do
          broken = GN.demo_graph(model: model, component_name: 'ЕТОГО_КОМПОНЕНТА_НЕТ')
          report = GN::Evaluator.rebuild(broken, model: model)
          raise 'ожидалась ошибка' if report['ok']
          unless report['message'].to_s.include?('не найден')
            raise "непонятная ошибка: #{report['message']}"
          end
          still_there = managed_containers(model).length
          raise "после ошибки в модели остался частичный вывод (#{still_there})" unless still_there == 1

          { 'error' => report['message'][0, 120] }
        end

        check(results, '14_undo_откатывает_всё') do
          # Суть проверки: пересборка — одна операция, и один шаг Undo возвращает
          # модель в состояние ровно до неё. В долгой сессии SketchUp иногда
          # воскрешает удалённую сущность с прежним EntityID и атрибутами,
          # поэтому сравниваемое состояние — набор контейнеров, а не «свежесть»
          # меток. Проверка в одном синхронном блоке: между rebuild и undo
          # пользователь не вставит свою операцию.
          before_ids = managed_containers(model).map(&:entityID).sort
          raise 'до пересборки контейнера нет' if before_ids.empty?

          report = GN::Evaluator.rebuild(graph, model: model)
          raise "пересборка упала: #{report.inspect}" unless report['ok']

          during = managed_containers(model)
          raise "контейнеров после пересборки: #{during.length}" if during.length != 1
          new_ids = during.map(&:entityID).sort

          Sketchup.undo
          restored = managed_containers(model).map(&:entityID).sort
          raise "undo не вернул прежнее состояние: #{before_ids.inspect} → #{new_ids.inspect} → #{restored.inspect}" unless restored == before_ids

          { 'container_before' => before_ids.first, 'container_after_rebuild' => new_ids.first,
            'restored_by_undo' => restored.first }
        end

        check(results, '15_overlay_предпросмотр') do
          shown = GN::Preview.show_graph(graph)
          raise 'overlay не принял геометрию' unless shown.to_i.positive?
          raise 'overlay не зарегистрирован в model.overlays' unless GN::Preview.registered?
          raise 'overlay выключен' unless GN::Preview.overlay.enabled?

          registered = Sketchup.active_model.overlays.to_a.find { |o| (o.name rescue '') == GN::Preview::OVERLAY_NAME }
          raise 'в менеджере нет нашего объекта' if registered.nil?

          { 'shown' => shown, 'enabled' => true, 'overlays_total' => Sketchup.active_model.overlays.length }
        end

        check(results, '16_нагрузка_1000_экземпляров') do
          heavy = GN.demo_graph(model: model, component_name: BRICK,
                                origin_mm: GN::BuilderHelpers.clear_origin_mm(model),
                                cols: 50, rows: 20)
          started = Time.now
          report = GN::Evaluator.rebuild(heavy, model: model)
          took = Time.now - started
          raise "пересборка 1000 экземпляров упала: #{report.inspect}" unless report['ok']

          count = managed_instance_count(model)
          raise "экземпляров #{count}, ожидалось 1000" if count != 1000
          raise "медленно: #{took.round(2)} c" if took > 10

          # Убираем тяжёлый вывод детерминированно, не трогая стек Undo
          # (в модели параллельно может работать пользователь).
          model.start_operation('GraphNodes: очистка тестового вывода', true)
          removed = GN::Builder.erase_previous(model, heavy.id, GN::BuilderHelpers::DEMO_NODE_ID)
          model.commit_operation
          raise "не удалён тяжёлый вывод (#{removed})" unless removed == 1

          { 'instances' => count, 'seconds' => took.round(3), 'cleaned' => removed }
        end

        check(results, '17_финальное_демо_в_модели') do
          report = GN::Evaluator.rebuild(graph, model: model)
          raise 'финальная пересборка упала' unless report['ok']

          { 'instances' => managed_instance_count(model),
            'containers' => managed_containers(model).map(&:name) }
        end

        check(results, '18_очистка_предпросмотра') do
          GN::Preview.hide
          GN::Preview.unregister
          { 'registered' => GN::Preview.registered?, 'visible' => GN::Preview.visible? }
        end

        failed = results.reject { |r| r['pass'] }
        {
          'pass'   => failed.empty?,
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

      private

      def check(results, name)
        payload = yield
        results << { 'name' => name, 'pass' => true, 'detail' => payload }
      rescue StandardError => e
        results << { 'name' => name, 'pass' => false,
                     'error' => "#{e.class}: #{e.message}",
                     'backtrace' => Array(e.backtrace).first(3) }
      end

      # Все корневые сущности, включая контейнеры графа: дельта показывает,
      # сколько объектов добавила пересборка.
      def root_total(model)
        model.entities.length
      end

      # Отпечаток геометрии пользователя: класс, число вложенных сущностей,
      # габарит в мм. Контейнеры графа исключены: если граф «слипается» с
      # моделью или режет грани пользователя, отпечаток изменится.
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
            nil
          end
          [entity.class.name, inner, bounds]
        end.sort
      end

      def managed_containers(model)
        model.entities.select do |entity|
          (entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)) &&
            entity.get_attribute(GN::DICT, 'out_node') == GN::BuilderHelpers::DEMO_NODE_ID
        end
      end

      def managed_instance_count(model)
        managed_containers(model).sum { |container| container.entities.grep(Sketchup::ComponentInstance).length }
      end

      def instance_matrices(model)
        managed_containers(model).flat_map do |container|
          container.entities.grep(Sketchup::ComponentInstance).map { |i| i.transformation.to_a.map { |v| v.round(6) } }
        end
      end

      # Считает значения полей напрямую, минуя запись в модель.
      def sample_fields(graph, model)
        node = graph.nodes['rot']
        raise 'в демо-графе нет ноды rot' if node.nil?

        ctx = Ctx.new(Run.new(graph, model), node)
        random_values = Array.new(10) { |index| ctx.rand(index, 'scalar') }
        mapped = GN.remap(0.5, 0.0, 1.0, 0.7, 1.3, true)
        noise = Array.new(3) { |index| GN.value_noise(index * 0.37, index * 0.21, 7) }
        { 'random' => random_values, 'mapped' => mapped, 'noise' => noise }
      end

      def ensure_brick_name(_model)
        BRICK
      end

      # Кирпичик для тестов пересоздаётся: гарантируем имя без суффикса #N
      # и корректную геометрию 100×50×30 мм.
      def ensure_brick_definition(model)
        model.start_operation('GraphNodes: тестовый компонент', true)
        begin
          GN::BuilderHelpers.ensure_brick(model, BRICK)
          model.commit_operation
        rescue StandardError
          model.abort_operation
          raise
        end
      end
    end
  end
end
