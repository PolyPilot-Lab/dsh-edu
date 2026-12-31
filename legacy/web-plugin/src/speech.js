// Only enqueue one short sentence at a time. The board can show live captions
// without relying on the optional Web Speech "boundary" event.
export function createNarrator(update, warn, api = globalThis.speechSynthesis) {
  let current
  let paused = false
  let caption = ''
  function stop() {
    if (!current) return
    current = undefined
    if (paused) api.resume()
    paused = false
    api.cancel()
    update('idle')
  }
  function play(text, speed) {
    if (!api || !globalThis.SpeechSynthesisUtterance) {
      warn('当前浏览器不支持朗读，请使用系统浏览器打开课堂。')
      return
    }
    if (current) {
      paused = !paused
      if (paused) api.pause()
      else api.resume()
      update(paused ? 'paused' : 'playing', caption)
      return
    }
    const lines = text.replace(/\$([^$]+)\$/g, '$1').split(/(?<=[。！？!?\n])|(?<=\.)\s+/u)
      .flatMap(line => line.trim().match(/.{1,120}/gu) || [])
    const next = () => {
      current = undefined
      paused = false
      if (!lines.length) { update('idle'); return }
      if (api.speaking || api.pending) {
        update('idle')
        warn('当前有其他内容正在朗读，结束后可再试。')
        return
      }
      caption = lines.shift()
      const line = new SpeechSynthesisUtterance(caption)
      line.lang = /[\u3400-\u9fff]/u.test(text) ? 'zh-CN' : 'en-US'
      line.rate = speed
      const voice = api.getVoices().find(v => v.localService && v.lang.toLowerCase().startsWith(line.lang.slice(0, 2)))
      if (voice) line.voice = voice
      current = line
      line.onend = () => {
        if (current === line) next()
      }
      line.onerror = () => {
        if (current !== line) return
        current = undefined
        update('idle')
        warn('语音不可用，请检查系统的朗读语音。')
      }
      try {
        update('playing', caption)
        api.speak(line)
        if (api.paused) api.resume()
      } catch { line.onerror() }
    }
    next()
  }
  return { play, stop }
}
