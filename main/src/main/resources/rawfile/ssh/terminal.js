(() => {
  'use strict';
  const screen = document.querySelector('main');
  const nav = document.querySelector('nav');
  const dialog = document.querySelector('dialog');
  const preview = dialog.querySelector('textarea');
  const status = document.querySelector('aside');
  let notice;
  function hint(message) {
    status.textContent = message;
    status.hidden = false;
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
  new ResizeObserver(refit).observe(screen);
  window.addEventListener('load', refit);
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
      if (last >= 0 && seq !== last + 1) {
        term.write('\x18\x1b[0m\r\n[部分输出已截断]\r\n');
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
  nav.addEventListener('pointerdown', event => event.preventDefault());
  nav.addEventListener('click', event => {
    const button = event.target;
    if (button.tagName !== 'BUTTON') return;
    const key = button.textContent;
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
      term.options.fontSize = Math.max(9, Math.min(26, term.options.fontSize + (key === 'A+' ? 1 : -1)));
      refit();
      return hint(`字号 ${term.options.fontSize}`);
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
