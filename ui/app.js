/* GraphNodes — холст нодов для UI::HtmlDialog.
   Без внешних зависимостей: работает офлайн внутри SketchUp и в обычном
   браузере (mock-режим, когда window.sketchup отсутствует). */
(function () {
  'use strict';

  var NODE_W = 250, HEAD_H = 34, PORT_H = 22, PAD_BOTTOM = 8;

  /* Палитра типов портов в духе ComfyUI: цвет сокета и связи сразу говорит,
     какой тип данных течёт по проводу и куда его можно подключить. */
  var TYPE_COLORS = {
    geometry:    '#3fa06a',
    float:       '#d9a13b',
    int:         '#d9a13b',
    length_mm:   '#d9a13b',
    field_float: '#e0b35c',
    vector:      '#4a9eda',
    vector_mm:   '#4a9eda',
    field_vector:'#6ab4e8',
    bool:        '#d95c4a',
    field_bool:  '#e07a6a',
    string:      '#8b96a3',
    status:      '#8b96a3',
    component:   '#a678d6',
    any:         '#cfd6de'
  };
  var LINK_DEFAULT = '#4a9eda';

  /* JS-зеркало Graph#compatible? из Ruby: какие widening-приведения
     разрешены — для подсветки «куда тянуть» при drag связи. */
  var COERCE = {
    int: ['float'],
    float: ['int', 'field_float', 'vector'],
    length_mm: ['float'],
    vector: ['field_vector'],
    vector_mm: ['field_vector', 'vector'],
    bool: ['field_bool'],
    field_bool: ['bool'],
    geometry: ['component']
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
    sel: {}, marquee: null, collapsed: {}, advanced: {}, minimap: null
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
    box.innerHTML = '<h4>Проблемы графа</h4><ul><li>' + state.problems.join('</li><li>') + '</li></ul>';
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
      return res;
    }).catch(function (err) {
      toast('Ошибка вызова ' + cmd + ': ' + err.message, 'err');
      throw err;
    });
  }

  function replaceGraph(g) {
    for (var i = 0; i < state.graphs.length; i++) { if (state.graphs[i].id === g.id) { state.graphs[i] = g; return; } }
    state.graphs.push(g);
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
    call('graph', { graph: gid });
  }

  /* ---------------- отрисовка ---------------- */

  function render() {
    var g = graph();
    var nodesLayer = el('nodes');
    nodesLayer.innerHTML = '';
    el('links').innerHTML = '';
    if (!g) { return; }

    g.nodes.forEach(function (node, index) { renderNode(g, node, nodesLayer, index); });
    g.links.forEach(function (link) { renderLink(link); });
    renderGhost();
    renderMinimap(g);
  }

  function portLayout(node) {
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

  function renderNode(g, node, layer, index) {
    var t = typeOf(node.type, node);
    var layout = portLayout(node);
    var box = document.createElement('div');
    box.className = 'node' + (state.sel[node.id] ? ' selected' : '') +
      (state.collapsed[node.id] ? ' collapsed' : '') +
      (state.advanced[node.id] ? ' show-adv' : '');
    box.dataset.node = node.id;
    box.style.left = (node.position[0] * state.view.k + state.view.x) + 'px';
    box.style.top = (node.position[1] * state.view.k + state.view.y) + 'px';
    box.style.width = NODE_W + 'px';
    box.style.height = layout.height + 'px';
    box.style.transform = 'scale(' + state.view.k + ')';
    box.style.transformOrigin = '0 0';

    var head = document.createElement('div');
    head.className = 'node-head';
    if (t.description) { head.title = t.description; }
    head.innerHTML = '<span class="fold">' + (state.collapsed[node.id] ? '&#9656;' : '&#9662;') + '</span>' +
      '<span class="label">' + esc(t.label) + '</span><span class="id">' + esc(node.id) +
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
        num.step = 'any';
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
          var typed = Number(num.value);
          slider.value = typed;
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
      numField.addEventListener('change', function () { commit(g, node, port.name, Number(numField.value)); });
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
    var key = node.id + ':' + param;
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
      .then(function () { return call('apply', { graph: g.id }); })
      .then(function () { return Bridge.send('hide_preview', {}); })
      .catch(function () { /* ошибки уже показаны в call() */ });
  }

  function renderLink(link) {
    var from = portRect(link.from.node, link.from.port, 'out');
    var to = portRect(link.to.node, link.to.port, 'in');
    if (!from || !to) { return; }
    var path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', bezier(from, to));
    path.setAttribute('class', 'link-path');
    path.setAttribute('stroke', colorFor(link));
    el('links').appendChild(path);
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
    var sel = '.node[data-node="' + nodeId + '"] .port[data-port="' + portName + '"][data-kind="' + kind + '"]';
    var node = document.querySelector(sel);
    if (!node) { return null; }
    var dot = node.querySelector('.dot');
    var rect = (dot || node).getBoundingClientRect();
    var host = el('canvas-wrap').getBoundingClientRect();
    if (!rect.width && !rect.height) {
      // Свёрнутая нода: порт скрыт, якорь связи — край шапки карточки.
      var box = document.querySelector('.node[data-node="' + nodeId + '"]');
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
    if (!from) { from = { x: state.linkDraft.x, y: state.linkDraft.y }; }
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
      maxX = Math.max(maxX, node.position[0] + NODE_W);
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
      r.setAttribute('width', NODE_W * k);
      r.setAttribute('height', portLayout(node).height * k);
      r.setAttribute('class', 'mini-node' + (state.sel[node.id] ? ' sel' : ''));
      svg.appendChild(r);
    });

    var host = el('canvas-wrap').getBoundingClientRect();
    var vx = -state.view.x / state.view.k;
    var vy = -state.view.y / state.view.k;
    var vr = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    vr.setAttribute('x', vx * k + ox);
    vr.setAttribute('y', vy * k + oy);
    vr.setAttribute('width', (host.width / state.view.k) * k);
    vr.setAttribute('height', (host.height / state.view.k) * k);
    vr.setAttribute('class', 'mini-view');
    svg.appendChild(vr);
  }

  el('minimap').addEventListener('mousedown', function (ev) {
    var m = state.minimap;
    if (!m) { return; }
    ev.stopPropagation();
    var rect = el('minimap').getBoundingClientRect();
    var worldX = (ev.clientX - rect.left - m.ox) / m.k;
    var worldY = (ev.clientY - rect.top - m.oy) / m.k;
    var host = el('canvas-wrap').getBoundingClientRect();
    state.view.x = host.width / 2 - worldX * state.view.k;
    state.view.y = host.height / 2 - worldY * state.view.k;
    el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
    render();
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
  function fitView() {
    var g = graph();
    if (!g || !g.nodes.length) { return; }
    var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    g.nodes.forEach(function (node) {
      var height = portLayout(node).height;
      minX = Math.min(minX, node.position[0]);
      minY = Math.min(minY, node.position[1]);
      maxX = Math.max(maxX, node.position[0] + NODE_W);
      maxY = Math.max(maxY, node.position[1] + height);
    });
    var rect = el('canvas-wrap').getBoundingClientRect();
    var pad = 34;
    var spanX = Math.max(1, maxX - minX);
    var spanY = Math.max(1, maxY - minY);
    var k = Math.min((rect.width - pad * 2) / spanX, (rect.height - pad * 2) / spanY);
    k = Math.max(0.3, Math.min(1.15, k));
    state.view.k = k;
    state.view.x = (rect.width - spanX * k) / 2 - minX * k;
    state.view.y = (rect.height - spanY * k) / 2 - minY * k;
    el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
    el('canvas').style.backgroundSize = (26 * k) + 'px ' + (26 * k) + 'px';
    render();
  }

  /* ---------------- взаимодействия ---------------- */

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
      state.sel[node.id] = !state.sel[node.id];
    } else if (!state.sel[node.id]) {
      state.sel = {};
      state.sel[node.id] = true;
    }
    var g = graph();
    var items = [];
    g.nodes.forEach(function (n) {
      if (state.sel[n.id]) { items.push({ node: n, ox: n.position[0], oy: n.position[1] }); }
    });
    state.drag = { items: items, sx: ev.clientX, sy: ev.clientY };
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
      var dx = (ev.clientX - state.drag.sx) / state.view.k;
      var dy = (ev.clientY - state.drag.sy) / state.view.k;
      state.drag.items.forEach(function (item) {
        item.node.position = [Math.round(item.ox + dx), Math.round(item.oy + dy)];
      });
      render();
    } else if (state.pan) {
      state.view.x = state.pan.ox + (ev.clientX - state.pan.sx);
      state.view.y = state.pan.oy + (ev.clientY - state.pan.sy);
      el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
      render();
    }
  });

  document.addEventListener('mouseup', function (ev) {
    if (state.linkDraft) {
      // Завершение drag: отпустил точку на входе другой ноды — связь готова.
      // Отпускание на том же выходе (обычный клик) оставляет черновик,
      // тогда связь ставится кликом по целевому входу.
      var target = ev.target.closest ? ev.target.closest('.port.in') : null;
      if (target && target.dataset.node !== state.linkDraft.node) {
        completeLink(target.dataset.node, target.dataset.port);
      }
    }
    if (state.marquee) {
      finishMarquee();
    }
    if (state.drag) {
      var g = graph();
      state.drag.items.forEach(function (item) {
        call('move_node', { graph: g.id, node: item.node.id, x: item.node.position[0], y: item.node.position[1] });
      });
      state.drag = null;
    }
    state.pan = null;
    el('canvas').classList.remove('panning');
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
        var right = nx + NODE_W * state.view.k;
        var bottom = ny + portLayout(node).height * state.view.k;
        if (right >= x1 && nx <= x2 && bottom >= y1 && ny <= y2) { next[node.id] = true; }
      });
    }
    state.marquee = null;
    el('marquee').classList.add('hidden');
    state.sel = next;
    render();
  }

  document.addEventListener('keydown', function (ev) {
    if (ev.key === 'Escape') {
      state.linkDraft = null;
      state.sel = {};
      clearCompatible();
      renderGhost();
      render();
    }
    // Del/Backspace вне поля ввода — удалить выделенные ноды.
    if ((ev.key === 'Delete' || ev.key === 'Backspace') && Object.keys(state.sel).length) {
      var tag = ev.target && ev.target.tagName ? ev.target.tagName : '';
      if (tag === 'INPUT' || tag === 'SELECT' || tag === 'TEXTAREA') { return; }
      var g = graph();
      if (!g) { return; }
      Object.keys(state.sel).forEach(function (id) { call('remove_node', { graph: g.id, node: id }); });
      state.sel = {};
    }
  });

  el('canvas').addEventListener('mousedown', function (ev) {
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

  el('canvas').addEventListener('wheel', function (ev) {
    ev.preventDefault();
    var host = el('canvas-wrap').getBoundingClientRect();
    var mx = ev.clientX - host.left;
    var my = ev.clientY - host.top;
    var factor = ev.deltaY < 0 ? 1.12 : 1 / 1.12;
    var next = Math.min(2.2, Math.max(0.25, state.view.k * factor));
    var worldX = (mx - state.view.x) / state.view.k;
    var worldY = (my - state.view.y) / state.view.k;
    state.view.k = next;
    state.view.x = mx - worldX * next;
    state.view.y = my - worldY * next;
    el('canvas').style.backgroundPosition = state.view.x + 'px ' + state.view.y + 'px';
    el('canvas').style.backgroundSize = (26 * next) + 'px ' + (26 * next) + 'px';
    render();
  }, { passive: false });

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
    state.active = el('graph-select').value;
    showProblems([]);
    fitIfNeeded();
  });

  el('btn-crumb').addEventListener('click', function () {
    var parent = state.active && state.crumbs[state.active];
    if (!parent) { return; }
    state.active = parent;
    showProblems([]);
    fitIfNeeded();
    renderGraphSelect();
    render();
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

  el('btn-apply').addEventListener('click', function () { call('apply', { graph: state.active }); });
  el('btn-preview').addEventListener('click', function () { call('preview', { graph: state.active }); });
  el('btn-hide-preview').addEventListener('click', function () { call('hide_preview', {}); });
  el('btn-validate').addEventListener('click', function () { call('validate', { graph: state.active }); });
  el('btn-save').addEventListener('click', function () { call('save', {}); });
  el('btn-reload').addEventListener('click', function () { call('reload', {}); });
  el('btn-fit').addEventListener('click', fitView);
  el('btn-clear').addEventListener('click', function () { call('clear_output', { graph: state.active }); });
  el('btn-export').addEventListener('click', function () {
    var path = el('path-input').value || 'D:/test/gn_nodes/examples/exported_graph.json';
    call('export', { graph: state.active, path: path });
  });
  el('btn-import').addEventListener('click', function () {
    var path = el('path-input').value || 'D:/test/gn_nodes/examples/scatter_grid.json';
    call('import', { path: path });
  });
  el('btn-export-group').addEventListener('click', function () {
    if (!state.active || state.active.indexOf('group:') !== 0) {
      toast('Откройте группу двойным кликом по Group-ноде — тогда «группа → файл» сохранит её пакет', 'err');
      return;
    }
    var path = el('path-input').value || 'D:/test/gn_nodes/examples/group_package.json';
    call('export_group', { group: state.active.slice(6), path: path });
  });
  el('btn-import-group').addEventListener('click', function () {
    var path = el('path-input').value || 'D:/test/gn_nodes/examples/group_package.json';
    call('import_group', { path: path });
  });

  /* ---------------- запуск ---------------- */

  window.GNBridge.boot = function (info) {
    if (info && info.version) { el('version').textContent = 'v' + info.version; }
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
