import assert from 'node:assert/strict'
import { StudyPlayback } from '../../assets/js/learning_study.js'

const listeners = new Map()
const sent = []
const media = {
  dataset: { attemptId: 'attempt-1', lessonId: 'lesson-1', blockId: 'video-1', position: '12.5' },
  duration: 10,
  currentTime: 0,
  readyState: 1,
  addEventListener(name, fn) { listeners.set(name, fn) },
  removeEventListener(name, fn) { if (listeners.get(name) === fn) listeners.delete(name) }
}
const hook = { el: media, pushEvent: (event, params) => sent.push({ event, params }) }
StudyPlayback.mounted.call(hook)
assert.equal(media.currentTime, 10)
media.dataset.lessonId = 'other'
media.currentTime = 7
listeners.get('pause')()
assert.deepEqual(sent[0], { event: 'study-playback', params: { attempt_id: 'attempt-1', lesson_id: 'lesson-1', block_id: 'video-1', position: '7' } })
StudyPlayback.destroyed.call(hook)
assert.equal(listeners.size, 0)
