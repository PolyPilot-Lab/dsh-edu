// A unit square tracks the board as it resizes. Stroke width stays in CSS pixels.
export function addInk(container) {
  const svg = tag => container.ownerDocument.createElementNS('http://www.w3.org/2000/svg', tag)
  const layer = svg('svg')
  layer.setAttribute('class', 'pp-ink')
  layer.setAttribute('viewBox', '0 0 1000 1000')
  layer.setAttribute('preserveAspectRatio', 'none')
  layer.setAttribute('aria-hidden', 'true')
  Object.assign(layer.style, {
    position: 'absolute', inset: '0', zIndex: '5', width: '100%', height: '100%',
    display: 'block', overflow: 'hidden', touchAction: 'none', userSelect: 'none',
    pointerEvents: 'none', cursor: 'crosshair',
  })
  container.append(layer)

  let enabled = false
  let stroke = null

  function draw(event) {
    if (!stroke || stroke.id !== event.pointerId) return
    const rect = layer.getBoundingClientRect()
    if (!rect.width || !rect.height) return
    const samples = event.getCoalescedEvents?.()
    for (const sample of samples?.length ? samples : [event]) {
      const point = layer.createSVGPoint()
      point.x = (sample.clientX - rect.left) * 1000 / rect.width
      point.y = (sample.clientY - rect.top) * 1000 / rect.height
      stroke.points.appendItem(point)
    }
  }

  function start(event) {
    if (!enabled || stroke || event.button !== 0) return
    event.preventDefault()
    event.stopPropagation()
    layer.setPointerCapture(event.pointerId)
    const line = svg('polyline')
    line.setAttribute('fill', 'none')
    line.setAttribute('stroke', '#e84e26')
    line.setAttribute('stroke-width', '3')
    line.setAttribute('stroke-linecap', 'round')
    line.setAttribute('stroke-linejoin', 'round')
    line.setAttribute('vector-effect', 'non-scaling-stroke')
    layer.append(line)
    stroke = { id: event.pointerId, points: line.points }
    draw(event)
  }

  function stop(event) {
    if (!stroke || (event && event.pointerId !== stroke.id)) return
    if (event?.type === 'pointerup') draw(event)
    const { id } = stroke
    stroke = null
    if (layer.hasPointerCapture(id)) layer.releasePointerCapture(id)
  }

  const listeners = {
    pointerdown: start,
    pointermove: draw,
    pointerup: stop,
    pointercancel: stop,
    lostpointercapture: stop,
    click: event => event.stopPropagation(),
  }
  for (const [name, handler] of Object.entries(listeners)) layer.addEventListener(name, handler)

  function clear() {
    stop()
    layer.replaceChildren()
  }

  return {
    toggle() {
      stop()
      enabled = !enabled
      layer.style.pointerEvents = enabled ? 'auto' : 'none'
      return enabled
    },
    clear,
    destroy() {
      clear()
      for (const [name, handler] of Object.entries(listeners)) layer.removeEventListener(name, handler)
      layer.remove()
    },
  }
}
