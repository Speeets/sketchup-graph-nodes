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

      private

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

      def bind(name, signature, return_type)
        return nil if library.nil?

        Fiddle::Function.new(library[name], signature, return_type)
      rescue StandardError
        nil
      end
    end
  end
end
