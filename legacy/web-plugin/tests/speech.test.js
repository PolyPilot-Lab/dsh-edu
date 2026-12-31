import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createNarrator } from '../src/speech.js'

function setup(t) {
  const previous = globalThis.SpeechSynthesisUtterance
  globalThis.SpeechSynthesisUtterance = class { constructor(text) { this.text = text } }
  t.after(() => {
    if (previous) globalThis.SpeechSynthesisUtterance = previous
    else delete globalThis.SpeechSynthesisUtterance
  })
  const utterances = [], warnings = [], states = []
  const api = {
    speak: line => utterances.push(line),
    cancel() { this.cancelled = true },
    resume() { this.paused = false },
    pause() { this.paused = true },
    getVoices: () => [{lang:'zh-CN', localService: true}],
  }
  const narrator = createNarrator((...args) => states.push(args), msg => warnings.push(msg), api)
  return { narrator, api, states, utterances, warnings }
}

test('captions follow sentence completion, pause and resume without skipping', t => {
  const { narrator, api, states, utterances } = setup(t)
  narrator.play('看这幅图。为什么？', 1.25)
  assert.equal(utterances[0].rate, 1.25)
  assert.equal(utterances[0].voice.lang, 'zh-CN')
  narrator.play()
  assert.deepEqual(states.at(-1), ['paused','看这幅图。'])
  narrator.play()
  assert.equal(api.paused, false)
  utterances[0].onend()
  assert.deepEqual(states.at(-1), ['playing','为什么？'])
  utterances[1].onend()
  assert.deepEqual(states.at(-1), ['idle'])
})
test('changing chapters discards late speech callbacks and leaves unrelated playback alone', t => {
  const { narrator, api, states, utterances, warnings } = setup(t)
  api.speaking = true
  narrator.play('one', 1)
  narrator.stop()
  assert.equal(api.cancelled, undefined)
  assert.equal(warnings.length, 1)
  api.speaking = false
  narrator.play('one. two.', 1)
  narrator.stop()
  utterances[0].onend()
  utterances[0].onerror()
  assert.equal(utterances.length, 1)
  assert.deepEqual(states.at(-1), ['idle'])
})
