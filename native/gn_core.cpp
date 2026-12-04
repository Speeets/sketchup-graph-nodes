// GraphNodes: горячие петли ядра на C++ (вызываются из Ruby через Fiddle).
//
// Правила:
//   * только extern "C" и POD-типы — ABI стабилен для Fiddle;
//   * арифметика повторяет Ruby-эталон из src/core.rb бит-в-бит (detrand);
//   * DLL не ссылается на SketchUp API: чистые функции над массивами.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#if defined(_WIN32)
  #define GN_API __declspec(dllexport)
#else
  #define GN_API __attribute__((visibility("default")))
#endif

// --- Подписи кэша ----------------------------------------------------------
// Рекурсивная склейка строк без Ruby-аллокаций на узел. Все строки — в пулах
// с NUL-разделителями, доступ по int32-смещениям (см. gn_signature ниже).
static std::string sig_rec(int32_t i, int32_t n, int32_t k,
                           const char* id_pool, const int32_t* id_off,
                           const char* base_pool, const int32_t* base_off,
                           const char* port_pool, const int32_t* port_off,
                           const int32_t* src_node,
                           const char* src_pool, const int32_t* src_off,
                           std::vector<std::string>& sig, std::vector<int8_t>& state) {
  if (state[i] == 2) return sig[i];
  if (state[i] == 1) return std::string("cycle:") + (id_pool + id_off[i]);
  state[i] = 1;
  std::string s = base_pool + base_off[i];
  for (int32_t j = 0; j < k; ++j) {
    const int32_t src = src_node[i * k + j];
    if (src < 0) continue;
    s += '|';
    s += port_pool + port_off[i * k + j];
    s += "<-";
    s += sig_rec(src, n, k, id_pool, id_off, base_pool, base_off,
                 port_pool, port_off, src_node, src_pool, src_off, sig, state);
    s += '.';
    s += src_pool + src_off[i * k + j];
  }
  state[i] = 2;
  sig[i] = s;
  return s;
}

extern "C" {

// FNV-1a 32-бит: тот же полином, что в GN.fnv1a.
GN_API uint32_t gn_fnv1a(const char* s, int32_t len) {
  uint32_t h = 0x811C9DC5u;
  for (int32_t i = 0; i < len; ++i) {
    h ^= static_cast<uint8_t>(s[i]);
    h *= 0x01000193u;
  }
  return h;
}

// hashed_rand: 3 шага LCG над FNV-хэшем строки, нормализация в [0, 1).
GN_API double gn_hashed_rand(const char* s, int32_t len) {
  uint32_t v = gn_fnv1a(s, len);
  for (int i = 0; i < 3; ++i) v = v * 1664525u + 1013904223u;
  return static_cast<double>(v) / 4294967296.0;
}

// Значимый шум 2D (value noise) с билинейной интерполяцией — копия
// GN.value_noise без аллокаций строк в цикле.
GN_API double gn_value_noise(double x, double y, int32_t seed) {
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
GN_API void gn_value_noise_batch(int32_t seed, const double* xs, const double* ys,
                          int32_t n, double* out) {
  for (int32_t i = 0; i < n; ++i) out[i] = gn_value_noise(xs[i], ys[i], seed);
}

// Фильтр маски: out[j] = индекс элемента с mask[i] != 0 (или == 0 при invert),
// возвращает число отобранных индексов. Домен точки/экземпляра одинаков.
GN_API int32_t gn_mask_filter(const int8_t* mask, int32_t count, int32_t invert,
                       int32_t* out) {
  int32_t kept = 0;
  for (int32_t i = 0; i < count; ++i) {
    bool value = mask[i] != 0;
    if (invert ? !value : value) out[kept++] = i;
  }
  return kept;
}

// KD-tree над точками (n*3 double, мм): неявное дерево на перестановке
// idx[0..n). Детерминизм для сверки с Ruby-эталоном: подотрезок
// сортируется стабильно по (координата, индекс), медиана (lo+hi)/2 делит
// [lo, mid) / (mid+1, hi). Тот же порядок обхода у поиска.
static void kdtree_build_rec(const double* pts, int32_t* idx,
                             int32_t lo, int32_t hi, int32_t depth) {
  if (hi - lo <= 1) return;
  const int32_t axis = depth % 3;
  const int32_t mid  = (lo + hi) / 2;
  std::sort(idx + lo, idx + hi, [&](int32_t a, int32_t b) {
    const double ka = pts[a * 3 + axis];
    const double kb = pts[b * 3 + axis];
    if (ka != kb) return ka < kb;
    return a < b;
  });
  kdtree_build_rec(pts, idx, lo, mid, depth + 1);
  kdtree_build_rec(pts, idx, mid + 1, hi, depth + 1);
}

GN_API void gn_kdtree_build(const double* pts, int32_t n, int32_t* idx) {
  for (int32_t i = 0; i < n; ++i) idx[i] = i;
  if (n > 0) kdtree_build_rec(pts, idx, 0, n, 0);
}

struct KdBest { int32_t i; double d2; };

static void kdtree_search_rec(const double* pts, const int32_t* idx,
                              int32_t lo, int32_t hi, int32_t depth,
                              const double* q, KdBest* best) {
  if (lo >= hi) return;
  const int32_t axis = depth % 3;
  const int32_t mid  = (lo + hi) / 2;
  const int32_t p    = idx[mid];
  const double dx = pts[p * 3] - q[0];
  const double dy = pts[p * 3 + 1] - q[1];
  const double dz = pts[p * 3 + 2] - q[2];
  const double d2 = dx * dx + dy * dy + dz * dz;
  if (d2 < best->d2 || (d2 == best->d2 && p < best->i)) {
    best->d2 = d2;
    best->i = p;
  }
  const double diff = q[axis] - pts[p * 3 + axis];
  if (diff < 0.0) {
    kdtree_search_rec(pts, idx, lo, mid, depth + 1, q, best);
    if (diff * diff <= best->d2) kdtree_search_rec(pts, idx, mid + 1, hi, depth + 1, q, best);
  } else {
    kdtree_search_rec(pts, idx, mid + 1, hi, depth + 1, q, best);
    if (diff * diff <= best->d2) kdtree_search_rec(pts, idx, lo, mid, depth + 1, q, best);
  }
}

// Ближайшая точка источника для каждой из m точек запроса (m*3 double):
// out[j] = исходный индекс points (при равенстве расстояний — меньший индекс).
GN_API void gn_kdtree_nearest(const double* pts, const int32_t* idx, int32_t n,
                       const double* q, int32_t m, int32_t* out) {
  for (int32_t j = 0; j < m; ++j) {
    KdBest best = { -1, 1.7976931348623157e308 };  // DBL_MAX без <cfloat>
    if (n > 0) kdtree_search_rec(pts, idx, 0, n, 0, q + j * 3, &best);
    out[j] = best.i;
  }
}

// --- Топосортировка (Кан) --------------------------------------------------
// n узлов: y[i] — Y позиции (double), ids[i] — C-строка id; m рёбра from[]/to[]
// (индексы узлов). Готовая очередь стабильна: (y, strcmp(id)). Петли from==to
// и кратные рёбра (from,to) считаются один раз — как в исправленном Ruby-эталоне.
// out[] = порядок индексов; возврат = число отсортированных (< n => есть цикл).
GN_API int32_t gn_toposort(int32_t n, const double* y, const char* const* ids,
                    int32_t m, const int32_t* from, const int32_t* to, int32_t* out) {
  std::vector<int32_t> indeg(n, 0);
  std::vector<std::vector<int32_t>> adj(n);
  for (int32_t e = 0; e < m; ++e) {
    // Самоссылка — тоже ребро: indegree узла никогда не станет нулевым,
    // поэтому топосорт вернёт частичный порядок, а Graph поднимет CycleError.
    bool seen = false;
    for (int32_t v : adj[from[e]]) { if (v == to[e]) { seen = true; break; } }
    if (seen) continue;
    adj[from[e]].push_back(to[e]);
    indeg[to[e]] += 1;
  }
  std::vector<int32_t> ready;
  for (int32_t i = 0; i < n; ++i) { if (indeg[i] == 0) ready.push_back(i); }
  auto less = [&](int32_t a, int32_t b) {
    if (y[a] != y[b]) return y[a] < y[b];
    return std::strcmp(ids[a], ids[b]) < 0;
  };
  std::sort(ready.begin(), ready.end(), less);
  int32_t done = 0;
  size_t head = 0;
  while (head < ready.size()) {
    const int32_t id = ready[head++];
    out[done++] = id;
    for (int32_t nx : adj[id]) {
      if (--indeg[nx] == 0) {
        ready.push_back(nx);
        std::sort(ready.begin() + head, ready.end(), less);
      }
    }
  }
  return done;
}

// --- Подписи кэша ----------------------------------------------------------
// Рекурсивная склейка «graph|id|type|params[|model][|rev]|порт<-источник.выход»;
// строки в NUL-пулах с доступом по int32-смещениям (sig_rec выше).
// Возврат = суммарная длина out (подписи через '\0'), -1 если out_cap мал.
GN_API int32_t gn_signature(int32_t n, int32_t k,
                     const char* id_pool, const int32_t* id_off,
                     const char* base_pool, const int32_t* base_off,
                     const char* port_pool, const int32_t* port_off,
                     const int32_t* src_node,
                     const char* src_pool, const int32_t* src_off,
                     char* out, int32_t out_cap) {
  std::vector<std::string> sig(n);
  std::vector<int8_t> state(n, 0);
  for (int32_t i = 0; i < n; ++i) sig_rec(i, n, k, id_pool, id_off, base_pool, base_off,
                                          port_pool, port_off, src_node, src_pool, src_off,
                                          sig, state);
  int32_t written = 0;
  for (int32_t i = 0; i < n; ++i) {
    const int32_t len = static_cast<int32_t>(sig[i].size());
    if (written + len + 1 > out_cap) return -1;
    std::memcpy(out + written, sig[i].data(), len);
    out[written + len] = '\0';
    written += len + 1;
  }
  return written;
}

}  // extern "C"
