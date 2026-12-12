import {enableSlideDrag} from "./slide_drag"

export const PhotoGallery = {
  mounted() {
    const gallery = this.el
    const track = gallery.querySelector(".photo-gallery__slides")
    const controls = gallery.querySelector(".photo-gallery__controls")
    if (!controls) return

    const controller = new AbortController()
    const {signal} = controller
    const status = controls.querySelector("[role=status]")
    const thumbs = gallery.querySelector(".photo-gallery__thumbs")
    const buttons = [...thumbs.children]
    const count = buttons.length
    const current = () => Math.round(track.scrollLeft / track.clientWidth) || 0
    let active = -1

    const announce = () => {
      const index = Math.max(0, Math.min(count - 1, current()))
      if (active === index) return
      buttons[active]?.removeAttribute("aria-current")
      active = index
      const button = buttons[index]
      button.setAttribute("aria-current", "true")
      status.textContent = (index + 1) + " / " + count
      // Scroll only the thumbnail strip, never the surrounding page.
      const left = button.offsetLeft
      if (left < thumbs.scrollLeft || left + button.offsetWidth > thumbs.scrollLeft + thumbs.clientWidth) {
        thumbs.scrollLeft = left - (thumbs.clientWidth - button.offsetWidth) / 2
      }
    }
    const show = index => {
      const position = (index + count) % count
      track.scrollTo({left: position * track.clientWidth})
    }
    controls.addEventListener("click", event => {
      const button = event.target.closest("[data-step]")
      if (button) show(current() + Number(button.dataset.step))
    }, {signal})
    thumbs.addEventListener("click", event => {
      const button = event.target.closest("[data-slide]")
      if (button) show(Number(button.dataset.slide))
    }, {signal})
    gallery.addEventListener("keydown", event => {
      if (event.altKey || event.ctrlKey || event.metaKey) return
      const index = {ArrowLeft: current() - 1, ArrowRight: current() + 1, Home: 0, End: count - 1}[event.key]
      if (typeof index !== "number") return
      event.preventDefault()
      show(index)
      if (thumbs.contains(event.target)) buttons[(index + count) % count].focus({preventScroll: true})
    }, {signal})

    enableSlideDrag(track, signal, show)
    track.addEventListener("scroll", announce, {signal})

    const expand = controls.querySelector("[data-fullscreen]")
    if (expand && document.fullscreenEnabled) {
      const sync = () => expand.setAttribute("aria-pressed", document.fullscreenElement === gallery)
      expand.hidden = false
      expand.addEventListener("click", async () => {
        try {
          if (document.fullscreenElement === gallery) await document.exitFullscreen()
          else await gallery.requestFullscreen()
        } catch {
          // An embedding browser may decline fullscreen even with the API available.
          expand.hidden = true
        }
      }, {signal})
      document.addEventListener("fullscreenchange", sync, {signal})
      sync()
    }

    // The frame editor swaps photos in place without a LiveView patch.
    const syncPhotos = () => {
      buttons.forEach((button, i) => {
        const image = track.children[i].querySelector("img")
        const thumb = button.querySelector("img")
        if (thumb.src !== image.src) thumb.src = image.src
        button.setAttribute("aria-label", [(i + 1) + " / " + count, image.alt].filter(Boolean).join(", "))
      })
    }
    const photos = new MutationObserver(syncPhotos)
    photos.observe(track, {subtree: true, attributeFilter: ["src", "alt"]})
    controls.hidden = false
    thumbs.hidden = false
    syncPhotos()
    announce()
    this.cleanup = () => {
      photos.disconnect()
      controller.abort()
      delete track.dataset.dragging
    }
  },
  updated() {
    this.cleanup?.()
    this.mounted()
  },
  destroyed() {
    this.cleanup?.()
  }
}
