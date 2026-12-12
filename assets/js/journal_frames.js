export const ContactPreview = {
  mounted() {
    const status = this.el.querySelector("[role=status]")
    this.el.onsubmit = event => {
      event.preventDefault()
      this.el.reset()
      status.textContent = "Preview only. Your message wasn’t sent."
    }
    this.el.oninput = () => { status.textContent = "" }
  },
  destroyed() {
    this.el.onsubmit = this.el.oninput = null
  }
}

export const ArticleGuide = {
  mounted() {
    const controller = new AbortController()
    const {signal} = controller
    const rail = this.el.querySelector("aside")
    const buttons = [...rail.querySelectorAll("button[aria-controls]")]
    const links = [...rail.querySelectorAll("nav a")]
    const chapters = links.map(link => this.el.querySelector(link.hash))
    let open
    const toggle = button => {
      open = button === open ? null : button
      for (const item of buttons) {
        item.setAttribute("aria-expanded", item === open)
        document.getElementById(item.getAttribute("aria-controls")).classList.toggle("is-open", item === open)
      }
    }

    for (const button of buttons) {
      button.addEventListener("click", () => toggle(button), {signal})
    }
    rail.addEventListener("click", event => {
      if (event.target.closest("a")) toggle(null)
    }, {signal})
    document.addEventListener("click", event => {
      if (open && !rail.contains(event.target)) toggle(null)
    }, {signal})
    document.addEventListener("keydown", event => {
      if (open && event.key === "Escape") {
        open.focus()
        toggle(null)
      }
    }, {signal})

    let current
    const markChapter = () => {
      if (!this.el.offsetWidth) return
      const last = this.el.getBoundingClientRect().bottom <= window.innerHeight + 1
      const index = last ? links.length - 1 : chapters.findLastIndex(el => el.getBoundingClientRect().top <= 64)
      const active = links[index]
      if (active === current) return
      current?.removeAttribute("aria-current")
      current = active
      current?.setAttribute("aria-current", "location")
    }
    window.addEventListener("scroll", markChapter, {signal, passive: true})
    const observer = new ResizeObserver(markChapter)
    observer.observe(this.el)
    this.cleanup = () => {
      controller.abort()
      observer.disconnect()
    }
  },
  destroyed() { this.cleanup() }
}
