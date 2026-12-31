import assert from 'node:assert/strict'
import test from 'node:test'
import { chartScale, histogram, permutePixels, sunsetPixels } from '../src/board.js'
import { sampleLesson } from '../src/sample.js'
import { validateLesson } from '../src/engine.js'

test('sample chapters use the same 8-bin image, with every bin represented', () => {
  const lesson = validateLesson(sampleLesson)
  assert.deepEqual(lesson.chapters.map(item => item.visual.type), ['pixels', 'histogram', 'shuffle'])
  const image = sunsetPixels()
  assert.equal(image.length, 96 * 64)
  const bins = histogram(image)
  assert.equal(bins.length, 8)
  assert.ok(bins.every(n => n > 0))
  assert.equal(bins.reduce((a, b) => a + b), image.length)
})

test('every slider position preserves the histogram and returns to the same image', () => {
  const image = sunsetPixels()
  const bins = histogram(image)
  for (let i = 0; i <= 100; i++) {
    assert.deepEqual(histogram(permutePixels(image, i / 100)), bins)
  }
  assert.notDeepEqual(permutePixels(image, 1), image)
  assert.deepEqual(permutePixels(image, .48), permutePixels(sunsetPixels(), .48))
  assert.deepEqual(permutePixels(image, 0), sunsetPixels())
  assert.deepEqual(image, sunsetPixels())
})

test('plot coordinates fit the frame for zero, negative and extreme series', () => {
  for (const series of [[0, 0], [-4, -2], [1, 1], [-5, 4], [0, Number.MIN_VALUE],
    [-Number.MAX_VALUE, 0, Number.MAX_VALUE]]) {
    const scale = chartScale(series)
    assert.ok(scale.ticks.every(Number.isFinite))
    const values = [...series, 0].sort((a,b) => a - b)
    const positions = values.map(scale.y)
    assert.ok(positions.every(y => y >= 0 && y <= 1))
    assert.deepEqual(positions, [...positions].sort((a,b) => b - a))
  }
})
