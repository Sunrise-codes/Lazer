import { createKernel, encodeKwsparse, F_FLUSH, FlushTracker, openDataDisk } from 'unkernel/web';

const capacity = 128 * 1024 * 1024;
let vm;
const send = (type, fields = {}) => postMessage({ type, ...fields });

// The owning Flutter view holds the OS file lock for this loopback endpoint.
// Synchronous requests here run only on the kernel's dedicated worker.
function fileDisk(url) {
  const tracker = new FlushTracker();
  function request(method, query, bytes) {
    const xhr = new XMLHttpRequest();
    xhr.open(method, url + '?' + query, false);
    xhr.setRequestHeader('X-Lazer-Disk', '1');
    xhr.responseType = 'arraybuffer';
    xhr.send(bytes);
    if (xhr.status < 200 || xhr.status >= 300) throw Error('Disk I/O failed (HTTP ' + xhr.status + ')');
    return xhr.response;
  }
  function transfer(write, offset, views) {
    const size = views.reduce((n, v) => n + v.length, 0);
    const data = new Uint8Array(size);
    let pos = 0;
    if (write) for (const view of views) { data.set(view, pos); pos += view.length; }
    for (let at = 0; at < size; at += 1024 * 1024) {
      const chunk = data.subarray(at, Math.min(at + 1024 * 1024, size));
      const query = new URLSearchParams({ offset: offset + at, length: chunk.length });
      if (write) request('PUT', query, chunk);
      else {
        const result = new Uint8Array(request('GET', query));
        if (result.length !== chunk.length) throw Error('Short disk read');
        chunk.set(result);
      }
    }
    if (!write) for (const view of views) { view.set(data.subarray(pos, pos + view.length)); pos += view.length; }
  }
  return {
    size: capacity, flags: F_FLUSH, persistent: true,
    get flushSeq() { return tracker.flushSeq; },
    whenFlushed: after => tracker.whenFlushed(after),
    read: (off, views) => transfer(false, off, views),
    write: (off, views) => transfer(true, off, views),
    flush() { const seq = tracker.begin(); request('POST', 'flush'); tracker.done(seq); },
  };
}

// Unpack only nonzero ext4 blocks into the SDK's seed format. The other
// sectors consume no browser storage and the full 128 MiB is never buffered.
async function sparseTemplate(seed) {
  const stream = new Blob([seed]).stream().pipeThrough(new DecompressionStream('gzip'));
  const reader = stream.getReader();
  const blocks = new Map();
  let block = new Uint8Array(4096), used = 0, length = 0;
  for (;;) {
    const {value, done} = await reader.read();
    if (done) break;
    if (length + value.length > capacity) { await reader.cancel(); throw Error('Oversized system disk'); }
    for (let at = 0; at < value.length;) {
      const n = Math.min(4096 - used, value.length - at);
      block.set(value.subarray(at, at + n), used);
      at += n; used += n; length += n;
      if (used === 4096) {
        if (new Uint32Array(block.buffer).some(word => word !== 0)) {
          blocks.set(length / 4096 - 1, block);
          block = new Uint8Array(4096);
        }
        used = 0;
      }
    }
  }
  if (length !== capacity || blocks.get(0)?.[1080] !== 0x53 || blocks.get(0)?.[1081] !== 0xef)
    throw Error('Invalid ext4 system disk');
  return encodeKwsparse({size: capacity, blocks});
}

async function boot(options, disk) {
  vm = await createKernel({
    kernel: options.kernel, cpus: options.cpus, memoryMiB: options.memoryMiB,
    memoryFallbackMiB: [], consoleSize: options.consoleSize, vsock: false,
    disks: [disk], initrd: null,
    cmdline: 'console=hvc0 root=/dev/wda rw rootfstype=ext4 rootflags=commit=1 init=/sbin/lazer-init',
    onOutput: bytes => send('output', {bytes: new Uint8Array(bytes)}),
  });
  if (vm.stats().cpus !== options.cpus || vm.memoryMiB !== options.memoryMiB) {
    await vm.stop();
    throw Error('Kernel did not apply the requested resources');
  }
  send('ready');
  const result = await vm.exited;
  await disk.flush();
  send('exit', {result});
}

async function start(options) {
  if (options.diskURL) return boot(options, fileDisk(options.diskURL));
  const name = 'lazer-linux-root-' + options.id;
  await navigator.locks.request(name, {ifAvailable: true}, async lock => {
    if (!lock) throw Error('Linux disk is already in use');
    const disk = await openDataDisk({name, version:'v1', mode:'persistent', template:await sparseTemplate(options.seed)});
    if (!disk.persistent) throw Error(disk.notice || 'Persistent disk storage is unavailable');
    await boot(options, disk);
  });
}

onmessage = async ({data}) => {
  try {
    if (data.type === 'boot') await start(data);
    else if (data.type === 'input') vm?.write(data.value);
    else if (data.type === 'resize') vm?.resize(data.cols, data.rows);
    else if (data.type === 'stop' && vm) {
      if (!await vm.sync({timeout:10000})) throw Error('Disk sync timed out');
      await vm.stop();
    }
  } catch (error) {
    send(data.type === 'stop' ? 'stop-error' : 'error', {message: error.message || String(error)});
  }
};
