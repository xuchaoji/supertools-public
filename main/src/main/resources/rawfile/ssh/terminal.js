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

  // Mobile selection is explicit so normal vertical swipes still scroll the terminal.
  let anchor;
  function selecting(value) {
    toggle(select, value);
    screen.classList.toggle('selecting', value);
    anchor = undefined;
  }
  // Own touch scrolling, not wheel emulation: the gesture must never type into the remote shell.
  let lastY = 0, leftover = 0, pinching = false, startGap = 0, startSize = 14, dragging = false;
  function gap(points) {
    return Math.hypot(points[0].clientX - points[1].clientX, points[0].clientY - points[1].clientY);
  }
  function touch(event) {
    // Different xterm rows/glyphs have different targets. targetTouches alone loses the second finger.
    const points = event.touches ? Array.from(event.touches).filter(p => screen.contains(p.target)) : event.targetTouches;
    const start = event.type === 'touchstart';
    const moving = event.type === 'touchmove';
    if (pressed(select)) {
      event.stopImmediatePropagation();
      if (event.cancelable) event.preventDefault();
      return;
    }
    // Prevent xterm's own touch handler from applying a second scroll or focus after a drag.
    event.stopImmediatePropagation();
    if (points.length >= 2 || pinching || dragging || moving) {
      if (event.cancelable) event.preventDefault();
    }
    if (event.type === 'touchcancel' || points.length === 0) {
      if (pinching) save();
      dragging = pinching = false;
      leftover = 0;
      return;
    }
    if (points.length >= 2) {
      if (!pinching || start) {
        startGap = Math.max(1, gap(points));
        startSize = term.options.fontSize;
        pinching = true;
      } else if (moving) {
        fontSize(startSize * gap(points) / startGap);
      }
      return;
    }
    if (pinching) return; // Wait for both fingers to lift before another pan.
    if (start) {
      lastY = points[0].clientY;
      leftover = 0;
    } else if (moving) {
      dragging = true;
      const y = points[0].clientY;
      const line = screen.querySelector('.xterm-screen').getBoundingClientRect().height / term.rows || 18;
      leftover += lastY - y;
      lastY = y;
      const lines = Math.trunc(leftover / line);
      if (lines) {
        term.scrollLines(lines);
        leftover -= lines * line;
      }
    }
  }
  for (const type of ['touchstart', 'touchmove', 'touchend', 'touchcancel']) {
    screen.addEventListener(type, touch, { capture: true, passive: false });
  }
  screen.addEventListener('click', () => { if (!pressed(select)) term.focus(); });
  function index(event) {
    const rect = screen.querySelector('.xterm-screen').getBoundingClientRect();
    const col = Math.max(0, Math.min(term.cols - 1, Math.floor((event.clientX - rect.left) * term.cols / rect.width)));
    const row = Math.max(0, Math.min(term.rows - 1, Math.floor((event.clientY - rect.top) * term.rows / rect.height)));
    return (term.buffer.active.viewportY + row) * term.cols + col;
  }
  for (const type of ['pointerdown', 'pointermove', 'pointerup', 'pointercancel']) {
    screen.addEventListener(type, event => {
      if (!pressed(select) || !event.isPrimary) return;
      event.preventDefault();
      event.stopImmediatePropagation();
      if (type === 'pointerdown') {
        screen.setPointerCapture(event.pointerId);
        anchor = index(event);
      }
      if (anchor === undefined) return;
      const end = index(event), start = Math.min(anchor, end);
      term.select(start % term.cols, Math.floor(start / term.cols), Math.abs(anchor - end) + 1);
      if (type === 'pointerup' || type === 'pointercancel') selecting(false);
    }, true);
  }
  function copy() {
    const text = term.getSelection();
    if (!text) return hint('先点「选取」并拖动选择文字');
    const field = document.createElement('textarea');
    field.value = text;
    field.style.cssText = 'position:fixed;top:0;opacity:0';
    document.body.appendChild(field);
    field.select();
    try { hint(document.execCommand('copy') ? '已复制' : '系统未允许复制'); }
    catch { hint('系统未允许复制'); }
    finally { field.remove(); }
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
