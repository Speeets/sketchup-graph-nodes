// GraphNodes: горячие петли ядра на C++ (вызываются из Ruby через Fiddle).
//
// Правила:
//   * только extern "C" и POD-типы — ABI стабилен для Fiddle;
//   * арифметика повторяет Ruby-эталон из src/core.rb бит-в-бит (detrand);
//   * DLL не ссылается на SketchUp API: чистые функции над массивами.
#include <cmath>
#include <cstdint>
#include <cstdio>

extern "C" {

// FNV-1a 32-бит: тот же полином, что в GN.fnv1a.
uint32_t gn_fnv1a(const char* s, int32_t len) {
  uint32_t h = 0x811C9DC5u;
  for (int32_t i = 0; i < len; ++i) {
    h ^= static_cast<uint8_t>(s[i]);
    h *= 0x01000193u;
  }
  return h;
}

// hashed_rand: 3 шага LCG над FNV-хэшем строки, нормализация в [0, 1).
double gn_hashed_rand(const char* s, int32_t len) {
  uint32_t v = gn_fnv1a(s, len);
  for (int i = 0; i < 3; ++i) v = v * 1664525u + 1013904223u;
  return static_cast<double>(v) / 4294967296.0;
}

// Значимый шум 2D (value noise) с билинейной интерполяцией — копия
// GN.value_noise без аллокаций строк в цикле.
double gn_value_noise(double x, double y, int32_t seed) {
  int32_t ix = static_cast<int32_t>(std::floor(x));  // floor и для отрицательных
  int32_t iy = static_cast<int32_t>(std::floor(y));
  double fx = x - ix;
  double fy = y - iy;
  double sx = fx * fx * (3.0 - 2.0 * fx);
  double sy = fy * fy * (3.0 - 2.0 * fy);

  char buf[64];
  auto corner = [&](int32_t a, int32_t b) -> double {
    int n = snprintf(buf, sizeof(buf), "%d,%d,%d", a, b, seed);
    return gn_hashed_rand(buf, n);
  };

  double v00 = corner(ix, iy);
  double v10 = corner(ix + 1, iy);
  double v01 = corner(ix, iy + 1);
  double v11 = corner(ix + 1, iy + 1);
  double v0 = v00 + sx * (v10 - v00);
  double v1 = v01 + sx * (v11 - v01);
  return v0 + sy * (v1 - v0);
}

// Пакетный шум: n точек за один вызов Fiddle (амортизирует маршаллинг).
void gn_value_noise_batch(int32_t seed, const double* xs, const double* ys,
                          int32_t n, double* out) {
  for (int32_t i = 0; i < n; ++i) out[i] = gn_value_noise(xs[i], ys[i], seed);
}

// Фильтр маски: out[j] = индекс элемента с mask[i] != 0 (или == 0 при invert),
// возвращает число отобранных индексов. Домен точки/экземпляра одинаков.
int32_t gn_mask_filter(const int8_t* mask, int32_t count, int32_t invert,
                       int32_t* out) {
  int32_t kept = 0;
  for (int32_t i = 0; i < count; ++i) {
    bool value = mask[i] != 0;
    if (invert ? !value : value) out[kept++] = i;
  }
  return kept;
}

}  // extern "C"
