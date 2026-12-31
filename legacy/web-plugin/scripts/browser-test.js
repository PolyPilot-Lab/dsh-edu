import assert from 'node:assert/strict'
import { mkdir, readFile } from 'node:fs/promises'
import { pathToFileURL } from 'node:url'
import { resolve } from 'node:path'
import { sampleLesson } from '../src/sample.js'
import { browser } from './chrome.js'

const b = await browser()
const page = await b.newPage({ viewport: { width: 1420, height: 930 } })
page.setDefaultTimeout(4500)
const failures = []
page.on('pageerror', e => failures.push(e.message))
page.on('request', req => {
  if (/^https?:/.test(req.url())) failures.push('Unexpected network access: ' + req.url())
})
const find = selector => page.locator(selector)
const click = selector => find(selector).click()
const byLabel = name => page.getByRole('button', { name, exact:true })
const press = name => byLabel(name).click()
async function pick(...indices) {
  for (const i of indices) await find('.pp-option').nth(i).click()
  await click('.pp-submit')
}
async function upload(data) {
  await press('课程文件')
  await find('.pp-sheet input[type=file]').setInputFiles({
    name:'course.lesson.json', mimeType:'application/json', buffer:Buffer.from(JSON.stringify(data)),
  })
}
async function saveFile(name) {
  const [file] = await Promise.all([page.waitForEvent('download'), press(name)])
  return readFile(await file.path(), 'utf8')
}
try {
  await mkdir('artifacts', { recursive:true })
  await page.goto(pathToFileURL(resolve('dist/PolyPilot-Classroom.html')).href)
  assert.equal(await find('h1').innerText(), sampleLesson.chapters[0].title)
  await page.screenshot({path:'artifacts/classroom.png', fullPage:true})
  assert.equal(await find('.pp-math math').count(),1)
  for (const width of [1440, 1120, 1000, 820, 390, 320]) {
    await page.setViewportSize({width, height:850})
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'width ' + width)
    assert(await find('.pp-plot-tick').first().evaluate(t => t.offsetHeight < 22))
    if (width === 390) await page.screenshot({path:'artifacts/mobile.png',fullPage:true})
  }
  await page.setViewportSize({width:1400,height:920})
  await click('.pp-plot-scene')
  await find('.pp-plot-col').nth(2).click()
  assert.equal(await find('.pp-plot-col').nth(2).getAttribute('aria-pressed'),'true')
  await click('.pp-pen')
  const rect = await find('.pp-ink').boundingBox()
  await page.mouse.move(rect.x + 30, rect.y + 25)
  await page.mouse.down()
  await page.mouse.move(rect.x + 140, rect.y + 25, { steps:10 })
  await page.mouse.up()
  await find('.pp-chapter').first().click()
  assert.equal(await find('.pp-ink polyline').count(),1)
  await press('清除')
  assert.equal(await find('.pp-ink polyline').count(),0)
  await click('.pp-pen')
  await pick(0)
  assert.equal(await find('progress').getAttribute('value'), '0')
  await page.reload()
  await press('做一道变式题')
  await pick(2)
  assert.equal(await find('progress').getAttribute('value'), '1')
  await press('继续学习')
  await press('占比')
  await pick(0,2)
  await press('继续学习')
  const bars = () => find('.pp-plot-bar').evaluateAll(nodes=>nodes.map(n=>n.style.height))
  const original = await bars()
  await find('.pp-plot-range').press('End')
  assert.equal(await find('.pp-plot-range').inputValue(),'100')
  assert.deepEqual(await bars(), original)
  await pick(1)
  assert.equal(await find('progress').getAttribute('value'), '3')
  await page.reload()
  assert.equal(await find('h1').innerText(), sampleLesson.chapters[2].title)
  await press('全部掌握 · 查看讲义')
  const notes = await saveFile('下载 Markdown 讲义')
  assert(notes.includes('已掌握 3/3 节') && notes.includes('换个例子'))
  await byLabel('回到这一节').first().click()
  assert.equal(await find('h1').innerText(),sampleLesson.chapters[0].title)
  await press('课程文件')
  const saved = JSON.parse(await saveFile('下载带进度的学习记录'))
  await press('关闭面板')
  await upload({ title:'Broken' })
  await find('.pp-error:not(:empty)').waitFor()
  await press('关闭面板')
  const changed = structuredClone(sampleLesson)
  changed.chapters[0].idea = '<img src=x onerror="throw 1"> 解出 $x+2=3$。'
  changed.chapters[0].visual = {type:'line', values:[-1,1,3], labels:['A','B','C']}
  await upload(changed)
  await find('.pp-plot-point').first().waitFor()
  assert.equal(await find('.pp-idea img').count(),0)
  assert.equal(await find('.pp-idea math').count(),1)
  assert.equal(await find('progress').getAttribute('value'),'0')
  page.once('dialog', d => d.accept())
  await upload(saved)
  await find('.pp-plot-scene').waitFor()
  assert.equal(await find('progress').getAttribute('value'),'3')
  assert.deepEqual(failures, [])
  console.log('Chrome: 6 layouts, MathML, ink, linked chart, grading, retry, resume, handout and file round trips passed.')
} finally { await b.close() }
