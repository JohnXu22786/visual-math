const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const errorLabels = {syntax: 'Syntax: ', plot: 'Plot: ', unknown: 'Unknown: '};

test('JSXGraph bounds drive coordinates and round-trip viewport changes', () => {
  const source = fs.readFileSync(process.env.WEBVIEW_SOURCE || path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify('x'))
    .replaceAll('$encodedInitialParameters', '{}');
  const messages = [];
  let timer;
  let onBounds;
  let bounds = [-4, 7, 6, -2];
  const board = {
    getBoundingBox: () => bounds,
    setBoundingBox: value => { bounds = Array.from(value); },
    on: (event, callback) => { if (event === 'boundingbox') onBounds = callback; },
    create: () => ({}),
    removeObject: () => {},
  };
  const context = {
    JXG: {JSXGraph: {initBoard: () => board}},
    window: {flutter_inappwebview: {callHandler: (_, message) => messages.push(JSON.parse(message))}},
    document: {getElementById: () => null},
    setInterval: callback => { timer = callback; return 1; },
    clearInterval: () => {},
    console,
  };
  vm.runInNewContext(script, context);
  timer();
  const points = messages.find(message => message.type === 'coordinateUpdate').points;
  assert.ok(points.length > 0);
  assert.ok(points.every(point => point.y >= -3 && point.y <= 8));
  assert.ok(points.some(point => Math.abs(point.x) < 0.001));
  onBounds();
  const viewport = messages.find(message => message.type === 'viewportChange');
  assert.deepEqual(viewport, {type: 'viewportChange', xMin: -4, yMin: -2, xMax: 6, yMax: 7});
  context.window.setViewport(-8, -3, 9, 5);
  assert.deepEqual(bounds, [-8, 5, 9, -3]);
});

test('trailing viewport report sends the latest bounds after throttling', () => {
  const source = fs.readFileSync(process.env.WEBVIEW_SOURCE || path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify('x'))
    .replaceAll('$encodedInitialParameters', '{}');
  const messages = [];
  let onBounds;
  let bounds = [-4, 7, 6, -2];
  let now = 1000;
  let nextTimerId = 0;
  const timers = new Map();
  const board = {
    getBoundingBox: () => bounds,
    on: (event, callback) => { if (event === 'boundingbox') onBounds = callback; },
    create: () => ({}),
  };
  const context = {
    JXG: {JSXGraph: {initBoard: () => board}},
    window: {flutter_inappwebview: {callHandler: (_, message) => messages.push(JSON.parse(message))}},
    document: {getElementById: () => null},
    Date: class extends Date { static now() { return now; } },
    setInterval: () => 1,
    clearInterval: () => {},
    setTimeout: (callback, delay) => {
      const id = ++nextTimerId;
      timers.set(id, {callback, delay});
      return id;
    },
    clearTimeout: id => timers.delete(id),
    console,
  };
  vm.runInNewContext(script, context);

  onBounds();
  assert.deepEqual(messages, [{type: 'viewportChange', xMin: -4, yMin: -2, xMax: 6, yMax: 7}]);

  bounds = [-8, 9, 10, -4];
  now = 1100;
  onBounds();
  assert.equal(timers.size, 1);
  assert.equal([...timers.values()][0].delay, 200);

  bounds = [-11, 13, 15, -7];
  now = 1250;
  onBounds();
  assert.equal(timers.size, 1);
  assert.equal(messages.length, 1);

  now = 1300;
  const [{callback}] = [...timers.values()];
  timers.clear();
  callback();
  assert.deepEqual(messages[1], {
    type: 'viewportChange', xMin: -11, yMin: -7, xMax: 15, yMax: 13,
  });
});

test('clearing an invalid expression hides its error', () => {
  const source = fs.readFileSync(path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify(''))
    .replaceAll('$encodedInitialParameters', '{}');
  const error = {dataset: {}, style: {display: 'none'}, textContent: ''};
  const board = {on: () => {}, removeObject: () => {}, create: () => ({})};
  const context = {
    JXG: {JSXGraph: {initBoard: () => board}},
    window: {flutter_inappwebview: {callHandler: () => {}}},
    document: {getElementById: () => error},
    setInterval: () => 1,
    clearInterval: () => {},
    console,
  };
  vm.runInNewContext(script, context);
  const zh = {syntax: '语法错误: ', plot: '绘图错误: ', unknown: '未知错误: '};
  const check = (kind) => {
    assert.equal(error.style.display, 'block');
    assert.equal(error.dataset.kind, kind);
    const {detail} = error.dataset;
    assert.ok(detail);
    assert.equal(error.textContent, errorLabels[kind] + detail);
    context.window.setErrorLabels(zh);
    assert.equal(error.textContent, zh[kind] + detail);
    context.window.setErrorLabels(errorLabels);
    assert.equal(error.textContent, errorLabels[kind] + detail);
  };

  context.window.setExpression('x +', null);
  check('syntax');
  board.create = () => { throw Error('plot detail'); };
  context.window.setExpression('x', null);
  check('plot');

  board.create = () => ({});
  context.window.setExpression('x', null);
  board.removeObject = () => { throw Error('unknown detail'); };
  context.window.setExpression('x', null);
  check('unknown');
  board.removeObject = () => {};

  context.window.setExpression('', null);
  context.window.setErrorLabels(zh);
  context.window.setErrorLabels(errorLabels);
  assert.equal(error.style.display, 'none');
  assert.deepEqual(error.dataset, {});
});

test('coordinate sampling terminates for narrow and normal bounds', () => {
  const source = fs.readFileSync(process.env.WEBVIEW_SOURCE || path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify('x'))
    .replaceAll('$encodedInitialParameters', '{}');
  const messages = [];
  let bounds;
  let timer;
  const board = {getBoundingBox: () => bounds, on: () => {}, create: () => ({})};
  const context = {
    JXG: {JSXGraph: {initBoard: () => board}},
    window: {flutter_inappwebview: {callHandler: (_, message) => messages.push(JSON.parse(message))}},
    document: {getElementById: () => null},
    setInterval: callback => { timer = callback; return 1; },
    clearInterval: () => {}, console,
  };
  vm.createContext(context);
  vm.runInContext(script, context, {timeout: 1000});
  for (bounds of [[-10, 100, 10, -100], [1e16, 1e17, 1e16 + 2, -1e17]]) {
    context.tick = timer;
    vm.runInContext('tick()', context, {timeout: 1000});
  }
  assert.equal(messages.length, 2);
  for (const message of messages) {
    assert.equal(message.type, 'coordinateUpdate');
    assert.equal(message.points.length, 51);
  }
  assert.equal(messages[0].points[0].x, -10);
  assert.equal(messages[0].points[50].x, 10);
  assert.equal(messages[1].points[0].x, 1e16);
  assert.equal(messages[1].points[50].x, 1e16 + 2);
});
test('parameter updates do not restore a cleared expression', () => {
  const source = fs.readFileSync(path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify(''))
    .replaceAll('$encodedInitialParameters', '{}');
  let activeCurve = null;
  const board = {
    on: () => {},
    create: () => { activeCurve = {}; return activeCurve; },
    removeObject: curve => { assert.equal(curve, activeCurve); activeCurve = null; },
  };
  const context = {
    JXG: {JSXGraph: {initBoard: () => board}},
    window: {},
    document: {getElementById: () => null},
    setInterval: () => 1,
    clearInterval: () => {},
    console,
  };
  vm.runInNewContext(script, context);
  for (const emptyExpression of ['', '  ']) {
    context.window.setExpression('a*x', JSON.stringify({a: 1}));
    assert.ok(activeCurve);
    context.window.setExpression(emptyExpression, null);
    assert.equal(activeCurve, null);
    context.window.updateParameters(JSON.stringify({a: 2}));
    assert.equal(activeCurve, null);
  }
});

test('leading newlines evaluate in plots and coordinate samples', () => {
  const source = fs.readFileSync(path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify('\nx + 1'))
    .replaceAll('$encodedInitialParameters', '{}');
  let evaluate, timer;
  const messages = [];
  const board = {
    getBoundingBox: () => [-1, 5, 1, -5], on: () => {},
    create: (_, args) => { evaluate = args[0]; return {}; },
  };
  vm.runInNewContext(script, {
    JXG: {JSXGraph: {initBoard: () => board}},
    window: {flutter_inappwebview: {callHandler: (_, message) => messages.push(JSON.parse(message))}},
    document: {getElementById: () => null},
    setInterval: callback => { timer = callback; return 1; }, clearInterval: () => {}, console,
  });
  assert.equal(evaluate(2), 3);
  timer();
  const points = messages.find(message => message.type === 'coordinateUpdate').points;
  assert.equal(points.length, 51);
  assert.equal(points[0].y, 0);
});

test('partial parameter updates retain the current expression scope', () => {
  const source = fs.readFileSync(path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify('a*x+b'))
    .replaceAll('$encodedInitialParameters', JSON.stringify({a: 2, b: 3}));
  let evaluate;
  const board = {
    on: () => {}, removeObject: () => {},
    create: (_, args) => { evaluate = args[0]; return {}; },
  };
  const context = {
    JXG: {JSXGraph: {initBoard: () => board}}, window: {},
    document: {getElementById: () => null},
    setInterval: () => 1, clearInterval: () => {}, console,
  };
  vm.runInNewContext(script, context);
  assert.equal(evaluate(2), 7);
  context.window.updateParameters(JSON.stringify({a: 4}));
  assert.equal(evaluate(2), 11);
  context.window.updateParameters(JSON.stringify({b: 5}));
  assert.equal(evaluate(2), 13);
  context.window.setExpression('a*x+b', JSON.stringify({a: 1, b: 10}));
  context.window.updateParameters(JSON.stringify({a: 3}));
  assert.equal(evaluate(2), 16);
});

test('special parameter names evaluate and updates match sampled coordinates', () => {
  const source = fs.readFileSync(process.env.WEBVIEW_SOURCE || path.join(__dirname,
    '../../lib/src/widgets/math_canvas_webview.dart'), 'utf8');
  const script = source.match(/<script>\s*([\s\S]*?)<\/script>/)[1]
    .replaceAll('$boardId', 'board')
    .replaceAll('${_errorLabels(isEnglish)}', JSON.stringify(errorLabels))
    .replaceAll('$encodedExpression', JSON.stringify('x + __vmParams["default"]'))
    .replaceAll('$encodedInitialParameters', JSON.stringify({default: 2, __vmParams: 7}));
  let evaluate;
  let timer;
  const messages = [];
  const board = {
    getBoundingBox: () => [-1, 10, 1, -10],
    on: () => {}, removeObject: () => {},
    create: (_, args) => { evaluate = args[0]; return {}; },
  };
  const context = {
    JXG: {JSXGraph: {initBoard: () => board}},
    window: {flutter_inappwebview: {
      callHandler: (_, message) => messages.push(JSON.parse(message)),
    }},
    document: {getElementById: () => null},
    setInterval: callback => { timer = callback; return 1; },
    clearInterval: () => {}, console,
  };
  vm.runInNewContext(script, context);

  assert.equal(evaluate(1), 3);
  context.window.updateParameters(JSON.stringify({default: 4}));
  assert.equal(evaluate(1), 5);
  timer();
  let points = messages.find(message => message.type === 'coordinateUpdate').points;
  assert.equal(points.length, 51);
  assert.equal(points[0].y, 3);
  assert.equal(points[25].y, 4);
  assert.equal(points[50].y, 5);

  context.window.updateParameters(JSON.stringify({__vmParams: 9}));
  assert.equal(evaluate(1), 5);
  timer();
  points = messages.filter(message => message.type === 'coordinateUpdate').at(-1).points;
  assert.equal(points[25].y, 4);
});
