import { Terminal } from '@xterm/xterm';
import { FitAddon } from '@xterm/addon-fit';
import { createKernel, webCpuBlocker } from 'unkernel/web';

const el = id => document.getElementById(id);
const params = new URLSearchParams(location.hash.slice(1));
const zh = (params.get('lang') ?? navigator.language).startsWith('zh');
const tr = (en, cn) => zh ? cn : en;
document.documentElement.lang = zh ? 'zh' : 'en';
const cores = el('cores'), memory = el('memory'), power = el('power'), status = el('status');
el('memory-label').textContent = tr('Memory', '内存');
function setOption(select, initial) {
  if ([...select.options].some(o => o.value === initial)) select.value = initial;
}
setOption(cores, params.get('cpus'));
setOption(memory, params.get('memoryMiB'));

const term = new Terminal({ fontFamily: 'ui-monospace, Consolas, monospace', fontSize: 14,
  cursorBlink: true, scrollback: 3000, theme: { background: '#101419', foreground: '#e2edf0' } });
const fit = new FitAddon();
term.loadAddon(fit);
term.open(el('terminal'));
fit.fit();
// The Windows composition view delivers Flutter keys rather than DOM key
// events. Let xterm encode control keys and application cursor sequences.
if (window.LazerConsoleFocus) {
  const input = term.textarea;
  const notifyFocus = () => window.LazerConsoleFocus.postMessage(
    document.activeElement === input ? 'terminal' : 'controls');
  input.addEventListener('focus', notifyFocus);
  input.addEventListener('blur', () => window.LazerConsoleFocus.postMessage('controls'));
  window.lazerConsoleKey = event => {
    if (document.activeElement !== input) return;
    if (typeof event.paste === 'string') term.paste(event.paste);
    else if (event.text) term.input(event.text, true);
    else input.dispatchEvent(new KeyboardEvent('keydown', { ...event, bubbles: true, cancelable: true }));
  };
}
let vm, controller, compressed;
const keyBar = document.querySelector('.keys');
keyBar.setAttribute('aria-label', tr('Terminal keys', '终端特殊键'));
const ctrl = keyBar.querySelector('[data-key="ctrl"]'), alt = keyBar.querySelector('[data-key="alt"]');
const selected = button => button.getAttribute('aria-pressed') === 'true';
function clearModifiers() {
  ctrl.setAttribute('aria-pressed', 'false');
  alt.setAttribute('aria-pressed', 'false');
}

// Mobile IMEs can deliver committed text without any DOM keyboard event.
term.onData(data => {
  if (!vm) return;
  if (selected(ctrl) || selected(alt)) {
    const char = data.toUpperCase().charCodeAt(0);
    if (selected(ctrl) && data.length === 1) {
      if (char >= 64 && char <= 95) data = String.fromCharCode(char & 31);
      else if (data === ' ' || data === '2') data = '\x00';
      else if (data === '?' || data === '8') data = '\x7f';
      else if (data === '/') data = '\x1f';
      else if (/^[3-7]$/.test(data)) data = String.fromCharCode(char - 24);
    }
    if (selected(alt)) data = '\x1b' + data;
    clearModifiers();
  }
  vm.write(data);
});
term.onResize(({ cols, rows }) => vm?.resize(cols, rows));
new ResizeObserver(() => fit.fit()).observe(el('terminal'));

const specialKeys = {
  tab: ['Tab', 9], esc: ['Escape', 27], enter: ['Enter', 13],
  left: ['ArrowLeft', 37], up: ['ArrowUp', 38], right: ['ArrowRight', 39], down: ['ArrowDown', 40],
  home: ['Home', 36], end: ['End', 35], pageup: ['PageUp', 33], pagedown: ['PageDown', 34],
  delete: ['Delete', 46], backspace: ['Backspace', 8],
};
const labels = {
  left: tr('Left', '向左'), up: tr('Up', '向上'), right: tr('Right', '向右'), down: tr('Down', '向下'),
  backspace: tr('Backspace', '退格'), ctrl: tr('Ctrl for next key', 'Ctrl 作用于下一个键'),
  alt: tr('Alt for next key', 'Alt 作用于下一个键'),
};
for (const button of keyBar.querySelectorAll('button')) {
  const name = button.dataset.key;
  if (labels[name]) button.setAttribute('aria-label', labels[name]);
  // Keep the IME attached to xterm when tapping or scrolling the key strip.
  button.onpointerdown = event => event.preventDefault();
  button.onclick = () => {
    if (!vm) return;
    term.focus();
    if (button === ctrl || button === alt) {
      button.setAttribute('aria-pressed', String(!selected(button)));
      return;
    }
    const ctrlKey = selected(ctrl), altKey = selected(alt);
    clearModifiers();
    if (name === 'interrupt') {
      term.input('\x03', true);
    } else {
      const [key, keyCode] = specialKeys[name];
      const event = { key, keyCode, ctrlKey, altKey, bubbles: true, cancelable: true };
      term.textarea.dispatchEvent(new KeyboardEvent('keydown', event));
      term.textarea.dispatchEvent(new KeyboardEvent('keyup', event));
    }
  };
}

async function installedImage(digest = params.get('image')) {
  return new Promise((resolve, reject) => {
    const open = indexedDB.open('lazer-console-images-v1', 1);
    open.onupgradeneeded = () => open.result.createObjectStore('images');
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result;
      const tx = db.transaction('images');
      const request = tx.objectStore('images').get(params.get('id') + '/' + digest);
      tx.oncomplete = () => { db.close(); resolve(request.result); };
      tx.onabort = () => { db.close(); reject(tx.error); };
    };
  });
}

async function imageBytes() {
  if (!compressed) {
    const inline = el('machine-image').textContent.trim();
    if (inline) {
      el('machine-image').dataset.native = '1';
      compressed = Uint8Array.from(atob(inline), c => c.charCodeAt(0));
      el('machine-image').textContent = '';
    } else {
      compressed = await installedImage();
      if (!compressed) throw Error(tr('Reimport the Linux plugin to restore its kernel image.', '请重新导入 Linux 插件以恢复内核镜像。'));
    }
  }
  // The SDK and the kernel use a paired device ABI. Validate the release before running it.
  const reader = new Blob([compressed]).stream().pipeThrough(new DecompressionStream('gzip')).getReader();
  const bytes = new Uint8Array(KERNEL_BYTES);
  let offset = 0;
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    if (value.length > bytes.length - offset) {
      await reader.cancel();
      throw Error('Kernel image exceeds the supported size');
    }
    bytes.set(value, offset);
    offset += value.length;
  }
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  if (offset !== bytes.length || Array.from(digest, b => b.toString(16).padStart(2, '0')).join('') !== KERNEL_SHA256)
    throw Error(tr('Kernel image does not match the installed console engine.', '内核镜像与当前控制台引擎不匹配。'));
  return bytes;
}
async function diskMachine(options) {
  const native = !!el('machine-image').dataset.native;
  const seed = native ? null : await installedImage(params.get('disk'));
  if (!native && !seed) throw Error(tr('Reimport the Linux disk package.', '请重新导入含系统盘的 Linux 插件。'));
  const workerUrl = native ? location.pathname + '/disk-worker.js' : new URL('disk-worker.js', location.href);
  const worker = new Worker(workerUrl, {type:'module'});
  let ready, failed, ended, stopFailed;
  const started = new Promise((resolve, reject) => { ready = resolve; failed = reject; });
  const exited = new Promise(resolve => { ended = resolve; });
  function finish(result) {
    worker.terminate();
    window.removeEventListener('pagehide', leave);
    ended(result);
  }
  function leave() { finish({reason:'closed'}); }
  function fault(message) { failed(Error(message)); finish({reason:message}); }
  window.addEventListener('pagehide', leave, {once:true});
  worker.onerror = event => fault(event.message || 'Disk worker failed');
  worker.onmessage = ({data}) => {
    switch (data.type) {
      case 'ready': ready(); break;
      case 'output': options.onOutput(data.bytes); break;
      case 'exit': finish(data.result); break;
      case 'error': fault(data.message); break;
      case 'stop-error': stopFailed?.(Error(data.message)); break;
    }
  };
  worker.postMessage({
    type:'boot', kernel:options.kernel, cpus:options.cpus, memoryMiB:options.memoryMiB,
    consoleSize:options.consoleSize, id:params.get('id'), seed,
    diskURL:native ? location.origin + location.pathname + '/disk' : null,
  }, seed ? [options.kernel.buffer, seed.buffer] : [options.kernel.buffer]);
  await started;
  return {
    memoryMiB:options.memoryMiB, stats:() => ({cpus:options.cpus}), exited,
    write:value => worker.postMessage({type:'input', value}),
    resize:(cols, rows) => worker.postMessage({type:'resize', cols, rows}),
    stop() {
      const error = new Promise((_, reject) => { stopFailed = reject; });
      worker.postMessage({type:'stop'});
      return Promise.race([exited, error]);
    },
  };
}

function state(busy, running = false) {
  if (!running) clearModifiers();
  power.disabled = busy;
  cores.disabled = memory.disabled = busy || running;
  power.textContent = running ? tr('Stop', '停止') : tr('Start', '启动');
  for (const button of document.querySelectorAll('[data-key]')) button.disabled = !running;
}
power.onclick = async () => {
  state(true, !!vm);
  if (vm) {
    try { await vm.stop(); } catch (error) { status.textContent = error.message; state(false, !!vm); }
    return;
  }
  const cpus = Number(cores.value), memoryMiB = Number(memory.value);
  controller = new AbortController();
  try {
    if (cpus > 1) {
      const reason = webCpuBlocker({ worker: true });
      if (reason) throw Error(reason);
    }
    term.reset();
    status.textContent = tr('Booting Linux…', '正在启动 Linux…');
    const boot = params.has('disk') ? diskMachine : createKernel;
    const instance = await boot({ kernel: await imageBytes(), cpus, memoryMiB,
      memoryFallbackMiB: [], worker: true, vsock: false, signal: controller.signal,
      consoleSize: { cols: term.cols, rows: term.rows }, onOutput: bytes => term.write(bytes) });
    if (instance.stats().cpus !== cpus || instance.memoryMiB !== memoryMiB) {
      await instance.stop();
      throw Error(tr('The kernel could not apply the selected CPU or memory.', '内核未能应用所选 CPU 或内存。'));
    }
    vm = instance;
    status.textContent = tr('Running', '运行中') + ' · ' + cpus + ' CPU · ' + memoryMiB + ' MiB';
    state(false, true);
    term.focus();
    const exit = await instance.exited;
    status.textContent = tr('Stopped', '已停止') + (exit.reason ? ' · ' + exit.reason : '');
  } catch (error) {
    status.textContent = error.message || String(error);
  } finally {
    vm = controller = undefined;
    state(false);
  }
};
window.addEventListener('pagehide', () => { controller?.abort(); void vm?.stop(); });

async function prepare() {
  if (!globalThis.isSecureContext || typeof WebAssembly.Suspending !== 'function') {
    status.textContent = tr('This console needs a JSPI-capable web engine and HTTPS or localhost.', '当前控制台需要支持 JSPI 的网页引擎，以及 HTTPS 或本机地址。');
    return;
  }
  const blocker = webCpuBlocker({ worker: true });
  if (blocker) {
    for (const option of cores.options) option.disabled = option.value !== '1';
    cores.value = '1';
  }
  const storage = params.has('disk')
    ? tr('Alpine Linux · 128 MiB persistent system disk', 'Alpine Linux · 128 MiB 持久系统盘')
    : tr('Temporary shell · files are discarded on stop or close', '临时系统 · 停止或关闭控制台将清除客机文件');
  status.textContent = blocker ? storage + ' · ' + blocker : storage;
  state(false);
}
prepare().catch(error => { status.textContent = error.message; });
