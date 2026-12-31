// Opt-in, one synthetic classroom through OpenDesign Router. The credential is
// never passed to DSH, the browser, the lesson tool, or a command-line argument.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { createServer } from 'node:http'
import { spawn, execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync, mkdirSync, mkdtempSync, rmSync, existsSync } from 'node:fs'
import { resolve, join } from 'node:path'
import { tmpdir } from 'node:os'
import { setTimeout as delay } from 'node:timers/promises'
import { browser } from './chrome.js'

process.umask(0o077)
const root = 'https://amr-link.open-design.ai/v1'
const model = 'deepseek-v4.1-flash'
const topic =
  '给初学者上一节《打乱像素，直方图会变吗？》，使用 shuffle 互动图，只做一节，直接调用 pp_lesson。用日落图说明灰度计数与位置的区别，讲解和例子各不超过 70 字。初测为单选题，题干为「两幅同样大小的灰度图，直方图完全相同。下面哪一条一定成立？」四个选项按此顺序：两幅图是同一幅图、两幅图的边缘出现在相同位置、其中一幅是另一幅平移得到的、两幅图的均值方差和中位数都相同。另出一道单选复测题，问六黑六白共十二个像素，把一个黑点涂成白点后黑点和白点分别有几个。复测选项统一写成「N 黑 M 白」，N 和 M 用阿拉伯数字。请自行计算答案和设计补讲。'
const question =
  '再举一个例子，8 个黑点和 2 个白点，只打乱位置，黑点数会变吗？请用一句话说明理由，明确写出打乱后的黑点数量。'
const check = process.argv[2] === '--preflight'
const nonce = randomUUID()
const cap = 5
const pkg = JSON.parse(readFileSync('package.json', 'utf8'))
const archive = resolve('dist', pkg.name + '-' + pkg.version + '.tgz')
const result = { provider: 'OpenDesign Router', model, preflight: check, requests: [], checks: [] }
let key = '',
  work,
  out,
  server,
  web,
  chrome,
  failed = false,
  seen = false,
  receipt = false,
  answer = '',
  done = false
const save = () => {
  if (out) writeFileSync(join(out, 'result.json'), JSON.stringify(result, null, 2))
}
const mark = (name) => {
  console.log('✓ ' + name)
  result.checks.push(name)
  save()
}
const text = (m) =>
  typeof m.content === 'string'
    ? m.content
    : (m.content ?? [])
        .filter((p) => p.type === 'text')
        .map((p) => p.text)
        .join('\n')
const safe = (s) =>
  !s.includes(key) && !/sk-amr-|Bearer |\/Users\/|\/private\/var\/|ppg_[a-z0-9_-]{20,}|file:\/\//i.test(s)
async function request(path, body) {
  const headers = { authorization: 'Bearer ' + key }
  if (body) headers['Content-Type'] = 'application/json'
  return fetch(root + path, {
    headers,
    redirect: 'error',
    body,
    method: body ? 'POST' : 'GET',
    signal: AbortSignal.timeout(90000),
  })
}
function project(body) {
  // Keep the exact course prompt, the host-provided lesson schema and actual
  // model/tool turns. Drop workspace reminders, filesystem tools and user paths.
  const tool = body.tools?.find((t) => t.function?.name === 'pp_lesson')
  const messages = [
    {
      role: 'system',
      content:
        '你是中文互动课堂老师。开课时用提供的 pp_lesson 工具生成课件，工具成功后只简短邀请学生进入课堂。普通追问直接解答。',
    },
  ]
  for (const m of body.messages) {
    const content = text(m)
    if (m.role === 'user') {
      if (content.startsWith('请用 pp_lesson') && content.endsWith(topic))
        messages.push({ role: 'user', content })
      if (content.startsWith('我正在学习《') && content.endsWith(question))
        messages.push({ role: 'user', content })
    } else if (m.role === 'assistant') {
      const calls = m.tool_calls?.filter((c) => c.function.name === 'pp_lesson')
      if (calls?.length) messages.push({ role: 'assistant', content: content || null, tool_calls: calls })
      else if (content) messages.push({ role: 'assistant', content })
    } else if (m.role === 'tool') {
      if (content.includes('课堂已生成')) receipt = true
      messages.push({ role: 'tool', tool_call_id: m.tool_call_id, content })
    }
  }
  assert(body.model === model && body.stream && tool && messages[1]?.role === 'user')
  return {
    model,
    messages,
    tools: [tool],
    stream: true,
    stream_options: { include_usage: true },
    temperature: 0.2,
    thinking: { type: 'disabled' },
    max_tokens: messages.at(-1).role === 'tool' ? 450 : 3000,
  }
}
async function relay(req, res) {
  const reject = (code) => {
    if (!res.headersSent) res.writeHead(code, { 'content-type': 'application/json' })
    res.end(JSON.stringify({ error: { message: 'Classroom request unavailable.' } }))
  }
  if (
    req.headers.authorization !== 'Bearer ' + nonce ||
    req.method !== 'POST' ||
    req.url !== '/v1/chat/completions'
  )
    return reject(403)
  let entry
  try {
    const chunks = []
    for await (const piece of req) chunks.push(piece)
    const body = JSON.parse(Buffer.concat(chunks))
    // The background conversation-title request does not need a paid inference.
    if (!body.tools?.length && body.messages.some((m) => text(m).startsWith('Generate the session title')))
      return reject(400)
    const packet = project(body)
    const json = JSON.stringify(packet)
    assert(safe(json))
    seen = true
    if (check) return reject(400)
    if (failed || result.requests.length >= cap) return reject(400)
    const follow = packet.messages.some((m) => m.role === 'user' && m.content.endsWith(question))
    const stage = follow ? 'followup' : packet.messages.at(-1).role === 'tool' ? 'tool-receipt' : 'lesson'
    const started = Date.now()
    entry = { stage }
    result.requests.push(entry)
    save()
    const upstream = await request('/chat/completions', json)
    entry.status = upstream.status
    if (!upstream.ok || !upstream.headers.get('content-type')?.includes('text/event-stream')) {
      failed = true
      await upstream.body?.cancel()
      save()
      return reject(400)
    }
    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store' })
    const stream = new TextDecoder()
    let pending = '',
      reply = ''
    for await (const bytes of upstream.body) {
      pending += stream.decode(bytes, { stream: true })
      const lines = pending.split('\n')
      pending = lines.pop()
      for (const line of lines) {
        if (!line.startsWith('data:') || !line.slice(5).trim() || line.slice(5).trim() === '[DONE]') continue
        const data = JSON.parse(line.slice(5))
        if (data.error) throw Error('stream')
        const delta = data.choices?.[0]?.delta
        if (delta?.content) reply += delta.content
        if (delta?.tool_calls?.some((c) => c.function?.name === 'pp_lesson')) entry.calledLesson = true
        if (data.usage) entry.tokens = data.usage.total_tokens
        if (data.model && /^[\w.\/-]{1,80}$/.test(data.model)) entry.servedModel = data.model
      }
      res.write(bytes)
    }
    entry.ms = Date.now() - started
    if (follow) answer = reply
    if (receipt && !entry.calledLesson) done = true
    save()
    res.end()
  } catch {
    failed = true
    save()
    reject(400)
  }
}
async function until(predicate, ms = 100000) {
  const end = Date.now() + ms
  while (!(await predicate())) {
    if (failed || Date.now() > end || web?.exitCode != null) throw Error('step')
    await delay(200)
  }
}
async function launch() {
  work = mkdtempSync(join(tmpdir(), 'pp-live-'))
  const cwd = join(work, 'empty')
  mkdirSync(cwd)
  const env = {
    HOME: process.env.HOME,
    PATH: process.env.PATH,
    TMPDIR: tmpdir(),
    LANG: 'en_US.UTF-8',
    DSH_HOME: work,
    PP_ONLY_NONCE: nonce,
  }
  execFileSync('dsh', ['plugin', '--profile', 'web', 'add', archive], {
    cwd,
    env,
    stdio: 'ignore',
    timeout: 75000,
  })
  server = createServer(relay)
  await new Promise((ok, bad) => server.once('error', bad).listen(0, '127.0.0.1', ok))
  const provider = {
    displayName: 'OpenDesign Router',
    apiKeyEnv: 'PP_ONLY_NONCE',
    api: 'openai-completions',
    baseURL: 'http://127.0.0.1:' + server.address().port + '/v1',
    models: [{ id: model, name: 'DeepSeek V4.1 Flash · OpenDesign', contextWindow: 131072, maxTokens: 4096 }],
  }
  const config = [
    { id: 'agent-default-model', config: { provider: 'opendesign', model } },
    { id: 'llm-pi-ai', config: { providers: { opendesign: provider } } },
  ]
  writeFileSync(join(work, 'profiles/web/cordis.patch.yml'), JSON.stringify(config))
  web = spawn('dsh', ['web', '--no-open', '--host', '127.0.0.1', '--port', '0'], {
    cwd,
    env,
    stdio: ['ignore', 'pipe', 'pipe'],
  })
  let log = ''
  for (const stream of [web.stdout, web.stderr])
    stream.on('data', (b) => {
      log += b
    })
  const address = () => log.match(/http:\/\/127\.0\.0\.1:\d+\/\S*/)?.[0]
  await until(address, 35000)
  chrome = await browser()
  const page = await chrome.newPage({ viewport: { width: 1520, height: 1000 }, deviceScaleFactor: 1.5 })
  page.setDefaultTimeout(8500)
  await page.goto(address())
  await page.waitForTimeout(1600)
  return page
}
async function exercise(page) {
  const btn = (name) => page.getByRole('button', { name, exact: true })
  const editor = page.locator('[contenteditable=true]').first()
  const enter = page.locator('[data-pp-lessons] button').first()
  const saveImage = async (name, element = page) => {
    await page.mouse.move(2, 2)
    await page.waitForTimeout(450)
    await element.screenshot({ path: join(out, name + '.png'), animations: 'disabled' })
  }
  if (await btn('继续').isVisible()) await btn('继续').click()
  await page.waitForTimeout(500)
  if (await page.getByRole('dialog', { name: '开始使用' }).isVisible()) await page.keyboard.press('Escape')
  await btn('打开 PolyPilot 课堂').click()
  await btn('新建课程').click()
  const field = page.locator('.pp-sheet textarea:visible')
  await field.fill(topic)
  await btn('写入 DSH 草稿').click()
  await until(async () => (await editor.innerText()).includes(topic), 5000)
  await editor.press('Enter')
  await until(() => seen, 16000)
  mark('DSH 开课指令和 pp_lesson 工具定义已通过检查')
  if (check) return
  await until(async () => done && receipt && (await enter.isVisible()), 130000)
  assert(result.requests.some((r) => r.calledLesson))
  mark('线上模型调用课堂工具，宿主确认生成，回复下方可见课程卡片')
  const column = page.locator('div[class$="_column"]').filter({ has: enter }).first()
  await saveImage('01-session', column)
  await enter.click()
  await btn('课程文件').click()
  const [file] = await Promise.all([page.waitForEvent('download'), btn('下载课程 JSON').click()])
  const data = readFileSync(await file.path(), 'utf8')
  assert(safe(data))
  writeFileSync(join(out, 'deepseek.lesson.json'), data)
  const { chapters } = JSON.parse(data)
  await btn('关闭面板').click()
  await saveImage('02-class')
  assert.equal(chapters.length, 1)
  const { quiz, retry, visual } = chapters[0]
  assert.equal(visual.type, 'shuffle')
  assert(
    quiz.options[3].includes('均值') && quiz.options[3].includes('方差') && /中位数|中值/.test(quiz.options[3]),
  )
  assert.deepEqual(quiz.answer, [3])
  const correct = retry.options.findIndex((s) => /5\s*(?:个)?黑.*7\s*(?:个)?白/.test(s))
  assert(correct >= 0)
  assert.deepEqual(retry.answer, [correct])
  mark('独立核对初测统计量与复测 5 黑 7 白')
  const heights = () => page.locator('.pp-plot-bar').evaluateAll((bars) => bars.map((b) => b.style.height))
  const before = await heights()
  assert.equal(before.length, 8)
  await page.locator('.pp-plot-range').press('End')
  assert.equal(await page.locator('.pp-plot-range').inputValue(), '100')
  assert.deepEqual(await heights(), before)
  mark('100% 重排后八组计数不变')
  const submit = async (index) => {
    await page.locator('.pp-option').nth(index).click()
    await btn('提交答案').click()
  }
  await submit(0)
  await btn('做一道变式题').waitFor()
  await saveImage('03-feedback')
  await btn('退出课堂').click()
  await page.reload()
  await page.waitForTimeout(1800)
  if (!(await enter.isVisible())) {
    const old = page.getByText(/打乱像素|直方图|PolyPilot 互动课/).first()
    if (await old.isVisible()) await old.click()
  }
  await enter.click()
  assert.equal(await page.locator('progress').getAttribute('value'), '0')
  assert.equal(await page.locator('.pp-option.pp-wrong').count(), 1)
  await btn('做一道变式题').click()
  await submit(correct)
  assert.equal(await page.locator('progress').getAttribute('value'), '1')
  await saveImage('04-retest')
  mark('刷新保留错答，变式题通过后进度为 1/1')
  await btn('向老师提问').click()
  await field.fill(question)
  await btn('写入 DSH 草稿').click()
  await until(async () => (await editor.innerText()).includes(question), 5000)
  await editor.press('Enter')
  await until(() => answer.length > 0, 70000)
  await until(
    async () =>
      (await page.locator('body').innerText())
        .replace(/\s/g, '')
        .includes(answer.replace(/[\s*_#`]/g, '').slice(0, 6)),
    8000,
  )
  const last = page.locator('div[class$="_column"]').filter({ hasText: question }).last()
  await saveImage('05-followup', last)
  assert(safe(answer))
  result.reply = answer
  assert(!result.requests.some((r) => r.stage === 'followup' && r.calledLesson))
  assert.equal(await page.locator('[data-pp-lessons] button').count(), 1)
  assert(/(8|八)\s*个?\s*(黑|黑色)|黑[^。]{0,14}(8|八)/.test(answer))
  mark('同会话追问得到线上回答，未重复生成课程')
}
async function main() {
  assert(existsSync(archive))
  if (check) {
    key = randomUUID()
    console.log('仅本地预检，不调用模型。')
  } else {
    assert(process.argv.length === 2 && !process.stdin.isTTY)
    const input = readFileSync(0)
    key = input.toString('utf8').trim()
    input.fill(0)
    if (!/^sk-amr-[A-Za-z0-9_-]{16,240}$/.test(key)) {
      console.error('需要 OpenDesign Router 的 AMR API Key。')
      process.exitCode = 1
      return
    }
    const list = await request('/models')
    console.log('OpenDesign 模型列表 HTTP ' + list.status)
    if (!list.ok || !(await list.json()).data?.some((m) => m.id === model)) throw Error('model unavailable')
    mkdirSync('artifacts', { recursive: true })
    out = mkdtempSync(resolve('artifacts/opendesign-'))
    console.log('本次记录保存在 ' + out)
    mark('OpenDesign Router 已确认 ' + model)
  }
  console.log('正在启动隔离的 DSH Web 和 Chrome…')
  const page = await launch()
  await exercise(page)
  result.success = true
  save()
}
try {
  await main()
} catch (e) {
  result.success = false
  result.stoppedAt = e.stack
    ?.split('\n')
    .find((s) => s.includes('opendesign.mjs:'))
    ?.match(/opendesign\.mjs:(\d+)/)?.[1]
  save()
  console.error(
    '未完成。步骤行号 ' +
      (result.stoppedAt ?? '—') +
      '，模型请求状态 ' +
      (result.requests.map((r) => r.status || '未收到响应').join(', ') || '无') +
      '。',
  )
  process.exitCode = 1
} finally {
  await chrome?.close()
  web?.kill('SIGTERM')
  if (web && web.exitCode === null && web.signalCode === null)
    await Promise.race([new Promise((ok) => web.once('exit', ok)), delay(1800)])
  server?.close()
  server?.closeAllConnections()
  key = ''
  if (work) rmSync(work, { recursive: true, force: true })
}
