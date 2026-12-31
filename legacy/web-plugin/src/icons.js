// Small line icons share a 24-unit grid. No remote fonts or image requests.
const paths = {
  book: 'M3 4q5-1 9 2 4-3 9-2v15q-5-1-9 2-4-3-9-2zM12 6v15',
  notes: 'M5 3h14v18H5zM9 8h6m-6 4h6m-6 4h4',
  upload: 'M12 16V3m-5 5 5-5 5 5M4 15v5h16v-5',
  download: 'M12 3v13m-5-5 5 5 5-5M4 15v5h16v-5',
  arrow: 'M4 12h16m-6-6 6 6-6 6',
  back: 'M20 12H4m6-6-6 6 6 6',
  next: 'm9 5 7 7-7 7',
  check: 'm4 12 5 5L20 6',
  ask: 'M21 11a9 8 0 0 1-9 8H9l-6 3 1.6-6A9 8 0 1 1 21 11M8 10h8m-8 4h5',
  close: 'm5 5 14 14M5 19 19 5',
  play: 'M6 4l13 8-13 8z',
  pause: 'M7 5v14M17 5v14',
  replay: 'M3 4v6h6M3 10a9 9 0 1 1 1 7',
  info: 'M12 21a9 9 0 1 1 0-18 9 9 0 1 1 0 18M12 11v5m0-9v.4',
  bulb: 'M9 21h6M9 17c0-4-4-4-4-9a7 7 0 0 1 14 0c0 5-4 5-4 9z',
  pen: 'm3 21 5-1L21 7l-4-4L4 16zM14 6l4 4',
  add: 'M5 12h14m-7-7v14',
}
export function icon(name) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
  for (const [attr, value] of Object.entries({ viewBox: '0 0 24 24', width: 18, height: 18, fill: 'none', stroke: 'currentColor', 'stroke-width': 1.8, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': true })) svg.setAttribute(attr, value)
  const path = document.createElementNS(svg.namespaceURI, 'path')
  path.setAttribute('d', paths[name])
  svg.append(path)
  return svg
}
