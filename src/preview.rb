# frozen_string_literal: true

# Живой предпросмотр через Sketchup::Overlay (API 2024+).
#
# Смысл: показывать результат перетаскивания слайдера, НЕ создавая геометрию
# в модели и не плодя шаги Undo. Финальная запись — по отпусканию слайдера
# (GN::Evaluator.rebuild).

module GN
  class PreviewOverlay < Sketchup::Overlay
    OVERLAY_ID   = 'com.graphnodes.preview'
    OVERLAY_NAME = 'GraphNodes Preview'

    attr_accessor :points, :boxes, :label

    # Sketchup::Overlay.new(overlay_id, name) — ровно 2 аргумента, id не может
    # быть пустым. enabled = true здесь НЕ работает: SketchUp требует сначала
    # добавить оверлей в модель (см. GN::Preview.register).
    def initialize(overlay_id = OVERLAY_ID, name = OVERLAY_NAME)
      super(overlay_id, name)
      @points = []
      @boxes  = []
      @label  = ''
    end

    def draw(view)
      pts = Array(@points)
      boxes = Array(@boxes)
      return if pts.empty? && boxes.empty?

      if pts.any?
        begin
          view.draw_points(pts.map { |p| Geom::Point3d.new(p[0], p[1], p[2]) }, 6, 3, 'ORANGE')
        rescue StandardError
          nil
        end
      end

      boxes.each do |box|
        begin
          view.drawing_color = 'dodgerblue'
          view.line_width    = 1
          view.draw(GL_LINE_LOOP, corners(box))
        rescue StandardError
          nil
        end
      end
    end

    # Габарит для системы отсечения оверлеев.
    def get_extents(_view)
      bounds = Geom::BoundingBox.new
      Array(@points).each { |p| bounds.add(Geom::Point3d.new(p[0], p[1], p[2])) }
      Array(@boxes).each { |box| corners(box).each { |corner| bounds.add(corner) } }
      bounds
    end

    private

    def corners(box)
      min, max = box
      [
        Geom::Point3d.new(min[0], min[1], min[2]),
        Geom::Point3d.new(max[0], min[1], min[2]),
        Geom::Point3d.new(max[0], max[1], min[2]),
        Geom::Point3d.new(min[0], max[1], min[2]),
        Geom::Point3d.new(min[0], min[1], max[2]),
        Geom::Point3d.new(max[0], min[1], max[2]),
        Geom::Point3d.new(max[0], max[1], max[2]),
        Geom::Point3d.new(min[0], max[1], max[2])
      ]
    end
  end

  module Preview
    OVERLAY_NAME = PreviewOverlay::OVERLAY_NAME

    class << self
      def overlay
        @overlay ||= PreviewOverlay.new
      end

      def registered?
        listed_names.include?(OVERLAY_NAME)
      end

      def visible?
        Array(overlay.points).any? || Array(overlay.boxes).any?
      end

      def register
        model   = Sketchup.active_model
        manager = model.overlays
        return false if manager.nil?

        unregister
        @overlay = PreviewOverlay.new
        manager.add(@overlay)
        # Порядок обязателен: enabled включаётся только после add.
        @overlay.enabled = true
        @registered_model = model
        registered? && @overlay.enabled?
      rescue StandardError => e
        GN.log("overlay: #{e.message}")
        false
      end

      def unregister
        model   = Sketchup.active_model
        manager = model.overlays
        return false unless manager

        manager.to_a.each do |existing|
          manager.remove(existing) if (existing.name rescue '').to_s == OVERLAY_NAME
        end
        true
      rescue StandardError
        false
      end

      def show(geometry)
        return 0 if geometry.nil?

        register unless defined?(@registered_model) && @registered_model.equal?(Sketchup.active_model) && registered?
        overlay.points = geometry.points.dup
        overlay.boxes  = instance_boxes(geometry)
        Sketchup.active_model.active_view.invalidate
        Array(overlay.points).length + Array(overlay.boxes).length
      end

      def hide
        overlay.points = []
        overlay.boxes  = []
        Sketchup.active_model.active_view.invalidate
        0
      end

      # Предпросмотр геометрии графа — без записи в модель.
      def show_graph(graph, cache: nil)
        show_graph_with_stats(graph, cache: cache).first
      end

      # Возвращает [количество элементов, статистика кэша].
      def show_graph_with_stats(graph, cache: nil)
        geometry, stats = GN::Evaluator.collect_geometry_with_stats(graph, cache: cache)
        count = geometry.nil? ? hide : show(geometry)
        [count, stats]
      end

      def toggle_graph(graph, cache: nil)
        if visible?
          hide
          'Предпросмотр выключен'
        else
          count = show_graph(graph, cache: cache)
          count.zero? ? 'Граф не дал геометрии' : "Предпросмотр: #{count} элементов (без записи в модель)"
        end
      end

      def instance_boxes(geometry)
        geometry.instances.map do |inst|
          next if inst.definition.nil?

          box = inst.definition.bounds
          next if box.empty?

          corners_world = [box.min, box.max].map { |point| point.transform(inst.transformation) }
          min = [corners_world.map(&:x).min, corners_world.map(&:y).min, corners_world.map(&:z).min]
          max = [corners_world.map(&:x).max, corners_world.map(&:y).max, corners_world.map(&:z).max]
          [min, max]
        end.compact
      end

      private

      def listed_names
        Sketchup.active_model.overlays.to_a.map { |o| (o.name rescue '').to_s }
      rescue StandardError
        []
      end
    end
  end
end
