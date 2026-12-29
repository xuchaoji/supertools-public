(() => {
  'use strict';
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
  function fitViewport() {
    const height = Math.floor(Math.min(window.visualViewport?.height || innerHeight, innerHeight));
    if (height > 0) {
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
  function openPaste(text) {
    if (dialog.open) return;
    resetMods();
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
  function touch(event) {
    const points = Array.from(event.touches).filter(p => screen.contains(p.target));
    const start = event.type === 'touchstart', moving = event.type === 'touchmove';
    event.stopImmediatePropagation();
    if (event.cancelable) event.preventDefault();
    if (!points.length || event.type === 'touchcancel') {
      clearTimeout(hold);
      if (pinching) save();
      if (!dragging && !tracking && !pinching && !pressed(select) && event.type === 'touchend') term.focus();
      dragging = pinching = false; leftover = 0; release(); return;
    }
    if (points.length >= 2) {
      clearTimeout(hold);
      if (!pinching || start) {
        selecting(false); startGap = Math.max(1,gap(points)); startSize = term.options.fontSize; pinching = true;
      } else if (moving) fontSize(startSize * gap(points) / startGap);
      return;
    }
    if (pinching) return;
    const p = points[0];
    if (start) {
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
      if (!dragging && Math.hypot(p.clientX-origin.clientX,p.clientY-origin.clientY)<7) return;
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
  screen.addEventListener('click', () => { if (!pressed(select) && Date.now() > skipClick) term.focus(); });
  for (const type of ['pointerdown','pointermove','pointerup','pointercancel']) {
    screen.addEventListener(type, event => {
      if (event.pointerType === 'touch' || !pressed(select) || !event.isPrimary) return;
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
  nav.addEventListener('pointerdown', event => event.preventDefault());
  nav.addEventListener('click', event => {
    const button = event.target;
    if (button.tagName !== 'BUTTON') return;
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
    if (key === '复制') return copy();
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
