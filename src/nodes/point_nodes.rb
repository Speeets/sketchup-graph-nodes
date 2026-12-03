# frozen_string_literal: true

# Ноды точек/сеток — источник домена, над которым работают поля.

module GN
  module Nodes
    # Прямая линия точек (Mesh Line). Даёт точки + рёбра.
    class MeshLine < GN::Node
      register 'gn.points.line', label: 'Mesh Line', category: 'Точки'

      input 'start', type: :vector_mm, default: [0, 0, 0], label: 'Старт, мм'
      input 'end', type: :vector_mm, default: [1000, 0, 0], label: 'Финиш, мм'
      input 'count', type: :int, default: 10, label: 'Число точек', min: 1, max: 1000, step: 1
      input 'offset', type: :vector_mm, default: [0, 0, 0], label: 'Смещение, мм'
      output 'geometry', type: :geometry, label: 'Точки/линия'
      output 'count', type: :int, label: 'Число точек'

      def compute(ctx)
        count = ctx.integer('count', 10, 1, 100_000)
        a = ctx.vector('start')
        b = ctx.vector('end')
        d = ctx.vector('offset')
        ux = b[0] - a[0]
        uy = b[1] - a[1]
        uz = b[2] - a[2]

        geometry = GN::Geometry.new
        index_attr = []
        t_attr     = []
        if count == 1
          geometry.add_point([a[0] + d[0], a[1] + d[1], a[2] + d[2]])
          index_attr << 0
          t_attr << 0.0
        else
          step = 1.0 / (count - 1)
          count.times do |i|
            t = i * step
            geometry.add_point([a[0] + ux * t + d[0], a[1] + uy * t + d[1], a[2] + uz * t + d[2]])
            index_attr << i
            t_attr << t
          end
          (count - 1).times { |i| geometry.edges << [i, i + 1] }
        end
        geometry.set_attribute('index', index_attr)
        geometry.set_attribute('t', t_attr)

        { 'geometry' => geometry, 'count' => count }
      end
    end

    # Сетка точек в плане. Атрибуты: index, row, col, uv.
    class GridPoints < GN::Node
      register 'gn.points.grid', label: 'Grid Points', category: 'Точки',
        aliases: ['сетка', 'решётка', 'массив точек'],
        description: 'Прямоугольная сетка точек с шагом в мм.'

      input 'count_x', type: :int, default: 5, label: 'Столбцов X', min: 1, max: 50, step: 1
      input 'count_y', type: :int, default: 3, label: 'Строк Y', min: 1, max: 50, step: 1
      input 'dx', type: :length_mm, default: 250.0, label: 'Шаг X, мм', min: 10, max: 5000, step: 10
      input 'dy', type: :length_mm, default: 250.0, label: 'Шаг Y, мм', min: 10, max: 5000, step: 10
      input 'origin', type: :vector_mm, default: [0, 0, 0], label: 'Начало, мм'
      input 'angle', type: :float, default: 0.0, label: 'Поворот плана, °', min: -180, max: 180, step: 1
      input 'height_field', type: :field_float, default: 0.0, label: 'Высота (поле)'
      output 'geometry', type: :geometry, label: 'Точки'
      output 'count', type: :int, label: 'Число точек'

      MAX_POINTS = 200_000

      def compute(ctx)
        cols = ctx.integer('count_x', 5, 1, 2000)
        rows = ctx.integer('count_y', 3, 1, 2000)
        raise GraphError, "слишком большая сетка: #{cols * rows} точек (макс #{MAX_POINTS})" if cols * rows > MAX_POINTS

        dx = ctx.length('dx', 250.0)
        dy = ctx.length('dy', 250.0)
        ox, oy, oz = ctx.vector('origin')
        angle = GN.deg2rad(ctx.number('angle', 0.0))
        cos   = Math.cos(angle)
        sin   = Math.sin(angle)
        height = ctx.field('height_field', 0.0)

        geometry = GN::Geometry.new
        index_attr = []
        row_attr   = []
        col_attr   = []
        uv_attr    = []
        denom_x    = cols > 1 ? cols - 1 : 1
        denom_y    = rows > 1 ? rows - 1 : 1

        rows.times do |row|
          cols.times do |col|
            lx = col * dx
            ly = row * dy
            geometry.add_point([ox + lx * cos - ly * sin, oy + lx * sin + ly * cos, oz])
            index = geometry.points.length - 1
            index_attr << index
            row_attr   << row
            col_attr   << col
            uv_attr    << [col.to_f / denom_x, row.to_f / denom_y]
          end
        end

        geometry.set_attribute('index', index_attr)
        geometry.set_attribute('row', row_attr)
        geometry.set_attribute('col', col_attr)
        geometry.set_attribute('uv', uv_attr)

        # Поле высоты применяем после того, как домен собран целиком: только так
        # index/uv/position внутри поля согласованы с реальными элементами.
        unless height.constant?
          geometry.points.each_with_index do |point, index|
            point[2] += GN.num(height.sample(ctx.sample(geometry, index)))
          end
        end

        { 'geometry' => geometry, 'count' => geometry.points.length }
      end
    end

    # Для каждой точки запроса — ближайшая точка источника. KD-tree:
    # native C++ (Fiddle) или тот же алгоритм на чистом Ruby без DLL.
    class NearestPoints < GN::Node
      register 'gn.points.nearest', label: 'Nearest Point', category: 'Точки',
        aliases: ['ближайшая точка', 'привязка', 'nearest', 'искать ближайший'],
        description: 'Для каждой точки запроса — ближайшая точка источника (KD-tree).'

      input 'points', type: :geometry, required: true, label: 'Источники'
      input 'query', type: :geometry, required: true, label: 'Запрос'
      input 'max_distance', type: :length_mm, default: 0.0,
            label: 'Лимит, мм (0 = без лимита)', min: 0, max: 100_000, step: 10, advanced: true
      output 'geometry', type: :geometry, label: 'Ближайшие точки'
      output 'distance', type: :field_float, label: 'Расстояние, мм'

      def compute(ctx)
        src = ctx.geometry('points')
        qry = ctx.geometry('query')
        lim = ctx.length('max_distance', 0.0)
        raise GraphError, 'источник точек пуст' if src.points.empty?

        idx = GN::Native.kdtree_nearest(src.points, qry.points)
        geometry = GN::Geometry.new
        dist     = []
        idx.each_with_index do |k, j|
          p = src.points[k]
          q = qry.points[j]
          d = Math.sqrt((p[0] - q[0])**2 + (p[1] - q[1])**2 + (p[2] - q[2])**2)
          raise GraphError, "нет точки ближе лимита #{lim} мм (минимум #{d.round(1)} мм)" if lim > 0 && d > lim

          geometry.add_point(p.dup)
          dist << GN.to_mm(d) # домен внутри в дюймах — выход поля в мм, как входы
        end
        geometry.set_attribute('index', idx)

        { 'geometry' => geometry,
          'distance' => GN::Field.new(->(s) { dist[s.index] }) }
      end
    end

    # Облако точек из произвольного распределения по прямоугольнику (для рассыпания).
    class ScatterPoints < GN::Node
      register 'gn.points.scatter', label: 'Scatter (случайные точки)', category: 'Точки'

      input 'count', type: :int, default: 100, label: 'Число точек', min: 0, max: 5000, step: 10
      input 'size_x', type: :length_mm, default: 3000.0, label: 'Область X, мм', min: 10, max: 20000, step: 50
      input 'size_y', type: :length_mm, default: 3000.0, label: 'Область Y, мм', min: 10, max: 20000, step: 50
      input 'origin', type: :vector_mm, default: [0, 0, 0], label: 'Начало, мм'
      output 'geometry', type: :geometry, label: 'Точки'

      def compute(ctx)
        count = ctx.integer('count', 100, 0, 100_000)
        sx    = ctx.length('size_x', 3000.0)
        sy    = ctx.length('size_y', 3000.0)
        ox, oy, oz = ctx.vector('origin')

        geometry = GN::Geometry.new
        count.times do |i|
          u = GN.hashed_rand("#{@id}|#{i}|x|#{GN.num(param('seed', 0)).to_i}")
          v = GN.hashed_rand("#{@id}|#{i}|y|#{GN.num(param('seed', 0)).to_i}")
          geometry.add_point([ox + u * sx, oy + v * sy, oz])
        end
        { 'geometry' => geometry }
      end
    end
  end
end
