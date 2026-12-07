/* GraphNodes — холст нодов для UI::HtmlDialog.
   Без внешних зависимостей: работает офлайн внутри SketchUp и в обычном
   браузере (mock-режим, когда window.sketchup отсутствует). */
(function () {
  'use strict';

  var NODE_W = 210, HEAD_H = 30, PORT_H = 20, PAD_BOTTOM = 8;

  /* Палитра типов портов в духе ComfyUI: цвет сокета и связи сразу говорит,
     какой тип данных течёт по проводу и куда его можно подключить. */
  var TYPE_COLORS = {
    geometry:    '#40a02b',
    float:       '#a1a1a1',
    int:         '#1dcfed',
    length_mm:   '#a1a1a1',
    field_float: '#c2c2c2',
    vector:      '#9b7bd8',
    vector_mm:   '#9b7bd8',
    field_vector:'#b49ae8',
    bool:        '#d16ba5',
    field_bool:  '#e38bb8',
    string:      '#70b2ff',
    status:      '#8b96a3',
    component:   '#e6a35c',
    any:         '#c8c8c8'
  };
  var LINK_DEFAULT = '#4a9eda';

  /* Blender-подобные акценты шапок по назначению ноды. */
  var CATEGORY_COLORS = {
    'Вход': '#6a5d4d', 'Точки': '#3f6f8f', 'Математика': '#3e5f76',
    'Геометрия': '#3d7a46', 'Экземпляры': '#477a70', 'Группы': '#6a4e7a',
    'Выход': '#7a4242', 'Утилиты': '#555555'
  };
  function categoryColor(category) { return CATEGORY_COLORS[category] || '#5d6a78'; }

  /* JS-зеркало Graph#compatible? из Ruby: какие widening-приведения
     разрешены — для подсветки «куда тянуть» при drag связи. */
  var COERCE = window.GN_COERCE || {
    int: ['float', 'field_float'],
    float: ['int', 'field_float', 'vector', 'vector_mm'],
    vector: ['field_vector'],
    vector_mm: ['field_vector', 'vector'],
    bool: ['field_bool'],
    field_bool: ['bool'],
    geometry: ['component'],
    points: ['geometry'],
    mesh: ['geometry']
  };

  function jsCompatible(from, to) {
    if (!from || !to || from === to) { return true; }
    if (from === 'any' || to === 'any') { return true; }
    return (COERCE[from] || []).indexOf(to) >= 0;
  }

  /* ---------------- мост Ruby <-> JS ---------------- */

  var Bridge = {
    seq: 0,
    pending: {},
    send: function (cmd, args) {
      return new Promise(function (resolve, reject) {
        var id = ++Bridge.seq;
        Bridge.pending[id] = { resolve: resolve, reject: reject };
        if (window.sketchup && typeof sketchup.gn === 'function') {
          sketchup.gn(JSON.stringify({ id: id, cmd: cmd, args: args || {} }));
        } else {
          window.setTimeout(function () {
            Bridge.reply({ id: id, result: Mock.run(cmd, args || {}) });
          }, 0);
        }
        window.setTimeout(function () {
          if (Bridge.pending[id]) {
            delete Bridge.pending[id];
            reject(new Error('таймаут ответа: ' + cmd));
          }
        }, 10000);
      });
    },
    reply: function (msg) {
      var handler = Bridge.pending[msg.id];
      if (handler) {
        delete Bridge.pending[msg.id];
        handler.resolve(msg.result);
      }
    }
  };
  window.GNBridge = Bridge;

  /* Ошибки страницы улетают в Ruby: иначе в CEF их негде увидеть. */
  window.onerror = function (message, url, line, column, error) {
    try {
      Bridge.send('client_error', {
        message: String(message),
        where: String(url) + ':' + line + ':' + column,
        stack: error && error.stack ? String(error.stack).slice(0, 600) : ''
      });
    } catch (ignored) { /* мост ещё не готов */ }
    return false;
  };

  window.addEventListener('unhandledrejection', function (ev) {
    try {
      var reason = ev.reason || {};
      Bridge.send('client_error', {
        message: 'unhandledrejection: ' + String(reason.message || reason),
        where: 'promise',
        stack: reason.stack ? String(reason.stack).slice(0, 600) : ''
      });
    } catch (ignored) { /* мост ещё не готов */ }
  });

  /* ---------------- mock-режим для браузера ---------------- */

  var Mock = {
    graph: window.GN_MOCK_GRAPH || {
      schema: 1, id: 'demo-scatter', name: 'Демо: массив на сетке (mock)',
      nodes: [
        { id: 'comp', type: 'gn.input.component', position: [-560, -140], params: { name: 'Кирпич' } },
        { id: 'grid', type: 'gn.points.grid', position: [-560, 120], params: { count_x: 6, count_y: 4, dx: 260, dy: 260, origin: [25000, 0, 0], angle: 0 } },
        { id: 'rot', type: 'gn.math.random', position: [-260, 20], params: { min: -18, max: 18, seed: 7 } },
        { id: 'rnd', type: 'gn.math.random', position: [-260, 220], params: { min: 0, max: 1, seed: 11 } },
        { id: 'map', type: 'gn.math.map_range', position: [-20, 220], params: { from_min: 0, from_max: 1, to_min: 0.7, to_max: 1.3 } },
        { id: 'inst', type: 'gn.instances.on_points', position: [240, 60], params: {} },
        { id: 'out', type: 'gn.output.group', position: [520, 60], params: { name: 'GraphNodes · Демо' } }
      ],
      links: [
        { from: { node: 'comp', port: 'component' }, to: { node: 'inst', port: 'instance' } },
        { from: { node: 'grid', port: 'geometry' }, to: { node: 'inst', port: 'points' } },
        { from: { node: 'rot', port: 'vector' }, to: { node: 'inst', port: 'rotation' } },
        { from: { node: 'rnd', port: 'value' }, to: { node: 'map', port: 'value' } },
        { from: { node: 'map', port: 'field' }, to: { node: 'inst', port: 'scale' } },
        { from: { node: 'inst', port: 'geometry' }, to: { node: 'out', port: 'geometry' } }
      ]
    },
    types: null,
    run: function (cmd, args) {
      if (window.GN_MOCK) { return window.GN_MOCK.run(cmd, args); }
      return { ok: false, message: 'mock-мост не загружен: нет mock_bridge.js' };
    }
  };

  /* ---------------- состояние ---------------- */

  var state = {
    graphs: [], active: null, types: [], groups: [], problems: [],
    crumbs: {}, catalog: null,
    view: { x: 60, y: 40, k: 1 },
    linkDraft: null, drag: null, pan: null,
    sel: {}, marquee: null, collapsed: {}, advanced: {}, minimap: null,
    search: null, paths: {}, views: {}, frameResize: null, clipboard: null, pointer: null,
    minimapDrag: false
  };

  function el(id) { return document.getElementById(id); }
  function graph() {
    for (var i = 0; i < state.graphs.length; i++) { if (state.graphs[i].id === state.active) { return state.graphs[i]; } }
    return state.graphs[0] || null;
  }
  function groupById(id) {
    for (var i = 0; i < state.groups.length; i++) { if (state.groups[i].id === id) { return state.groups[i]; } }
    return null;
  }
  function typeOf(typeId, node) {
    if (typeId === 'gn.group' && node && node.params) {
      var group = groupById(node.params.group);
      if (group) {
        return {
          type: 'gn.group', label: group.name || group.id, category: 'Группы',
          inputs: group.inputs || [], outputs: group.outputs || []
        };
      }
    }
    for (var i = 0; i < state.types.length; i++) { if (state.types[i].type === typeId) { return state.types[i]; } }
    return { label: typeId, inputs: [], outputs: [], category: '?' };
  }
  function nodeById(g, id) {
    for (var i = 0; i < g.nodes.length; i++) { if (g.nodes[i].id === id) { return g.nodes[i]; } }
    return null;
  }
  function selectedIds(g) {
    if (!g) { return []; }
    var ids = [];
    g.nodes.forEach(function (n) { if (state.sel[n.id] === true) { ids.push(n.id); } });
    return ids;
  }
  function linkInto(g, nodeId, port) {
    for (var i = 0; i < g.links.length; i++) {
      if (g.links[i].to.node === nodeId && g.links[i].to.port === port) { return g.links[i]; }
    }
    return null;
  }

  /* ---------------- уведомления ---------------- */

  var toastTimer = null;
  function toast(message, kind) {
    var box = el('toast');
    box.textContent = message;
    box.className = kind === 'err' ? 'err' : (kind === 'ok' ? 'ok' : '');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { box.className = 'hidden'; }, kind === 'err' ? 9000 : 4000);
  }
  function showProblems(problems) {
    state.problems = problems || [];
    var box = el('problems');
    if (!state.problems.length) { box.className = 'hidden'; return; }
    box.className = '';
    // ID нод и подписи приходят из JSON: только textContent, никакого HTML.
    box.textContent = '';
    var title = document.createElement('h4');
    title.textContent = 'Проблемы графа';
    var list = document.createElement('ul');
    state.problems.forEach(function (problem) {
      var item = document.createElement('li');
      item.textContent = String(problem);
      list.appendChild(item);
    });
    box.appendChild(title);
    box.appendChild(list);
  }

  /* ---------------- команды ---------------- */

  function call(cmd, args) {
    return Bridge.send(cmd, args).then(function (res) {
      if (!res) { throw new Error('пустой ответ Ruby'); }
      if (res.text) { toast(res.text, res.ok === false ? 'err' : 'ok'); }
      if (res.unknown) { toast(res.unknown, 'err'); }
      if (res.message) { toast(res.message, 'err'); }
      if (res.graph) { replaceGraph(res.graph); }
      if (res.group) { replaceGroup(res.group); }
      if (res.groups) { state.groups = res.groups; renderPalette(); }
      if (res.problems) { showProblems(res.problems); }
      if (res.state) { renderStatus(res.state); }
      if (res.graphs) {
        state.graphs = res.graphs;
        state.active = res.active || (res.graphs[0] && res.graphs[0].id) || null;
        renderGraphSelect();
        fitIfNeeded();
      } else {
        render();
      }
      if (res.ok) { scheduleSave(cmd); }
      return res;
    }).catch(function (err) {
      toast('Ошибка вызова ' + cmd + ': ' + err.message, 'err');
      throw err;
    });
  }

  function ensureOk(res) {
    if (!res || res.ok === false) {
      throw new Error((res && (res.message || res.unknown)) || 'команда не выполнена');
    }
    return res;
  }

  /* Blender привычно сохраняет рабочее состояние: правки графа не должны
     зависеть от отдельного «Сохранить». Для уже персистящихся команд
     повторный save дешёвый, для drag серия схлопывается debounce. */
  var AUTOSAVE = {
    add_node: true, remove_node: true, move_node: true, link: true, unlink: true,
    set_param: true, rename_graph: true, update_group: true, new_graph: true,
    duplicate_graph: true
  };
  var saveTimer = null;
  function scheduleSave(cmd) {
    if (!AUTOSAVE[cmd]) { return; }
    clearTimeout(saveTimer);
    saveTimer = setTimeout(function () {
      Bridge.send('save', {}).catch(function () { /* следующая правка повторит */ });
    }, 450);
  }

  function replaceGraph(g) {
    var found = false;
    for (var i = 0; i < state.graphs.length; i++) {
      if (state.graphs[i].id === g.id) { state.graphs[i] = g; found = true; break; }
    }
    if (!found) { state.graphs.push(g); }
    state.active = g.id;
    renderGraphSelect();
  }

  function replaceGroup(summary) {
    if (!summary) { return; }
    for (var i = 0; i < state.groups.length; i++) {
      if (state.groups[i].id === summary.id) { state.groups[i] = summary; renderPalette(); return; }
    }
    state.groups.push(summary);
    renderPalette();
  }

  // Дрелл-ин: двойной клик по Group-ноде открывает её подграф на том же
  // холсте; «← имя» в шапке возвращает в родительский граф.
  function openGroup(parentId, groupId) {
    var gid = 'group:' + groupId;
    state.crumbs[gid] = parentId;
    call('graph', { graph: gid }).then(function (res) {
      if (res.ok) { activateGraph(gid); }
    });
  }

  /* Единая точка смены графа: имя, crumb, camera и transient-состояния не
     переезжают в другой граф. Выделение и начатая связь не действуют между графами. */
  function activateGraph(id) {
    if (!id) { return; }
    if (state.active && state.active !== id) {
      state.views[state.active] = { x: state.view.x, y: state.view.y, k: state.view.k };
    }
    state.active = id;
    state.sel = {};
    state.linkDraft = null;
    state.drag = null;
    state.pan = null;
    state.marquee = null;
    closeNodeSearch();
    clearCompatible();
    showProblems([]);
    renderGraphSelect();
    var saved = state.views[id];
    if (saved) {
      state.view = { x: saved.x, y: saved.y, k: saved.k };
      el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
      el('canvas').style.backgroundSize = (26 * state.view.k) + 'px ' + (26 * state.view.k) + 'px';
      render();
    } else {
      fitIfNeeded();
    }
  }

  /* ---------------- отрисовка ---------------- */

  function render() {
    var g = graph();
    var nodesLayer = el('nodes');
    nodesLayer.innerHTML = '';
    el('links').innerHTML = '';
    if (!g) {
      renderGhost();
      renderMinimap(null);
      return;
    }

    g.nodes.forEach(function (node, index) { renderNode(g, node, nodesLayer, index); });
    g.links.forEach(function (link) { renderLink(link); });
    renderGhost();
    renderMinimap(g);
  }

  function portLayout(node) {
    if (node.type === 'gn.utility.frame') {
      return { inputs: [], outputs: [], height: Number(node.params && node.params.height) || 220 };
    }
    var t = typeOf(node.type, node);
    var inputs = t.inputs || [];
    var outputs = t.outputs || [];
    var showAdv = !!state.advanced[node.id];
    var visible = outputs.length;
    inputs.forEach(function (port) { if (showAdv || !port.advanced) { visible += 1; } });
    var collapsed = !!state.collapsed[node.id];
    return {
      inputs: inputs, outputs: outputs,
      height: collapsed ? HEAD_H + PAD_BOTTOM : HEAD_H + visible * PORT_H + PAD_BOTTOM
    };
  }

  function nodeWidth(node) {
    if (node.type === 'gn.utility.frame') { return Number(node.params && node.params.width) || 360; }
    if (node.type === 'gn.utility.reroute') { return 96; }
    return NODE_W;
  }

  function renderNode(g, node, layer, index) {
    var t = typeOf(node.type, node);
    var layout = portLayout(node);
    var frame = node.type === 'gn.utility.frame';
    var box = document.createElement('div');
    box.className = 'node' + (state.sel[node.id] ? ' selected' : '') +
      (state.collapsed[node.id] ? ' collapsed' : '') +
      (state.advanced[node.id] ? ' show-adv' : '') +
      (frame ? ' frame-node' : '') + (node.type === 'gn.utility.reroute' ? ' reroute' : '');
    box.dataset.node = node.id;
    box.dataset.category = t.category || '';
    box.style.setProperty('--node-accent', categoryColor(t.category));
    box.style.left = (node.position[0] * state.view.k + state.view.x) + 'px';
    box.style.top = (node.position[1] * state.view.k + state.view.y) + 'px';
    box.style.width = nodeWidth(node) + 'px';
    box.style.height = layout.height + 'px';
    box.style.transform = 'scale(' + state.view.k + ')';
    box.style.transformOrigin = '0 0';

    var head = document.createElement('div');
    head.className = 'node-head';
    if (t.description) { head.title = t.description; }
    if (frame) {
      head.innerHTML = '<span class="frame-title">' + esc(node.label || t.label) + '</span>';
      head.addEventListener('mousedown', function (ev) { startNodeDrag(ev, node); });
      box.appendChild(head);
      var grip = document.createElement('div');
      grip.className = 'frame-resize';
      grip.title = 'изменить размер Frame';
      grip.addEventListener('mousedown', function (ev) { startFrameResize(ev, node); });
      box.appendChild(grip);
      el('nodes').appendChild(box);
      return;
    }
    head.innerHTML = '<span class="fold">' + (state.collapsed[node.id] ? '&#9656;' : '&#9662;') + '</span>' +
      '<span class="label">' + esc(node.label || t.label) + '</span><span class="id">' + esc(node.id) +
      '</span><span class="badge">#' + (index + 1) + '</span>' +
      (hasAdvanced(t) ? '<span class="adv-toggle" title="показать/скрыть доп. параметры">доп.</span>' : '') +
      '<span class="kill" title="удалить ноду">&#10005;</span>';
    var advBtn = head.querySelector('.adv-toggle');
    if (advBtn) {
      advBtn.addEventListener('mousedown', function (ev) {
        ev.stopPropagation();
        ev.preventDefault();
        state.advanced[node.id] = !state.advanced[node.id];
        render();
      });
    }
    head.querySelector('.kill').addEventListener('mousedown', function (ev) {
      // mousedown, а не click: drag пересоздаёт DOM между нажатием и
      // отпусканием, и click на старый узел не доходит.
      ev.stopPropagation();
      ev.preventDefault();
      call('remove_node', { graph: g.id, node: node.id });
    });
    head.querySelector('.fold').addEventListener('mousedown', function (ev) {
      ev.stopPropagation();
      ev.preventDefault();
      state.collapsed[node.id] = !state.collapsed[node.id];
      render();
    });
    head.addEventListener('mousedown', function (ev) { startNodeDrag(ev, node); });
    if (node.type === 'gn.group' && node.params && node.params.group) {
      head.title = 'двойной клик — открыть подграф группы';
      head.addEventListener('dblclick', function (ev) {
        ev.stopPropagation();
        openGroup(g.id, node.params.group);
      });
    }
    box.appendChild(head);

    layout.inputs.forEach(function (port) { box.appendChild(renderPort(g, node, port, 'in')); });
    layout.outputs.forEach(function (port) { box.appendChild(renderPort(g, node, port, 'out')); });

    el('nodes').appendChild(box);
  }

  function renderPort(g, node, port, kind) {
    var row = document.createElement('div');
    row.className = 'port ' + kind + (port.advanced ? ' adv' : '');
    row.dataset.node = node.id;
    row.dataset.port = port.name;
    row.dataset.kind = kind;
    row.dataset.ptype = port.type;

    var link = kind === 'in' ? linkInto(g, node.id, port.name) : null;
    if (link) { row.classList.add('linked'); }

    var dot = document.createElement('span');
    dot.className = 'dot';
    dot.title = kind === 'in' ? 'клик — подключить поле/ноду' : 'клик — начать связь';
    dot.addEventListener('mousedown', function (ev) { ev.stopPropagation(); onPortDown(ev, node.id, port, kind); });
    row.appendChild(dot);

    var name = document.createElement('span');
    name.className = 'name';
    name.textContent = port.label || port.name;
    name.title = port.label || port.name;
    if (g.id.indexOf('group:') === 0 &&
        (node.type === 'gn.group.input' || node.type === 'gn.group.output')) {
      name.className = 'name renameable';
      name.title = 'клик — переименовать подпись порта группы';
      name.addEventListener('click', function (ev) {
        ev.stopPropagation();
        var next = prompt('Подпись порта ' + port.name + ':', port.label || port.name);
        if (next === null || next.trim() === '') { return; }
        var patch = {};
        patch[node.type === 'gn.group.input' ? 'inputs' : 'outputs'] = [{ name: port.name, label: next.trim() }];
        call('update_group', { group: g.id.slice(6), name: null, inputs: patch.inputs, outputs: patch.outputs });
      });
    }
    row.appendChild(name);

    if (kind === 'in' && !link) {
      row.appendChild(renderEditor(g, node, port));
    } else {
      var badge = document.createElement('span');
      badge.className = 'type';
      badge.textContent = link ? (link.from.node + '.' + link.from.port) : port.type;
      row.appendChild(badge);
    }
    return row;
  }

  function normalizePortNumber(port, value) {
    var number = Number(value);
    if (!isFinite(number)) { return null; }
    if (port.type === 'int') { number = Math.round(number); }
    if (port.min !== undefined && port.min !== null) { number = Math.max(Number(port.min), number); }
    if (port.max !== undefined && port.max !== null) { number = Math.min(Number(port.max), number); }
    return number;
  }

  function renderEditor(g, node, port) {
    var wrap = document.createElement('span');
    wrap.className = 'editor';
    var current = node.params && node.params[port.name] !== undefined ? node.params[port.name] : port.default;

    if (port.type === 'bool' || port.type === 'field_bool') {
      var check = document.createElement('input');
      check.type = 'checkbox';
      check.checked = current === true || current === 'true';
      if (port.type === 'field_bool') { check.title = 'константа маски; подключите Compare/Boolean для условия'; }
      check.addEventListener('change', function () { commit(g, node, port.name, check.checked); });
      wrap.appendChild(check);
      return wrap;
    }

    if (port.type === 'vector' || port.type === 'vector_mm') {
      var base = Array.isArray(current) ? current : [0, 0, 0];
      ['x', 'y', 'z'].forEach(function (axis, i) {
        var input = document.createElement('input');
        input.type = 'number';
        input.className = 'axis';
        input.step = 'any';
        input.value = Number(base[i] || 0);
        input.title = axis;
        input.addEventListener('change', function () {
          var next = [Number(wrap.children[0].value), Number(wrap.children[1].value), Number(wrap.children[2].value)];
          commit(g, node, port.name, next);
        });
        wrap.appendChild(input);
      });
      return wrap;
    }

    if (port.type === 'float' || port.type === 'int' || port.type === 'length_mm' || port.type === 'field_float') {
      var numValue = Number(current === undefined || current === null ? 0 : current);
      if (port.min !== undefined && port.min !== null && port.max !== undefined && port.max !== null) {
        var slider = document.createElement('input');
        slider.type = 'range';
        slider.min = String(port.min);
        slider.max = String(port.max);
        slider.step = String(port.step || (port.type === 'int' ? 1 : 0.5));
        slider.value = String(numValue);
        slider.title = (port.label || port.name) + ': ' + port.min + '…' + port.max;

        var num = document.createElement('input');
        num.type = 'number';
        num.className = 'num';
        num.step = String(port.step || (port.type === 'int' ? 1 : 'any'));
        num.min = String(port.min);
        num.max = String(port.max);
        num.value = numValue;

        slider.addEventListener('input', function () {
          num.value = slider.value;
          livePreview(g, node, port.name, Number(slider.value));
        });
        slider.addEventListener('change', function () {
          num.value = slider.value;
          commitNow(g, node, port.name, Number(slider.value));
        });
        num.addEventListener('change', function () {
          var typed = normalizePortNumber(port, num.value);
          if (typed === null) { toast('Нужно конечное число', 'err'); num.value = numValue; return; }
          slider.value = typed;
          num.value = typed;
          commitNow(g, node, port.name, typed);
        });

        wrap.appendChild(slider);
        wrap.appendChild(num);
        return wrap;
      }

      var numField = document.createElement('input');
      numField.type = 'number';
      numField.step = 'any';
      numField.value = numValue;
      if (port.type === 'field_float') { numField.title = 'константа поля; подключите ноду поля для вариаций'; }
      numField.addEventListener('change', function () {
        var typed = normalizePortNumber(port, numField.value);
        if (typed === null) { toast('Нужно конечное число', 'err'); return; }
        numField.value = typed;
        commit(g, node, port.name, typed);
      });
      wrap.appendChild(numField);
      return wrap;
    }

    if (port.type === 'component' || port.type === 'string') {
      var text = document.createElement('input');
      text.type = 'text';
      text.value = current === undefined || current === null ? '' : String(current);
      text.title = port.type === 'component' ? 'именно компонента в модели (или возьми из выделения)' : 'текст';
      text.addEventListener('change', function () { commit(g, node, port.name, text.value); });
      wrap.appendChild(text);
      return wrap;
    }

    var hint = document.createElement('span');
    hint.className = 'field-badge';
    hint.textContent = port.type === 'geometry' ? 'нужна связь' : port.type;
    wrap.appendChild(hint);
    return wrap;
  }

  var commitTimer = {};
  function commit(g, node, param, value) {
    var key = g.id + ':' + node.id + ':' + param;
    commitTimer[key] = value;
    clearTimeout(commitTimer[key + '_t']);
    commitTimer[key + '_t'] = setTimeout(function () {
      call('set_param', { graph: g.id, node: node.id, param: param, value: commitTimer[key] });
    }, 180);
  }

  /* ---------------- живой предпросмотр ----------------
     Пока тянем слайдер: set_param(quiet) без перерисовки холста и dry-run
     preview через Overlay. На отпускании — обычный apply (запись в модель),
     после которого предпросмотр прячется. Ответы preview не трогают DOM,
     иначе ползунок уничтожался бы прямо под курсором. */

  var live = { busy: false, pending: null, dragging: false };

  function livePreview(g, node, param, value) {
    node.params = node.params || {};
    node.params[param] = value;
    live.dragging = true;
    live.pending = { graph: g.id, node: node.id, param: param, value: value };
    pumpLive();
  }

  function pumpLive() {
    if (live.busy || !live.pending) { return; }
    var job = live.pending;
    live.pending = null;
    live.busy = true;
    Bridge.send('set_param', {
      graph: job.graph, node: job.node, param: job.param, value: job.value, quiet: true
    }).then(function (res) {
      if (res && res.ok === false) { throw new Error(res.message || res.unknown || 'set_param'); }
      if (!live.dragging) { return null; }
      return Bridge.send('preview', { graph: job.graph });
    }).then(function (res) {
      if (res && res.ok === false) { throw new Error(res.message || 'preview'); }
    }).catch(function (err) {
      live.dragging = false;
      toast('Живой предпросмотр: ' + err.message, 'err');
    }).then(function () {
      live.busy = false;
      pumpLive();
    });
  }

  function commitNow(g, node, param, value) {
    live.pending = null;
    live.dragging = false;
    node.params = node.params || {};
    node.params[param] = value;
    call('set_param', { graph: g.id, node: node.id, param: param, value: value })
      .then(ensureOk)
      .then(function () { return call('apply', { graph: g.id }); })
      .then(ensureOk)
      .then(function () { return Bridge.send('hide_preview', {}); })
      .catch(function () { /* ошибки уже показаны в call() */ });
  }

  function renderLink(link) {
    var from = portRect(link.from.node, link.from.port, 'out');
    var to = portRect(link.to.node, link.to.port, 'in');
    if (!from || !to) { return; }
    var d = bezier(from, to);
    var path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', d);
    path.setAttribute('class', 'link-path');
    path.setAttribute('stroke', colorFor(link));
    el('links').appendChild(path);

    /* Blender-провод интерактивен: Alt+клик вставляет Reroute, ПКМ удаляет
       связь. Тонкая видимая линия остаётся pointer-events:none, широкая
       прозрачная копия служит только зоной попадания. */
    var hit = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    hit.setAttribute('d', d);
    hit.setAttribute('class', 'link-hit');
    hit.setAttribute('stroke', 'transparent');
    var title = document.createElementNS('http://www.w3.org/2000/svg', 'title');
    title.textContent = 'Alt+клик — вставить Reroute · ПКМ — отсоединить';
    hit.appendChild(title);
    hit.addEventListener('contextmenu', function (ev) {
      ev.preventDefault();
      ev.stopPropagation();
      call('unlink', { graph: graph().id, node: link.to.node, port: link.to.port });
    });
    hit.addEventListener('click', function (ev) {
      if (!ev.altKey) { return; }
      ev.preventDefault();
      ev.stopPropagation();
      insertReroute(link, ev);
    });
    el('links').appendChild(hit);
  }

  function insertReroute(link, ev) {
    var g = graph();
    if (!g) { return; }
    var host = el('canvas-wrap').getBoundingClientRect();
    var x = Math.round((ev.clientX - host.left - state.view.x) / state.view.k);
    var y = Math.round((ev.clientY - host.top - state.view.y) / state.view.k);
    // Одна атомарная команда Ruby: без промежуточных состояний и с одним undo.
    call('insert_reroute', {
      graph: g.id, from: { node: link.from.node, port: link.from.port },
      to: { node: link.to.node, port: link.to.port }, x: x, y: y
    }).then(ensureOk).catch(function () { /* ошибка уже показана call() */ });
  }

  function portTypeOf(nodeId, portName, kind) {
    var g = graph();
    if (!g) { return null; }
    var found = null;
    g.nodes.forEach(function (node) {
      if (node.id !== nodeId) { return; }
      var t = typeOf(node.type, node);
      var list = (kind === 'out' ? t.outputs : t.inputs) || [];
      list.forEach(function (port) { if (port.name === portName) { found = port.type; } });
    });
    return found;
  }

  function colorFor(link) {
    var type = portTypeOf(link.from.node, link.from.port, 'out');
    return TYPE_COLORS[type] || LINK_DEFAULT;
  }

  function portRect(nodeId, portName, kind) {
    // ID из импортированного JSON может содержать кавычки/скобки: не
    // интерполируем его в CSS selector, сравниваем dataset напрямую.
    var rows = document.querySelectorAll('.node .port');
    var node = null;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].dataset.node === nodeId && rows[i].dataset.port === portName && rows[i].dataset.kind === kind) {
        node = rows[i];
        break;
      }
    }
    if (!node) { return null; }
    var dot = node.querySelector('.dot');
    var rect = (dot || node).getBoundingClientRect();
    var host = el('canvas-wrap').getBoundingClientRect();
    if (!rect.width && !rect.height) {
      // Свёрнутая нода: порт скрыт, якорь связи — край шапки карточки.
      var box = null;
      var boxes = document.querySelectorAll('.node');
      for (var j = 0; j < boxes.length; j++) {
        if (boxes[j].dataset.node === nodeId) { box = boxes[j]; break; }
      }
      if (!box) { return null; }
      var br = box.getBoundingClientRect();
      return { x: (kind === 'in' ? br.left : br.right) - host.left, y: br.top + HEAD_H * state.view.k / 2 - host.top };
    }
    return { x: rect.left - host.left + rect.width / 2, y: rect.top - host.top + rect.height / 2 };
  }

  function bezier(a, b) {
    var dx = Math.max(40, Math.abs(b.x - a.x) * 0.5);
    return 'M' + a.x + ',' + a.y + ' C' + (a.x + dx) + ',' + a.y + ' ' + (b.x - dx) + ',' + b.y + ' ' + b.x + ',' + b.y;
  }

  function renderGhost() {
    var svg = el('ghost-svg');
    svg.innerHTML = '';
    if (!state.linkDraft) { return; }
    var from = portRect(state.linkDraft.node, state.linkDraft.port, 'out');
    if (!from) {
      state.linkDraft = null;
      clearCompatible();
      return;
    }
    var path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('id', 'ghost-path');
    path.setAttribute('d', bezier(from, { x: state.linkDraft.mx, y: state.linkDraft.my }));
    path.setAttribute('stroke', TYPE_COLORS[state.linkDraft.type] || LINK_DEFAULT);
    svg.appendChild(path);
  }

  /* Миникарта в духе ComfyUI: overview нод + рамка видимой области;
     клик по миникарте центрирует камеру на точке. */
  var MINI_W = 150, MINI_H = 100;

  function renderMinimap(g) {
    var svg = el('minimap-svg');
    if (!svg) { return; }
    svg.innerHTML = '';
    if (!g || !g.nodes.length) { state.minimap = null; return; }

    var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    g.nodes.forEach(function (node) {
      minX = Math.min(minX, node.position[0]);
      minY = Math.min(minY, node.position[1]);
      maxX = Math.max(maxX, node.position[0] + nodeWidth(node));
      maxY = Math.max(maxY, node.position[1] + portLayout(node).height);
    });
    var pad = 10;
    var spanX = Math.max(1, maxX - minX);
    var spanY = Math.max(1, maxY - minY);
    var k = Math.min((MINI_W - pad * 2) / spanX, (MINI_H - pad * 2) / spanY);
    var ox = (MINI_W - spanX * k) / 2 - minX * k;
    var oy = (MINI_H - spanY * k) / 2 - minY * k;
    state.minimap = { k: k, ox: ox, oy: oy };

    g.nodes.forEach(function (node) {
      var r = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
      r.setAttribute('x', node.position[0] * k + ox);
      r.setAttribute('y', node.position[1] * k + oy);
      r.setAttribute('width', nodeWidth(node) * k);
      r.setAttribute('height', portLayout(node).height * k);
      r.setAttribute('class', 'mini-node' + (state.sel[node.id] ? ' sel' : ''));
      svg.appendChild(r);
    });

    var host = el('canvas-wrap').getBoundingClientRect();
    var vx = -state.view.x / state.view.k;
    var vy = -state.view.y / state.view.k;
    var vr = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    var left = Math.max(0, Math.min(MINI_W, vx * k + ox));
    var top = Math.max(0, Math.min(MINI_H, vy * k + oy));
    var right = Math.max(0, Math.min(MINI_W, (vx + host.width / state.view.k) * k + ox));
    var bottom = Math.max(0, Math.min(MINI_H, (vy + host.height / state.view.k) * k + oy));
    vr.setAttribute('x', left);
    vr.setAttribute('y', top);
    vr.setAttribute('width', Math.max(0, right - left));
    vr.setAttribute('height', Math.max(0, bottom - top));
    vr.setAttribute('class', 'mini-view');
    svg.appendChild(vr);
  }

  window.addEventListener('resize', function () { renderMinimap(graph()); });

  function centerMinimap(ev) {
    var m = state.minimap;
    if (!m) { return; }
    var rect = el('minimap').getBoundingClientRect();
    var worldX = (ev.clientX - rect.left - m.ox) / m.k;
    var worldY = (ev.clientY - rect.top - m.oy) / m.k;
    var host = el('canvas-wrap').getBoundingClientRect();
    state.view.x = host.width / 2 - worldX * state.view.k;
    state.view.y = host.height / 2 - worldY * state.view.k;
    el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
    scheduleRender();
  }

  el('minimap').addEventListener('mousedown', function (ev) {
    if (!state.minimap) { return; }
    ev.stopPropagation();
    ev.preventDefault();
    state.minimapDrag = true;
    centerMinimap(ev);
  });

  function esc(text) {    return String(text === undefined || text === null ? '' : text)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }

  /* Вписывать нужно один раз на граф: пользователь мог сам разложить ноды,
     и перескакивать на авто-вид при каждой команде было бы неудобно. */
  function fitIfNeeded() {
    var g = graph();
    if (!g) { render(); return; }
    state.fitted = state.fitted || {};
    if (state.fitted[g.id]) { render(); } else { state.fitted[g.id] = true; fitView(); }
  }

  /* Вписать граф в окно: позиции нодов приходят из JSON в произвольных
     координатах, поэтому первый кадр всегда центрируется по содержимому. */
  /* Home — весь граф, F — только выделенные ноды. */
  function fitView() {
    var g = graph();
    if (g) { fitToNodes(g.nodes); }
  }

  function fitSelection() {
    var g = graph();
    var ids = selectedIds(g);
    if (!g || !ids.length) { fitView(); return; }
    fitToNodes(g.nodes.filter(function (n) { return ids.indexOf(n.id) >= 0; }));
  }

  function fitToNodes(nodes) {
    if (!nodes || !nodes.length) { return; }
    var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    nodes.forEach(function (node) {
      var height = portLayout(node).height;
      minX = Math.min(minX, node.position[0]);
      minY = Math.min(minY, node.position[1]);
      maxX = Math.max(maxX, node.position[0] + nodeWidth(node));
      maxY = Math.max(maxY, node.position[1] + height);
    });
    var rect = el('canvas-wrap').getBoundingClientRect();
    var pad = 34;
    var spanX = Math.max(1, maxX - minX);
    var spanY = Math.max(1, maxY - minY);
    var k = Math.min((rect.width - pad * 2) / spanX, (rect.height - pad * 2) / spanY);
    k = Math.max(0.05, Math.min(1.15, k));
    state.view.k = k;
    state.view.x = (rect.width - spanX * k) / 2 - minX * k;
    state.view.y = (rect.height - spanY * k) / 2 - minY * k;
    el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
    el('canvas').style.backgroundSize = (26 * k) + 'px ' + (26 * k) + 'px';
    render();
  }

  /* ---------------- авто-раскладка ---------------- */

  /* Слои по самой длинной цепочке входов: источники слева, выходы справа.
     Цикл не уронит раскладку — visiting обрывает рекурсию. */
  function autoLayout() {
    var g = graph();
    if (!g || !g.nodes.length) { return; }
    var incoming = {}, outgoing = {}, memo = {}, visiting = {}, columns = {};
    g.nodes.forEach(function (n) { incoming[n.id] = []; outgoing[n.id] = []; });
    g.links.forEach(function (link) {
      if (link.from.node === link.to.node) { return; }
      if (!incoming[link.to.node] || !outgoing[link.from.node]) { return; }
      incoming[link.to.node].push(link.from.node);
      outgoing[link.from.node].push(link.to.node);
    });
    function depth(id) {
      if (memo[id] !== undefined) { return memo[id]; }
      if (visiting[id]) { return 0; }
      visiting[id] = true;
      var d = 0;
      incoming[id].forEach(function (src) { d = Math.max(d, depth(src) + 1); });
      delete visiting[id];
      memo[id] = d;
      return d;
    }
    g.nodes.forEach(function (n) {
      var d = depth(n.id);
      (columns[d] = columns[d] || []).push(n);
    });
    var x = 0;
    Object.keys(columns).sort(function (a, b) { return Number(a) - Number(b); }).forEach(function (key) {
      var y = 0;
      columns[key].sort(function (a, b) { return a.id < b.id ? -1 : (a.id > b.id ? 1 : 0); });
      var columnWidth = 0;
      columns[key].forEach(function (n) {
        n.position = [x, y];
        y += portLayout(n).height + 36;
        columnWidth = Math.max(columnWidth, nodeWidth(n));
      });
      x += columnWidth + 70;
    });
    call('move_nodes', {
      graph: g.id,
      moves: g.nodes.map(function (n) { return { node: n.id, x: n.position[0], y: n.position[1] }; })
    });
    fitView();
    toast('Ноды разложены по потоку слева направо', 'ok');
  }

  function addFrame() {
    var g = graph();
    if (!g) { return; }
    var ids = selectedIds(g);
    var x, y, w, h;
    if (ids.length) {
      var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
      g.nodes.forEach(function (n) {
        if (ids.indexOf(n.id) < 0) { return; }
        minX = Math.min(minX, n.position[0]);
        minY = Math.min(minY, n.position[1]);
        maxX = Math.max(maxX, n.position[0] + nodeWidth(n));
        maxY = Math.max(maxY, n.position[1] + portLayout(n).height);
      });
      x = minX - 24; y = minY - 48; w = maxX - minX + 48; h = maxY - minY + 72;
    } else {
      var rect = el('canvas-wrap').getBoundingClientRect();
      x = Math.round((rect.width / 2 - state.view.x) / state.view.k - 180);
      y = Math.round((rect.height / 2 - state.view.y) / state.view.k - 110);
      w = 360; h = 220;
    }
    call('add_node', { graph: g.id, type: 'gn.utility.frame', x: Math.round(x), y: Math.round(y),
                       params: { width: Math.round(w), height: Math.round(h) } });
  }

  function startFrameResize(ev, node) {
    ev.preventDefault();
    ev.stopPropagation();
    node.params = node.params || {};
    state.frameResize = {
      node: node, sx: ev.clientX, sy: ev.clientY,
      width: Number(node.params.width) || 360, height: Number(node.params.height) || 220
    };
  }

  /* ---------------- взаимодействия ---------------- */

  var renderQueued = false;
  function scheduleRender() {
    if (renderQueued) { return; }
    renderQueued = true;
    requestAnimationFrame(function () { renderQueued = false; render(); });
  }

  function onPortDown(ev, nodeId, port, kind) {
    ev.preventDefault();
    var g = graph();
    if (kind === 'out') {
      var rect = portRect(nodeId, port.name, 'out') || { x: 0, y: 0 };
      state.linkDraft = { node: nodeId, port: port.name, type: port.type, mx: rect.x, my: rect.y };
      markCompatible(port.type);
      toast('Подсвечены подходящие входы; отпустите на одном из них', 'ok');
      renderGhost();
      return;
    }
    if (!state.linkDraft) {
      call('unlink', { graph: g.id, node: nodeId, port: port.name });
      return;
    }
    completeLink(nodeId, port.name);
  }

  /* ComfyUI-подсветка: пока тянем связь, все совместимые входы
     (по правилам Graph#compatible?) подсвечиваются кольцом. */
  function markCompatible(fromType) {
    var ports = document.querySelectorAll('.port.in');
    for (var i = 0; i < ports.length; i++) {
      var ptype = ports[i].dataset.ptype;
      if (jsCompatible(fromType, ptype)) { ports[i].classList.add('dot-ok'); }
    }
  }

  function clearCompatible() {
    var marked = document.querySelectorAll('.port.dot-ok');
    for (var i = 0; i < marked.length; i++) { marked[i].classList.remove('dot-ok'); }
  }

  function completeLink(nodeId, portName) {
    var g = graph();
    var draft = state.linkDraft;
    state.linkDraft = null;
    clearCompatible();
    if (draft.node === nodeId) {
      toast('Нода не может ссылаться сама на себя', 'err');
      return;
    }
    call('link', { graph: g.id, from: { node: draft.node, port: draft.port }, to: { node: nodeId, port: portName } });
  }

  function hasAdvanced(t) {
    var list = (t.inputs || []).concat(t.outputs || []);
    for (var i = 0; i < list.length; i++) { if (list[i].advanced) { return true; } }
    return false;
  }

  function startNodeDrag(ev, node) {
    ev.preventDefault();
    var additive = ev.ctrlKey || ev.metaKey || ev.shiftKey;
    if (additive) {
      if (state.sel[node.id]) { delete state.sel[node.id]; } else { state.sel[node.id] = true; }
    } else if (!state.sel[node.id]) {
      state.sel = {};
      state.sel[node.id] = true;
    }
    var g = graph();
    var items = [];
    g.nodes.forEach(function (n) {
      if (state.sel[n.id]) { items.push({ node: n, ox: n.position[0], oy: n.position[1] }); }
    });
    if (node.type === 'gn.utility.frame') {
      var seen = {};
      items.forEach(function (item) { seen[item.node.id] = true; });
      var fw = nodeWidth(node), fh = portLayout(node).height;
      g.nodes.forEach(function (n) {
        if (n.id === node.id || seen[n.id]) { return; }
        var cx = n.position[0] + nodeWidth(n) / 2;
        var cy = n.position[1] + portLayout(n).height / 2;
        if (cx >= node.position[0] && cx <= node.position[0] + fw &&
            cy >= node.position[1] && cy <= node.position[1] + fh) {
          items.push({ node: n, ox: n.position[0], oy: n.position[1] });
        }
      });
    }
    state.drag = { items: items, sx: ev.clientX, sy: ev.clientY, moved: false };
    document.body.classList.add('dragging');
    // Без render(): пересоздание DOM между mousedown и mouseup съедало
    // click у крестика; подсветку выделения правим точечно через classList.
    var boxes = document.querySelectorAll('.node');
    for (var i = 0; i < boxes.length; i++) {
      var isSelected = !!state.sel[boxes[i].dataset.node];
      boxes[i].classList[isSelected ? 'add' : 'remove']('selected');
    }
  }

  document.addEventListener('mousemove', function (ev) {
    if (state.minimapDrag) { centerMinimap(ev); }
    if (state.frameResize) {
      var fr = state.frameResize;
      fr.node.params.width = Math.max(120, Math.round(fr.width + (ev.clientX - fr.sx) / state.view.k));
      fr.node.params.height = Math.max(70, Math.round(fr.height + (ev.clientY - fr.sy) / state.view.k));
      scheduleRender();
    }
    if (state.linkDraft) {
      var host = el('canvas-wrap').getBoundingClientRect();
      state.linkDraft.mx = ev.clientX - host.left;
      state.linkDraft.my = ev.clientY - host.top;
      renderGhost();
    }
    if (state.marquee) {
      state.marquee.mx = ev.clientX;
      state.marquee.my = ev.clientY;
      paintMarquee();
    }
    if (state.drag) {
      if (!state.drag.moved && Math.abs(ev.clientX - state.drag.sx) + Math.abs(ev.clientY - state.drag.sy) < 4) {
        return;
      }
      state.drag.moved = true;
      var dx = (ev.clientX - state.drag.sx) / state.view.k;
      var dy = (ev.clientY - state.drag.sy) / state.view.k;
      state.drag.items.forEach(function (item) {
        item.node.position = [Math.round(item.ox + dx), Math.round(item.oy + dy)];
      });
      scheduleRender();
    } else if (state.pan) {
      state.view.x = state.pan.ox + (ev.clientX - state.pan.sx);
      state.view.y = state.pan.oy + (ev.clientY - state.pan.sy);
      el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
      scheduleRender();
    }
  });

  document.addEventListener('mouseup', function (ev) {
    state.minimapDrag = false;
    if (state.frameResize) {
      var fr = state.frameResize;
      call('set_param', { graph: graph().id, node: fr.node.id, param: 'width', value: fr.node.params.width });
      call('set_param', { graph: graph().id, node: fr.node.id, param: 'height', value: fr.node.params.height });
      state.frameResize = null;
    }
    if (state.linkDraft) {
      // Завершение drag: отпустил точку на входе другой ноды — связь готова.
      // Отпускание на том же выходе (обычный клик) оставляет черновик,
      // тогда связь ставится кликом по целевому входу.
      var target = ev.target.closest ? ev.target.closest('.port.in') : null;
      if (target && target.dataset.node !== state.linkDraft.node) {
        completeLink(target.dataset.node, target.dataset.port);
      } else if (!target && !(ev.target.closest && ev.target.closest('.node'))) {
        // Blender: отпускание провода на пустом холсте открывает Add только
        // с нодами, которые совместимы с типом исходного выхода.
        var draft = state.linkDraft;
        state.linkDraft = null;
        clearCompatible();
        renderGhost();
        openNodeSearch(ev.clientX, ev.clientY, draft);
        return;
      }
    }
    if (state.marquee) {
      finishMarquee();
    }
    if (state.drag) {
      if (state.drag.moved) {
        var g = graph();
        call('move_nodes', {
          graph: g.id,
          moves: state.drag.items.map(function (item) {
            return { node: item.node.id, x: item.node.position[0], y: item.node.position[1] };
          })
        });
      }
      state.drag = null;
    }
    state.pan = null;
    document.body.classList.remove('dragging');
    el('canvas').classList.remove('panning');
  });

  window.addEventListener('blur', function () {
    state.drag = null;
    state.pan = null;
    state.marquee = null;
    state.frameResize = null;
    state.minimapDrag = false;
    state.linkDraft = null;
    document.body.classList.remove('dragging');
    el('canvas').classList.remove('panning');
    el('marquee').classList.add('hidden');
    clearCompatible();
    renderGhost();
  });

  /* Рамка выделения: Shift + тяга по пустому месту. Обычная тяга — pan. */
  function paintMarquee() {
    var host = el('canvas-wrap').getBoundingClientRect();
    var m = state.marquee;
    var box = el('marquee');
    box.style.left = Math.min(m.sx, m.mx) - host.left + 'px';
    box.style.top = Math.min(m.sy, m.my) - host.top + 'px';
    box.style.width = Math.abs(m.mx - m.sx) + 'px';
    box.style.height = Math.abs(m.my - m.sy) + 'px';
    box.classList.remove('hidden');
  }

  function finishMarquee() {
    var host = el('canvas-wrap').getBoundingClientRect();
    var m = state.marquee;
    var g = graph();
    var x1 = Math.min(m.sx, m.mx), x2 = Math.max(m.sx, m.mx);
    var y1 = Math.min(m.sy, m.my), y2 = Math.max(m.sy, m.my);
    var next = {};
    if (g) {
      g.nodes.forEach(function (node) {
        var nx = node.position[0] * state.view.k + state.view.x + host.left;
        var ny = node.position[1] * state.view.k + state.view.y + host.top;
        var right = nx + nodeWidth(node) * state.view.k;
        var bottom = ny + portLayout(node).height * state.view.k;
        if (right >= x1 && nx <= x2 && bottom >= y1 && ny <= y2) { next[node.id] = true; }
      });
    }
    state.marquee = null;
    el('marquee').classList.add('hidden');
    state.sel = next;
    render();
  }

  function copySelection(cut) {
    var g = graph();
    var ids = selectedIds(g);
    if (!g || !ids.length) { toast('Сначала выделите ноды', 'err'); return; }
    var nodes = g.nodes.filter(function (n) { return ids.indexOf(n.id) >= 0; });
    var links = g.links.filter(function (l) {
      return ids.indexOf(l.from.node) >= 0 && ids.indexOf(l.to.node) >= 0;
    });
    state.clipboard = JSON.parse(JSON.stringify({ nodes: nodes, links: links }));
    if (cut) { ids.forEach(function (id) { call('remove_node', { graph: g.id, node: id }); }); }
    toast((cut ? 'Вырезано' : 'Скопировано') + ' нод: ' + ids.length, 'ok');
  }

  function pasteClipboard() {
    var g = graph();
    if (!g || !state.clipboard) { toast('Буфер пуст', 'err'); return; }
    var rect = el('canvas-wrap').getBoundingClientRect();
    var px = state.pointer ? state.pointer.x : rect.left + rect.width / 2;
    var py = state.pointer ? state.pointer.y : rect.top + rect.height / 2;
    var x = Math.round((px - rect.left - state.view.x) / state.view.k);
    var y = Math.round((py - rect.top - state.view.y) / state.view.k);
    call('paste_nodes', {
      graph: g.id, nodes: state.clipboard.nodes, links: state.clipboard.links, x: x, y: y
    });
  }

  function duplicateSelected() {
    var ids = selectedIds(graph());
    if (!ids.length) { toast('Сначала выделите ноды', 'err'); return; }
    call('duplicate_nodes', { graph: state.active, nodes: ids });
  }

  function renameSelected() {
    var g = graph();
    var ids = selectedIds(g);
    if (!g || ids.length !== 1) { toast('Выделите одну ноду для F2', 'err'); return; }
    var node = nodeById(g, ids[0]);
    var current = node.label || typeOf(node.type, node).label;
    var next = prompt('Название ноды (пусто — по типу):', current);
    if (next === null) { return; }
    call('rename_node', { graph: g.id, node: node.id, name: next.trim() });
  }

  function ungroupSelected() {
    var g = graph();
    var ids = selectedIds(g).filter(function (id) { return nodeById(g, id).type === 'gn.group'; });
    if (ids.length !== 1) { toast('Выделите одну Group-ноду', 'err'); return; }
    call('ungroup', { graph: g.id, node: ids[0] });
  }

  function togglePalette() {
    el('app').classList.toggle('no-palette');
    render();
  }

  function isTypingTarget(target) {
    var tag = target && target.tagName ? target.tagName : '';
    return tag === 'INPUT' || tag === 'SELECT' || tag === 'TEXTAREA';
  }

  document.addEventListener('keydown', function (ev) {
    var ctrl = ev.ctrlKey || ev.metaKey;
    if (ctrl && ev.code === 'KeyS') { ev.preventDefault(); call('save', {}); return; }
    if (ev.key === 'Escape') {
      if (state.search) { closeNodeSearch(); return; }
      state.linkDraft = null;
      state.sel = {};
      clearCompatible();
      renderGhost();
      render();
      return;
    }
    if (isTypingTarget(ev.target)) { return; }

    if (ctrl && ev.code === 'KeyZ') {
      ev.preventDefault();
      call(ev.shiftKey ? 'redo' : 'undo', { graph: state.active });
      return;
    }
    if (ctrl && ev.code === 'KeyY') { ev.preventDefault(); call('redo', { graph: state.active }); return; }
    if (ctrl && ev.code === 'KeyD') { ev.preventDefault(); duplicateSelected(); return; }
    if (ctrl && ev.code === 'KeyC') { ev.preventDefault(); copySelection(false); return; }
    if (ctrl && ev.code === 'KeyX') { ev.preventDefault(); copySelection(true); return; }
    if (ctrl && ev.code === 'KeyV') { ev.preventDefault(); pasteClipboard(); return; }
    if (ctrl && ev.altKey && ev.code === 'KeyG') { ev.preventDefault(); ungroupSelected(); return; }
    if (ctrl && ev.code === 'KeyJ') { ev.preventDefault(); addFrame(); return; }
    if (ctrl && ev.code === 'KeyA') {
      ev.preventDefault();
      var all = graph();
      if (all) {
        state.sel = {};
        all.nodes.forEach(function (n) { state.sel[n.id] = true; });
        render();
      }
      return;
    }
    if (ctrl && ev.code === 'KeyG') {
      ev.preventDefault();
      var selected = selectedIds(graph());
      if (!selected.length) { toast('Выделите ноды для группы: Ctrl+A или рамка', 'err'); return; }
      call('create_group', { graph: state.active, nodes: selected });
      state.sel = {};
      return;
    }
    if (ctrl && ev.code === 'KeyL') { ev.preventDefault(); autoLayout(); return; }
    if (ev.key === 'F2') { ev.preventDefault(); renameSelected(); return; }
    if (ev.key === 'Tab') {
      ev.preventDefault();
      if (state.active && state.active.indexOf('group:') === 0 && state.crumbs[state.active]) {
        activateGraph(state.crumbs[state.active]);
      } else {
        var groupIds = selectedIds(graph()).filter(function (id) { return nodeById(graph(), id).type === 'gn.group'; });
        if (groupIds.length === 1) { openGroup(state.active, nodeById(graph(), groupIds[0]).params.group); }
      }
      return;
    }
    if (!ctrl && !ev.altKey && !ev.shiftKey && ev.code === 'KeyN') { ev.preventDefault(); togglePalette(); return; }
    if (ev.shiftKey && !ctrl && ev.code === 'KeyA') { ev.preventDefault(); openNodeSearch(); return; }
    if (ev.code === 'KeyF') { ev.preventDefault(); fitSelection(); return; }
    if (ev.key === 'Home') { ev.preventDefault(); fitView(); return; }

    // Del/Backspace вне поля ввода — удалить выделенные ноды.
    if (ev.key === 'Delete' || ev.key === 'Backspace') {
      var g = graph();
      var ids = selectedIds(g);
      if (!g || !ids.length) { return; }
      ids.forEach(function (id) { call('remove_node', { graph: g.id, node: id }); });
      state.sel = {};
    }
  });

  el('canvas').addEventListener('mousemove', function (ev) {
    state.pointer = { x: ev.clientX, y: ev.clientY };
  });

  el('canvas').addEventListener('mousedown', function (ev) {
    if (state.search) { closeNodeSearch(); }
    if (ev.target.closest && ev.target.closest('.node')) { return; }
    if (state.linkDraft) { state.linkDraft = null; clearCompatible(); renderGhost(); return; }
    if (ev.shiftKey) {
      state.marquee = { sx: ev.clientX, sy: ev.clientY, mx: ev.clientX, my: ev.clientY };
      paintMarquee();
      return;
    }
    state.pan = { sx: ev.clientX, sy: ev.clientY, ox: state.view.x, oy: state.view.y };
    el('canvas').classList.add('panning');
  });

  el('canvas').addEventListener('dblclick', function (ev) {
    if (ev.target.closest && ev.target.closest('.node')) { return; }
    ev.preventDefault();
    openNodeSearch(ev.clientX, ev.clientY);
  });

  el('canvas').addEventListener('wheel', function (ev) {
    ev.preventDefault();
    var host = el('canvas-wrap').getBoundingClientRect();
    var mx = ev.clientX - host.left;
    var my = ev.clientY - host.top;
    var factor = ev.deltaY < 0 ? 1.12 : 1 / 1.12;
    var next = Math.min(2.2, Math.max(0.05, state.view.k * factor));
    var worldX = (mx - state.view.x) / state.view.k;
    var worldY = (my - state.view.y) / state.view.k;
    state.view.k = next;
    state.view.x = mx - worldX * next;
    state.view.y = my - worldY * next;
    el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
    el('canvas').style.backgroundSize = (26 * next) + 'px ' + (26 * next) + 'px';
    render();
  }, { passive: false });

  /* ---------------- Blender Add Node: Shift+A / двойной клик ---------------- */

  function closeNodeSearch() {
    state.search = null;
    el('node-search').classList.add('hidden');
  }

  function searchItems(filter) {
    var query = (filter || '').toLowerCase();
    var link = state.search && state.search.link;
    var items = [];
    state.types.forEach(function (t) {
      if (link && !(t.inputs || []).some(function (p) { return jsCompatible(link.type, p.type); })) { return; }
      var haystack = (t.label + ' ' + t.type + ' ' + t.category + ' ' + (t.aliases || []).join(' ')).toLowerCase();
      if (!query || haystack.indexOf(query) >= 0) {
        items.push({ type: t.type, label: t.label, category: t.category, description: t.description });
      }
    });
    state.groups.forEach(function (group) {
      if (link && !(group.inputs || []).some(function (p) { return jsCompatible(link.type, p.type); })) { return; }
      var label = group.name || group.id;
      if (query && (label + ' gn.group ' + group.id).toLowerCase().indexOf(query) < 0) { return; }
      items.push({ type: 'gn.group', group: group.id, label: label, category: 'Группы' });
    });
    items.sort(function (a, b) {
      var ac = a.category || '', bc = b.category || '';
      if (ac !== bc) { return ac < bc ? -1 : 1; }
      return a.label < b.label ? -1 : (a.label > b.label ? 1 : 0);
    });
    return items.slice(0, 80);
  }

  function renderNodeSearch() {
    if (!state.search) { return; }
    var items = searchItems(el('node-search-filter').value);
    state.search.items = items;
    state.search.index = Math.max(0, Math.min(state.search.index, items.length - 1));
    var html = '';
    items.forEach(function (item, index) {
      html += '<div class="search-item' + (index === state.search.index ? ' active' : '') +
        '" data-index="' + index + '" title="' + esc(item.description || item.type) + '">' +
        '<span>' + esc(item.label) + '</span><span class="t">' + esc(item.category) + '</span></div>';
    });
    if (!items.length) { html = '<div class="search-empty">Ничего не найдено</div>'; }
    el('node-search-list').innerHTML = html;
    var active = el('node-search-list').querySelector('.search-item.active');
    if (active && active.scrollIntoView) { active.scrollIntoView({ block: 'nearest' }); }
  }

  function openNodeSearch(clientX, clientY, linkDraft) {
    if (!graph()) { toast('Сначала создайте граф', 'err'); return; }
    var host = el('canvas-wrap').getBoundingClientRect();
    var x = clientX === undefined ? host.left + host.width / 2 : clientX;
    var y = clientY === undefined ? host.top + host.height / 2 : clientY;
    state.search = {
      worldX: Math.round((x - host.left - state.view.x) / state.view.k),
      worldY: Math.round((y - host.top - state.view.y) / state.view.k),
      index: 0, items: [], link: linkDraft || null
    };
    var box = el('node-search');
    box.classList.remove('hidden');
    el('node-search-filter').value = '';
    renderNodeSearch();
    var left = Math.max(8, Math.min(x - host.left, host.width - box.offsetWidth - 8));
    var top = Math.max(8, Math.min(y - host.top, host.height - box.offsetHeight - 8));
    box.style.left = left + 'px';
    box.style.top = top + 'px';
    el('node-search-filter').focus();
  }

  function addSearchedNode(item) {
    if (!state.search || !item) { return; }
    var g = graph();
    var x = state.search.worldX, y = state.search.worldY;
    var link = state.search.link;
    var before = {};
    g.nodes.forEach(function (n) { before[n.id] = true; });
    closeNodeSearch();
    call('add_node', {
      graph: g.id, type: item.type, x: x, y: y,
      params: item.group ? { group: item.group } : {}
    }).then(ensureOk).then(function (res) {
      if (!link) { return; }
      var added = null;
      (res.graph.nodes || []).forEach(function (n) { if (!before[n.id]) { added = n; } });
      if (!added) { return; }
      var ports = typeOf(added.type, added).inputs || [];
      var target = null;
      for (var i = 0; i < ports.length; i++) {
        if (jsCompatible(link.type, ports[i].type)) { target = ports[i]; break; }
      }
      if (target) {
        call('link', { graph: g.id, from: { node: link.node, port: link.port },
                       to: { node: added.id, port: target.name } });
      }
    });
  }

  el('node-search-filter').addEventListener('input', function () {
    if (state.search) { state.search.index = 0; }
    renderNodeSearch();
  });
  el('node-search-filter').addEventListener('keydown', function (ev) {
    if (!state.search) { return; }
    if (ev.key === 'Escape') { ev.preventDefault(); closeNodeSearch(); return; }
    if (ev.key === 'ArrowDown' || ev.key === 'ArrowUp') {
      ev.preventDefault();
      state.search.index += ev.key === 'ArrowDown' ? 1 : -1;
      var count = state.search.items.length;
      if (count) { state.search.index = (state.search.index + count) % count; }
      renderNodeSearch();
    } else if (ev.key === 'Enter') {
      ev.preventDefault();
      addSearchedNode(state.search.items[state.search.index]);
    }
    ev.stopPropagation();
  });
  el('node-search-list').addEventListener('mousedown', function (ev) {
    var row = ev.target.closest ? ev.target.closest('.search-item') : null;
    if (!row || !state.search) { return; }
    ev.preventDefault();
    ev.stopPropagation();
    addSearchedNode(state.search.items[Number(row.dataset.index)]);
  });

  /* ---------------- палитра ---------------- */

  function renderPalette() {
    var filter = (el('palette-filter').value || '').toLowerCase();
    var html = '<div class="palette-item cat-catalog" data-catalog="1"><span>Каталог пакетов…</span><span class="t">папка</span></div>';
    var byCat = {};
    state.types.forEach(function (t) {
      var aliasText = (t.aliases || []).join(' ');
      if (filter && (t.label + ' ' + t.type + ' ' + t.category + ' ' + aliasText).toLowerCase().indexOf(filter) < 0) { return; }
      (byCat[t.category] = byCat[t.category] || []).push(t);
    });
    state.groups.forEach(function (group) {
      var label = group.name || group.id;
      if (filter && (label + ' gn.group ' + group.id).toLowerCase().indexOf(filter) < 0) { return; }
      (byCat['Группы'] = byCat['Группы'] || []).push({ type: 'gn.group', label: label, category: 'Группы', group: group.id });
    });
    if (state.catalog) {
      var pkgs = [];
      state.catalog.forEach(function (p) {
        var label = p.name || p.id || p.file;
        if (filter && (label + ' ' + p.id).toLowerCase().indexOf(filter) < 0) { return; }
        pkgs.push(p);
      });
      if (pkgs.length) { byCat['Каталог пакетов'] = pkgs; }
    }
    Object.keys(byCat).sort().forEach(function (cat) {
      html += '<div class="palette-cat">' + esc(cat) + '</div>';
      byCat[cat].forEach(function (t) {
        html += '<div class="palette-item" data-type="' + esc(t.type || 'gn.group') +
          (t.group ? '" data-group="' + esc(t.group) : '') +
          (t.file ? '" data-file="' + esc(t.file) + '" title="' + esc(t.file) + '"' :
            (t.description ? '" title="' + esc(t.description) + '"' : '')) +
          '"><span>' + esc(t.label || t.name || t.file) +
          '</span><span class="t">' + esc(t.id || t.type || 'файл') + '</span></div>';
      });
    });
    el('palette-list').innerHTML = html;
  }

  function loadCatalog() {
    call('group_catalog', {}).then(function (res) {
      state.catalog = res.packages || [];
      renderPalette();
      toast('Каталог: ' + state.catalog.length + ' пакетов в ' + (res.dir || '?'), 'ok');
    });
  }

  el('palette-list').addEventListener('click', function (ev) {
    var item = ev.target.closest ? ev.target.closest('.palette-item') : null;
    if (!item) { return; }
    if (item.dataset.catalog) { loadCatalog(); return; }
    if (item.dataset.file) { call('import_group', { path: item.dataset.file }); return; }
    var g = graph();
    if (!g) { toast('Нет активного графа', 'err'); return; }
    var rect = el('canvas-wrap').getBoundingClientRect();
    var x = Math.round((rect.width / 2 - state.view.x) / state.view.k);
    var y = Math.round((rect.height / 2 - state.view.y) / state.view.k);
    call('add_node', {
      graph: g.id, type: item.dataset.type, x: x, y: y,
      params: item.dataset.group ? { group: item.dataset.group } : {}
    });
  });

  el('palette-filter').addEventListener('input', renderPalette);

  /* ---------------- статус и выбор графа ---------------- */

  function renderGraphSelect() {
    var select = el('graph-select');
    select.innerHTML = '';
    state.graphs.forEach(function (g) {
      var option = document.createElement('option');
      option.value = g.id;
      option.textContent = (g.id.indexOf('group:') === 0 ? '⊞ ' : '') + g.name + ' [' + g.nodes.length + ' нод]';
      if (g.id === state.active) { option.selected = true; }
      select.appendChild(option);
    });
    var g = graph();
    el('graph-name').value = g ? g.name : '';

    var crumb = el('btn-crumb');
    var parent = state.active && state.active.indexOf('group:') === 0 ? state.crumbs[state.active] : null;
    if (parent) {
      var pg = null;
      for (var i = 0; i < state.graphs.length; i++) { if (state.graphs[i].id === parent) { pg = state.graphs[i]; } }
      crumb.textContent = '← ' + (pg ? pg.name : 'граф');
      crumb.className = '';
    } else {
      crumb.className = 'hidden';
    }
  }

  function renderStatus(st) {
    if (!st) { return; }
    el('status-model').textContent = 'модель: ' + (st.model || '?') + ' · SketchUp ' + (st.su || '?');
    var managed = (st.managed || []).map(function (m) { return m.name + ' (' + m.instances + ' экз.)'; }).join(', ');
    el('status-state').textContent = 'вывод: ' + (managed || 'нет') + ' · выделение: ' + (st.selection || 0) +
      (st.preview ? ' · предпросмотр включён' : '');
  }

  el('graph-select').addEventListener('change', function () {
    activateGraph(el('graph-select').value);
  });

  el('btn-crumb').addEventListener('click', function () {
    var parent = state.active && state.crumbs[state.active];
    if (!parent) { return; }
    activateGraph(parent);
  });

  el('graph-name').addEventListener('change', function () {
    call('rename_graph', { graph: state.active, name: el('graph-name').value });
  });

  el('btn-new').addEventListener('click', function () {
    call('new_graph', { name: el('graph-name').value });
  });
  el('btn-duplicate').addEventListener('click', function () {
    call('duplicate_graph', { graph: state.active });
  });
  el('btn-delete-graph').addEventListener('click', function () {
    call('remove_graph', { graph: state.active });
  });

  function pathFor(kind, name) {
    var base = state.paths[kind] || (kind === 'examples' ? 'examples' : 'tmp/exports');
    return base.replace(/[\/\\]+$/, '') + '/' + name;
  }

  el('btn-apply').addEventListener('click', function () { call('apply', { graph: state.active }); });
  el('btn-preview').addEventListener('click', function () { call('preview', { graph: state.active }); });
  el('btn-hide-preview').addEventListener('click', function () { call('hide_preview', {}); });
  el('btn-validate').addEventListener('click', function () { call('validate', { graph: state.active }); });
  el('btn-save').addEventListener('click', function () { call('save', {}); });
  el('btn-reload').addEventListener('click', function () { call('reload', {}); });
  el('btn-fit').addEventListener('click', fitView);
  el('btn-fit-selection').addEventListener('click', fitSelection);
  el('btn-layout').addEventListener('click', autoLayout);
  el('btn-add-menu').addEventListener('click', function () { openNodeSearch(); });
  el('btn-undo').addEventListener('click', function () { call('undo', { graph: state.active }); });
  el('btn-redo').addEventListener('click', function () { call('redo', { graph: state.active }); });
  el('btn-rename-node').addEventListener('click', renameSelected);
  el('btn-frame').addEventListener('click', addFrame);
  el('btn-ungroup').addEventListener('click', ungroupSelected);
  el('btn-palette').addEventListener('click', togglePalette);
  el('btn-clear').addEventListener('click', function () { call('clear_output', { graph: state.active }); });
  el('btn-export').addEventListener('click', function () {
    var path = el('path-input').value || pathFor('exports', 'exported_graph.json');
    call('export', { graph: state.active, path: path });
  });
  el('btn-import').addEventListener('click', function () {
    var path = el('path-input').value || pathFor('examples', 'scatter_grid.json');
    call('import', { path: path });
  });
  el('btn-export-group').addEventListener('click', function () {
    if (!state.active || state.active.indexOf('group:') !== 0) {
      toast('Откройте группу двойным кликом по Group-ноде — тогда «группа → файл» сохранит её пакет', 'err');
      return;
    }
    var path = el('path-input').value || pathFor('exports', 'group_package.json');
    call('export_group', { group: state.active.slice(6), path: path });
  });
  el('btn-import-group').addEventListener('click', function () {
    var path = el('path-input').value || pathFor('examples', 'packages/example-grid.json');
    call('import_group', { path: path });
  });

  /* ---------------- запуск ---------------- */

  window.GNBridge.boot = function (info) {
    if (info && info.version) { el('version').textContent = 'v' + info.version; }
    if (info && info.paths) { state.paths = info.paths; }
  };

  /* Отчёт о состояние холста в Ruby: в CEF своей консоли нет, так что это
     единственный способ увидеть, что страница реально отрисовала граф. */
  function reportDom(reason) {
    var g = graph();
    Bridge.send('dom_report', {
      reason: reason,
      ready: document.readyState,
      nodes: document.querySelectorAll('.node').length,
      ports: document.querySelectorAll('.port').length,
      links: document.querySelectorAll('.link-path').length,
      editors: document.querySelectorAll('.editor input').length,
      sliders: document.querySelectorAll('.editor input[type="range"]').length,
      palette: document.querySelectorAll('.palette-item').length,
      active: g ? g.id : null,
      scale: state.view.k
    }).catch(function () { /* мост не готов */ });
  }
  window.GNReport = reportDom;

  function start() {
    if (window.sketchup && typeof sketchup.gn === 'function') {
      Bridge.send('hello', {}).then(function (res) {
        if (res && res.ok && res.version) { el('version').textContent = 'v' + res.version; }
        if (res && res.paths) { state.paths = res.paths; }
      }).catch(function () { /* bootstrap-информация не критична */ });
    }
    call('node_types', {}).then(function (res) {
      state.types = res.types || [];
      state.groups = res.groups || [];
      Mock.types = state.types;
      renderPalette();
      return call('graphs', {});
    }).then(function (res) {
      if (res.active) { state.active = res.active; }
      toast('Графов в модели: ' + (res.graphs || []).length, 'ok');
      reportDom('boot');
    }).catch(function () {
      toast('Ruby не ответил — работает mock-режим браузера', 'err');
      var res = Mock.run('graphs', {});
      state.graphs = res.graphs;
      state.active = res.active;
      Mock.types = [];
      renderPalette();
      renderGraphSelect();
      render();
      fitView();
      renderStatus(res.state);
    });
  }

  start();
})();
