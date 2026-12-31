const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {fileURLToPath, pathToFileURL} = require('node:url');
const {JSDOM} = require('jsdom');
const packageConfigPath = path.resolve(
  __dirname,
  '../../.dart_tool/package_config.json',
);
const packageConfig = JSON.parse(fs.readFileSync(packageConfigPath, 'utf8'));
const visualMathPackage = packageConfig.packages.find(({name}) => name === 'visual_math');
if (!visualMathPackage) {
  throw new Error('visual_math package is missing from package_config.json');
}
const packageConfigDirectory = path.dirname(packageConfigPath) + path.sep;
const visualMathRoot = fileURLToPath(new URL(
  visualMathPackage.rootUri,
  pathToFileURL(packageConfigDirectory),
));
const assets = path.join(visualMathRoot, 'assets/vendor/mathlive');

async function editor({clipboard, loadBridgeAfterMount = false, initialBridge, deferMount = false} = {}) {
  const dom = new JSDOM('<div id="problem"></div>',
    {runScripts:'dangerously', url:'https://visual-math.test/editor.html', pretendToBeVisual:true});
  const w = dom.window;
  if (clipboard) Object.defineProperty(w.navigator, 'clipboard', {value: clipboard});
  w.HTMLElement.prototype.attachInternals = () => ({setFormValue() {}, setValidity() {}, states:new Set()});
  const shadowQuery = w.ShadowRoot.prototype.querySelector;
  w.ShadowRoot.prototype.querySelector = function(selector) {
    return shadowQuery.call(this, selector.replace(/^:host\s*>\s*/, ''));
  };
  w.HTMLSlotElement.prototype.assignedNodes = () => [];
  w.HTMLSlotElement.prototype.assignedElements = () => [];
  for (const name of ["scrollIntoView", "scroll", "scrollTo"]) {
    w.HTMLElement.prototype[name] = () => {};
    w[name] = () => {};
  }
  w.AudioContext = class { constructor() { this.state = 'running'; } };
  w.__resizeObservers = [];
  w.ResizeObserver = class {
    constructor(callback) { this.callback = callback; this.targets = new Set(); w.__resizeObservers.push(this); }
    observe(target) { this.targets.add(target); }
    disconnect() { this.targets.clear(); }
    unobserve(target) { this.targets.delete(target); }
  };
  w.getComputedStyle = () => ({fontSize:'16px', fontFamily:'serif', direction:'ltr', getPropertyValue:() => ''});
  w.matchMedia = () => ({matches:false, addEventListener() {}, removeEventListener() {}});
  w.FontFace = class { constructor() { this.status = 'loaded'; } load() { return Promise.resolve(this); } };
  w.document.fonts = {check:() => true, ready:Promise.resolve(), add() {}};
  w.document.execCommand = () => true;
  w.document.queryCommandSupported = () => false;
  w.document.elementFromPoint = () => w.document.getElementById('formula');
  w.Range.prototype.getBoundingClientRect = () => ({x:0,y:0,width:100,height:24,top:0,bottom:24,left:0,right:100});
  w.Range.prototype.getClientRects = () => [];
  w.eval(fs.readFileSync(path.join(assets,'mathlive.min.js'),'utf8') + '\n//# sourceURL=https://visual-math.test/mathlive.min.js');
  w.MathLive.MathfieldElement.fontsDirectory = 'https://visual-math.test/fonts';
  w.MathLive.MathfieldElement.soundsDirectory = null;
  w.MathLive.MathfieldElement.keypressSound = null;
  w.MathLive.MathfieldElement.plonkSound = null;
  const field = w.document.createElement('math-field');
  field.id = 'formula';
  if (initialBridge) w.flutter_inappwebview = initialBridge;
  if (!deferMount) w.document.body.prepend(field);
  else {
    const getElementById = w.document.getElementById.bind(w.document);
    w.document.getElementById = id => id === 'formula' ? field : getElementById(id);
  }
  if (loadBridgeAfterMount) await new Promise(resolve => w.setTimeout(resolve, 0));
  w.eval(fs.readFileSync(path.join(assets,'navigation.js'),'utf8'));
  w.eval(fs.readFileSync(path.join(assets,'editor.js'),'utf8'));
  await new Promise(resolve => w.setTimeout(resolve,20));
  return {w, dom, field:w.document.getElementById('formula'), bridge:w.stroomMath};
}

test('ready waits for both MathLive mount and a callable native bridge', async () => {
  for (const initial of ['absent', 'partial', 'early', 'event-before-mount']) {
    const messages = [];
    const handler = {callHandler: (_, message) => messages.push(message)};
    const {w, dom, field, bridge} = await editor({
      initialBridge: initial === 'partial' ? {} : initial === 'early' ? handler : undefined,
      deferMount: initial === 'event-before-mount',
      loadBridgeAfterMount: initial !== 'event-before-mount',
    });
    try {
      if (initial === 'event-before-mount') {
        w.flutter_inappwebview = handler;
        w.dispatchEvent(new w.Event('flutterInAppWebViewPlatformReady'));
        assert.equal(messages.length, 0);
        w.document.body.prepend(field);
        await new Promise(resolve => w.setTimeout(resolve, 20));
      } else if (initial !== 'early') {
        bridge.setSource('x', 7);
        field.dispatchEvent(new w.FocusEvent('focus'));
        w.flutter_inappwebview = handler;
        w.dispatchEvent(new w.Event('flutterInAppWebViewPlatformReady'));
      }
      assert.equal(messages.filter(message => message.type === 'ready').length, 1, initial);
      const ready = messages.find(message => message.type === 'ready');
      assert.equal(ready.revision, initial === 'absent' || initial === 'partial' ? 7 : -1);
      if (ready.revision === 7) {
        assert.equal(ready.latex, 'x');
        const focus = messages.find(message => message.type === 'focus');
        assert.equal(focus?.revision, 7);
        assert.equal(focus?.latex, 'x');
      }
      w.dispatchEvent(new w.Event('flutterInAppWebViewPlatformReady'));
      assert.equal(messages.filter(message => message.type === 'ready').length, 1, initial);
    } finally { dom.window.close(); }
  }
});

test('native blur sends the current editor snapshot', async () => {
  const {w, dom, field, bridge} = await editor();
  try {
    const messages = [];
    w.flutter_inappwebview = {callHandler: (_, message) => messages.push(message)};
    bridge.setSource('x', 2);
    bridge.command('insert', '+1');
    field.dispatchEvent(new w.FocusEvent('blur'));
    const blurred = messages.find((message) => message.type === 'blur');
    assert.equal(blurred?.revision, 2);
    assert.equal(blurred?.latex, bridge.snapshot().latex);

    field.hasFocus = () => true;
    field.blur = () => {};
    bridge.blur(true);
    field.dispatchEvent(new w.FocusEvent('blur'));
    const openBlur = messages.find((message) => message.type === 'open-blur');
    assert.equal(openBlur?.revision, 2);
    assert.equal(openBlur?.latex, bridge.snapshot().latex);
  } finally { dom.window.close(); }
});

test('Open pauses input across the native snapshot and resumes with the draft', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('x', 2);
    bridge.command('insert', '+1');

    assert.equal(bridge.acceptOpenPause(2, true), true);
    bridge.setOpenPaused(true);
    assert.equal(bridge.hasOpenPause(2), true);
    assert.equal(bridge.hasOpenPause(1), false);
    const approved = bridge.snapshot().latex;
    assert.equal(approved, 'x+1');
    assert.equal(field.inert, true);
    assert.equal(field.readOnly, true);
    bridge.activate();
    bridge.command('insert', '+2');
    assert.equal(bridge.snapshot().latex, approved);

    assert.equal(bridge.acceptOpenPause(1, false), false);
    assert.equal(field.inert, true);
    assert.equal(bridge.acceptOpenPause(2, false), true);
    assert.equal(bridge.setOpenPaused(false), true);
    assert.equal(bridge.hasOpenPause(2), false);
    assert.equal(bridge.acceptOpenPause(2, true), false);
    assert.equal(bridge.acceptOpenPause(2, false), true);
    assert.equal(bridge.setOpenPaused(false), true);
    assert.equal(field.inert, false);
    assert.equal(field.readOnly, false);
    assert.equal(bridge.command('insert', '+2').latex, 'x+1+2');
  } finally { dom.window.close(); }
});

test('a resume cannot make MathLive editable before its first source import', async () => {
  const {dom, field, bridge} = await editor();
  try {
    assert.equal(bridge.snapshot().revision, -1);
    assert.equal(field.inert, true);
    bridge.setOpenPaused(true);
    assert.equal(bridge.setOpenPaused(false), true);
    assert.equal(field.readOnly, true);
    assert.equal(bridge.command('insert', '+1').latex, '');

    bridge.setSource('x', 0);
    assert.equal(field.inert, false);
    assert.equal(bridge.command('insert', '+1').latex, 'x+1');
  } finally { dom.window.close(); }
});

for (const cancel of [false, true]) {
  test(`native composition survives an Open pause request (cancel: ${cancel})`, async () => {
    const {w, dom, field, bridge} = await editor();
    try {
      field.inlineShortcutTimeout = 30;
      bridge.setSource('x', 0);
      field.position = field.lastOffset;
      const sink = field.shadowRoot.querySelector('[part=keyboard-sink]');
      sink.dispatchEvent(new w.CompositionEvent('compositionstart', {data: ''}));
      sink.dispatchEvent(new w.CompositionEvent('compositionupdate', {data: '2'}));
      bridge.blur(true);
      assert.equal(bridge.acceptOpenPause(1, true), true);
      bridge.setOpenPaused(true);
      assert.equal(bridge.snapshot().pendingInput, true);
      assert.equal(bridge.hasOpenPause(1), false);
      assert.equal(field.readOnly, false);

      if (cancel) {
        assert.equal(bridge.acceptOpenPause(1, false), true);
        assert.equal(bridge.setOpenPaused(false), true);
      }
      sink.dispatchEvent(new w.CompositionEvent('compositionend', {data: '2'}));
      assert.equal(bridge.snapshot().latex, 'x 2');
      await new Promise(resolve => w.setTimeout(resolve, 50));
      assert.equal(bridge.snapshot().pendingInput, false);
      assert.equal(bridge.hasOpenPause(1), !cancel);
      assert.equal(bridge.snapshot().openPauseToken, cancel ? null : 1);
    } finally { dom.window.close(); }
  });
}

test('a paused snapshot compares the current selection with a queued cut', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('x+1', 0);
    field.selection = {ranges:[[0,field.lastOffset]],direction:'forward'};
    const cut = JSON.parse(bridge.cutSelection());
    assert.equal(cut.latex, 'x+1');
    field.position = field.lastOffset;
    bridge.setOpenPaused(true);
    const state = bridge.withCutSelection(bridge.snapshot());
    assert.equal(state.cutSelection.latex, '');
    assert.notEqual(state.cutSelection.selection, cut.selection);
  } finally { dom.window.close(); }
});

for (const entry of ['menu', 'command', 'wrapped command']) {
  test(`a MathLive ${entry} paste stays pending while Open pauses the editor`, async () => {
    let finishRead;
    const clipboard = {readText: () => new Promise(resolve => { finishRead = resolve; })};
    const {w, dom, field, bridge} = await editor({clipboard});
    try {
      bridge.setSource('x', 2);
      field.position = field.lastOffset;
      if (entry === 'menu') field.menuItems.find(item => item.id === 'paste').onMenuSelect();
      else bridge.command('command', entry === 'wrapped command'
        ? 'performWithFeedback(pasteFromClipboard)'
        : 'pasteFromClipboard');

      bridge.setOpenPaused(true);
      assert.equal(bridge.snapshot().pendingInput, true);
      finishRead('+1');
      await new Promise(resolve => w.setTimeout(resolve, 0));
      assert.equal(bridge.snapshot().latex, 'x');
      assert.equal(bridge.snapshot().pendingInput, true);

      bridge.setOpenPaused(false);
      await new Promise(resolve => w.setTimeout(resolve, 0));
      assert.equal(bridge.snapshot().latex, 'x+1');
      assert.equal(bridge.snapshot().pendingInput, false);
    } finally { dom.window.close(); }
  });
}

test('Open holds a native menu paste before MathLive dispatches it', async () => {
  let finishRead;
  let clipboardText = '+1';
  const clipboard = {readText: () => {
    const captured = clipboardText;
    return new Promise(resolve => { finishRead = () => resolve(captured); });
  }};
  const {w, dom, field, bridge} = await editor({clipboard, loadBridgeAfterMount: true});
  try {
    bridge.setSource('x', 2);
    const paste = field._mathfield.menu.children.find(item => item.menuItem.id === 'paste');
    paste.select();

    bridge.setOpenPaused(true);
    assert.equal(bridge.snapshot().pendingInput, true);
    await new Promise(resolve => w.setTimeout(resolve, 200));
    assert.equal(typeof finishRead, 'function');
    clipboardText = '+2';
    finishRead();
    await new Promise(resolve => w.setTimeout(resolve, 0));
    assert.equal(bridge.snapshot().latex, 'x');

    bridge.setOpenPaused(false);
    await new Promise(resolve => w.setTimeout(resolve, 0));
    assert.equal(bridge.snapshot().latex, 'x+1');
    assert.equal(bridge.snapshot().pendingInput, false);
  } finally { dom.window.close(); }
});

test('an empty native clipboard read settles while Open holds the field', async () => {
  let finishRead;
  const clipboard = {readText: () => new Promise(resolve => { finishRead = resolve; })};
  const {w, dom, bridge} = await editor({clipboard});
  try {
    const messages = [];
    w.flutter_inappwebview = {callHandler: (_, message) => messages.push(message)};
    bridge.setSource('x', 2);
    bridge.command('command', 'pasteFromClipboard');
    bridge.setOpenPaused(true);
    const before = bridge.snapshot();
    assert.equal(before.pendingInput, true);
    finishRead('');
    await new Promise(resolve => w.setTimeout(resolve, 0));

    const settled = messages.find(({type}) => type === 'native-input-settled');
    assert.equal(bridge.snapshot().pendingInput, false);
    assert.equal(settled?.latex, 'x');
    assert.equal(settled?.pendingInput, false);
    assert.ok(settled?.inputVersion > before.inputVersion);
  } finally { dom.window.close(); }
});

test('native pastes resumed after Open retain independent undo steps', async () => {
  const pendingReads = [];
  const clipboard = {readText: () => new Promise(resolve => pendingReads.push(resolve))};
  const {w, dom, field, bridge} = await editor({clipboard});
  try {
    bridge.setSource('x', 2);
    field.position = field.lastOffset;
    bridge.command('insert', '+1');
    bridge.command('command', 'pasteFromClipboard');
    bridge.command('command', 'pasteFromClipboard');

    bridge.setOpenPaused(true);
    assert.equal(pendingReads.length, 2);
    pendingReads[0]('+2');
    pendingReads[1]('+3');
    await new Promise(resolve => w.setTimeout(resolve, 0));
    assert.equal(bridge.snapshot().latex, 'x+1');

    bridge.setOpenPaused(false);
    await new Promise(resolve => w.setTimeout(resolve, 0));
    assert.equal(bridge.snapshot().latex, 'x+1+2+3');
    assert.equal(bridge.command('command', 'undo').latex, 'x+1+2');
    assert.equal(bridge.command('command', 'undo').latex, 'x+1');
  } finally { dom.window.close(); }
});

test('a native paste for a replaced source does not block Open', async () => {
  let finishRead;
  const clipboard = {readText: () => new Promise(resolve => { finishRead = resolve; })};
  const {w, dom, bridge} = await editor({clipboard});
  try {
    bridge.setSource('x', 2);
    bridge.command('command', 'pasteFromClipboard');
    bridge.setOpenPaused(true);
    finishRead('+1');
    await new Promise(resolve => w.setTimeout(resolve, 0));
    assert.equal(bridge.snapshot().pendingInput, true);

    bridge.setSource('y', 3);
    assert.equal(bridge.snapshot().pendingInput, false);
    bridge.setOpenPaused(false);
    await new Promise(resolve => w.setTimeout(resolve, 0));
    assert.equal(bridge.snapshot().latex, 'y');
  } finally { dom.window.close(); }
});

test('Open waits for a pending native scientific-notation conversion', async () => {
  const {w, dom, field, bridge} = await editor({loadBridgeAfterMount: true});
  try {
    const messages = [];
    w.flutter_inappwebview = {callHandler: (_, message) => messages.push(message)};
    field.inlineShortcutTimeout = 40;
    bridge.setSource('', 0);
    field._mathfield.onInput('1');
    field._mathfield.onInput('e');
    field._mathfield.onInput('3');

    bridge.setOpenPaused(true);
    const before = bridge.snapshot();
    assert.ok(before.formattingDelay > 0);
    assert.equal(before.pendingInput, true);
    assert.doesNotMatch(before.latex, /times/);
    await new Promise(resolve => w.setTimeout(resolve, 65));
    const after = bridge.snapshot();
    assert.equal(after.formattingDelay, 0);
    assert.equal(after.pendingInput, false);
    assert.match(after.latex, /times/);
    assert.equal(messages.find(({type}) => type === 'native-input-settled')?.latex, after.latex);
  } finally { dom.window.close(); }
});

test('nested fraction editing, cursor selection, and undo keep rendered math', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('', 0);
    bridge.command('insert', 'y=');
    bridge.command('insert', '\\frac{#0}{#?}');
    bridge.command('insert', 'x');
    bridge.command('insert', '#@^{2}');
    bridge.command('insert', '+1');
    bridge.command('next','');
    bridge.command('insert','2');
    bridge.command('next','');
    assert.match(field.getValue(), /\\frac\{x\^\{?2\}?\+1\}\{2\}/);
    const selected = JSON.stringify(field.selection);
    const source = bridge.snapshot().latex;
    bridge.setSource(source, 1);
    assert.equal(JSON.stringify(field.selection), selected);
    const end = field.lastOffset;
    field.selection = {ranges:[[0,end]],direction:'forward'};
    bridge.command('insert','z');
    assert.equal(bridge.snapshot().latex,'z');
    bridge.command('command','undo');
    assert.equal(bridge.snapshot().latex, source);
  } finally { dom.window.close(); }
});

test('recovering a lost source reply preserves newer native edits', async () => {
  const {dom, bridge} = await editor();
  try {
    bridge.setSource('x', 1);
    bridge.command('insert', '+1');
    assert.equal(bridge.setSource('x', 1, true).latex, 'x+1');
    assert.equal(bridge.setSource('x', 0, true).latex, 'x+1');
    assert.equal(bridge.setSource('y', 2, true).latex, 'y');
  } finally { dom.window.close(); }
});

test('source import preserves unsupported source and plain function meanings', async () => {
  const {dom, field, bridge} = await editor();
  try {
    const source = 'sin(x)+pi';
    assert.equal(bridge.setSource(source,2).latex, source);
    assert.match(field.getValue(), /\\sin/);
    bridge.command('insert', '+1');
    assert.match(bridge.snapshot().latex, /\\sin/);
    const unsupported = '\\unknowncommand{x}';
    assert.equal(bridge.setSource(unsupported,3).latex,unsupported);
    assert.equal(bridge.snapshot().sourceReadOnly, true);
    assert.equal(field.readOnly,true);
    assert.equal(bridge.command('insert','2').latex,unsupported);
  } finally { dom.window.close(); }
});

test('canceling Open preserves Undo for an unsupported edit', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('x', 0);
    bridge.command('insert', '+1');
    bridge.command('insert', '\\unknowncommand{x}');
    assert.ok(field.errors.length > 0);
    assert.equal(bridge.snapshot().sourceReadOnly, false);
    assert.equal(field.readOnly, false);

    bridge.setOpenPaused(true);
    assert.equal(bridge.setOpenPaused(false), true);
    assert.equal(field.readOnly, false);
    assert.equal(bridge.command('command', 'undo').latex, 'x+1');
  } finally { dom.window.close(); }
});

test('matrix cells and extra rows remain structured and editable', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('',0);
    bridge.command('insert','\\begin{pmatrix}#?&#?\\\\#?&#?\\end{pmatrix}');
    for (const number of ['1','2','3','4']) {
      bridge.command('insert',number);
      if (number !== '4') bridge.command('next','');
    }
    assert.match(field.getValue(), /\\begin\{pmatrix\}/);
    assert.match(field.getValue(), /1 & 2/);
    assert.equal(field.errors.length,0);
    bridge.command('command','addRowAfter');
    bridge.command('insert','5');
    assert.match(bridge.snapshot().latex,/5/);
  } finally { dom.window.close(); }
});


test('legacy roots and absolute values import as editable structures', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const [source, latex] of [['sqrt(x+1)', '\\sqrt{x+1}'], ['abs(x-1)', '\\left|x-1\\right|']]) {
      assert.equal(bridge.setSource(source,1).latex,source);
      assert.equal(field.getValue(),latex);
      bridge.command('insert','+1');
      assert.equal(bridge.snapshot().latex,latex + '+1');
    }
  } finally { dom.window.close(); }
});


test('legacy inverse trig names remain operators in plain and mixed source', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const name of ['asin','acos','atan']) {
      for (const argument of ['x', 'x^{2}']) {
        const source = `${name}(${argument})`;
        bridge.setSource(source,1);
        assert.match(field.getValue(),new RegExp('\\\\arc' + name.slice(1)));
        bridge.command('insert','+1');
        assert.match(bridge.snapshot().latex,new RegExp('\\\\arc' + name.slice(1)));
      }
    }
  } finally { dom.window.close(); }
});

test('MathLive rendered growth does not publish a row height', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('x',1);
    field.getBoundingClientRect = () => ({height:140});
    assert.equal(Object.hasOwn(bridge.snapshot(),'height'),false);
  } finally { dom.window.close(); }
});

function offsetOf(field, latex) {
  for (let i = 0; i <= field.lastOffset; i++) {
    if (field.getElementInfo(i)?.latex === latex) return i;
  }
  throw new Error('Missing rendered atom: ' + latex);
}

test('horizontal arrows traverse nested slots and collapse selection without editing', async () => {
  const {dom, field, bridge} = await editor();
  try {
    const source = '\\frac{x^{2}+1}{\\sqrt{y}}+z';
    bridge.setSource(source,0);
    field.position = 0;
    const locations = new Set();
    let sequence = bridge.snapshot().sequence;
    for (let i = 0; i < 30 && field.position < field.lastOffset; i++) {
      const previous = field.position;
      const state = bridge.command('navigate','right');
      assert.ok(field.position > previous);
      assert.ok(state.sequence > sequence, 'Caret-only snapshots must also reject late arrivals');
      sequence = state.sequence;
      locations.add(state.location);
      assert.equal(state.edited,false);
      assert.equal(state.latex,source);
    }
    assert.ok(locations.has('分子') && locations.has('指数') && locations.has('根号内'));
    bridge.command('navigate','right');
    assert.equal(field.position,field.lastOffset);
    for (let i = 0; i < 30 && field.position > 0; i++) bridge.command('navigate','left');
    assert.equal(field.position,0);
    bridge.command('navigate','left');
    assert.equal(field.position,0);
    field.selection = {ranges:[[0,field.lastOffset]],direction:'forward'};
    bridge.command('navigate','left');
    assert.equal(field.position,0);
    assert.equal(field.selectionIsCollapsed,true);
    field.selection = {ranges:[[0,field.lastOffset]],direction:'forward'};
    bridge.command('navigate','right');
    assert.equal(field.position,field.lastOffset);
    assert.equal(bridge.snapshot().latex,source);
  } finally { dom.window.close(); }
});

test('vertical navigation edits fraction, script, radical and matrix target slots', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('\\frac{12}{34}',1);
    field.position = offsetOf(field,'1');
    assert.equal(bridge.command('navigate','down').location,'分母');
    bridge.command('insert','9');
    assert.equal(field.getValue(),'\\frac{12}{394}');
    bridge.setSource('x^{12}',2);
    field.position = offsetOf(field,'1');
    assert.equal(bridge.command('navigate','down').location,'公式');
    bridge.command('insert','+z');
    assert.match(field.getValue(),/^x\^\{12\}\+z$/);
    bridge.setSource('x_{a}^{b}',3);
    field.position = offsetOf(field,'a');
    assert.equal(bridge.command('navigate','up').location,'指数');
    bridge.command('insert','1');
    assert.match(field.getValue(),/\^\{b1\}/);
    bridge.setSource('\\sqrt[3]{x}',4);
    field.position = offsetOf(field,'x');
    assert.equal(bridge.command('navigate','up').location,'根指数');
    bridge.command('insert','1');
    assert.equal(field.getValue(),'\\sqrt[31]{x}');
    bridge.setSource('\\sqrt{x}',5);
    field.position = offsetOf(field,'x');
    bridge.command('navigate','up');
    assert.equal(bridge.snapshot().edited,false, 'Navigation must not create a missing root index');
    bridge.setSource('\\begin{pmatrix}1&2\\\\3&4\\end{pmatrix}',6);
    field.position = offsetOf(field,'1');
    assert.equal(bridge.command('navigate','down').location,'第 2 行，第 1 列');
    bridge.command('insert','9');
    assert.match(field.getValue(),/39 & 4/);
    bridge.setSource('x^{a_{1}}',7);
    field.position = offsetOf(field,'1');
    assert.equal(bridge.command('navigate','out').location,'指数');
    bridge.command('navigate','out');
    assert.equal(bridge.snapshot().location,'公式');
    assert.equal(bridge.snapshot().edited,false);
  } finally { dom.window.close(); }
});

test('limit operators label lower and upper scripts consistently', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const operator of ['\\lim', '\\limsup', '\\liminf']) {
      bridge.setSource(`${operator}_{x\\to0}^{n}`, 1);
      field.position = offsetOf(field,'x');
      assert.equal(bridge.snapshot().location,'下限', `${operator} subscript`);
      field.position = offsetOf(field,'n');
      assert.equal(bridge.snapshot().location,'上限', `${operator} superscript`);
    }
  } finally { dom.window.close(); }
});

test('slot navigation revisits filled content and exits the correct parent', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('\\frac{a b}{c d}',0);
    field.position = offsetOf(field,'b');
    assert.equal(bridge.command('next','').location,'分母');
    assert.equal(field.position,offsetOf(field,'d'));
    assert.equal(bridge.command('previous','').location,'分子');
    assert.equal(field.position,offsetOf(field,'b'));
    bridge.command('previous','');
    assert.equal(field.position,0, 'Previous at the first slot exits before the fraction');
    bridge.command('next','');
    assert.equal(field.position,offsetOf(field,'b'));
    bridge.command('navigate','out');
    assert.equal(field.position,field.lastOffset);
    assert.equal(bridge.snapshot().edited,false);
    field.selection = {ranges:[[0,field.lastOffset]],direction:'forward'};
    bridge.command('next','');
    assert.equal(field.selectionIsCollapsed,true);
    assert.equal(field.position,field.lastOffset);
    bridge.setSource('\\frac{x^{2}}{y}',1);
    field.position = offsetOf(field,'2');
    assert.equal(bridge.command('next','').location,'分子');
    assert.equal(bridge.command('next','').location,'分母');
    const position = field.position;
    const source = field.getValue();
    bridge.command('insert','+1');
    assert.match(field.getValue(),/\{y\+1\}$/);
    bridge.command('command','undo');
    assert.equal(field.getValue(),source);
    assert.equal(field.position,position);
    assert.equal(bridge.snapshot().location,'分母');
  } finally { dom.window.close(); }
});

test('stacked annotations and arrow labels remain editable with vertical navigation', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('\\overset{a}{x}',1);
    field.position = offsetOf(field,'x');
    bridge.command('navigate','up');
    assert.equal(bridge.snapshot().location,'上方标注');
    bridge.command('insert','+1');
    assert.equal(field.getValue(),'\\overset{a+1}{x}');
    bridge.command('navigate','down');
    assert.equal(bridge.snapshot().location,'主体');
    bridge.command('insert','+2');
    assert.equal(field.getValue(),'\\overset{a+1}{x+2}');
    bridge.setSource('\\underset{b}{x}',2);
    field.position = offsetOf(field,'x');
    bridge.command('navigate','down');
    assert.equal(bridge.snapshot().location,'下方标注');
    bridge.command('insert','+3');
    assert.equal(field.getValue(),'\\underset{b+3}{x}');
    bridge.setSource('\\xrightarrow[b]{a}',3);
    field.position = offsetOf(field,'a');
    bridge.command('navigate','down');
    assert.equal(bridge.snapshot().location,'下方标注');
    bridge.command('insert','+4');
    assert.equal(field.getValue(),'\\xrightarrow[b+4]{a}');
    bridge.command('navigate','up');
    assert.equal(bridge.snapshot().location,'上方标注');
    bridge.setSource('\\xrightarrow{a}',4);
    field.position = offsetOf(field,'a');
    const position=field.position;
    bridge.command('navigate','down');
    assert.equal(field.position,position);
    assert.equal(field.getValue(),'\\xrightarrow{a}');
  } finally { dom.window.close(); }
});

test('expanded symbol families parse and remain editable in rendered math', async () => {
  const {dom, field, bridge} = await editor();
  // Undo rebuilds array spacing and the thin space inside limsup/liminf.
  // Compare the expanded expression independently of those layout tokens.
  const content = () => field.getValue('latex-expanded').replace(/\s+|\\,/g,'');
  try {
    for (const source of [
      '\\omicron+\\varpi+\\varrho+\\varsigma+\\varkappa+\\digamma',
      '\\Alpha+\\Beta+\\Epsilon+\\Zeta+\\Eta+\\Iota+\\Kappa+\\Mu+\\Nu+\\Omicron+\\Rho+\\Tau+\\Chi',
      '\\mathbb{N}\\subseteq\\mathbb{Z}\\subseteq\\mathbb{Q}\\subseteq\\mathbb{R}\\subseteq\\mathbb{C}',
      '\\partial+\\nabla+f^{\\prime}+\\iiint+\\bigcup+\\bigcap+\\coprod',
      '\\limsup_{x\\to0}x+\\liminf_{x\\to0}x',
      'A\\supseteq B\\setminus C\\mid x\\sim y\\simeq z\\cong w\\ll a\\gg b',
      'x\\leftarrow y\\leftrightarrow z\\Leftarrow w',
      '\\left[0,1\\right)+\\left(0,1\\right]',
      '\\begin{vmatrix}1&2\\\\3&4\\end{vmatrix}+\\begin{Vmatrix}1&2\\\\3&4\\end{Vmatrix}',
      '\\widehat{x}+\\overset{a}{x}+\\underset{b}{x}+\\xrightarrow[b]{a}+\\xleftarrow[b]{a}',
      '\\operatorname{arccot}(x)+\\operatorname{arcsec}(x)+\\operatorname{arccsc}(x)',
      '\\operatorname{arsinh}(x)+\\operatorname{arcosh}(x)+\\operatorname{artanh}(x)',
      'x\\times2\\div3+1\\mp2\\colon3',
    ]) {
      bridge.setSource('',1);
      bridge.command('insert',source);
      assert.equal(field.errors.length,0,source);
      const rendered=content();
      field.position=field.lastOffset;
      bridge.command('navigate','right');
      bridge.command('insert','+1');
      assert.equal(content(),rendered+'+1',source);
      assert.equal(bridge.snapshot().latex,field.getValue('latex'),source);
      bridge.command('command','undo');
      assert.equal(content(),rendered,source);
    }
  } finally { dom.window.close(); }
});

test('compact identifier subscripts keep parameter boundaries in edited exports', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const base of ['a','\\alpha']) {
      for (const index of ['1','b']) {
        const source = base + '_{' + index + '}x';
        assert.equal(bridge.setSource(source,1).latex,source);
        field.position = field.lastOffset;
        bridge.command('insert','+1');
        assert.equal(bridge.snapshot().latex,source+'+1');
        bridge.setSource('',2);
        bridge.command('insert',base);
        bridge.command('insert','#@_{#?}');
        bridge.command('insert',index);
        bridge.command('navigate','out');
        bridge.command('insert','x');
        assert.equal(bridge.snapshot().latex,source);
        field.selection = {ranges:[[0,field.lastOffset]],direction:'forward'};
        assert.equal(bridge.selectedLatex(),source);
      }
    }
    for (const source of ['\\text{a_1}', '\\operatorname{a_1}']) {
      bridge.setSource(source,3);field.position=field.lastOffset;
      bridge.command('insert','+1');
      assert.equal(bridge.snapshot().latex,field.getValue('latex'));
    }
  } finally {dom.window.close();}
});

test('separate rendered letter atoms keep graph token boundaries in snapshots and copies', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const [atoms, exported, reimported=exported] of [
      [['A','x'], 'A x'],
      [['a','x'], 'a x'],
      [['A','2'], 'A 2'],
      [['a','2','3'], 'a 23'],
      [['2','A'], '2 A'],
      [['1','e','3'], '1 e 3'],
      [['e','E'], 'e E', 'e e'],
    ]) {
      bridge.setSource('',0);
      for (const atom of atoms) bridge.command('insert',atom);
      assert.equal(bridge.snapshot().latex,exported,atoms.join(','));
      field.selection = {ranges:[[0,field.lastOffset]],direction:'forward'};
      assert.equal(bridge.selectedLatex(),exported,atoms.join(','));
      // MathLive removes ordinary input spaces; reimporting an edited snapshot
      // must restore the same atom boundaries on the next edit.
      bridge.setSource('',1);
      bridge.setSource(exported,2);
      field.position=field.lastOffset;
      bridge.command('insert','+1');
      assert.equal(bridge.snapshot().latex,reimported+'+1',atoms.join(','));
    }
  } finally { dom.window.close(); }
});

test('legacy identifier namespaces survive rendered edits without splitting literals', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const name of ['foo','Ax','A2','a2ln2','constructor','foo_bar_baz','foo_pi_ln2','foo_','foo__bar','foo___','foo__bar_']) {
      const source=name+'*x';
      assert.equal(bridge.setSource(source,1).latex,source);
      assert.equal(field.errors.length,0,source);
      field.position=field.lastOffset;
      bridge.command('insert','+1');
      const exported='\\mathrm{'+name.replaceAll('_','\\_')+'}\\cdot x+1';
      assert.equal(bridge.snapshot().latex,exported,source);
      field.selection={ranges:[[0,field.lastOffset]],direction:'forward'};
      assert.equal(bridge.selectedLatex(),exported,source);
    }
    for (const source of [
      '\\text{Ax a2ln2 a\\_b}', '\\operatorname{a_1}',
      '\\mathrm{alpha}_{12}x', 'a_{ln2}x', '\\alpha_{1e3}x',
      'a\\_b', '\\sin(x)+\\alpha x+1.25',
      '\\begin{pmatrix}1&2\\\\3&4\\end{pmatrix}',
    ]) {
      bridge.setSource(source,2);
      assert.equal(field.errors.length,0,source);
      field.position=field.lastOffset;
      bridge.command('insert','+1');
      assert.equal(bridge.snapshot().latex,field.getValue('latex'),source);
    }
    bridge.setSource('sin(xa_{12})',3);
    field.position=field.lastOffset;
    bridge.command('insert','+1');
    assert.equal(bridge.snapshot().latex,'\\sin(x a_{12})+1');
    bridge.setSource('unknown(x)',4);
    field.position=field.lastOffset;
    bridge.command('insert','+1');
    assert.equal(bridge.snapshot().latex,'\\mathrm{unknown}(x)+1');
    const romanIndex='\\mathrm{foo}_{bar_baz}\\cdot x';
    assert.equal(bridge.setSource(romanIndex,5).latex,romanIndex);
    field.position=field.lastOffset;
    bridge.command('insert','+1');
    assert.equal(bridge.snapshot().latex,'\\mathrm{foo\\_bar\\_baz}\\cdot x+1');
  } finally { dom.window.close(); }
});

test('identifier subscripts survive import and rendered editing', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const name of ['pi','PI','ln2','ln10','log2e','log10e','sqrt2','sqrt1_2','asin','1e3']) {
      for (const base of ['a','\\alpha']) {
        const script = base + '_{' + name + '}';
        const source = 'sin(' + script + '*x)+pi';
        bridge.setSource(source,1);
        assert.equal(field.errors.length,0,source);
        assert.ok(field.getValue('latex').includes(script),source);
        assert.match(field.getValue('latex'),/\\sin.*\\pi/);
        field.position = field.lastOffset;
        bridge.command('navigate','right');
        bridge.command('insert','+1');
        assert.ok(bridge.snapshot().latex.includes(script),source);
      }
    }
    for (const [source, structure] of [
      ['a_12*x+pi', 'a_{12}'],
      ['alpha_12*x+pi', '\\mathrm{alpha}_{12}'],
      ['foo_12*x+pi', '\\mathrm{foo}_{12}'],
      ['pi_1*x+pi', '\\mathrm{pi}_{1}'],
    ]) {
      assert.equal(bridge.setSource(source,2).latex,source);
      field.position=field.lastOffset;
      bridge.command('insert','+1');
      assert.ok(bridge.snapshot().latex.includes(structure),source);
      assert.match(bridge.snapshot().latex,/\\pi/);
    }
  } finally { dom.window.close(); }
});

test('legacy functions and constants retain their structures after editing', async () => {
  const {dom, field, bridge} = await editor();
  try {
    for (const [source, pattern] of [
      ['floor(x+1)', /\\lfloor x\+1\\right\\rfloor/],
      ['ceil(x)', /\\lceil x\\right\\rceil/],
      ['fact(x+1)', /x\+1.*!/],
      ['round(x)', /\\operatorname\{round\}/],
      ['csch(x)', /\\operatorname\{csch\}/],
      ['sech(x)', /\\operatorname\{sech\}/],
      ['coth(x)', /\\coth/],
      ['nrt(3,x)', /\\sqrt\[3\]\{x\}/],
      ['pow(x+1,2)', /\^2|\^\{2\}/],
      ['log(2,x)', /\\log_2|\\log_\{2\}/],
      ['x%2', /\\bmod/],
      ['1e-3*x', /10\^\{-3\}/],
      ['ln2', /\\ln\(2\)/],
      ['ln10', /\\ln\(10\)/],
      ['log2e', /\\log_(?:2|\{2\})\(e\)/],
      ['log10e', /\\log_\{10\}\(e\)/],
      ['sqrt2', /\\sqrt\{2\}/],
      ['sqrt1_2', /\\frac\{1\}\{\\sqrt\{2\}\}/],
      ['SQRT1_2', /\\frac\{1\}\{\\sqrt\{2\}\}/],
      ['PI', /\\pi/],
      ['pi', /\\pi/],
      ['e', /^e/],
      ['E', /^e/],
      ['2ln2', /2\\ln\(2\)/],
      ['2sqrt1_2', /2\\frac\{1\}\{\\sqrt\{2\}\}/],
      ['a2ln2', /^\\mathrm\{a2ln2\}/],
      ['constructor*x', /^\\mathrm\{constructor\}\\cdot x/],
    ]) {
      assert.equal(bridge.setSource(source,1).latex,source);
      assert.equal(field.errors.length,0,source);
      assert.match(field.getValue(),pattern,source);
      field.position = field.lastOffset;
      bridge.command('insert','+1');
      assert.match(bridge.snapshot().latex,pattern,source);
    }
  } finally { dom.window.close(); }
});

test('programmatic focus does not reactivate a stale row', async () => {
  const messages = [];
  const {w, dom, field, bridge} = await editor({
    initialBridge: {callHandler: (_, message) => messages.push(message.type)},
  });
  try {
    bridge.setSource('xy', 1);
    field.position = 1;
    field.focus = () => field.dispatchEvent(new w.FocusEvent('focus'));
    bridge.activate();
    assert.equal(messages.includes('focus'), false);
    bridge.blur();
    assert.equal(field.position, 1);
    bridge.command('insert', '+');
    assert.equal(messages.includes('focus'), false);
    bridge.blur();
    field.focus();
    assert.equal(messages.includes('focus'), true);
  } finally { dom.window.close(); }
});

test('dismissal during deferred MathLive focus blurs the keyboard sink', async () => {
  const {w, dom, field, bridge} = await editor();
  try {
    bridge.setSource('xy', 1);
    let pending = true;
    field.hasFocus = () => pending;
    field.focus = () => {};
    let sinkReady = false;
    field.blur = () => { if (sinkReady) pending = false; };
    bridge.activate();
    bridge.blur();
    sinkReady = true;
    field.dispatchEvent(new w.FocusEvent('focus'));
    await Promise.resolve();
    assert.equal(pending, false);
  } finally { dom.window.close(); }
});

test('web connection delivers ready and edited snapshots without a WebView', async () => {
  const {dom, w, field, bridge} = await editor();
  try {
    const events = [];
    bridge.connectWeb(message => events.push(message));
    assert.equal(events[0].type, 'ready');
    bridge.setSource('x', 4);
    field.hasFocus = () => true;
    w.document.getSelection().removeAllRanges();
    field.dispatchEvent(new w.KeyboardEvent('keydown', {key:'7', cancelable:true}));
    assert.match(bridge.snapshot().latex, /7/);
    const result = bridge.command('insert', String.raw`\frac{1}{\sqrt{2}}`);
    field.dispatchEvent(new w.KeyboardEvent('keydown', {key:'Enter'}));
    const submitted = events.find(event => event.type === 'submit');
    assert.equal(submitted.revision, 4);
    assert.match(submitted.latex, /\\frac.*\\sqrt/);
    assert.equal(submitted.latex, result.latex);
  } finally { dom.window.close(); }
});

test('editor pause snapshots include cut state and reject stale unlocks', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('x', 2);
    field.select();
    const snapshot = bridge.pauseInput(3, true);
    assert.equal(snapshot.cutSelection.latex, 'x');
    assert.equal(snapshot.openPaused, true);
    assert.equal(bridge.resumeInput(2), true);
    assert.equal(field.inert, true);
    assert.equal(bridge.resumeInput(3), true);
    assert.equal(field.readonly, false);
    assert.equal(field.inert, false);
    assert.equal(bridge.pauseInput(3, true), false);
  } finally { dom.window.close(); }
});

test('host focus follows accepted clipboard edits and skips stale ones', async () => {
  const {dom, field, bridge} = await editor();
  try {
    const focus = [];
    bridge.connectWeb(() => {}, active => focus.push(active));
    bridge.setSource('x', 1);
    const paste = JSON.parse(bridge.capturePaste());
    const apply = () => bridge.pasteIfUnchanged(
      paste.revision, paste.sequence, paste.latex, paste.selection, '2');
    apply();
    apply();
    assert.deepEqual(focus, [true]);
    field.select();
    const cut = JSON.parse(bridge.cutSelection());
    bridge.deleteSelection(cut.selection, 'stale');
    bridge.deleteSelection(cut.selection, cut.latex);
    bridge.blur();
    assert.deepEqual(focus, [true, true, false]);
  } finally { dom.window.close(); }
});

test('a printable key mapped to Escape stays in math mode on WebKitGTK', async () => {
  const {dom, w, field, bridge} = await editor();
  try {
    w.webkit = {messageHandlers: {visualMath: {}}};
    bridge.connectWeb(() => {});
    bridge.setSource('x', 1);
    field.position = field.lastOffset;
    const sink = field.shadowRoot.querySelector('[part=keyboard-sink]');
    const key = new w.KeyboardEvent('keydown', {
      key: '2', code: 'Escape', composed: true, bubbles: true, cancelable: true,
    });
    assert.equal(sink.dispatchEvent(key), true);
    sink.dispatchEvent(new w.InputEvent('input', {data: '2', inputType: 'insertText'}));
    assert.equal(bridge.snapshot().latex.replaceAll(' ', ''), 'x2');
  } finally { dom.window.close(); }
});

test('WebKitGTK leaves Escape, shortcuts and composition with MathLive', async () => {
  const {dom, w, field} = await editor();
  try {
    w.webkit = {messageHandlers: {visualMath: {}}};
    const sink = field.shadowRoot.querySelector('[part=keyboard-sink]');
    let received = 0;
    sink.addEventListener('keydown', event => {
      received++;
      event.stopImmediatePropagation();
    }, true);
    for (const options of [{key:'Escape'}, {ctrlKey:true}, {metaKey:true},
                           {altKey:true}, {isComposing:true}]) {
      sink.dispatchEvent(new w.KeyboardEvent('keydown', {
        key:'2', code:'Escape', composed:true, bubbles:true, ...options,
      }));
    }
    assert.equal(received, 5);
  } finally { dom.window.close(); }
});

test('round delimiters from imports and templates remain independently editable', async () => {
  const {dom, field, bridge} = await editor();
  try {
    bridge.setSource('\\sin\\left(\\frac{x^2}{1+x}\\right)', 1);
    assert.equal(field.getValue('latex'), '\\sin(\\frac{x^2}{1+x})');
    field.position = field.lastOffset;
    bridge.command('command', 'deleteBackward');
    assert.equal(field.getValue('latex'), '\\sin(\\frac{x^2}{1+x}');
    bridge.command('insert', ')');
    assert.equal(bridge.snapshot().latex, '\\sin(\\frac{x^2}{1+x})');

    bridge.setSource('', 2);
    bridge.command('insert', '\\left(x+1\\right)');
    assert.equal(field.getValue('latex'), '(x+1)');
    field.position = 0;
    bridge.command('command', 'deleteForward');
    assert.equal(field.getValue('latex'), 'x+1)');
    bridge.command('insert', '(');
    assert.equal(bridge.snapshot().latex, '(x+1)');

    bridge.setSource('\\left[0,1\\right)+\\left|x\\right|', 3);
    assert.equal(field.getValue('latex'), '\\left[0,1\\right)+\\left|x\\right|');
    bridge.setSource('\\left(x+1\\right.', 31);
    assert.equal(field.getValue('latex'), '(x+1');
    bridge.setSource('\\left.x+1\\right)', 32);
    assert.equal(field.getValue('latex'), 'x+1)');
    bridge.setSource(')(x', 33);
    assert.equal(field.getValue('latex'), ')(x');

    bridge.setSource('', 4);
    bridge.setSource('\\left(x+1\\right)', 5);
    field.position = field.lastOffset;
    bridge.command('command', 'deleteBackward');
    const partial = bridge.snapshot().latex;
    assert.equal(partial, '(x+1');
    bridge.setSource('', 6);
    bridge.setSource(partial, 7);
    assert.equal(field.getValue('latex'), '(x+1');
    field.position = field.lastOffset;
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(bridge.snapshot().latex, '(x+1)');

    bridge.setSource('', 40);
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '()');
    assert.equal(field.position, 1);
    bridge.command('command', 'undo');
    assert.equal(field.getValue('latex'), '');
    bridge.command('command', 'redo');
    assert.equal(field.getValue('latex'), '()');
    assert.equal(field.position, 1);
    bridge.command('insert', 'x');
    assert.equal(field.getValue('latex'), '(x)');

    bridge.setSource('', 40);
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '()');
    assert.equal(field.position, 1);
    bridge.command('command', 'deleteBackward');
    assert.equal(field.getValue('latex'), ')');

    bridge.setSource('', 41);
    bridge.command('insert', '\\left(#0\\right)');
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '(())');
    assert.equal(field.position, 2);
    bridge.command('navigate', 'left');
    assert.equal(field.position, 1);
    bridge.command('navigate', 'right');
    assert.equal(field.position, 2);

    bridge.setSource('(x', 43);
    field.position = 0;
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '()(x');
    assert.equal(field.position, 1);
    bridge.setSource('(x', 44);
    field.position = field.lastOffset;
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '(x)');
    bridge.setSource('x)', 44);
    field.position = 0;
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '(x)');
    assert.equal(field.position, 1);
    bridge.setSource('((x', 45);
    field.position = field.lastOffset;
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '((x)');
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '((x))');

    bridge.setSource('', 46);
    bridge.command('insert', '\\left(#0\\right)');
    bridge.command('navigate', 'right');
    bridge.command('command', 'deleteBackward');
    assert.equal(field.getValue('latex'), '(');
    bridge.command('navigate', 'left');
    bridge.command('navigate', 'right');
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '()');
    bridge.setSource('', 47);
    bridge.command('insert', '\\left(#0\\right)');
    bridge.command('navigate', 'right');
    bridge.command('command', 'deleteBackward');
    bridge.command('command', 'deleteBackward');
    assert.equal(field.getValue('latex'), '');
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '()');

    bridge.setSource('x+1', 42);
    field.selection = {ranges:[[0,field.lastOffset]],direction:'forward'};
    bridge.command('insert', '\\left(#0\\right)');
    assert.equal(field.getValue('latex'), '(x+1)');

    for (const [source, fence] of [
      ['\\frac{#0}{#?}', '\\frac{)}'],
      ['\\sqrt{#0}', '\\sqrt{)}'],
      ['\\sin\\left(#0\\right)', '\\sin())'],
      ['x^{#?}', 'x^{)}'],
    ]) {
      bridge.setSource('', 50);
      bridge.command('insert', source);
      assert.equal(field.getValue(field.selection, 'latex'), '\\placeholder{}');
      bridge.command('insert', '\\left(#0\\right)');
      assert.equal(field.selectionIsCollapsed, true);
      assert.equal(field.getValue('latex').includes('\\placeholder{}'), source.startsWith('\\frac'), field.getValue('latex'));
      bridge.command('command', 'deleteBackward');
      assert.ok(field.getValue('latex').includes(fence), field.getValue('latex'));
    }
  } finally { dom.window.close(); }
});

test('delimiter replacement undo restores the one-sided edit without adding normal insert history', async () => {
  const {w, dom, field, bridge} = await editor();
  try {
    bridge.setSource('(x+1)', 0);
    field.position = field.lastOffset;
    bridge.command('command', 'deleteBackward');
    assert.equal(bridge.snapshot().latex, '(x+1');
    const origSnapshot = field._mathfield.snapshot.bind(field._mathfield);
    const reasons = []; field._mathfield.snapshot = reason => { reasons.push(reason); return origSnapshot(reason); };
    bridge.command('insert', ')');
    assert.equal(bridge.snapshot().latex, '(x+1)');
    assert.ok(reasons.includes('delimiter'), reasons.join(','));
    bridge.command('command', 'undo');
    assert.equal(bridge.snapshot().latex, '(x+1');
    bridge.command('command', 'redo');
    assert.equal(bridge.snapshot().latex, '(x+1)');

    bridge.setSource('(x+1)', 0);
    field.position = 0;
    bridge.command('command', 'deleteForward');
    assert.equal(bridge.snapshot().latex, 'x+1)');
    bridge.command('insert', '(');
    assert.equal(bridge.snapshot().latex, '(x+1)');
    bridge.command('command', 'undo');
    assert.equal(bridge.snapshot().latex, 'x+1)');
    bridge.command('command', 'redo');
    assert.equal(bridge.snapshot().latex, '(x+1)');

    bridge.setSource('x', 0);
    const originalSnapshot = field._mathfield.snapshot.bind(field._mathfield);
    const snapshotReasons = [];
    field._mathfield.snapshot = reason => {
      snapshotReasons.push(reason);
      return originalSnapshot(reason);
    };
    originalSnapshot('baseline');
    bridge.command('insert', '+1');
    assert.equal(bridge.snapshot().latex, 'x+1');
    assert.equal(snapshotReasons.includes('delimiter'), false);
    bridge.command('command', 'undo');
    assert.equal(bridge.snapshot().latex, 'x');
    bridge.command('command', 'redo');
    assert.equal(bridge.snapshot().latex, 'x+1');
  } finally { dom.window.close(); }
});

test('physical delimiter reinsertion checkpoints a deleted side exactly once', async () => {
  const {w, dom, field, bridge} = await editor();
  try {
    bridge.setSource('(x+1)', 0);
    field.position = field.lastOffset;
    bridge.command('command', 'deleteBackward');
    assert.equal(bridge.snapshot().latex, '(x+1');
    const originalSnapshot = field._mathfield.snapshot.bind(field._mathfield);
    const delimiterSnapshots = [];
    field._mathfield.snapshot = reason => {
      if (reason === 'delimiter') delimiterSnapshots.push(reason);
      return originalSnapshot(reason);
    };
    const sink = field.shadowRoot.querySelector('[part=keyboard-sink]');
    const keydown = new w.KeyboardEvent('keydown', {key:')', bubbles:true, composed:true});
    sink.dispatchEvent(keydown);
    assert.equal(keydown.defaultPrevented, false);
    assert.equal(delimiterSnapshots.length, 1);
    field.executeCommand(['typedText', ')']);
    assert.equal(bridge.snapshot().latex, '(x+1)');
    bridge.command('command', 'undo');
    assert.equal(bridge.snapshot().latex, '(x+1');
  } finally { dom.window.close(); }
});

test('typing while a new row loads precedes subsequent MathLive input', async () => {
  const {dom, field, bridge} = await editor();
  try {
    const focusRequests = [];
    bridge.connectWeb(() => {}, active => focusRequests.push(active));
    bridge.setSource('', 0);
    bridge.command('type', 'y=x+');
    assert.deepEqual(focusRequests, []);
    // MathLive may defer the sink focus until a later browser task.
    bridge.connectWeb(() => {});
    const sink = field.shadowRoot.querySelector('[part=keyboard-sink]');
    let focused = false;
    sink.focus = () => { focused = true; };
    field.focus = () => {};
    bridge.activate();
    assert.equal(focused, true);
    field.executeCommand(['typedText', '3']);
    assert.equal(bridge.snapshot().latex, 'y=x+3');
  } finally { dom.window.close(); }
});
