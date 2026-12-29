(() => {
  'use strict';
  const byId = id => document.getElementById(id);
  const screen = document.querySelector('main');
  const nav = document.querySelector('nav');
  const dialog = document.querySelector('dialog');
  const preview = dialog.querySelector('textarea');
  const status = document.querySelector('aside');
  const keys = document.querySelector('#keys');
  const fold = document.querySelector('#fold');
  const editor = document.querySelector('#editor');
  const choices = document.querySelector('#choices');
  const buttons = new Map(Array.from(keys.children, b => [b.textContent, b]));
  const defaults = [...buttons.keys()];
  let order = [...defaults], collapsed = false;
  let notice;
  function hint(message) {
    status.textContent = message;
    status.hidden = false;
    status.style.bottom = `${nav.offsetHeight + 8}px`;
    clearTimeout(notice);
    notice = setTimeout(() => { status.hidden = true; }, 1800);
  }

  const term = new Terminal({
    cursorBlink: true, cursorStyle: 'bar', cursorWidth: 2, fontSize: 14,
    fontFamily: "'JetBrains Mono', 'SFMono-Regular', Menlo, Consolas, monospace", lineHeight: 1.3,
    scrollback: 3000,
    theme: {
      background: '#0c121b', foreground: '#d8e3f0', cursor: '#7dd3fc', cursorAccent: '#0c121b',
      selectionBackground: '#254b69',
      black: '#1b2635', red: '#f07178', green: '#9ece6a', yellow: '#e0af68',
      blue: '#7aa2f7', magenta: '#bb9af7', cyan: '#7dcfff', white: '#c0caf5',
      brightBlack: '#4b5d73', brightRed: '#ff8a93', brightGreen: '#b9f27c', brightYellow: '#ffd084',
      brightBlue: '#93b8ff', brightMagenta: '#d3b4ff', brightCyan: '#a4e4ff', brightWhite: '#ffffff'
    },
    linkHandler: { activate() {} }
  });
  // Disable OSC links and remote clipboard commands, including split sequences.
  for (const id of [8, 52]) term.parser.registerOscHandler(id, () => true);
  const fit = new FitAddon.FitAddon();
  term.loadAddon(fit);
  term.open(screen);
  term.textarea.setAttribute('autocomplete', 'off');
  term.textarea.setAttribute('enterkeyhint', 'enter');
  let size = '', frame;
  function refit() {
    cancelAnimationFrame(frame);
    frame = requestAnimationFrame(() => {
      if (screen.clientWidth < 30 || screen.clientHeight < 16) return;
      fit.fit();
      const dims = `${term.cols}:${term.rows}`;
      if (size !== dims && window.sshBridge) {
        window.sshBridge.resize(term.cols, term.rows);
        size = dims;
      }
    });
  }
  let previousHeight = 0;
  function fitViewport() {
    const height = Math.floor(Math.min(window.visualViewport?.height || innerHeight, innerHeight));
    if (height > 0) {
      // Closing the IME can leave xterm's hidden input focused in ArkWeb.
      if (previousHeight && height > previousHeight + 80 && document.activeElement === term.textarea) term.blur();
      previousHeight = height;
      document.body.style.height = `${height}px`;
      document.documentElement.style.setProperty('--dialog-height', `${Math.max(80, height - 16)}px`);
    }
    refit();
  }
  new ResizeObserver(refit).observe(screen);
  window.addEventListener('resize', fitViewport);
  window.visualViewport?.addEventListener('resize', fitViewport);
  function placeKeys() {
    keys.append(...order.map(key => buttons.get(key)));
    keys.scrollLeft = 0;
    nav.classList.toggle('compact', collapsed);
    fold.textContent = collapsed ? '展开' : '收起';
    fold.setAttribute('aria-expanded', String(!collapsed));
    refit();
  }
  function save() {
    try {
      window.sshBridge.saveSettings(JSON.stringify({ fontSize: term.options.fontSize, collapsed, order }));
    } catch { hint('设置仅在本次会话生效'); }
  }
  window.addEventListener('load', () => {
    try {
      const pref = JSON.parse(window.sshBridge.settings() || '{}');
      if (Array.isArray(pref.order) && pref.order.length === defaults.length &&
          new Set(pref.order).size === defaults.length && pref.order.every(key => buttons.has(key))) {
        order = pref.order;
      }
      if (typeof pref.collapsed === 'boolean') collapsed = pref.collapsed;
      if (Number.isInteger(pref.fontSize) && pref.fontSize >= 9 && pref.fontSize <= 26) {
        term.options.fontSize = pref.fontSize;
      }
    } catch { /* Earlier clients and corrupt preferences use the offline defaults. */ }
    try { applyLook(JSON.parse(window.sshBridge.appearance())); } catch { /* Legacy bridge. */ }
    placeKeys();
    fitViewport();
  }, { once: true });
  function fontSize(value) {
    const size = Math.max(9, Math.min(26, Math.round(value)));
    if (term.options.fontSize !== size) {
      term.options.fontSize = size;
      refit();
    }
    hint(`字号 ${size}`);
  }
  // Bytes, not independently decoded strings: xterm keeps UTF-8 and ANSI state across writes.
  let last = -1;
  window.sshWrite = blocks => {
    for (const item of blocks) {
      const at = item.indexOf(':');
      const seq = Number(item.slice(0, at));
      if (at < 1 || !Number.isSafeInteger(seq) || seq <= last) continue;
      const raw = atob(item.slice(at + 1));
      const data = new Uint8Array(raw.length);
      for (let i = 0; i < raw.length; i++) data[i] = raw.charCodeAt(i);
      if (seq !== last + 1) {
        // Feed CAN + RIS through the same byte decoder, even when the first retained block is not #0.
        term.write(new TextEncoder().encode('\x18\x1bc\r\n[部分输出已截断]\r\n'));
      }
      term.write(data);
      last = seq;
    }
    return last;
  };

  const ctrl = document.querySelector('#ctrl'), alt = document.querySelector('#alt');
  const select = document.querySelector('#select');
  const pressed = button => button.getAttribute('aria-pressed') === 'true';
  function toggle(button, value = !pressed(button)) {
    button.setAttribute('aria-pressed', String(value));
  }
  function resetMods() { toggle(ctrl, false); toggle(alt, false); }
  term.onData(data => {
    // Preserve escape sequences (including device status replies) and IME batches.
    if (data.length === 1 && (pressed(ctrl) || pressed(alt))) {
      if (pressed(ctrl)) {
        const code = data.toUpperCase().charCodeAt(0);
        if (code >= 64 && code <= 95) data = String.fromCharCode(code & 31);
        else if (data === ' ') data = '\x00';
        else if (data === '?') data = '\x7f';
      }
      if (pressed(alt)) data = '\x1b' + data;
      resetMods();
    }
    window.sshBridge.input(data);
  });
  // Some software keyboards deliver deletion/Enter as beforeinput without a usable keydown.
  term.textarea.addEventListener('beforeinput', event => {
    if (event.isComposing || !event.cancelable) return;
    const key = { deleteContentBackward: '\x7f', insertLineBreak: '\r', insertParagraph: '\r' }[event.inputType];
    if (key) { event.preventDefault(); term.input(key); }
    if (event.inputType.startsWith('insertFromPaste')) {
      event.preventDefault();
      openPaste(event.data || '');
    }
  });
  function openPaste(text, snippet = false) {
    if (dialog.open) return;
    resetMods();
    byId('previewTitle').textContent = snippet ? '发送片段到当前会话？' : '粘贴到当前会话？';
    preview.value = text;
    dialog.showModal();
    preview.focus();
  }
  screen.addEventListener('paste', event => {
    event.stopImmediatePropagation();
    event.preventDefault();
    openPaste(event.clipboardData?.getData('text/plain') || '');
  }, true);
  document.addEventListener('drop', event => event.preventDefault(), true);
  document.querySelector('#cancel').onclick = () => dialog.close();
  dialog.onclose = () => { preview.value = ''; term.focus(); };
  document.querySelector('#send').onclick = () => {
    const text = preview.value;
    if (!text) return;
    if (text.length > 16384 || /[\x00-\x08\x0b-\x1f\x7f-\x9f]/.test(text)) {
      preview.setCustomValidity('不能发送控制字符或超过 16384 字符的内容');
      preview.reportValidity();
      preview.setCustomValidity('');
      return;
    }
    dialog.close();
    term.paste(text);
  };

  // Keep all selection coordinates in xterm buffer cells, not DOM characters.
  const overlay = document.querySelector('#selection'), bar = document.querySelector('#copybar');
  const from = document.querySelector('#from'), to = document.querySelector('#to');
  let anchor, range, hold, origin, tracking = false, skipClick = 0, edgeTimer, copyTimer;
  const bounds = () => screen.querySelector('.xterm-screen').getBoundingClientRect();
  const clamp = (n, max) => Math.max(0, Math.min(max, n));
  function index(point) {
    const rect = bounds();
    const col = clamp(Math.floor((point.clientX - rect.left) * term.cols / rect.width), term.cols - 1);
    const row = clamp(Math.floor((point.clientY - rect.top) * term.rows / rect.height), term.rows - 1);
    return (term.buffer.active.viewportY + row) * term.cols + col;
  }
  const cell = n => term.buffer.active.getLine(Math.floor(n / term.cols))?.getCell(n % term.cols);
  const leading = n => cell(n)?.getWidth() === 0 && n % term.cols ? n - 1 : n;
  const trailing = n => n + (cell(n)?.getWidth() === 2 ? 1 : 0);
  const loupe = document.querySelector('#loupe');
  function hideLoupe() {
    loupe.hidden = true;
    loupe.replaceChildren();
    bar.style.visibility = 'visible';
  }
  function magnify(point, n, leftEdge, fingerY = point.clientY) {
    if (!range) return;
    bar.style.visibility = 'hidden';
    const font = Math.max(19, Math.min(34, Math.round(term.options.fontSize * 1.65)));
    const pitch = Math.ceil(font * .64), height = font + 20;
    const width = Math.min(224, innerWidth - 12);
    const above = Math.min(point.clientY, fingerY) - height - 48;
    const below = Math.max(point.clientY, fingerY) + 48;
    const limit = screen.clientHeight - height - 4;
    let x = point.clientX - width / 2, y = above >= 4 ? above : below;
    if (above < 4 && below > limit) {
      // In a short landscape window, use the opposite side rather than cover the finger.
      x = point.clientX < innerWidth / 2 ? innerWidth - width - 6 : 6;
      y = fingerY > screen.clientHeight / 2 ? 4 : limit;
    }
    loupe.style.left = `${Math.max(6, Math.min(x, innerWidth - width - 6))}px`;
    loupe.style.top = `${Math.max(0, Math.min(y, limit))}px`;
    loupe.style.width = `${width}px`;
    loupe.style.height = `${height}px`;
    loupe.style.fontSize = `${font}px`;
    const at = leading(n), col = at % term.cols, base = at - col;
    const size = cell(at)?.getWidth() === 2 ? 2 : 1;
    const offset = (width - 2 - size * pitch) / 2;
    loupe.style.setProperty('--edge', `${offset + (leftEdge ? 0 : size * pitch) - 1}px`);
    const spans = [], radius = Math.ceil(width / (2 * pitch)) + 1;
    for (let i = Math.max(0, col - radius); i <= Math.min(term.cols - 1, col + radius); i++) {
      const pos = base + i, glyph = cell(pos);
      if (!glyph || !glyph.getWidth()) continue;
      const span = document.createElement('span');
      span.style.left = `${offset + (i - col) * pitch}px`;
      span.style.width = `${glyph.getWidth() * pitch}px`;
      span.className = pos === at ? 'target' : pos >= range[0] && pos <= range[1] ? 'marked' : '';
      span.textContent = glyph.isInvisible?.() ? ' ' : glyph.getChars() || ' ';
      spans.push(span);
    }
    loupe.replaceChildren(...spans);
    loupe.hidden = false;
  }
  function position() {
    if (!range) return;
    const r = bounds(), h = r.height / term.rows, w = r.width / term.cols;
    const y = n => r.top + (Math.floor(n / term.cols) - term.buffer.active.viewportY) * h;
    const top = y(range[0]), bottom = y(range[1]) + h;
    const x1 = r.left + range[0] % term.cols * w, x2 = r.left + (range[1] % term.cols + 1) * w;
    for (const [grip,x,v] of [[from,x1,top],[to,x2,bottom]]) {
      grip.hidden = v < r.top - 1 || v > r.bottom + 1;
      grip.style.left = `${Math.max(11, Math.min(innerWidth - 11, x))}px`;
      grip.style.top = `${v}px`;
    }
    bar.style.left = `${clamp((x1 + x2 - bar.offsetWidth) / 2, innerWidth - bar.offsetWidth)}px`;
    const above = top - bar.offsetHeight - 28;
    const below = bottom + 28;
    bar.style.top = `${above >= 0 ? above : below + bar.offsetHeight < screen.clientHeight ? below : Math.max(0, screen.clientHeight - bar.offsetHeight)}px`;
  }
  function selecting(value) {
    hideLoupe();
    clearTimeout(hold); clearInterval(edgeTimer);
    toggle(select, value);
    screen.classList.toggle('selecting', value);
    anchor = range = undefined;
    tracking = false;
    overlay.hidden = true;
    term.clearSelection();
  }
  function mark(a, b) {
    const first = leading(Math.min(a,b)), end = trailing(Math.max(a,b));
    range = [first,end];
    term.select(first % term.cols, Math.floor(first / term.cols), end - first + 1);
    overlay.hidden = false;
    position();
  }
  function word(n) {
    const at = leading(n), base = at - at % term.cols;
    let a = at, b = trailing(at);
    const solid = i => /\S/.test(cell(leading(i))?.getChars() || '');
    if (solid(at)) {
      while (a > base && solid(a-1)) --a;
      while (b < base + term.cols - 1 && solid(b+1)) ++b;
      // A URL often spans several screen rows. Continue only across soft wraps.
      while (a > 0 && at - a < 4096 && (a % term.cols || term.buffer.active.getLine(a / term.cols)?.isWrapped) && solid(a - 1)) --a;
      while (b - at < 4096 && ((b + 1) % term.cols || term.buffer.active.getLine((b + 1) / term.cols)?.isWrapped) && solid(b + 1)) ++b;
    }
    selecting(true); mark(a,b); anchor = a;
  }
  function extend(point, fingerY = point.clientY, startGrip = false) {
    if (anchor === undefined) return;
    const drag = () => {
      const end = index(point);
      mark(anchor, end);
      magnify(point, end, end < anchor || (end === anchor && startGrip), fingerY);
    };
    drag(); clearInterval(edgeTimer);
    const r = bounds(), step = point.clientY < r.top + 12 ? -1 : point.clientY > r.bottom - 12 ? 1 : 0;
    if (step) edgeTimer = setInterval(() => { term.scrollLines(step); drag(); }, 85);
  }
  function release() {
    hideLoupe();
    clearInterval(edgeTimer); anchor = undefined; tracking = false;
    skipClick = Date.now() + 450;
    bar.style.visibility = 'visible'; position();
  }
  for (const grip of [from,to]) {
    let delta = 0, dx = 0;
    grip.onpointerdown = e => {
      e.preventDefault(); grip.setPointerCapture(e.pointerId);
      anchor = grip === from ? range[1] : range[0];
      delta = e.clientY - parseFloat(grip.style.top) + (grip === from ? -1 : 1) * bounds().height / term.rows / 2;
      const n = grip === from ? range[0] : range[1];
      const rect = bounds();
      dx = e.clientX - rect.left - (n % term.cols + .5) * rect.width / term.cols;
      magnify({clientX:e.clientX, clientY:e.clientY-delta}, n, grip === from, e.clientY);
    };
    grip.onpointermove = e => {
      if (grip.hasPointerCapture(e.pointerId)) extend({clientX:e.clientX-dx,clientY:e.clientY-delta}, e.clientY, grip === from);
    };
    grip.onpointerup = grip.onpointercancel = grip.onlostpointercapture = release;
  }
  function copy() {
    const text = term.getSelection();
    if (!text) return hint('长按文字，或点「选取」拖动');
    if (text.length > 262144) return hint('内容过长，请分段复制');
    try {
      clearTimeout(copyTimer);
      copyTimer = setTimeout(() => hint('未收到复制结果，请重试'), 3000);
      window.sshBridge.copySelection(text);
    } catch { clearTimeout(copyTimer); hint('无法复制，请重试'); }
  }
  window.sshCopied = ok => {
    clearTimeout(copyTimer);
    if (ok) selecting(false);
    hint(ok ? '已复制' : '复制失败，请重试');
  };
  bar.onpointerdown = e => e.preventDefault();
  document.querySelector('#copyText').onclick = copy;
  byId('openUrl').onclick = () => {
    const text = term.getSelection().trim();
    try {
      if (text.length <= 2048 && /^https?:\/\/[^/]/i.test(text) &&
          !/[\s\\\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/.test(text)) {
        const url = new URL(text);
        if (url.hostname && !url.username && !url.password && url.href.length <= 2048) {
          window.sshBridge.openUrl(url.href);
          return;
        }
      }
    } catch { /* Never navigate in the WebView. */ }
    hint('请选择完整的 HTTP(S) 链接');
  };
  document.querySelector('#unselect').onclick = () => selecting(false);
  document.querySelector('#wholeLine').onclick = () => {
    if (!range) return;
    let a = Math.floor(range[0]/term.cols), b = Math.floor(range[1]/term.cols);
    while (a && term.buffer.active.getLine(a)?.isWrapped) a--;
    while (term.buffer.active.getLine(b+1)?.isWrapped) b++;
    mark(a*term.cols,(b+1)*term.cols-1);
  };
  document.querySelector('#everything').onclick = () => {
    term.selectAll();
    range = [0,term.buffer.active.length*term.cols-1]; position();
  };
  term.onResize(() => { if (range) selecting(false); });
  term.onScroll(position);
  screen.addEventListener('contextmenu', e => e.preventDefault(), true);
  // Cancel native WebView long-press editing on the terminal only, never on the paste editor.
  let lastY = 0, leftover = 0, pinching = false, startGap = 0, startSize = 14, dragging = false;
  const gap = p => Math.hypot(p[0].clientX-p[1].clientX,p[0].clientY-p[1].clientY);
  let tapId = null, downAt = 0;
  const nearStart = p => p && p.identifier === tapId &&
    Math.hypot(p.clientX-origin.clientX,p.clientY-origin.clientY) < 7;
  function touch(event) {
    const points = Array.from(event.touches).filter(p => screen.contains(p.target));
    const start = event.type === 'touchstart', moving = event.type === 'touchmove';
    event.stopImmediatePropagation();
    if (event.cancelable) event.preventDefault();
    if (!points.length || event.type === 'touchcancel') {
      clearTimeout(hold);
      if (pinching) save();
      const tap = event.type === 'touchend' && tapId !== null && !dragging && !tracking &&
        !pinching && !pressed(select) && event.timeStamp - downAt < 380 && nearStart(event.changedTouches[0]);
      tapId = null;
      if (tap) term.focus();
      dragging = pinching = false; leftover = 0; release(); return;
    }
    if (points.length >= 2) {
      tapId = null;
      clearTimeout(hold);
      if (!pinching || start) {
        selecting(false); startGap = Math.max(1,gap(points)); startSize = term.options.fontSize; pinching = true;
      } else if (moving) fontSize(startSize * gap(points) / startGap);
      return;
    }
    if (pinching) return;
    const p = points[0];
    if (start) {
      tapId = p.identifier; downAt = event.timeStamp;
      origin = {clientX:p.clientX,clientY:p.clientY}; lastY = p.clientY; leftover = 0;
      if (pressed(select) && !range) {
        tracking = true; anchor = index(p); mark(anchor,anchor); magnify(p,anchor,false);
      } else {
        clearTimeout(hold);
        if (range) { selecting(false); tracking = true; }
        hold = setTimeout(() => {
          const n = index(origin);
          word(n); tracking = true; magnify(origin,n,false);
        }, 380);
      }
    } else if (moving) {
      if (!dragging && nearStart(p)) return;
      clearTimeout(hold); dragging = true;
      if (anchor !== undefined) {
        bar.style.visibility = 'hidden'; extend(p); return;
      }
      const line = bounds().height / term.rows || 18;
      leftover += lastY - p.clientY; lastY = p.clientY;
      const lines = Math.trunc(leftover / line);
      if (lines) { term.scrollLines(lines); leftover -= lines * line; }
    }
  }
  for (const type of ['touchstart','touchmove','touchend','touchcancel']) {
    screen.addEventListener(type, touch, {capture:true,passive:false});
  }
  // Block compatibility mouse events before xterm's own mousedown can focus the textarea.
  for (const type of ['mousedown', 'click']) {
    screen.addEventListener(type, event => {
      if (tapId !== null || pinching || Date.now() <= skipClick || event.sourceCapabilities?.firesTouchEvents ||
          event.pointerType === 'touch') {
        event.preventDefault(); event.stopImmediatePropagation();
      } else if (type === 'click' && !pressed(select)) term.focus();
    }, true);
  }
  for (const type of ['pointerdown','pointermove','pointerup','pointercancel']) {
    screen.addEventListener(type, event => {
      if (event.pointerType === 'touch') {
        if (type === 'pointerdown') event.preventDefault();
        return;
      }
      if (!pressed(select) || !event.isPrimary) return;
      event.preventDefault(); event.stopImmediatePropagation();
      if (type === 'pointerdown') { screen.setPointerCapture(event.pointerId); anchor = index(event); }
      if (anchor === undefined) return;
      mark(anchor,index(event));
      if (type === 'pointerup' || type === 'pointercancel') release();
    }, true);
  }
  let draft = [], chosen = 0;
  function drawEditor() {
    const cells = draft.map((key, index) => {
      const cell = document.createElement('button');
      cell.textContent = key;
      toggle(cell, chosen === index);
      cell.onclick = () => { chosen = index; drawEditor(); };
      return cell;
    });
    choices.replaceChildren(...cells);
    cells[chosen].scrollIntoView({ block: 'nearest' });
    document.querySelector('#first').disabled = document.querySelector('#earlier').disabled = chosen === 0;
    document.querySelector('#later').disabled = chosen === draft.length - 1;
  }
  function move(to) {
    if (to < 0 || to >= draft.length) return;
    draft.splice(to, 0, draft.splice(chosen, 1)[0]);
    chosen = to;
    drawEditor();
  }
  document.querySelector('#first').onclick = () => move(0);
  document.querySelector('#earlier').onclick = () => move(chosen - 1);
  document.querySelector('#later').onclick = () => move(chosen + 1);
  document.querySelector('#reset').onclick = () => { draft = [...defaults]; chosen = 0; drawEditor(); };
  document.querySelector('#discard').onclick = () => editor.close();
  document.querySelector('#apply').onclick = () => {
    order = draft;
    placeKeys();
    save();
    editor.close();
  };

  // Keep the auxiliary keypad outside #keys: the native order is exactly 24 entries.
  const tools = byId('tools');
  for (const button of document.querySelectorAll('[data-close]')) {
    button.onclick = () => button.closest('dialog').close();
  }
  function action(label, fn) {
    const button = document.createElement('button');
    button.textContent = label;
    button.onclick = fn;
    return button;
  }
  const extraKeys = new Map([['Ins', '\x1b[2~'], ['退格', '\x7f'], ['空格', ' '], ['⇧Tab', '\x1b[Z']]);
  ['OP','OQ','OR','OS','[15~','[17~','[18~','[19~','[20~','[21~','[23~','[24~'].forEach((code, i) => {
    extraKeys.set(`F${i + 1}`, '\x1b' + code);
  });
  for (const symbol of "`!@#%^&*()=+[]{}\\:;\"'<>,.?/") extraKeys.set(symbol, symbol);
  for (const [key, code] of extraKeys) {
    byId('extras').append(action(key, () => { tools.close(); term.input(code); term.focus(); }));
  }

  const original = term.options.theme;
  // Background, text, cursor, selection and the eight ANSI colors.
  function palette(colors) {
    const [background, foreground, cursor, selectionBackground, ...ansi] = colors.split(' ').map(s => '#' + s);
    const theme = { background, foreground, cursor, cursorAccent: background, selectionBackground };
    ['black','red','green','yellow','blue','magenta','cyan','white'].forEach((name, i) => {
      theme[name] = ansi[i];
      theme['bright' + name[0].toUpperCase() + name.slice(1)] = ansi[i + 8] || ansi[i];
    });
    return theme;
  }
  const themes = new Map([
    ['midnight', ['午夜蓝', original]],
    ['solarizedDark', ['Solarized 深', palette('002b36 93a1a1 2aa198 174958 073642 dc322f 859900 b58900 268bd2 d33682 2aa198 eee8d5 586e75 cb4b16 93a1a1 839496 6c71c4 d33682 2aa198 fdf6e3')]],
    ['solarizedLight', ['Solarized 浅', palette('fdf6e3 586e75 268bd2 d5e4da 073642 dc322f 859900 b58900 268bd2 d33682 2aa198 657b83 586e75 cb4b16 657b83 839496 6c71c4 d33682 2aa198 002b36')]],
    ['monokai', ['Monokai', palette('272822 f8f8f2 f92672 49483e 151515 f92672 a6e22e e6db74 66d9ef ae81ff a1efe4 f8f8f2 888980')]],
    ['dracula', ['Dracula', palette('282a36 f8f8f2 bd93f9 44475a 21222c ff5555 50fa7b f1fa8c bd93f9 ff79c6 8be9fd f8f8f2 7982a9')]],
    ['paper', ['白纸', palette('ffffff 223044 1363ca c6dfff 101820 bb2134 18723b 956109 155ab6 8c3b93 08747e 536174 657789')]],
    ['green', ['荧光绿', palette('001309 70fa92 aaffb8 145233 123421 ff8369 8bff94 d6ff87 70daba b0e890 65ffd4 c9ffde 548865')]]
  ]);
  const baseline = { theme: 'midnight', cursorStyle: 'bar', cursorBlink: true, lineHeight: 1.3 };
  let look = baseline, chosenTheme;
  function applyLook(value) {
    if (!value || !themes.has(value.theme) || !['bar','block','underline'].includes(value.cursorStyle) ||
        typeof value.cursorBlink !== 'boolean' || ![1,1.15,1.3,1.5].includes(value.lineHeight)) return;
    look = value;
    const theme = themes.get(look.theme)[1];
    term.options.theme = theme;
    screen.style.backgroundColor = theme.background;
    term.options.cursorStyle = look.cursorStyle;
    term.options.cursorBlink = look.cursorBlink;
    term.options.lineHeight = look.lineHeight;
    refit();
  }
  function chooseTheme(id) {
    chosenTheme = id;
    for (const button of byId('themes').children) toggle(button, button.dataset.theme === id);
  }
  for (const [id, [label, theme]] of themes) {
    const button = action(label, () => chooseTheme(id));
    button.dataset.theme = id;
    button.style.backgroundColor = theme.background;
    button.style.color = theme.foreground;
    byId('themes').append(button);
  }
  function showLook(value) {
    chooseTheme(value.theme);
    byId('cursorStyle').value = value.cursorStyle;
    byId('cursorBlink').checked = value.cursorBlink;
    byId('lineHeight').value = String(value.lineHeight);
  }
  byId('style').onclick = () => { tools.close(); showLook(look); byId('appearance').showModal(); };
  byId('defaultLook').onclick = () => showLook(baseline);
  byId('saveLook').onclick = () => {
    byId('appearance').close();
    applyLook({ theme: chosenTheme, cursorStyle: byId('cursorStyle').value,
      cursorBlink: byId('cursorBlink').checked, lineHeight: Number(byId('lineHeight').value) });
    try {
      if (window.sshBridge.saveAppearance(JSON.stringify(look)) === false) hint('外观仅本次生效');
    } catch { hint('外观仅本次生效'); }
  };

  // Join soft-wrapped rows. Index by buffer cells, not JS string length (CJK and combining marks).
  function* logicalLines(indexCells = true) {
    const buffer = term.buffer.active, glyph = buffer.getNullCell();
    let text = '', cells = [];
    for (let y = 0; y < buffer.length; y++) {
      const line = buffer.getLine(y), wraps = buffer.getLine(y + 1)?.isWrapped;
      for (let x = 0; x < term.cols; x++) {
        line.getCell(x, glyph);
        if (!glyph.getWidth()) continue;
        let chars = glyph.isInvisible() ? ' ' : glyph.getChars();
        if (!chars && wraps && x === term.cols - 1 && buffer.getLine(y + 1).getCell(0)?.getWidth() === 2) continue;
        chars ||= ' ';
        text += chars;
        if (indexCells) for (let i = 0; i < chars.length; i++) cells.push(y * term.cols + x);
      }
      if (!wraps) {
        yield { text: text.trimEnd(), cells };
        text = ''; cells = [];
      }
    }
  }
  byId('export').onclick = () => {
    tools.close();
    let text = '';
    for (const line of logicalLines(false)) {
      text += line.text + '\n';
      if (text.length > 512 * 1024) return hint('历史超过 512 Ki 字符，请分段复制');
    }
    if (!text.trim()) return hint('当前没有可导出的内容');
    try { window.sshBridge.exportText(text.trimEnd() + '\n'); } catch { hint('无法导出'); }
  };
  const search = byId('search'), query = byId('query');
  let match, timer;
  function find(backward) {
    clearTimeout(timer);
    if (range) selecting(false);
    const needle = query.value;
    let first, lastHit, hit, count = 0;
    if (needle) {
      for (const {text, cells} of logicalLines()) {
        for (let i = text.indexOf(needle); i >= 0; i = text.indexOf(needle, i + needle.length)) {
          const start = cells[i], end = cells[i + needle.length - 1];
          lastHit = { start, end, number: ++count };
          first ||= lastHit;
          if (backward ? start < match?.start : !hit && start > match?.start) hit = lastHit;
        }
      }
    }
    match = hit || (backward ? lastHit : first);
    term.clearSelection();
    byId('result').textContent = !needle ? '' : match ? `${match.number}/${count}` : '无结果';
    if (!match) return;
    const row = Math.floor(match.start / term.cols);
    term.scrollToLine(Math.max(0, row - Math.floor(term.rows / 2)));
    term.select(match.start % term.cols, row, trailing(match.end) - match.start + 1);
  }
  byId('find').onclick = () => { tools.close(); search.hidden = false; query.focus(); };
  query.oninput = () => {
    match = undefined;
    clearTimeout(timer);
    timer = setTimeout(() => find(false), 180);
  };
  query.onkeydown = event => {
    if (event.isComposing) return;
    if (event.key === 'Enter') { event.preventDefault(); find(event.shiftKey); }
    if (event.key === 'Escape') { event.preventDefault(); closeSearch(); }
  };
  function closeSearch() {
    if (search.hidden) return;
    clearTimeout(timer);
    match = undefined;
    query.value = byId('result').textContent = '';
    search.hidden = true;
    if (!range) term.clearSelection();
  }
  byId('previous').onclick = () => find(true);
  byId('next').onclick = () => find(false);
  byId('done').onclick = closeSearch;
  for (const button of search.querySelectorAll('button')) button.onpointerdown = e => e.preventDefault();

  const library = byId('library'), snippet = byId('snippet'), title = byId('name'), command = byId('command');
  let entries = [], editing;
  function validEntry(entry) {
    return typeof entry?.name === 'string' && entry.name.trim() && entry.name.length <= 32 &&
      typeof entry.text === 'string' && entry.text.trim() && entry.text.length <= 2048 &&
      !/[\x00-\x08\x0b-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/.test(entry.name + entry.text);
  }
  function drawEntries() {
    byId('create').disabled = entries.length >= 32;
    byId('entries').replaceChildren(...entries.map((entry, i) => {
      const row = document.createElement('div');
      const name = document.createElement('span');
      name.textContent = entry.name;
      row.append(name, action('编辑', () => editEntry(i)), action('预览', () => {
        library.close(); openPaste(entry.text, true);
      }));
      return row;
    }));
  }
  byId('snips').onclick = () => {
    tools.close();
    try {
      const data = JSON.parse(window.sshBridge.snippets());
      if (!Array.isArray(data) || data.length > 32 || !data.every(validEntry)) return hint('片段格式有误');
      entries = data;
      drawEntries(); library.showModal();
    } catch { hint('无法读取片段'); }
  };
  function editEntry(index) {
    editing = index;
    title.value = entries[index]?.name || '';
    command.value = entries[index]?.text || '';
    byId('remove').hidden = !entries[index];
    byId('remove').textContent = '删除';
    snippet.showModal();
  }
  byId('create').onclick = () => editEntry(entries.length);
  snippet.onclose = () => { title.value = command.value = ''; };
  function updateEntries(remove) {
    const data = entries.slice(), entry = { name: title.value.trim(), text: command.value };
    let error = '请检查名称与内容，不能留空或含控制字符';
    if (remove || validEntry(entry)) {
      if (remove) data.splice(editing, 1);
      else data[editing] = entry;
      try {
        if (data.length <= 32 && window.sshBridge.saveSnippets(JSON.stringify(data)) !== false) {
          entries = data; drawEntries(); snippet.close(); return;
        }
      } catch { /* Show a local failure without clearing the draft. */ }
      error = '保存失败，请重试';
    }
    command.setCustomValidity(error);
    command.reportValidity();
    command.setCustomValidity('');
  }
  byId('saveSnippet').onclick = () => updateEntries(false);
  byId('remove').onclick = event => {
    if (event.target.textContent === '删除') event.target.textContent = '确认删除';
    else updateEntries(true);
  };
  nav.addEventListener('pointerdown', event => event.preventDefault());
  nav.addEventListener('click', event => {
    const button = event.target;
    if (button.tagName !== 'BUTTON') return;
    if (button.textContent === '复制') return copy();
    closeSearch();
    if (button.id === 'more') {
      resetMods(); selecting(false); tools.showModal(); return;
    }
    const key = button.textContent;
    if (button === fold) {
      collapsed = !collapsed;
      placeKeys();
      save();
      return;
    }
    if (button.id === 'arrange') {
      resetMods();
      selecting(false);
      draft = [...order];
      chosen = 0;
      editor.showModal();
      drawEditor();
      return;
    }
    if (button === ctrl || button === alt) { toggle(button); term.focus(); return; }
    if (button === select) {
      selecting(!pressed(select));
      if (pressed(select)) hint('拖动选取，再点复制');
      return;
    }
    if (key === '粘贴') return openPaste('');
    if (key === '回到底部') return term.scrollToBottom();
    if (key === 'A−' || key === 'A+') {
      fontSize(term.options.fontSize + (key === 'A+' ? 1 : -1));
      save();
      return;
    }
    const cursor = { '↑': 'A', '↓': 'B', '→': 'C', '←': 'D', Home: 'H', End: 'F' }[key];
    const mod = 1 + (pressed(ctrl) ? 4 : 0) + (pressed(alt) ? 2 : 0);
    let data = { Esc: '\x1b', Tab: '\t', Enter: '\r' }[key];
    if (cursor) {
      const prefix = mod !== 1 ? `[1;${mod}` : term.modes.applicationCursorKeysMode ? 'O' : '[';
      data = '\x1b' + prefix + cursor;
    } else if (!data) {
      const code = { PgUp: 5, PgDn: 6, Del: 3 }[key];
      if (code) data = `\x1b[${code}${mod !== 1 ? ';' + mod : ''}~`;
      else if ([...key].length === 1 && key !== ' ') data = key;
      else return;
    } else if (pressed(alt)) data = '\x1b' + data;
    resetMods();
    term.input(data);
    term.focus();
  });
})();
