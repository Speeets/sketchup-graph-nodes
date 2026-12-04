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

      # Сброс memoized Fiddle-объектов после пересборки DLL в живой сессии.
      def reset!
        instance_variables.each { |name| remove_instance_variable(name) }
        true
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
        raise ArgumentError, 'xs и ys должны быть одинаковой длины' unless xs.length == ys.length
        return [] if xs.empty?

        fn = native_noise_batch
        return xs.each_with_index.map { |x, i| GN.value_noise(x, ys[i], seed) } if fn.nil?

        n  = xs.length
        bx = pack_doubles(xs)
        by = pack_doubles(ys)
        with_native_buffer(n * 8) do |bo|
          fn.call(seed.to_i, bx, by, n, bo)
          bo.to_s(n * 8).unpack('E*')
        end
      end

      # Фильтр маски: массив 0/1 -> Array<Index> (invert меняет выбор).
      def mask_filter(mask, invert = false)
        return [] if mask.empty?

        fn = native_mask_filter
        if fn.nil?
          keep = []
          mask.each_with_index { |v, i| keep << i if invert ? v.zero? : !v.zero? }
          return keep
        end

        count = mask.length
        bm    = Fiddle::Pointer[mask.pack('c*')]
        with_native_buffer(count * 4) do |out|
          kept = fn.call(bm, count, invert ? 1 : 0, out).to_i
          out.to_s(kept * 4).unpack('l*')
        end
      end

      # KD-tree: индекс ближайшей точки sources для каждой точки queries.
      # points/queries: Array<[x, y, z]> (мм); результат Array<Int> — индекс
      # в points (при равенстве расстояний — меньший). Тот же детерминированный
      # алгоритм, что в gn_core.cpp: стабильная сортировка подотрезка по
      # (координата, индекс), медиана (lo+hi)/2, обход near->far.
      def kdtree_nearest(points, queries)
        validate_points!(points, 'points')
        validate_points!(queries, 'queries')

        fn = native_kdtree_nearest
        return kdtree_nearest_ruby(points, queries) if fn.nil?

        n = points.length
        m = queries.length
        return Array.new(m, -1) if n.zero?
        return [] if m.zero?

        bpts = pack_doubles(points.flatten)
        bq   = pack_doubles(queries.flatten)
        with_native_buffer(n * 4) do |bidx|
          native_kdtree_build.call(bpts, n, bidx)
          with_native_buffer(m * 4) do |out|
            fn.call(bpts, bidx, n, bq, m, out)
            out.to_s(m * 4).unpack('l*')
          end
        end
      end

      # Тот же алгоритм на чистом Ruby — фолбэк без DLL и эталон для тестов.
      def kdtree_nearest_ruby(points, queries)
        n = points.length
        return Array.new(queries.length, -1) if n.zero?

        idx = (0...n).to_a
        kdtree_build_ruby(points, idx, 0, n, 0)
        queries.map { |q| kdtree_search_ruby(points, idx, 0, n, 0, q, [Float::INFINITY, -1])[1] }
      end

      # Топосортировка Kahn: ids — массив id (индекс = id), y[i] — Y позиции,
      # from[]/to[] — рёбра (индексы). Стабильная очередь по (y, id); петли и
      # кратные рёбра считаются один раз. Возврат — порядок индексов
      # (частичный, если в графе цикл).
      def toposort(y, ids, from, to)
        raise ArgumentError, 'from и to должны быть одинаковой длины' unless from.length == to.length
        raise ArgumentError, 'y и ids должны быть одинаковой длины' unless y.length == ids.length
        unless from.each_with_index.all? { |f, i| f.is_a?(Integer) && to[i].is_a?(Integer) && f >= 0 && to[i] >= 0 && f < ids.length && to[i] < ids.length }
          raise ArgumentError, 'ребро содержит индекс вне диапазона ids'
        end

        fn = native_toposort
        return toposort_ruby(y, ids, from, to) if fn.nil?

        n = ids.length
        return [] if n.zero?

        by    = Fiddle::Pointer[y.map { |v| GN.num(v) }.pack('E*')]
        bfrom = Fiddle::Pointer[from.pack('l*')]
        bto   = Fiddle::Pointer[to.pack('l*')]
        with_pointer_array(ids) do |bptr|
          with_native_buffer(n * 4) do |out|
            done = fn.call(n, by, bptr, from.length, bfrom, bto, out).to_i
            out.to_s(done * 4).unpack('l*')
          end
        end
      end

      # Рубиновый эталон toposort (без DLL и для сверки в тестах).
      def toposort_ruby(y, ids, from, to)
        n = ids.length
        indeg = Array.new(n, 0)
        adj   = Array.new(n) { [] }
        from.each_with_index do |f, e|
          t = to[e]
          next if adj[f].include?(t)

          adj[f] << t
          indeg[t] += 1
        end
        less = ->(a, b) { (y[a] <=> y[b]).nonzero? || (ids[a] <=> ids[b]) }
        ready = (0...n).select { |i| indeg[i].zero? }.sort!(&less)
        sorted = []
        until ready.empty?
          id = ready.shift
          sorted << id
          adj[id].each do |nx|
            indeg[nx] -= 1
            next unless indeg[nx].zero?

            ready << nx
            ready.sort!(&less)
          end
        end
        sorted
      end

      # Подписи кэша: bases[i] — префикс «graph|id|type|params[|model][|rev]»
      # (inspect params остаётся на Ruby), ports[i*k+j] — имя входа j узла i,
      # src[i*k+j] = [индекс источника, имя его выхода] или nil. Возврат —
      # Array<String> подписей (рекурсивная склейка, cycle:id при цикле).
      def signature(ids, bases, ports, src)
        fn = native_signature
        return signature_ruby(ids, bases, ports, src) if fn.nil?

        n = ids.length
        return [] if n.zero?

        k = ports.length / n
        id_pool, id_off   = build_pool(ids)
        base_pool, b_off  = build_pool(bases)
        port_pool, p_off  = build_pool(ports)
        src_flat          = src.map { |pair| pair ? pair[1].to_s : '' }
        src_pool, s_off   = build_pool(src_flat)
        src_node          = src.map { |pair| pair ? pair[0] : -1 }

        cap = [n * 4096, 4096].max
        loop do
          result = with_native_buffer(cap) do |out|
            len = fn.call(n, k,
                          Fiddle::Pointer[id_pool], Fiddle::Pointer[id_off.pack('l*')],
                          Fiddle::Pointer[base_pool], Fiddle::Pointer[b_off.pack('l*')],
                          Fiddle::Pointer[port_pool], Fiddle::Pointer[p_off.pack('l*')],
                          Fiddle::Pointer[src_node.pack('l*')],
                          Fiddle::Pointer[src_pool], Fiddle::Pointer[s_off.pack('l*')],
                          out, cap).to_i
            len >= 0 ? out.to_s(len).force_encoding(Encoding::UTF_8).split("\0") : nil
          end
          return result if result

          cap *= 4
          raise 'native_signature: подписи слишком велики' if cap > 64 * 1024 * 1024
        end
      end

      # Рубиновый эталон signature (без DLL и для сверки в тестах).
      def signature_ruby(ids, bases, ports, src)
        n = ids.length
        k = ports.length / n
        sig    = Array.new(n)
        state  = Array.new(n, 0) # 0 — не посещён, 1 — в стеке, 2 — готово

        rec = lambda do |i|
          return sig[i] if state[i] == 2
          return "cycle:#{ids[i]}" if state[i] == 1

          state[i] = 1
          s = bases[i].to_s
          k.times do |j|
            pair = src[i * k + j]
            next if pair.nil?

            s += "|#{ports[i * k + j]}<-" + rec.call(pair[0]) + ".#{pair[1]}"
          end
          state[i] = 2
          sig[i] = s
        end
        n.times { |i| rec.call(i) }
        sig
      end

      private

      # NUL-пул строк + int32-смещения каждой строки.
      def build_pool(strings)
        pool   = +''
        offsets = []
        strings.each do |s|
          offsets << pool.bytesize
          pool << s.to_s << "\0"
        end
        [pool, offsets]
      end

      # Массив char* живёт только на время вызова: буфер освобождается
      # автоматически при выходе из блока (включая исключения).
      def with_pointer_array(strings)
        with_native_buffer(strings.length * 8) do |buf|
          strings.each_with_index do |s, i|
            buf[i * 8, 8] = [Fiddle::Pointer[s].to_i].pack('J')
          end
          yield buf
        end
      end

      def validate_points!(points, label)
        unless points.all? { |p| p.is_a?(Array) && p.length == 3 && p.all? { |v| v.is_a?(Numeric) } }
          raise ArgumentError, "#{label}: ожидаются точки [x, y, z] с числовыми координатами"
        end
      end

      # Fiddle::Pointer.malloc без freefunc не освобождается сборщиком Ruby.
      # Блоковая форма с RUBY_FREE гарантирует освобождение после unpack.
      def with_native_buffer(size)
        Fiddle::Pointer.malloc([size.to_i, 1].max, Fiddle::RUBY_FREE) { |ptr| yield ptr }
      end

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

      def native_toposort
        @toposort ||= bind('gn_toposort',
                           [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
                            Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
                            Fiddle::TYPE_VOIDP],
                           Fiddle::TYPE_INT)
      end

      def native_signature
        @signature ||= bind('gn_signature',
                            [Fiddle::TYPE_INT, Fiddle::TYPE_INT,
                             Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
                             Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
                             Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
                             Fiddle::TYPE_VOIDP,
                             Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
                             Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT],
                            Fiddle::TYPE_INT)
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
