// Node 24: exercise the production ArkTS path codec without a device or listener.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const src = readFileSync(new URL('../main/src/main/ets/utils/WebServerUtil.ets', import.meta.url), 'utf8')
  .replace(/^import .*;$/gm, '').replace(/^export /gm, '');
class Response {
  setResponseCode(code) { this.code = code; }
  setReasonMessage() {}
  setResponseMimeType(mime) { this.mime = mime; }
  setResponseEncoding() {}
  setResponseHeader(headers) { this.headers = headers; }
  setResponseData(data) { this.data = data; }
}
const files = {
  OpenMode: { READ_ONLY: 0 },
  lstatSync(path) {
    if (path.endsWith('absent')) throw Error('not found');
    return { isDirectory: () => path === '/wwwroot', isFile: () => path.endsWith('.html'),
      size: path.endsWith('large.html') ? 2048 : 10 };
  },
  openSync(path) { assert.equal(path, '/wwwroot/index.html'); return { fd: 42 }; }
};
const { encodePreviewPath, WebServerUtil } = Function('socket', 'util', 'WebResourceResponse', 'fs',
  stripTypeScriptTypes(src) + '\nreturn {encodePreviewPath, WebServerUtil};')(
  { constructTCPSocketServerInstance() { throw Error('Unexpected listener'); } }, { TextEncoder }, Response, files);
const server = Object.create(WebServerUtil.prototype);
server.rootDir = '/wwwroot';
const origin = 'https://preview.invalid';
const names = ['示例#1.html', 'a%20b.html', 'a b.html', '100%.html', 'a+b.css', 'a?b.js', '🌿.png'];
const urls = new Set();
for (const name of names) {
  const path = `嵌套 #/%20/${name}`;
  const encoded = encodePreviewPath(path);
  assert.equal(encoded, encodePreviewPath('/' + path));
  assert.ok(encoded.startsWith('/'));
  const url = new URL(encoded, origin);
  assert.equal(url.origin, origin);
  assert.equal(url.hash, '');
  assert.equal(url.search, '');
  assert.equal(server.resolveSafePath(url.pathname + '?v=2'), '/wwwroot/' + path);
  urls.add(url.href);
}
assert.equal(urls.size, names.length);
server.maxTransferBytes = 1024;
const home = server.previewResponse(origin, origin + '/', 'GET');
assert.equal(home.code, 200);
assert.equal(home.data, 42);
assert.equal(home.mime, 'text/html');
assert.ok(home.headers.some(h => h.headerKey === 'Cache-Control' && h.headerValue === 'no-store'));
for (const [suffix, method, status] of [['/index.html','POST',403], ['.other.invalid/', 'GET',403],
  ['/absent','GET',404], ['/large.html','GET',413]]) {
  assert.equal(server.previewResponse(origin, origin + suffix, method).code, status);
}
console.log('Web preview: nested paths, literal escapes and special characters passed');
