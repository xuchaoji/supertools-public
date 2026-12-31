import { build } from 'esbuild-wasm';
import { readFile, writeFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

process.chdir(fileURLToPath(new URL('.', import.meta.url)));
const dist = '../../main/src/main/resources/rawfile/ssh/editor/';
// CodeMirror's default drop handler reads arbitrary local files. Exclude it entirely,
// in addition to cancelling drag/drop on the document. Fail closed if upstream changes.
const noDrop = {name:'no-file-drop', setup(builder) {
  builder.onLoad({filter:/@codemirror\/view\/dist\/index\.js$/}, async ({path}) => {
    const source = await readFile(path, 'utf8');
    const contents = source.replace(/handlers\.drop = \(view, event\) => \{[\s\S]*?\n\};\nhandlers\.paste =/, 'handlers.drop = () => true;\nhandlers.paste =');
    if (source === contents || contents.includes('FileReader')) throw new Error('Review upstream drop handling');
    return {contents};
  });
}};
const bundle = await build({entryPoints:['editor.mjs'], bundle:true, platform:'browser', target:'chrome90', plugins:[noDrop],
  format:'iife', write:false, minify:true, metafile:true, charset:'utf8', legalComments:'inline',
  banner:{js:'/*! Generated from tools/ssh-editor/editor.mjs. Third-party notices: LICENSES.txt */'}});
const sources = Object.keys(bundle.metafile.inputs);
const packages = [...new Set(sources.map(path => path.match(/^node_modules\/(?:@[^/]+\/)?[^/]+/)?.[0]).filter(Boolean))].sort();
const notices = [];
for (const dir of packages) {
  const {name, version, license} = JSON.parse(await readFile(`${dir}/package.json`, 'utf8'));
  const files = (await readdir(dir)).filter(n => /^(license|licence|copying|notice)(\..+)?$/i.test(n)).sort();
  if (!files.length) throw new Error(`No license for ${name}`);
  notices.push(`${name} ${version} (${license})`, ...await Promise.all(files.map(n => readFile(`${dir}/${n}`,'utf8'))));
}
await writeFile(dist+'LICENSES.txt', notices.join('\n').replaceAll('\r\n','\n'));
// Preserve the literal Python snippet tab as an equivalent JS escape.
await writeFile(dist+'editor.js', bundle.outputFiles[0].text.replaceAll('\n\t\n','\n\\t\n'));
console.log(`Offline editor: ${bundle.outputFiles[0].contents.byteLength} bytes, ${packages.length} licensed packages`);
