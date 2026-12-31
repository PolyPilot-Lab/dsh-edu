// All coordinates are in the source image. Palette indices equal the 8 grayscale bins.
const WIDTH = 96
const HEIGHT = 64
const COLORS = ['#071c2a', '#183854', '#146079', '#138790', '#ec754e', '#f8a258', '#ffd27c', '#fff4c5']
const RGB = COLORS.map(color => color.match(/\w\w/g).map(v => parseInt(v, 16)))
const GRAY = RGB.map(([r,g,b]) => Math.round(.2126 * r + .7152 * g + .0722 * b))

function randomSequence(seed) {
  return () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
    return seed / 4294967296
  }
}

// Draw a sailboat at sunset in eight inks. Use integer coordinates to keep the
// picture both a pixel illustration and an exact, reproducible data set.
export function sunsetPixels() {
  const pixels = new Uint8Array(WIDTH * HEIGHT)
  const rand = randomSequence(61)
  function stripe(x, y, w, ink) {
    const row = y * WIDTH
    if (y >= 0 && y < HEIGHT && x < WIDTH && x + w > 0)
      pixels.fill(ink, row + Math.max(0, x), row + Math.min(WIDTH, x + w))
  }
  for (let y = 0; y < HEIGHT; y++) {
    const ink = y < 4 ? 2 : y < 13 ? 3 : y < 19 ? 4 : y < 27 ? 5 : y < 35 ? 6 :
      y < 40 ? 3 : y < 47 ? 2 : y < 58 ? 1 : 0
    stripe(0, y, WIDTH, ink)
  }
  // A few long, broken layers of clouds.
  for (const [left, y, length, top, shade] of [
    [2, 4, 24, 3, 2], [10, 10, 33, 5, 4], [76, 8, 26, 5, 4],
    [46, 13, 16, 5, 5], [-5, 15, 32, 5, 6], [79, 19, 25, 6, 6],
  ]) {
    for (let x = 0; x < length; x++) {
      const h = Math.floor(4 * Math.sin(Math.PI*x/length) * (0.6 + .2*Math.cos(x*.55) + rand()*.25))
      for (let dy = 0; dy < h; dy++) stripe(left+x, y-dy, 1, dy === 0 ? shade : top)
    }
    stripe(left - 4, y+2, Math.round(length*.65), shade)
  }
  // Solar disk and thin strips of mist.
  for (let y = 13; y <= 34; y++) {
    const half = Math.floor(Math.sqrt(Math.max(0, 11.3 ** 2 - (y-24)**2)))
    stripe(65-half, y, half * 2 + 1, 7)
  }
  stripe(49, 24, 12, 6)
  stripe(68, 27, 14, 6)
  stripe(51, 30, 24, 6)
  stripe(55, 33, 22, 6)
  // Distant ridges, built by interpolating between peaks.
  function ridge(ink, ...points) {
    for (let i = 1; i < points.length; i++) {
      const [start, a] = points[i-1]
      const [end, b] = points[i]
      for (let x = start; x < end; x++) {
        const y = Math.round(a + (b-a)*(x-start)/(end-start) + rand()*.8)
        for (let j = y; j < 35; j++) stripe(x, j, 1, ink)
      }
    }
  }
  ridge(4, [0,20],[10,22],[20,28],[28,26],[34,28],[40,27],[54,34],[57,35])
  ridge(4, [72,35],[78,30],[82,31],[91,24],[96,23])
  ridge(2, [0,23],[6,25],[9,24],[19,29],[24,28],[30,31],[37,30],[48,35])
  ridge(1, [0,26],[10,29],[15,32],[24,33],[29,35])
  ridge(1, [78,35],[88,29],[91,30],[96,26])
  // Reflected light on the water.
  for (let y = 35; y < HEIGHT; y++) {
    for (let i = 0; i < 9; i++) {
      const ink = y < 39 ? 6 : y < 44 ? 3 : y < 54 ? 2 : 1
      stripe(Math.floor(rand()*WIDTH), y, 1 + Math.floor(rand()*8), rand() < .15 ? ink - 1 : ink)
    }
    const span = 12 - (y-35)*.23
    for (let i = 0; i < 3; i++) {
      const x = Math.round(65 + (rand() - .5) * span * 3)
      stripe(x, y, 1 + Math.floor(rand()*7), i === 0 ? 4 : 5)
    }
    if (y < 47 || rand() < .52) {
      const radius = Math.round(span*(.18 + rand() * .7))
      stripe(65-radius + Math.round(rand()*6-3), y, 2*radius, y < 43 ? 7 : y < 50 ? 6 : 5)
    }
  }
  // Sails, mast and hull.
  for (let y = 21; y <= 42; y++) {
    const w = Math.floor((y - 21) * .55)
    stripe(31-w, y, w, 7)
    stripe(30-w, y, Math.ceil(w*.3), 6)
    if (y > 26) stripe(33, y, Math.floor((y-26)*.56), 4)
    stripe(31, y, 1, 0)
  }
  stripe(31, 20, 5, 4)
  stripe(31, 21, 3, 4)
  stripe(16, 43, 28, 0)
  stripe(18, 44, 24, 0)
  stripe(21, 45, 18, 0)
  for (let i = 0; i < 20; i++) {
    stripe(20+Math.floor(rand()*16), 46+Math.floor(rand()*9), 1+Math.floor(rand()*8), 0)
  }
  // Distant gulls.
  for (const [x,y] of [[39,18],[46,15],[47,21],[12,19]]) {
    stripe(x-3, y, 2, 0)
    stripe(x+2, y, 2, 0)
    stripe(x-1, y+1, 3, 0)
  }
  return pixels
}

// Replay a prefix of the same Fisher–Yates shuffle on every slider movement.
// Reversing the slider always takes the student back to the exact same picture.
export function permutePixels(pixels, fraction) {
  const shuffled = pixels.slice()
  const rand = randomSequence(9134)
  const stop = Math.floor((shuffled.length - 1) * (1 - fraction))
  for (let i = shuffled.length-1; i > Math.max(stop, 0); i--) {
    const j = Math.floor(rand() * (i+1))
    const tmp = shuffled[i]
    shuffled[i] = shuffled[j]
    shuffled[j] = tmp
  }
  return shuffled
}

export function histogram(pixels) {
  const counts = Array(COLORS.length).fill(0)
  for (const k of pixels) counts[k]++
  return counts
}

function element(parent, tag, name, text) {
  const el = parent.ownerDocument.createElement(tag)
  el.className = 'pp-plot-' + name
  if (text !== undefined) el.textContent = text
  parent.append(el)
  return el
}
function svg(parent, tag, attrs) {
  const el = parent.ownerDocument.createElementNS('http://www.w3.org/2000/svg', tag)
  for (const [name, value] of Object.entries(attrs)) el.setAttribute(name, value)
  parent.append(el)
  return el
}
function button(parent, name, label, click) {
  const el = element(parent, 'button', name, label)
  el.type = 'button'
  el.addEventListener('click', click)
  return el
}

function compact(n) {
  if (n === 0) return '0'
  if (Math.abs(n) >= 1e4 || Math.abs(n) < .01) return n.toExponential(1).replace('+', '')
  return String(+n.toPrecision(3))
}

// Normalize before subtraction so even a series spanning ±Number.MAX_VALUE is finite.
export function chartScale(values) {
  const max = Math.max(0, ...values)
  const min = Math.min(0, ...values)
  const norm = Math.max(max, -min) || 1
  const low = min / norm
  const high = max === min ? 1 : max / norm
  const y = value => (high - value / norm) / (high-low)
  return { y, ticks: [max === min ? 1 : max, (low + high) * .5 * norm, min] }
}

function chart(parent, { type, values, labels }, select) {
  const frame = element(parent, 'div', 'frame')
  const { y, ticks } = chartScale(values)
  const x = i => (i + .5) / values.length
  const grid = ticks.map((_, i) => {
    const line = element(frame, 'div', 'grid')
    line.style.top = (i*50) + '%'
    return element(line, 'span', 'tick')
  })
  const axis = element(frame, 'div', 'axis')
  axis.style.top = y(0)*100 + '%'
  if (type === 'line') {
    const line = svg(frame, 'svg', { 'viewBox': '0 0 100 100', 'preserveAspectRatio': 'none', 'aria-hidden': 'true' })
    svg(line, 'polyline', {
      points: values.map((v,i) => (100*x(i)) + ',' + (100*y(v))).join(' '),
      fill: 'none', stroke: 'currentColor', 'stroke-linejoin': 'round',
      'stroke-width': 2.5, 'vector-effect': 'non-scaling-stroke',
    })
  }
  const columns = values.map((value, i) => {
    const col = button(frame, 'col', undefined, () => select(i))
    col.style.width = 100 / values.length + '%'
    col.style.left = 100*i / values.length + '%'
    const mark = element(col, 'span', type === 'line' ? 'point' : 'bar')
    mark.style.top = 100 * (type === 'line' ? y(value) : Math.min(y(value), y(0))) + '%'
    if (type !== 'line') mark.style.height = 100 * Math.abs(y(0)-y(value)) + '%'
    if (value < 0) mark.classList.add('pp-plot-negative')
    element(col, 'span', 'xlabel', labels[i])
    return col
  })
  return (index, format = compact) => {
    columns.forEach((col,i) => {
      col.setAttribute('aria-pressed', String(index === i))
      col.title = labels[i] + ' · ' + (format === compact ? String(values[i]) : format(values[i]))
      col.setAttribute('aria-label', col.title)
    })
    grid.forEach((el,i) => { el.textContent = format(ticks[i]) })
  }
}

// Compress each horizontal run of equal pixels into one SVG subpath. Eight
// layers let a click isolate one bin without recreating thousands of nodes.
function pixelPaths(pixels) {
  const paths = Array(COLORS.length).fill('')
  for (let i = 0; i < pixels.length;) {
    const x = i % WIDTH
    let length = 1
    while (x + length < WIDTH && pixels[i+length] === pixels[i]) length++
    paths[pixels[i]] += 'M' + x + ' ' + Math.floor(i/WIDTH) + 'h' + length + 'v1h-' + length + 'z'
    i += length
  }
  return paths
}

function sunsetBoard(root, type) {
  const base = sunsetPixels()
  let image = base
  const counts = histogram(base)
  let x = 65, y = 22
  let isolated = null
  let fraction = false
  const stage = element(root, 'div', 'stage')
  const scene = element(stage, 'div', 'scene')
  const art = svg(scene, 'svg', {viewBox: '0 0 96 64', 'shape-rendering': 'crispEdges', 'aria-hidden': 'true'})
  const layers = COLORS.map(color => svg(art, 'path', { fill: color }))
  const cursor = element(scene, 'span', 'cursor')
  scene.tabIndex = 0
  scene.setAttribute('role', 'group')
  scene.setAttribute('aria-label', '海上日落像素图。点击或用方向键逐点读取灰度。')
  const right = element(stage, 'div', 'right')
  const head = element(right, 'div', 'head')
  const unit = element(head, 'strong', 'unit')
  element(head, 'span', 'dimensions', '96 × 64 px')
  const refresh = chart(right, { type:'bars', values:counts, labels: counts.map((_,i) => String(i)) }, i => {
    isolated = isolated === i ? null : i
    update()
  })
  const readout = element(right, 'output', 'readout')
  readout.setAttribute('aria-live','polite')

  const controls = element(root, 'div', 'controls')
  const grayMode = type === 'pixels'
  const shuffle = type === 'shuffle'
  function draw() {
    pixelPaths(image).forEach((path,i) => layers[i].setAttribute('d', path))
  }
  function update() {
    const level = isolated ?? image[y*WIDTH+x]
    cursor.hidden = isolated !== null
    cursor.style.left = 100 * (x + .5) / WIDTH + '%'
    cursor.style.top = 100 * (y + .5) / HEIGHT + '%'
    scene.classList.toggle('pp-plot-filtered', isolated !== null)
    layers.forEach((layer,i) => layer.setAttribute('opacity', isolated === null || i === isolated ? 1 : .19))
    const percent = n => (n === 0 ? '0' : (n * 100 / base.length).toFixed(2)) + '%'
    unit.textContent = fraction ? '灰度分布 · 占比' : '灰度分布 · 像素数'
    refresh(level, fraction ? percent : String)
    const value = isolated === null ? '灰度 ' + GRAY[level] : level*32 + '–' + (level*32+31)
    readout.replaceChildren()
    element(readout, 'span', 'level', value + ' · 第 ' + level + ' 级')
    element(readout, 'strong', 'amount', fraction ? percent(counts[level]) : counts[level] + ' 个')
  }

  scene.addEventListener('click', event => {
    const rect = scene.getBoundingClientRect()
    if (rect.width === 0 || rect.height === 0) return
    x = Math.max(0, Math.min(WIDTH-1, Math.floor(WIDTH * (event.clientX - rect.left)/rect.width)))
    y = Math.max(0, Math.min(HEIGHT-1, Math.floor(HEIGHT * (event.clientY - rect.top)/rect.height)))
    isolated = null
    update()
  })
  scene.addEventListener('keydown', event => {
    const delta = new Map([['ArrowLeft',[-1,0]],['ArrowRight',[1,0]],['ArrowUp',[0,-1]],['ArrowDown',[0,1]]]).get(event.key)
    if (!delta) return
    event.preventDefault()
    x = Math.max(0,Math.min(WIDTH-1,x+delta[0]))
    y = Math.max(0,Math.min(HEIGHT-1,y+delta[1]))
    isolated = null
    update()
  })

  if (grayMode || shuffle) {
    const group = element(controls, 'label', 'slider')
    element(group, 'span', 'end', grayMode ? '彩色' : '原图')
    const range = element(group, 'input', 'range')
    range.type = 'range'
    range.min = '0'
    range.max = '100'
    range.value = '0'
    range.setAttribute('aria-label', grayMode ? '去色程度' : '像素交换进度')
    const end = element(group, 'span', 'end', grayMode ? '灰度' : '重排 0%')
    range.addEventListener('input', () => {
      const t = range.valueAsNumber / 100
      if (grayMode) {
        layers.forEach((layer,i) => {
          const rgb = RGB[i].map(channel => Math.round(channel*(1-t) + GRAY[i]*t))
          layer.setAttribute('fill', 'rgb(' + rgb.join(',') + ')')
        })
      } else {
        image = permutePixels(base, t)
        draw()
        update()
        end.textContent = '重排 ' + range.value + '%'
      }
    })
    if (shuffle) element(controls, 'span', 'constant', '计数不变')
  } else {
    element(controls, 'span', 'total', '共 ' + base.length.toLocaleString('zh-CN') + ' 个像素')
    const choices = element(controls, 'div', 'choices')
    const switches = ['数量','占比'].map((text,i) => {
      const btn = button(choices, 'choice', text, () => {
        fraction = i === 1
        switches.forEach((item,n) => item.setAttribute('aria-pressed', String(n === i)))
        update()
      })
      btn.setAttribute('aria-pressed', String(i === 0))
      return btn
    })
  }
  draw()
  update()
}

function seriesBoard(root, visual) {
  const panel = element(root, 'div', 'series')
  if (visual.labels.length > 7) panel.classList.add('pp-plot-dense')
  const current = element(panel, 'output', 'summary')
  current.setAttribute('aria-live','polite')
  const label = element(current, 'span', 'name')
  const count = element(current, 'strong', 'value')
  const refresh = chart(panel, visual, select)
  function select(i) {
    label.textContent = visual.labels[i]
    count.textContent = String(visual.values[i])
    refresh(i)
  }
  select(0)
}

function stepsBoard(root, {labels}) {
  const list = element(root, 'ol', 'steps')
  const steps = labels.map((label, i) => {
    const item = element(list, 'li', 'item')
    const target = button(item, 'step', undefined, () => activate(i))
    element(target, 'span', 'number', String(i + 1).padStart(2, '0'))
    element(target, 'span', 'description', label)
    return target
  })
  function activate(index) {
    steps.forEach((step,i) => {
      if (i === index) step.setAttribute('aria-current','step')
      else step.removeAttribute('aria-current')
      step.classList.toggle('pp-plot-past', i < index)
    })
  }
  activate(0)
}

/** Mount a validated visual without interpreting lesson text as markup. */
export function renderBoard(container, visual) {
  const root = element(container, 'div', 'root')
  switch (visual?.type) {
    case 'pixels': case 'histogram': case 'shuffle': sunsetBoard(root, visual.type); break
    case 'line': case 'bars': seriesBoard(root, visual); break
    case 'steps': stepsBoard(root, visual); break
    default: root.remove(); return () => {}
  }
  if (visual.caption) element(root, 'div', 'caption', visual.caption)
  // All event listeners belong to nodes in this subtree.
  return () => root.remove()
}
