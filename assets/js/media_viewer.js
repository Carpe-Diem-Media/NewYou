export const MediaViewer = {
  mounted() {
    const controller = new AbortController()
    const {signal} = controller
    const dialog = this.el.querySelector("dialog")
    const video = dialog.querySelector("video")
    const viewer = dialog.querySelector("img")
    const status = dialog.querySelector("[role=status]")
    let current = 0

    const show = index => {
      const photos = this.el.querySelectorAll("[data-photo]")
      current = (index + photos.length) % photos.length
      viewer.src = photos[current].src
      viewer.alt = photos[current].alt
      status.textContent = (current + 1) + " / " + photos.length
    }
    this.el.addEventListener("click", event => {
      const button = event.target.closest("[data-open]")
      if (!button) return
      if (viewer) show(Number(button.querySelector("img").dataset.photo) - 1)
      dialog.showModal()
      // Keep the native controls available if the browser declines playback.
      video?.play().catch(() => {})
    }, {signal})
    dialog.addEventListener("close", () => video?.pause(), {signal})
    dialog.addEventListener("click", event => {
      if (event.target === dialog) dialog.close()
      const step = event.target.closest("[data-step]")
      if (step) show(current + Number(step.dataset.step))
    }, {signal})

    if (viewer) {
      dialog.addEventListener("keydown", event => {
        if (event.key === "ArrowLeft") show(current - 1)
        if (event.key === "ArrowRight") show(current + 1)
      }, {signal})
      let start
      viewer.addEventListener("touchstart", event => {
        start = event.touches.length === 1 ? event.touches[0] : null
      }, {signal})
      viewer.addEventListener("touchend", event => {
        if (!start) return
        const dx = event.changedTouches[0].clientX - start.clientX
        const dy = event.changedTouches[0].clientY - start.clientY
        if (Math.abs(dx) > Math.max(40, Math.abs(dy))) show(current - Math.sign(dx))
      }, {signal})
    }
    this.cleanup = () => controller.abort()
  },
  destroyed() { this.cleanup() }
}
