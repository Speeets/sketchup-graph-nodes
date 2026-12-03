# frozen_string_literal: true

# Нативное ядро: горячие петли (FNV-хэш, value-noise, фильтр маски) на C++,
# вызываются через stdlib-Fiddle — без сторонних гемов. Если gn_core.dll не
# собрана, плагин работает на чистом Ruby: GN::Native.available? == false,
# а тесты сверяют эталон и ноды на любом пути.

module GN
  module Native
    DLL = File.join(GN::ROOT, 'native', 'gn_core.dll').freeze

    class << self
      def available?
        !library.nil?
      end

      def library
        return @library if defined?(@library)

        @library = begin
          require 'fiddle'
          Fiddle.dlopen(DLL)
        rescue LoadError, StandardError
          nil
        end
      end

      def fnv1a(str)
        return GN.fnv1a(str) unless (fn = native_fnv1a)

        s = str.to_s
        fn.call(s, s.bytesize).to_i
      end

      def value_noise(x, y, seed = 0)
        return GN.value_noise(x, y, seed) unless (fn = native_noise)

        fn.call(GN.num(x), GN.num(y), seed.to_i).to_f
      end

      # Пакетный шум: один вызов Fiddle на n точек — маршаллинг дешевле,
      # чем n одиночных. Возвращает Array<Float> длины n.
      def value_noise_batch(xs, ys, seed = 0)
        fn = native_noise_batch
        return xs.each_with_index.map { |x, i| GN.value_noise(x, ys[i], seed) } if fn.nil?

        n  = xs.length
        bx = pack_doubles(xs)
        by = pack_doubles(ys)
        bo = Fiddle::Pointer.malloc(n * 8)
        fn.call(seed.to_i, bx, by, n, bo)
        bo.to_s(n * 8).unpack('E*')
      end

      # Фильтр маски: массив 0/1 -> Array<Index> (invert меняет выбор).
      def mask_filter(mask, invert = false)
        fn = native_mask_filter
        if fn.nil?
          keep = []
          mask.each_with_index { |v, i| keep << i if invert ? v.zero? : !v.zero? }
          return keep
        end

        count = mask.length
        bm    = Fiddle::Pointer[mask.pack('c*')]
        out   = Fiddle::Pointer.malloc(count * 4)
        kept  = fn.call(bm, count, invert ? 1 : 0, out).to_i
        out.to_s(kept * 4).unpack('l*')
      end

      # KD-tree: индекс ближайшей точки sources для каждой точки queries.
      # points/queries: Array<[x, y, z]> (мм); результат Array<Int> — индекс
      # в points (при равенстве расстояний — меньший). Тот же детерминированный
      # алгоритм, что в gn_core.cpp: стабильная сортировка подотрезка по
      # (координата, индекс), медиана (lo+hi)/2, обход near->far.
      def kdtree_nearest(points, queries)
        fn = native_kdtree_nearest
        return kdtree_nearest_ruby(points, queries) if fn.nil?

        n = points.length
        m = queries.length
        return Array.new(m, -1) if n.zero?

        bpts = pack_doubles(points.flatten)
        bidx = Fiddle::Pointer.malloc(n * 4)
        native_kdtree_build.call(bpts, n, bidx)
        bq   = pack_doubles(queries.flatten)
        out  = Fiddle::Pointer.malloc([m, 1].max * 4)
        fn.call(bpts, bidx, n, bq, m, out)
        m.zero? ? [] : out.to_s(m * 4).unpack('l*')
      end

      # Тот же алгоритм на чистом Ruby — фолбэк без DLL и эталон для тестов.
      def kdtree_nearest_ruby(points, queries)
        n = points.length
        return Array.new(queries.length, -1) if n.zero?

        idx = (0...n).to_a
        kdtree_build_ruby(points, idx, 0, n, 0)
        queries.map { |q| kdtree_search_ruby(points, idx, 0, n, 0, q, [Float::INFINITY, -1])[1] }
      end

      private

      def kdtree_build_ruby(points, idx, lo, hi, depth)
        return if hi - lo <= 1

        axis = depth % 3
        mid  = (lo + hi) / 2
        seg  = idx[lo...hi].sort_by { |i| [points[i][axis], i] }
        seg.each_with_index { |v, k| idx[lo + k] = v }
        kdtree_build_ruby(points, idx, lo, mid, depth + 1)
        kdtree_build_ruby(points, idx, mid + 1, hi, depth + 1)
      end

      def kdtree_search_ruby(points, idx, lo, hi, depth, q, best)
        return best if lo >= hi

        axis = depth % 3
        mid  = (lo + hi) / 2
        p    = idx[mid]
        px   = points[p]
        dx   = px[0] - q[0]
        dy   = px[1] - q[1]
        dz   = px[2] - q[2]
        d2   = dx * dx + dy * dy + dz * dz
        best = [d2, p] if d2 < best[0] || (d2 == best[0] && p < best[1])

        diff = q[axis] - px[axis]
        if diff < 0.0
          best = kdtree_search_ruby(points, idx, lo, mid, depth + 1, q, best)
          best = kdtree_search_ruby(points, idx, mid + 1, hi, depth + 1, q, best) if diff * diff <= best[0]
        else
          best = kdtree_search_ruby(points, idx, mid + 1, hi, depth + 1, q, best)
          best = kdtree_search_ruby(points, idx, lo, mid, depth + 1, q, best) if diff * diff <= best[0]
        end
        best
      end

      def pack_doubles(values)
        Fiddle::Pointer[values.map { |v| GN.num(v) }.pack('E*')]
      end

      def native_fnv1a
        @fnv1a ||= bind('gn_fnv1a', [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_UINT)
      end

      def native_noise
        @noise ||= bind('gn_value_noise',
                        [Fiddle::TYPE_DOUBLE, Fiddle::TYPE_DOUBLE, Fiddle::TYPE_INT],
                        Fiddle::TYPE_DOUBLE)
      end

      def native_noise_batch
        @noise_batch ||= bind('gn_value_noise_batch',
                              [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
                               Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP],
                              Fiddle::TYPE_VOID)
      end

      def native_mask_filter
        @mask_filter ||= bind('gn_mask_filter',
                              [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_INT,
                               Fiddle::TYPE_VOIDP],
                              Fiddle::TYPE_INT)
      end

      def native_kdtree_build
        @kdtree_build ||= bind('gn_kdtree_build',
                               [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP],
                               Fiddle::TYPE_VOID)
      end

      def native_kdtree_nearest
        @kdtree_nearest ||= bind('gn_kdtree_nearest',
                                 [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT,
                                  Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP],
                                 Fiddle::TYPE_VOID)
      end

      def bind(name, signature, return_type)
        return nil if library.nil?

        Fiddle::Function.new(library[name], signature, return_type)
      rescue StandardError
        nil
      end
    end
  end
end
