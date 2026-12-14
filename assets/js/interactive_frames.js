import {enableSlideDrag} from "./slide_drag"

export const AccountPreview = {
  mounted() {
    const form = this.el
    const status = form.querySelector("[role=status]")
    form.onsubmit = event => {
      event.preventDefault()
      form.reset()
      status.textContent = {
        login: "Login preview complete. No sign-in took place.",
        lost: "Reset link preview complete. No email was sent.",
        reset: "Reset preview complete. No password was changed."
      }[form.dataset.mode]
    }
    form.oninput = () => { status.textContent = "" }
  },
  destroyed() {
    this.el.onsubmit = this.el.oninput = null
  }
}

export const RomeoCards = {
  mounted() {
    const cards = [...this.el.children]
    const controller = new AbortController()
    const {signal} = controller
    const expand = active => {
      for (const card of cards) card.setAttribute("aria-expanded", card === active)
    }
    for (const card of cards) {
      card.addEventListener("pointerenter", event => {
        if (event.pointerType === "mouse") expand(card)
      }, {signal})
      card.addEventListener("focus", () => expand(card), {signal})
      card.addEventListener("click", () => expand(card), {signal})
    }
    this.el.addEventListener("pointerleave", event => {
      if (event.pointerType === "mouse") expand(this.el.querySelector(":focus-visible"))
    }, {signal})
    this.el.addEventListener("focusout", event => {
      if (!this.el.contains(event.relatedTarget)) expand(null)
    }, {signal})
    this.el.addEventListener("keydown", event => {
      const index = cards.indexOf(event.target)
      const next = {ArrowLeft: index - 1, ArrowRight: index + 1, Home: 0, End: cards.length - 1}[event.key]
      if (event.key === "Escape") expand(null)
      if (typeof next !== "number") return
      event.preventDefault()
      cards[(next + cards.length) % cards.length].focus({preventScroll: true})
    }, {signal})
    this.cleanup = () => controller.abort()
  },
  destroyed() { this.cleanup() }
}

export const FrameSlider = {
  mounted() {
    const track = this.el.querySelector("ol")
    const previous = this.el.querySelector('[data-step="-1"]')
    const next = this.el.querySelector('[data-step="1"]')
    const status = this.el.querySelector("[role=status]")
    const controller = new AbortController()
    const {signal} = controller
    const width = () => track.firstElementChild.getBoundingClientRect().width
    const advance = step => track.scrollBy({left: step * width()})
    enableSlideDrag(track, signal, index => track.scrollTo({left: index * width()}))
    const update = () => {
      if (!track.clientWidth) return
      const size = width()
      const first = Math.round(track.scrollLeft / size) + 1
      const last = Math.min(track.children.length, Math.round((track.scrollLeft + track.clientWidth) / size))
      const range = first === last ? String(first) : first + "–" + last
      const label = range + " / " + track.children.length
      if (status.textContent !== label) status.textContent = label
      previous.disabled = track.scrollLeft <= 1
      next.disabled = track.scrollLeft + track.clientWidth >= track.scrollWidth - 1
    }
    this.el.addEventListener("click", event => {
      const button = event.target.closest("[data-step]")
      if (button) advance(Number(button.dataset.step))
    }, {signal})
    track.addEventListener("keydown", event => {
      if (!["ArrowLeft", "ArrowRight"].includes(event.key)) return
      event.preventDefault()
      advance(event.key === "ArrowRight" ? 1 : -1)
    }, {signal})
    track.addEventListener("scroll", update, {signal})
    const observer = new ResizeObserver(update)
    observer.observe(track)
    this.cleanup = () => {
      controller.abort()
      delete track.dataset.dragging
      observer.disconnect()
    }
  },
  destroyed() { this.cleanup() }
}
