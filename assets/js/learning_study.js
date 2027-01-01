// Playback is stored by the server on the attempt, never in browser storage.
export const StudyPlayback = {
  mounted() {
    const media = this.el
    const attemptId = media.dataset.attemptId
    const lessonId = media.dataset.lessonId
    const blockId = media.dataset.blockId
    let lastSent = 0
    this.restore = () => {
      const position = Number(media.dataset.position)
      if (Number.isFinite(position) && position > 0 && Number.isFinite(media.duration)) {
        media.currentTime = Math.min(position, media.duration)
      }
    }
    this.save = () => {
      if (Number.isFinite(media.currentTime)) {
        this.pushEvent('study-playback', { attempt_id: attemptId, lesson_id: lessonId, block_id: blockId, position: String(media.currentTime) })
        lastSent = Date.now()
      }
    }
    this.tick = () => { if (Date.now() - lastSent >= 5000) this.save() }
    media.addEventListener('loadedmetadata', this.restore)
    media.addEventListener('timeupdate', this.tick)
    media.addEventListener('pause', this.save)
    media.addEventListener('ended', this.save)
    if (media.readyState >= 1) this.restore()
  },
  destroyed() {
    this.el.removeEventListener('loadedmetadata', this.restore)
    this.el.removeEventListener('timeupdate', this.tick)
    this.el.removeEventListener('pause', this.save)
    this.el.removeEventListener('ended', this.save)
  }
}
