# frozen_string_literal: true

# GraphNodes — узловой (нодовой) граф генерации геометрии для SketchUp.
#
# Архитектура из трёх слоёв:
#   1. граф и UI      — сериализуемый DAG (JSON) + мост к веб-холсту (UI::HtmlDialog)
#   2. ядро вычислений — GN::Graph / GN::Run: топосорт, кэш, поля (fields)
#   3. интеграция     — GN::Builder (запись в модель), GN::Evaluator (Undo), GN::Preview (Overlay)
#
# Внутренние единицы SketchUp — дюймы. Наружу (параметры нод, JSON) — миллиметры.
# Все вызовы модели — только в главном потоке (см. GN.main_thread? / GN.defer).

require 'json'

module GN
  ROOT = File.dirname(__FILE__) unless defined?(ROOT) # D:/test/gn_nodes
end

# В режиме разработки части перечитываются каждой загрузкой (load, не require):
# правка src/* сразу видна без перезапуска SketchUp.
%w[
  core
  native
  field
  geometry
  node
  graph
  serializer
  group
  builder
  evaluator
  preview
  demo
  devtools
  ui/api
  ui/dialog
  nodes/input_nodes
  nodes/point_nodes
  nodes/math_nodes
  nodes/utility_nodes
  nodes/instance_nodes
  nodes/geometry_nodes
  nodes/mask_nodes
  nodes/output_nodes
  nodes/group_nodes
].each { |part| load File.join(GN::ROOT, 'src', "#{part}.rb") }

module GN
  class << self
    # Публичная точка входа: пересобрать все графы, сохранённые в модели.
    def rebuild_all(model: Sketchup.active_model)
      Evaluator.rebuild_all(model: model)
    end

    def graph_types
      Node.registry.keys.sort
    end

    # Демо-граф: сетка точек + случайный поворот/масштаб + экземпляры выбранного компонента.
    def demo_graph(model: Sketchup.active_model, component_name: nil, origin_mm: [0, 0, 0], **options)
      name = component_name || default_component_name(model)
      BuilderHelpers.demo_graph(model: model, component_name: name, origin_mm: origin_mm, **options)
    end

    def default_component_name(model)
      picked = model.selection.grep(Sketchup::ComponentInstance).first
      return picked.definition.name if picked

      named = model.definitions.find { |d| d.name.to_s.start_with?('GN_TEST_') }
      named ? named.name : (model.definitions.first&.name.to_s)
    end
  end
end

# ---------------------------------------------------------------------------
# Меню Plugins. Ничего не пересобирает само — только по команде пользователя.
# ---------------------------------------------------------------------------
unless defined?(GN::MENU_READY)
  GN::MENU_READY = true

  menu = UI.menu('Plugins')
  sub = menu.add_submenu('GraphNodes')

  sub.add_item('Открыть редактор графа') do
    GN::UI::Dialog.show
  end

  sub.add_item('Закрыть редактор графа') do
    GN::UI::Dialog.close
  end

  sub.add_separator

  sub.add_item('Пересобрать графы модели') do
    res = GN::Evaluator.rebuild_all
    UI.messagebox(GN::Evaluator.format_report(res))
  end

  sub.add_item('Показать графы (JSON)') do
    graphs = GN::Serializer.load(Sketchup.active_model)
    if graphs.empty?
      UI.messagebox('В модели нет графов. Создайте демо-граф или импортируйте JSON.')
    else
      text = graphs.map { |g| JSON.pretty_generate(g.to_h) }.join("\n\n")
      UI.messagebox(text)
    end
  end

  sub.add_item('Экспорт графов в JSON…') do
    path = UI.savepanel('Экспорт графов', '', 'json')
    next unless path

    count = GN::Serializer.export_model(Sketchup.active_model, path)
    UI.messagebox("Экспортировано графов: #{count}\n#{path}")
  end

  sub.add_item('Импорт графа из JSON…') do
    path = UI.openpanel('Импорт графа', '', 'json')
    next unless path

    graphs, groups = GN::Serializer.import_bundle(path)
    saved = GN::Serializer.load(Sketchup.active_model)
    graphs.each do |graph|
      saved.reject! { |existing| existing.id == graph.id }
      saved << graph
    end
    groups.each { |group| GN::GroupLibrary.add(group) }
    GN::Serializer.dump(Sketchup.active_model, saved)
    GN::Serializer.dump_groups(Sketchup.active_model, GN::GroupLibrary.all)
    res = graphs.empty? ? { 'ok' => true, 'graphs' => [] } : GN::Evaluator.rebuild(graphs.first)
    UI.messagebox(GN::Evaluator.format_report(res))
  end

  sub.add_item('Создать демо-граф (массив из выделения)') do
    graph = GN.demo_graph
    graphs = GN::Serializer.load(Sketchup.active_model)
    graphs.reject! { |g| g.id == graph.id }
    graphs << graph
    GN::Serializer.dump(Sketchup.active_model, graphs)
    res = GN::Evaluator.rebuild(graph)
    UI.messagebox(GN::Evaluator.format_report(res))
  end

  sub.add_item('Предпросмотр точек (Overlay)') do
    graphs = GN::Serializer.load(Sketchup.active_model)
    if graphs.empty?
      UI.messagebox('В модели нет графов для предпросмотра.')
    else
      UI.messagebox(GN::Preview.toggle_graph(graphs.first))
    end
  end

  sub.add_item('Удалить вывод графов из модели') do
    model = Sketchup.active_model
    model.start_operation('GraphNodes: удаление вывода', true)
    removed = 0
    model.entities.to_a.each do |entity|
      next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
      next unless GN::Serializer.managed?(entity)

      entity.erase!
      removed += 1
    end
    model.commit_operation
    UI.messagebox("Удалено контейнеров: #{removed}\nГрафы в модели остались — Ctrl+Z вернёт вывод.")
  end

  sub.add_separator
  sub.add_item("GraphNodes #{GN::VERSION} — загрузка") do
    UI.messagebox("GraphNodes #{GN::VERSION}\nТипов нод: #{GN.graph_types.length}\nФайлы: #{GN::ROOT}")
  end
end
