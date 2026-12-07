/* Mock-мост для разработки интерфейса вне SketchUp.
   Реализует in-memory версию команд GN::UI::Api, чтобы клики на холсте
   реально меняли граф. Данные берутся из mock_types.js (его перегенерирует
   GN::DevTools.dump_snapshot внутри SketchUp). */
(function () {
  'use strict';

  function clone(value) { return JSON.parse(JSON.stringify(value)); }

  /* Общая JS-матрица совместимости для app.js и mock (зеркало Graph#compatible?). */
  window.GN_COERCE = {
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

  /* ---------------- хранилище графов (аналог AttributeDictionary) --------- */

  var db = {
    graphs: [],
    groups: [],
    history: {},
    active: null,
    seed: function () {
      if (db.graphs.length) { return; }
      var g = window.GN_MOCK_GRAPH
        ? clone(window.GN_MOCK_GRAPH)
        : { schema: 1, id: 'mock-graph', name: 'Mock граф', nodes: [], links: [] };
      db.graphs = [g];
      db.active = g.id;
    },
    all: function () { db.seed(); return db.graphs; },
    find: function (id) {
      db.seed();
      if (!id) { return db.graphs[0] || null; }
      for (var i = 0; i < db.graphs.length; i++) { if (db.graphs[i].id === id) { return db.graphs[i]; } }
      return null;
    },
    set: function (graph) {
      for (var i = 0; i < db.graphs.length; i++) { if (db.graphs[i].id === graph.id) { db.graphs[i] = graph; return; } }
      db.graphs.push(graph);
    },
    drop: function (id) {
      db.graphs = db.graphs.filter(function (g) { return g.id !== id; });
      db.active = db.graphs[0] ? db.graphs[0].id : null;
    },
    unique: function (base) {
      var id = base, n = 1;
      while (db.graphs.some(function (g) { return g.id === id; })) { id = base + '-' + (++n); }
      return id;
    }
  };

  function node(g, id) {
    for (var i = 0; i < g.nodes.length; i++) { if (g.nodes[i].id === id) { return g.nodes[i]; } }
    return null;
  }
  function types() { return window.GN_MOCK_TYPES || []; }
  function descriptor(type) {
    for (var i = 0; i < types().length; i++) { if (types()[i].type === type) { return types()[i]; } }
    return null;
  }
  function portDescriptor(g, endpoint, kind) {
    var n = node(g, endpoint.node);
    var d = n && descriptor(n.type);
    var list = d ? (kind === 'out' ? d.outputs : d.inputs) || [] : [];
    for (var i = 0; i < list.length; i++) { if (list[i].name === endpoint.port) { return list[i]; } }
    return null;
  }
  function compatible(from, to) {
    if (!from || !to || from === to || from === 'any' || to === 'any') { return true; }
    return (window.GN_COERCE[from] || []).indexOf(to) >= 0;
  }
  function nextNodeId(g, type) {
    var base = String(type).split('.').pop(), id = base, n = 1;
    while (node(g, id)) { id = base + '-' + (++n); }
    return id;
  }
  function defaults(type) {
    var d = descriptor(type), params = {};
    if (!d) { return params; }
    (d.inputs || []).forEach(function (port) { if (port.default !== undefined) { params[port.name] = port.default; } });
    return params;
  }
  function insertNodes(g, nodes, links, x, y, offset) {
    var minX = Infinity, minY = Infinity, mapping = {};
    nodes.forEach(function (n) {
      var p = n.position || [0, 0];
      minX = Math.min(minX, p[0]); minY = Math.min(minY, p[1]);
    });
    nodes.forEach(function (n) {
      var p = n.position || [0, 0];
      var id = nextNodeId(g, n.type);
      mapping[n.id] = id;
      var px = x === undefined || x === null ? p[0] + offset[0] : x + p[0] - minX;
      var py = y === undefined || y === null ? p[1] + offset[1] : y + p[1] - minY;
      g.nodes.push({ id: id, type: n.type, label: n.label, position: [px, py], params: clone(n.params || {}) });
    });
    (links || []).forEach(function (l) {
      if (!mapping[l.from.node] || !mapping[l.to.node]) { return; }
      g.links.push({ from: { node: mapping[l.from.node], port: l.from.port },
                     to: { node: mapping[l.to.node], port: l.to.port }, index: 0 });
    });
    return Object.keys(mapping).map(function (key) { return mapping[key]; });
  }
  function remember(g, before) {
    var h = db.history[g.id] || (db.history[g.id] = { entries: [], index: -1 });
    h.entries = h.index >= 0 ? h.entries.slice(0, h.index + 1) : [];
    h.entries.push({ before: before, after: clone(g) });
    h.index = h.entries.length - 1;
  }
  function restoreHistory(g, entry) {
    g.nodes = clone(entry.nodes);
    g.links = clone(entry.links);
  }
  function problemsFor(g) {
    var problems = [];
    if (!g) { return ['графа нет']; }
    g.nodes.forEach(function (n) {
      var d = descriptor(n.type);
      if (!d) { problems.push(n.id + ': неизвестный тип ' + n.type); return; }
      (d.inputs || []).forEach(function (port) {
        if (!port.required) { return; }
        var linked = g.links.some(function (l) { return l.to.node === n.id && l.to.port === port.name; });
        var value = n.params && n.params[port.name];
        if (!linked && (value === undefined || value === null || value === '')) {
          problems.push(n.id + ': не подключён обязательный вход «' + port.label + '»');
        }
      });
    });
    if (!g.nodes.some(function (n) { var d = descriptor(n.type); return d && (d.outputs || []).some(function (o) { return o.type === 'status'; }); })) {
      problems.push('в графе нет ноды выхода (Group Output)');
    }
    return problems;
  }
  function state() {
    return { model: 'browser-mock', su: 'mock (без SketchUp)', root_entities: 0, managed: [],
             selection: 0, preview: false,
             graphs: db.all().map(function (g) { return { id: g.id, name: g.name, nodes: g.nodes.length, links: g.links.length }; }) };
  }
  function listPayload(extra) {
    var payload = { ok: true, graphs: db.all(), active: db.active, state: state() };
    for (var key in extra) { if (extra.hasOwnProperty(key)) { payload[key] = extra[key]; } }
    return payload;
  }

  window.GN_MOCK = {
    reset: function () { db.graphs = []; db.active = null; },
    execute: function (cmd, args) {
      args = args || {};
      var g = db.find(args.graph);

      if (cmd === 'node_types') {
        var cats = [];
        types().forEach(function (t) { if (cats.indexOf(t.category) < 0) { cats.push(t.category); } });
        return { ok: true, categories: cats.sort(), types: types(), groups: window.GN_MOCK_GROUPS || [] };
      }
      if (cmd === 'hello') { return { ok: true, version: 'mock', su: 'mock', bridge: 'gn' }; }
      if (cmd === 'dom_report' || cmd === 'client_error') { return { ok: true }; }
      if (cmd === 'graphs' || cmd === 'reload') { return listPayload(); }
      if (cmd === 'graph') { return { ok: !!g, graph: g, problems: problemsFor(g) }; }
      if (cmd === 'state') { return { ok: true, state: state() }; }
      if (cmd === 'validate') { return { ok: problemsFor(g).length === 0, problems: problemsFor(g), graph: g }; }

      if (!g && cmd !== 'new_graph') { return { ok: false, unknown: 'граф не найден: ' + args.graph }; }

      if (cmd === 'set_param') {
        var target = node(g, args.node);
        if (!target) { return { ok: false, unknown: 'нода не найдена: ' + args.node }; }
        target.params = target.params || {};
        target.params[args.param] = args.value;
        if (args.quiet) { return { ok: true }; }
        return { ok: true, graph: g, problems: problemsFor(g), note: 'params: ' + args.param };
      }
      if (cmd === 'move_node') {
        var moved = node(g, args.node);
        if (moved) { moved.position = [args.x || 0, args.y || 0]; }
        return { ok: true, graph: g };
      }
      if (cmd === 'add_node') {
        var id = nextNodeId(g, args.type);
        var params = defaults(args.type);
        Object.keys(args.params || {}).forEach(function (key) { params[key] = args.params[key]; });
        g.nodes.push({ id: id, type: args.type, position: [args.x || 0, args.y || 0], params: params });
        return { ok: true, graph: g, problems: problemsFor(g), note: 'нода ' + id + ' добавлена' };
      }
      if (cmd === 'remove_node') {
        g.nodes = g.nodes.filter(function (n) { return n.id !== args.node; });
        g.links = g.links.filter(function (l) { return l.to.node !== args.node && l.from.node !== args.node; });
        return { ok: true, graph: g, problems: problemsFor(g), note: 'нода удалена' };
      }
      if (cmd === 'link') {
        var fromPort = portDescriptor(g, args.from, 'out');
        var toPort = portDescriptor(g, args.to, 'in');
        if (!fromPort || !toPort) { return { ok: false, error: 'PortError', message: 'порт не найден' }; }
        if (!compatible(fromPort.type, toPort.type)) {
          return { ok: false, error: 'PortError',
                   message: 'несовместимые типы: ' + fromPort.type + ' → ' + toPort.type };
        }
        if (args.from.node === args.to.node) { return { ok: false, error: 'CycleError', message: 'self-loop' }; }
        var kept = g.links.filter(function (l) { return l.to.node !== args.to.node || l.to.port !== args.to.port; });
        kept.push({ from: args.from, to: args.to, index: 0 });
        g.links = kept;
        return { ok: true, graph: g, problems: problemsFor(g), note: 'связь добавлена' };
      }
      if (cmd === 'unlink') {
        g.links = g.links.filter(function (l) { return !(l.to.node === args.node && l.to.port === args.port); });
        return { ok: true, graph: g, problems: problemsFor(g), note: 'связь снята' };
      }
      if (cmd === 'rename_graph') {
        g.name = args.name || g.name;
        return { ok: true, graph: g, problems: problemsFor(g), text: 'имя обновлено' };
      }
      if (cmd === 'new_graph') {
        var name = args.name || 'Новый граф';
        var fresh = {
          schema: 1, id: db.unique('graph'), name: name,
          nodes: [
            { id: 'grid', type: 'gn.points.grid', position: [-260, 0], params: { count_x: 4, count_y: 4, dx: 250, dy: 250 } },
            { id: 'out', type: 'gn.output.group', position: [180, 0], params: { name: 'GraphNodes · ' + name, mode: 'group' } }
          ],
          links: [{ from: { node: 'grid', port: 'geometry' }, to: { node: 'out', port: 'geometry' }, index: 0 }]
        };
        db.active = fresh.id;
        db.set(fresh);
        return listPayload({ graph: fresh, problems: [], note: 'граф ' + fresh.id + ' создан' });
      }
      if (cmd === 'duplicate_graph') {
        var copy = clone(g);
        copy.id = db.unique(g.id + '-copy');
        copy.name = g.name + ' (копия)';
        db.active = copy.id;
        db.set(copy);
        return listPayload({ graph: copy, note: 'копия ' + copy.id });
      }
      if (cmd === 'remove_graph') {
        db.drop(g.id);
        return listPayload({ note: 'граф удалён' });
      }
      if (cmd === 'rename_node') {
        var renamed = node(g, args.node);
        if (!renamed) { return { ok: false, unknown: 'нода не найдена: ' + args.node }; }
        renamed.label = String(args.name || '').trim() || undefined;
        return { ok: true, graph: g, problems: problemsFor(g) };
      }
      if (cmd === 'paste_nodes') {
        var pastedIds = insertNodes(g, clone(args.nodes || []), args.links || [], args.x, args.y, [40, 40]);
        return { ok: true, graph: g, problems: problemsFor(g), new_ids: pastedIds };
      }
      if (cmd === 'duplicate_nodes') {
        var ids = args.nodes || [];
        var sources = g.nodes.filter(function (n) { return ids.indexOf(n.id) >= 0; });
        var innerLinks = g.links.filter(function (l) { return ids.indexOf(l.from.node) >= 0 && ids.indexOf(l.to.node) >= 0; });
        var duplicatedIds = insertNodes(g, clone(sources), innerLinks, null, null, [40, 40]);
        return { ok: true, graph: g, problems: problemsFor(g), new_ids: duplicatedIds };
      }
      if (cmd === 'undo' || cmd === 'redo') {
        var history = db.history[g.id];
        if (!history) { return { ok: false, message: 'нет истории' }; }
        var entry = cmd === 'undo' ? history.entries[history.index] : history.entries[history.index + 1];
        if (!entry) { return { ok: false, message: cmd === 'undo' ? 'нет операций для отмены' : 'нет операций для повтора' }; }
        restoreHistory(g, cmd === 'undo' ? entry.before : entry.after);
        history.index += cmd === 'undo' ? -1 : 1;
        return { ok: true, graph: g, problems: problemsFor(g) };
      }
      if (cmd === 'ungroup') { return { ok: false, message: 'Ungroup доступен только в живой SketchUp' }; }
      if (cmd === 'move_nodes') {
        (args.moves || []).forEach(function (move) {
          var moved = node(g, move.node);
          if (moved) { moved.position = [move.x || 0, move.y || 0]; }
        });
        return { ok: true, graph: g, problems: problemsFor(g) };
      }
      if (cmd === 'insert_reroute') {
        var rr = nextNodeId(g, 'gn.utility.reroute');
        g.nodes.push({ id: rr, type: 'gn.utility.reroute', position: [args.x || 0, args.y || 0], params: {} });
        g.links = g.links.filter(function (l) { return !(l.to.node === args.to.node && l.to.port === args.to.port); });
        g.links.push({ from: args.from, to: { node: rr, port: 'value' }, index: 0 });
        g.links.push({ from: { node: rr, port: 'value' }, to: args.to, index: 0 });
        return { ok: true, graph: g, problems: problemsFor(g), new_ids: [rr] };
      }
      if (cmd === 'preview') {
        return { ok: true, shown: 0, text: 'предпросмотр — mock' };
      }
      if (cmd === 'groups') { return { ok: true, groups: db.groups }; }
      if (cmd === 'create_group') {
        return { ok: false, message: 'создание групп доступно только в живой SketchUp; mock предназначен для визуальной проверки холста' };
      }
      if (cmd === 'remove_group') {
        db.groups = db.groups.filter(function (x) { return x.id !== args.group; });
        return { ok: true, groups: db.groups, note: 'группа удалена (mock)' };
      }
      if (cmd === 'update_group') {
        var upd = null;
        db.groups.forEach(function (x) { if (x.id === args.group) { upd = x; } });
        if (!upd) { return { ok: false, unknown: 'группа не найдена: ' + args.group }; }
        if (args.name) { upd.name = args.name; }
        [['inputs', args.inputs], ['outputs', args.outputs]].forEach(function (pair) {
          if (!pair[1]) { return; }
          pair[1].forEach(function (patch) {
            upd[pair[0]].forEach(function (p) { if (p.name === patch.name && patch.label) { p.label = patch.label; } });
          });
        });
        return { ok: true, group: upd, groups: db.groups, note: 'группа обновлена (mock)' };
      }
      if (cmd === 'export_group') {
        return { ok: true, path: args.path || 'group_package.json', note: 'группа экспортирована (mock)' };
      }
      if (cmd === 'import_group') {
        return { ok: true, imported: [], groups: db.groups, note: 'импорт групп — mock' };
      }
      if (cmd === 'group_catalog') {
        return { ok: true, dir: args.dir || 'examples/packages', packages: [] };
      }
      if (cmd === 'apply' || cmd === 'hide_preview' || cmd === 'clear_output') {
        return { ok: true, text: cmd + ' — mock (Ruby недоступен)', state: state() };
      }
      if (cmd === 'save') { return { ok: true, saved: db.all().length, text: 'mock: графы в памяти страницы' }; }
      if (cmd === 'export') { return { ok: true, path: args.path || 'exported_graph.json', text: 'экспорт — mock' }; }
      if (cmd === 'import') { return { ok: true, text: 'импорт — mock', graphs: db.all(), active: db.active, state: state() }; }
      return { ok: false, unknown: 'неизвестная команда: ' + cmd };
    },
    run: function (cmd, args) {
      args = args || {};
      var g = db.find(args.graph);
      var before = g ? clone(g) : null;
      var result = this.execute(cmd, args);
      if (result.ok && g && {
        set_param: 1, add_node: 1, remove_node: 1, move_node: 1, link: 1, unlink: 1,
        rename_node: 1, paste_nodes: 1, duplicate_nodes: 1, insert_reroute: 1, move_nodes: 1
      }[cmd]) {
        remember(g, before);
      }
      return result;
    }
  };
})();
