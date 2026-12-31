import { build } from 'esbuild'
import { mkdir, readFile, writeFile } from 'node:fs/promises'

const pkg = JSON.parse(await readFile('package.json', 'utf8'))
const bundle = async (entry, format) => (await build({
  entryPoints: [entry], target: 'es2022', platform: 'browser', format,
  loader: { '.css': 'text' }, external: ['react'], minify: true, bundle: true,
  write: false, legalComments: 'inline', charset: 'utf8',
})).outputFiles[0].text
const [client, preview, notices] = await Promise.all([
  bundle('src/client.js', 'cjs'), bundle('src/preview.js', 'iife'), readFile('NOTICE', 'utf8'),
])
await Promise.all(['lib', 'dist'].map(dir => mkdir(dir, { recursive: true })))
// DSH registers factories lazily and supplies its own React instance.
const registration = `window.__ModuleLoader__.load({id:${JSON.stringify(pkg.name)},factory(require){const module={exports:{}};const exports=module.exports;\n${client}\nreturn module.exports},meta:()=>({})});\n`
await writeFile('lib/client.js', registration)
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light"><title>PolyPilot 课堂 · 互动样课</title>
<style>body{margin:0;background:#f5f7f7}</style></head><body><main id="app"></main>
<!-- ${notices} -->
<script>${preview.replace(/<\/script/gi, '<\\/script')}</script></body></html>`
await writeFile('dist/PolyPilot-Classroom.html', html)
console.log('Built lib/client.js and dist/PolyPilot-Classroom.html')
