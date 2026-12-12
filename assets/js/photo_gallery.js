// Scrolling stays native. Rebind after LiveView replaces slides or controls.
export const PhotoGallery = {
  mounted() {
    const track = this.el.querySelector(".photo-gallery__slides")
    const controls = this.el.querySelector(".photo-gallery__controls")
    if (!controls) return

    this.listeners = new AbortController()
    const {signal} = this.listeners
    const status = controls.querySelector("[role=status]")
    const count = track.children.length
    const current = () => Math.round(track.scrollLeft / track.clientWidth) || 0
    const announce = () => {
      const position = `${current() + 1} / ${count}`
      if (status.textContent !== position) status.textContent = position
    }
    controls.addEventListener("click", event => {
      const button = event.target.closest("button")
      if (!button) return
      const index = (current() + Number(button.dataset.step) + count) % count
      track.scrollTo({left: index * track.clientWidth})
    }, {signal})
    track.addEventListener("scroll", announce, {signal})
    controls.hidden = false
    announce()
  },
  updated() {
    this.listeners?.abort()
    this.mounted()
  },
  destroyed() {
    this.listeners?.abort()
  }
}
