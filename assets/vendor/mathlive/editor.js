/* Stroom bridge. Drafts stay verbatim until the first mathematical edit. */
(() => {
  const field = document.getElementById('formula');
  const navigation = window.stroomNavigation(field);
  MathLive.MathfieldElement.fontsDirectory = new URL('./fonts', document.baseURI).href;
  MathLive.MathfieldElement.soundsDirectory = null;
  MathLive.MathfieldElement.keypressVibration = false;
  MathLive.MathfieldElement.keypressSound = null;
  MathLive.MathfieldElement.plonkSound = null;
  field.mathVirtualKeyboardPolicy = 'manual';
  // Keyboard templates insert both delimiters explicitly. Let backspace
  // remove either delimiter independently instead of treating them as a pair.
  field.smartFence = false;
  field.defaultMode = 'math';
  let revision = -1, sequence = 0, original = '', canonical = '', selection = '', edited = false, importing = false;
  let openPaused = false, resumeOpenInput, openInputResumed;
  let composingRevision = null, deferredPauseToken = null;
  let sourceReadOnly = false;
  let openBlurPending = false;
  let latestPauseToken = -1, pauseRetired = false;
  const pendingInputs = new Map();
  let inputVersion = 0;
  let formattingDeadline = 0;
  let pendingDelimiterHistory = null;
  // Literal names and roman identifier namespaces are not ordinary math runs.
  function mapMath(source, transform, literal = text => text,
    groups = /\\(?:text[a-zA-Z]*|operatorname|mathrm|begin|end)\*?\s*\{/g) {
    let result = '', from = 0, match;
    while ((match = groups.exec(source))) {
      let end = groups.lastIndex, depth = 1;
      while (end < source.length && depth) {
        if (source[end] === '\\') { end += 2; continue; }
        if (source[end] === '{') depth++;
        else if (source[end] === '}') depth--;
        end++;
      }
      if (depth) break;
      result += transform(source.slice(from,match.index)) + literal(source.slice(match.index,end));
      from = end; groups.lastIndex = end;
    }
    return result + transform(source.slice(from));
  }
  function explicitSubscripts(latex) {
    return mapMath(latex, source => source.replace(/_\{\w+\}|\\[a-zA-Z]+|\\.|_[0-9]/g,
      token => /^_[0-9]$/.test(token) ? '_{' + token[1] + '}' : token));
  }
  function independentRoundDelimiters(latex) {
    const token = /\\(left|right)\s*(\\[a-zA-Z]+|[()[\].|])/g;
    const delimiters = [];
    let match;
    while ((match = token.exec(latex))) {
      delimiters.push({side:match[1], value:match[2], start:match.index, end:token.lastIndex});
    }
    const stack = [];
    const replacements = new Map();
    for (const item of delimiters) {
      if (item.side === 'left') {
        stack.push(item);
      } else if (stack.length) {
        const left = stack.pop();
        if (left.value === '(' && item.value === ')') {
          replacements.set(left.start, {item:left, value:'('});
          replacements.set(item.start, {item, value:')'});
        } else if (left.value === '(' && item.value === '.') {
          replacements.set(left.start, {item:left, value:'('});
          replacements.set(item.start, {item, value:''});
        } else if (left.value === '.' && item.value === ')') {
          replacements.set(left.start, {item:left, value:''});
          replacements.set(item.start, {item, value:')'});
        }
      }
    }
    let result = latex;
    for (const {item, value} of [...replacements.values()].sort((a,b) => b.item.start-a.item.start)) {
      result = result.slice(0,item.start) + value + result.slice(item.end);
    }
    return result;
  }
  function editedLatex(latex) {
    // MathLive compacts consecutive letter atoms (A then x becomes Ax).
    // Spaces keep those mathematical atoms distinct for the graph tokenizer.
    // A digit run is still one number; scripts and literal namespaces keep
    // their identifiers. Imported legacy names live in protected roman groups.
    return mapMath(explicitSubscripts(latex), source => source.replace(
      /_\{\w+\}|\\[a-zA-Z]+|\\.|[a-zA-Z0-9]+/g,
      token => /^[a-zA-Z0-9]/.test(token) ? token.match(/[a-zA-Z]|\d+/g).join(' ') : token));
  }
  function plainToLatex(source) {
    // An underscore inside a roman subscript is literal identifier content,
    // but MathLive would rebuild it as another mathematical script.
    source = mapMath(source, text => text.replace(
      /\\mathrm\{([a-zA-Z](?:\w|\\_)*)\}_\{(\w*_\w*)\}/g,
      (_, base, index) => '\\mathrm{' + (base.replaceAll('\\_', '_') + '_' + index).replaceAll('_','\\_') + '}'),
      text => text, /\\(?:text[a-zA-Z]*|operatorname|begin|end)\*?\s*\{/g);
    // Import evaluator constants with the same structures as the keyboard.
    const constants = {
      pi:'\\pi ', e:'e', ln2:'\\ln\\left(2\\right)', ln10:'\\ln\\left(10\\right)',
      log2e:'\\log_{2}\\left(e\\right)', log10e:'\\log_{10}\\left(e\\right)',
      sqrt2:'\\sqrt{2}', sqrt1_2:'\\frac{1}{\\sqrt{2}}'
    };
    const asConstant = token => {
      const name = token.toLowerCase();
      return (token === name || token === token.toUpperCase()) && Object.prototype.hasOwnProperty.call(constants,name)
        ? constants[name] : null;
    };
    // Simple braced subscripts name parameters in the graph evaluator. Keep
    // their identifiers literal while converting expression tokens/calls.
    let marker = '\uE000';
    while (source.includes(marker)) marker += '\uE000';
    const literals = [];
    const protect = value => {
      literals.push(value);
      return '{' + marker + (literals.length-1) + '\uE001}';
    };
    const restore = text => text.replace(new RegExp('\\{' + marker + '(\\d+)\uE001\\}', 'g'),
      (_, i) => literals[Number(i)]);
    source = mapMath(source, text => text, protect);
    source = source.replace(/_\{\w+\}|\\mathrm\{[a-zA-Z]\w*\}/g, protect);
    source = source.replace(/\\[a-zA-Z]+|[a-zA-Z]\w*/g, token => {
      if (asConstant(token) !== null) return token;
      const script = /^([a-zA-Z][a-zA-Z0-9]*)_(\w+)$/.exec(token);
      if (!script) return token;
      if (script[2].includes('_')) return protect('\\mathrm{' + token.replaceAll('_','\\_') + '}');
      const base = script[1].length === 1 ? script[1] : '\\mathrm{' + script[1] + '}';
      return base + '_{' + script[2] + '}';
    });
    source = source.replace(/_\{\w+\}|\\mathrm\{[a-zA-Z]\w*\}/g, protect);
    source = source.replace(/\\[a-zA-Z]+|(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?|[a-zA-Z]\w*/g,
      token => asConstant(token) ?? token);
    source = source.replace(/(?<!\\)\b(asin|acos|atan)\b/g, name => 'arc' + name.slice(1));
    source = source.replace(/(?<![\w.])((?:\d+(?:\.\d*)?|\.\d+))[eE]([+-]?\d+)\b/g,
      (_, number, exponent) => number + '\\cdot10^{' + exponent + '}');
    source = source.replace(/(?<!\\)%/g, '\\bmod ');
    const calls = /(?<!\\)\b(sqrt|abs|floor|ceil|round|fact|pow|nrt|sin|cos|tan|arcsin|arccos|arctan|cot|sec|csc|sinh|cosh|tanh|coth|sech|csch|ln|log|exp)\s*\(/g;
    // Multi-character legacy identifiers need namespace preservation.
    if (!/[\\{}]/.test(source) && !/[a-zA-Z]\w+/.test(source) && !calls.test(source)) {
      let depth = 0, unbalanced = false;
      for (let i=0; i<source.length; i++) {
        if (source[i-1] === '\\') continue;
        if (source[i] === '(') depth++;
        else if (source[i] === ')') {
          if (depth === 0) unbalanced = true;
          else depth--;
        }
      }
      return !unbalanced && depth === 0 ? MathLive.convertAsciiMathToLatex(source) : source;
    }
    calls.lastIndex = 0;
    // Convert balanced legacy calls even when they are mixed with TeX. The
    // ASCII converter does not preserve floor/fact/nrt and other graph calls.
    let result = '', from = 0, match;
    while ((match = calls.exec(source))) {
      const begin = calls.lastIndex;
      let depth = 1, end = begin;
      while (end < source.length && depth) {
        if (source[end] === '(') depth++;
        if (source[end] === ')') depth--;
        end++;
      }
      if (depth) break;
      const rawBody = source.slice(begin,end-1);
      const args = splitArguments(rawBody).map(argument => plainToLatex(restore(argument)));
      const body = args.join(',');
      const name = match[1];
      const latex = name === 'pow' && args.length === 2 ? '{' + args[0] + '}^{' + args[1] + '}'
        : name === 'nrt' && args.length === 2 ? '\\sqrt[' + args[0] + ']{' + args[1] + '}'
        : name === 'log' && args.length === 2 ? '\\log_{' + args[0] + '}\\left(' + args[1] + '\\right)'
        : name === 'sqrt' ? '\\sqrt{' + body + '}'
        : name === 'abs' ? '\\left|' + body + '\\right|'
        : name === 'floor' ? '\\left\\lfloor ' + body + '\\right\\rfloor'
        : name === 'ceil' ? '\\left\\lceil ' + body + '\\right\\rceil'
        : name === 'fact' ? '\\left(' + body + '\\right)!'
        : ['round','sech','csch','pow','nrt'].includes(name) ? '\\operatorname{' + name + '}\\left(' + body + '\\right)'
        : '\\' + name + '\\left(' + body + '\\right)';
      result += source.slice(from,match.index) + latex;
      from = end; calls.lastIndex = end;
    }
    result = (result + source.slice(from)).replace(/(?<!\\)\*/g,'\\cdot ');
    // Preserve legacy multi-letter/digit identifiers without applying a global
    // split in Dart. Constants and calls were converted before this namespace
    // pass so coefficients such as 2ln2 still import as multiplication.
    result = mapMath(result, text => text.replace(
      /_\{\w+\}|\\[a-zA-Z]+|\\.|(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?|[a-zA-Z](?:[a-zA-Z0-9]|_(?!\{))*/g,
      (token, offset) => {
        if (!/^[a-zA-Z]\w+$/.test(token)) return token;
        const following = text.slice(offset + token.length);
        const script = new RegExp('^\\{' + marker + '(\\d+)\uE001\\}').exec(following);
        if (following.startsWith('_{') || (script && literals[Number(script[1])].startsWith('_{'))) return token;
        return '\\mathrm{' + token.replaceAll('_','\\_') + '}';
      }));
    return restore(result);
  }
  function splitArguments(source) {
    const result = []; let depth = 0, start = 0;
    for (let i = 0; i < source.length; i++) {
      if ('({['.includes(source[i]) && source[i-1] !== '\\') depth++;
      if (')}]'.includes(source[i]) && source[i-1] !== '\\') depth--;
      if (source[i] === ',' && depth === 0) { result.push(source.slice(start,i)); start = i+1; }
    }
    result.push(source.slice(start));
    return result;
  }
  function observeChanges() {
    const current = field.getValue('latex');
    if (!importing && current !== canonical) {
      const removed = singleDeletedRoundDelimiter(canonical, current);
      pendingDelimiterHistory = removed ? {value:removed, latex:current, position:field.position, revision} : null;
      canonical = current;
      edited = true;
      sequence++;
    }
    const caret = JSON.stringify(field.selection);
    if (!importing && caret !== selection) {
      selection = caret;
      sequence++;
    }
  }
  function singleDeletedRoundDelimiter(before, after) {
    if (before.length !== after.length + 1) return null;
    let index = 0;
    while (index < after.length && before[index] === after[index]) index++;
    const removed = before[index];
    return (removed === '(' || removed === ')') && before.slice(index + 1) === after.slice(index)
      ? removed : null;
  }
  function missingRoundDelimiterAtCaret() {
    const model = field._mathfield?.model;
    if (!model) return null;
    const current = model.at(field.position);
    const previous = field.position > 0 ? model.at(field.position - 1) : null;
    const anchor = current || previous;
    if (!anchor) return {missing:null, open:false, close:false};
    const parent = anchor.parent, branch = anchor.parentBranch;
    const siblings = anchor.siblings;
    if (!Array.isArray(siblings)) return {missing:null, open:false, close:false};
    const anchorIndex = siblings.indexOf(anchor);
    if (anchorIndex < 0) return {missing:null, open:false, close:false};
    const caret = anchorIndex + 1;
    const opens = [], closes = [];
    for (let i=0; i<siblings.length; i++) {
      const atom = siblings[i];
      if (atom.parent !== parent || atom.parentBranch !== branch) continue;
      if (atom.command === '(') opens.push(i);
      else if (atom.command === ')') {
        if (opens.length) opens.pop();
        else closes.push(i);
      }
    }
    const missingClose = opens.some(index => index < caret);
    const missingOpen = closes.some(index => index >= caret);
    return {missing:missingClose === missingOpen ? null : missingClose ? ')' : '(',
      open:opens.length > 0, close:closes.length > 0};
  }
  function savePendingDelimiterHistory(value) {
    const pending = pendingDelimiterHistory;
    pendingDelimiterHistory = null;
    if (
      pending && pending.revision === revision && pending.latex === field.getValue('latex') &&
      field.selectionIsCollapsed && value === pending.value &&
      typeof field._mathfield?.snapshot === 'function'
    ) {
      field._mathfield.snapshot('delimiter');
      return true;
    }
    return false;
  }
  function snapshot() {
    // MathLive's input event is deferred. Read the model synchronously so a
    // Plot/toggle immediately after an insertion still sees that insertion.
    observeChanges();
    return {revision, sequence, latex: edited ? editedLatex(field.getValue('latex')) : original,
      edited, sourceReadOnly, openPaused, inputVersion, pendingInput: pendingInputs.has(revision),
      openPauseToken: openPaused && !pauseRetired ? latestPauseToken : null,
      formattingDelay: formattingDeadline
        ? Math.max(1, Math.ceil(formattingDeadline - performance.now()))
        : 0,
      location:navigation.location(),
      errors: field.errors.map(e => e.code), canUndo: field.canUndo(), canRedo: field.canRedo()};
  }
  function captureCutSelection() {
    return {
      latex: editedLatex(field.getValue(field.selection, 'latex')),
      selection: JSON.stringify(field.selection),
    };
  }
  let mounted = false, readySent = false;
  const pendingMessages = [];
  let webBridge;
  function flushBridge() {
    const bridge = webBridge ?? window.flutter_inappwebview;
    if (!mounted || typeof bridge?.callHandler !== 'function') return;
    if (!readySent) {
      readySent = true;
      bridge.callHandler('StroomMathEditor', {type:'ready', ...snapshot()});
    }
    while (pendingMessages.length) {
      bridge.callHandler('StroomMathEditor', pendingMessages.shift());
    }
  }
  function send(type) {
    pendingMessages.push({type, ...snapshot()});
    flushBridge();
  }
  window.addEventListener('flutterInAppWebViewPlatformReady', flushBridge);
  function updateInputAvailability() {
    field.inert = openPaused || revision < 0;
    // MathLive reads both attributes and options for physical keyboard input.
    // Its lowercase setter clears the stale read-only attribute on resume.
    field.readonly = field.inert || sourceReadOnly;
  }
  function notifyOpenInputChanged() {
    resumeOpenInput?.();
    resumeOpenInput = null;
    openInputResumed = openPaused
      ? new Promise(resolve => { resumeOpenInput = resolve; })
      : null;
  }
  function beginNativeInput() {
    const sourceRevision = revision;
    inputVersion++;
    pendingInputs.set(sourceRevision, (pendingInputs.get(sourceRevision) || 0) + 1);
    return sourceRevision;
  }
  function endNativeInput(sourceRevision) {
    inputVersion++;
    const remaining = pendingInputs.get(sourceRevision) - 1;
    if (remaining) pendingInputs.set(sourceRevision, remaining);
    else {
      pendingInputs.delete(sourceRevision);
      if (sourceRevision === revision) send('native-input-settled');
    }
  }
  // MathLive can rewrite numeric keystrokes after its shortcut timeout.
  // Schedule the settle marker after the library has registered its timer.
  function trackScientificFormatting(mathfield) {
    let timer = mathfield.scientificNotationTimer;
    let settled;
    let formattingRevision = null;
    Object.defineProperty(mathfield, 'scientificNotationTimer', {
      configurable: true,
      enumerable: true,
      get: () => timer,
      set: value => {
        timer = value;
        clearTimeout(settled);
        const previousRevision = formattingRevision;
        formattingRevision = value ? beginNativeInput() : null;
        const timeout = mathfield.options.inlineShortcutTimeout || 1000;
        formattingDeadline = value ? performance.now() + timeout : 0;
        if (value) settled = setTimeout(() => {
          formattingDeadline = 0;
          const sourceRevision = formattingRevision;
          formattingRevision = null;
          endNativeInput(sourceRevision);
        }, timeout);
        if (previousRevision !== null) endNativeInput(previousRevision);
      }
    });
    if (timer) mathfield.scientificNotationTimer = timer;
  }
  // MathLive waits for its menu selection animation before dispatching the
  // item. Track that interval too, before the eventual command or paste.
  function trackMenuEdits(menu) {
    for (const item of menu.children) {
      if (item.submenu) {
        if (item.menuItem.id !== 'copy') trackMenuEdits(item.submenu);
        continue;
      }
      if (typeof item.menuItem.onMenuSelect !== 'function' ||
        item.menuItem.id === 'select-all') continue;

      const pending = [];
      const select = item.select.bind(item);
      const dispatch = item.dispatchSelect.bind(item);
      item.select = () => {
        if (openPaused || revision < 0) return;
        pending.push(beginNativeInput());
        select();
      };
      item.dispatchSelect = async () => {
        const sourceRevision = pending.shift();
        if (sourceRevision === undefined) {
          dispatch();
          return;
        }
        try {
          const asyncPaste = item.menuItem.id === 'paste' &&
            typeof clipboard?.readText === 'function' &&
            !document.queryCommandSupported?.('paste');
          if (openPaused && sourceRevision === revision && asyncPaste) {
            // Start the read on schedule. The clipboard wrapper holds the
            // value, and the field stays inert with beforeinput guarded.
            field.readonly = sourceReadOnly;
            try { dispatch(); }
            finally { field.readonly = true; }
            return;
          }
          while (openPaused && sourceRevision === revision) await openInputResumed;
          if (sourceRevision === revision) dispatch();
        } finally {
          endNativeInput(sourceRevision);
        }
      };
    }
  }
  // Let MathLive keep its normal paste and undo behavior. Only delay delivery
  // of its asynchronous fallback clipboard reads while Open owns native input.
  const clipboard = navigator.clipboard;
  if (typeof clipboard?.readText === 'function') {
    const readText = clipboard.readText.bind(clipboard);
    clipboard.readText = async () => {
      const sourceRevision = beginNativeInput();
      try {
        const value = await readText();
        if (!value) return '';
        while (openPaused && sourceRevision === revision) await openInputResumed;
        return sourceRevision === revision ? value : '';
      } finally {
        // MathLive consumes the resolved promise in its next microtask.
        queueMicrotask(() => queueMicrotask(() => endNativeInput(sourceRevision)));
      }
    };
  }
  function blurForOpen() {
    if (composingRevision === revision) return;
    if (field.hasFocus()) openBlurPending = true;
    blurFromHost();
  }
  function setOpenPaused(paused) {
    if (paused && composingRevision === revision) {
      deferredPauseToken = latestPauseToken;
      return false;
    }
    deferredPauseToken = null;
    const changed = openPaused !== paused;
    openPaused = paused;
    updateInputAvailability();
    if (changed) notifyOpenInputChanged();
    if (changed && paused) blurForOpen();
    return !openPaused;
  }
  function trackComposition(mathfield) {
    const start = mathfield.onCompositionStart.bind(mathfield);
    const update = mathfield.onCompositionUpdate.bind(mathfield);
    const end = mathfield.onCompositionEnd.bind(mathfield);
    mathfield.onCompositionStart = value => {
      if (field.readOnly) return;
      if (composingRevision !== revision) {
        if (composingRevision !== null) endNativeInput(composingRevision);
        composingRevision = beginNativeInput();
      }
      start(value);
    };
    mathfield.onCompositionUpdate = value => {
      if (composingRevision === revision) update(value);
    };
    mathfield.onCompositionEnd = value => {
      const sourceRevision = composingRevision;
      if (sourceRevision === null) return;
      composingRevision = null;
      try {
        end(sourceRevision === revision ? value : '');
      } finally {
        if (deferredPauseToken === latestPauseToken && !pauseRetired) {
          setOpenPaused(true);
        }
        endNativeInput(sourceRevision);
      }
    };
  }
  window.stroomMath = {
    connectWeb(receive, setHostFocus) {
      webBridge = {setHostFocus, callHandler: (_, message) => receive(message)};
      flushBridge();
    },
    pauseInput(token, capture) {
      if (!this.acceptOpenPause(token, true)) return false;
      const paused = setOpenPaused(true);
      return capture ? this.withCutSelection(snapshot()) : paused;
    },
    resumeInput(token) {
      return this.acceptOpenPause(token, false) ? setOpenPaused(false) : true;
    },
    setSource(source, version, onlyIfNewer = false) {
      if (onlyIfNewer && revision >= version) return snapshot();
      pendingDelimiterHistory = null;
      importing = true;
      const unchanged = source === snapshot().latex;
      const revisionChanged = revision !== version;
      revision = version; original = source;
      if (openPaused && revisionChanged) notifyOpenInputChanged();
      if (!unchanged) {
        edited = false;
        field.setValue(independentRoundDelimiters(plainToLatex(source)), {silenceNotifications:true});
        canonical = field.getValue('latex');
        if (version === 0) field.resetUndo();
      }
      importing = false;
      sourceReadOnly = field.errors.length > 0;
      updateInputAvailability();
      return snapshot();
    },
    snapshot,
    withCutSelection(state) {
      return {...state, cutSelection: captureCutSelection()};
    },
    selectedLatex() { return editedLatex(field.getValue(field.selection, 'latex')); },
    cutSelection() {
      return JSON.stringify(captureCutSelection());
    },
    deleteSelection(selection, latex) {
      if (
        field.readOnly ||
        selection !== JSON.stringify(field.selection) ||
        latex !== editedLatex(field.getValue(field.selection, 'latex'))
      ) {
        return snapshot();
      }
      focusFromHost();
      field.executeCommand('deleteBackward');
      return snapshot();
    },
    capturePaste() {
      observeChanges();
      return JSON.stringify({
        revision,
        sequence,
        latex: field.getValue('latex'),
        selection: JSON.stringify(field.selection),
      });
    },
    pasteIfUnchanged(expectedRevision, expectedSequence, latex, selection, value) {
      observeChanges();
      if (
        field.readOnly ||
        expectedRevision !== revision ||
        expectedSequence !== sequence ||
        latex !== field.getValue('latex') ||
        selection !== JSON.stringify(field.selection)
      ) {
        return snapshot();
      }
      pendingDelimiterHistory = null;
      focusFromHost();
      field.insert(independentRoundDelimiters(value), {format:'latex', selectionMode:'placeholder'});
      return snapshot();
    },
    acceptOpenPause(token, paused) {
      if (token < latestPauseToken || (paused && token === latestPauseToken && pauseRetired)) {
        return false;
      }
      latestPauseToken = token;
      pauseRetired = !paused;
      return true;
    },
    hasOpenPause(token) {
      return openPaused && latestPauseToken === token && !pauseRetired;
    },
    setOpenPaused,
    activate() {
      if (!field.inert) {
        focusFromHost();
        // MathLive can defer DOM focus past the next physical keystroke.
        // Finish the browser handoff before Flutter stops accepting keys.
        if (webBridge && !webBridge.setHostFocus) {
          field.shadowRoot?.querySelector('[part=keyboard-sink]')?.focus({preventScroll:true});
        }
      }
      return snapshot();
    },
    blur(forOpen = false) {
      if (forOpen) blurForOpen();
      else blurFromHost();
      return snapshot();
    },
    theme(ink, accent) {
      document.documentElement.style.setProperty('--ink', ink);
      document.documentElement.style.setProperty('--accent', accent);
    },
    command(kind, value) {
      if (field.readOnly) return snapshot();
      if (kind !== 'insert') pendingDelimiterHistory = null;
      if (kind !== 'type') focusFromHost();
      if (kind === 'insert') {
        const insertion = independentRoundDelimiters(value);
        const emptyPlaceholder = !field.selectionIsCollapsed &&
          field.getValue(field.selection, 'latex') === '\\placeholder{}';
        const delimiterInsert = insertion === '(#0)' || insertion === '(' || insertion === ')';
        const context = delimiterInsert && field.selectionIsCollapsed
          ? missingRoundDelimiterAtCaret() : null;
        const pending = pendingDelimiterHistory;
        const pendingSide = pending && pending.revision === revision && pending.latex === field.getValue('latex') &&
          pending.position === field.position && field.selectionIsCollapsed &&
          ((pending.value === ')' && context?.open) || (pending.value === '(' && context?.close))
          ? pending.value : null;
        const missingSide = pendingSide || context?.missing || null;
        if (missingSide) {
          if (!savePendingDelimiterHistory(missingSide)) field._mathfield?.snapshot?.('delimiter');
        } else if (delimiterInsert) savePendingDelimiterHistory(insertion);
        if (insertion === '(#0)' && (field.selectionIsCollapsed || emptyPlaceholder)) {
          const position = field.position;
          const inserted = missingSide || '()';
          field.insert(inserted, {format:'latex', selectionMode:'after'});
          field.position = missingSide
            ? Math.min(position + 1, field.lastOffset)
            : emptyPlaceholder
              ? Math.max(0, field.position - 1)
              : Math.min(position + 1, field.lastOffset);
          field._mathfield?.stopCoalescingUndo?.();
        } else {
          field.insert(insertion, {format:'latex', selectionMode:'placeholder'});
        }
      } else if (kind === 'type') field.executeCommand(['typedText', value]);
      else if (kind === 'navigate') navigation.move(value);
      else if (kind === 'next' || kind === 'previous') navigation.slot(kind);
      else field.executeCommand(value);
      return snapshot();
    }
  };
  field.addEventListener('keydown', event => {
    if (
      (event.key === '(' || event.key === ')') && !event.ctrlKey && !event.metaKey && !event.altKey &&
      !event.isComposing && !field.readOnly && !field.inert
    ) savePendingDelimiterHistory(event.key);
  }, true);
  field.addEventListener('beforeinput', event => {
    if (field.inert && !importing) event.preventDefault();
  });
  field.addEventListener('input', () => {
    if (importing) return;
    observeChanges();
    send('input');
  });
  // MathLive defers focusing its keyboard sink. Keep the host's intent
  // until the DOM event arrives, even if a different row has taken over.
  let pendingFocusAction = null;
  function focusFromHost() {
    // GTK keyboard focus is separate from DOM focus. Request it only after
    // the command has passed the editor's revision and selection checks.
    webBridge?.setHostFocus?.(true);
    if (!field.hasFocus() || pendingFocusAction === 'blur') {
      pendingFocusAction = 'focus';
    }
    field.focus();
  }
  function blurFromHost() {
    webBridge?.setHostFocus?.(false);
    field.blur();
    // Chromium can keep routing keys to the old iframe body after field.blur().
    if (webBridge && document.hasFocus()) window.frameElement?.blur();
    pendingFocusAction = field.hasFocus() ? 'blur' : null;
  }
  field.addEventListener('focus', () => {
    if (pendingFocusAction === 'blur') {
      queueMicrotask(() => {
        if (pendingFocusAction === 'blur') blurFromHost();
      });
      return;
    }
    openBlurPending = false;
    if (!pendingFocusAction) send('focus');
    pendingFocusAction = null;
  });
  field.addEventListener('blur', () => {
    pendingFocusAction = null;
    const type = openBlurPending ? 'open-blur' : 'blur';
    openBlurPending = false;
    send(type);
  });
  field.addEventListener('pointerdown', event => {
    if (event.button === 0) {
      pendingFocusAction = null;
      send('tap');
    }
  });
  field.addEventListener('selection-change', () => send('selection'));
  field.addEventListener('move-out', event => event.preventDefault());
  const trackedMathfields = new WeakSet();
  function installNativeTracking() {
    const mathfield = field._mathfield;
    if (!mathfield || trackedMathfields.has(mathfield)) return;
    trackedMathfields.add(mathfield);

    // MathLive's hidden textarea must never summon the system IME here.
    const keyboardSink = field.shadowRoot?.querySelector('[part=keyboard-sink]');
    if (keyboardSink) keyboardSink.setAttribute('inputmode','none');
    trackComposition(mathfield);
    trackMenuEdits(mathfield.menu);
    trackScientificFormatting(mathfield);
    mounted = true;
    flushBridge();
  }
  field.addEventListener('mount', installNativeTracking);
  installNativeTracking();
  updateInputAvailability();
  // Wayland virtual keyboards can assign a printable character to the
  // physical Escape key. Let WebKit insert it without MathLive opening
  // LaTeX mode on keydown. Do not cancel the browser's native input.
  field.addEventListener('keydown', event => {
    if (window.webkit?.messageHandlers?.visualMath &&
        event.code === 'Escape' && event.key?.length === 1 &&
        !event.isComposing && !event.ctrlKey && !event.metaKey && !event.altKey) {
      event.stopPropagation();
    }
  }, true);
  field.addEventListener('keydown', event => {
    if (event.key === 'Enter') { event.preventDefault(); send('submit'); }
    // Chromium can focus the iframe's contenteditable sink without creating
    // a DOM selection. In that case printable keys produce no input event.
    if (webBridge && !field.readOnly && field.hasFocus() &&
        !event.defaultPrevented && !event.isComposing && !event.ctrlKey &&
        !event.metaKey && !event.altKey && event.key?.length === 1 &&
        document.getSelection()?.rangeCount === 0) {
      event.preventDefault();
      field.executeCommand(['typedText', event.key]);
    }
  });
})();
