const EventsCarousel = {
  mounted() {
    const rail = this.el.querySelector("[data-rail]")
    const controller = new AbortController()
    this.controller = controller
    for (const [selector, direction] of [
      ["[data-prev]", -1],
      ["[data-next]", 1],
    ]) {
      this.el.querySelector(selector).addEventListener(
        "click",
        () => {
          const width = rail.firstElementChild?.getBoundingClientRect().width || rail.clientWidth
          rail.scrollBy({
            left: direction * (width + 16),
            behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth",
          })
        },
        { signal: controller.signal },
      )
    }
  },
  destroyed() {
    this.controller.abort()
  },
}

const EventsCountdown = {
  mounted() {
    const update = () => {
      const remaining = new Date(this.el.dataset.date).getTime() - Date.now()
      this.el.querySelector("[data-countdown]").textContent =
        remaining > 0
          ? `${Math.ceil(remaining / 86400000)} days until the sample event`
          : "The sample event date has passed."
    }
    update()
    this.timer = setInterval(update, 60000)
  },
  destroyed() {
    clearInterval(this.timer)
  },
}

const EventsSignup = {
  mounted() {
    this.submit = (event) => {
      event.preventDefault()
      this.el.querySelector("[role=status]").textContent =
        "Signup preview complete. No registration or email was sent."
    }
    this.el.addEventListener("submit", this.submit)
  },
  destroyed() {
    this.el.removeEventListener("submit", this.submit)
  },
}

const EventsStats = {
  mounted() {
    if (matchMedia("(prefers-reduced-motion: reduce)").matches || !("IntersectionObserver" in window)) return
    this.observer = new IntersectionObserver((entries) => {
      if (!entries.some((entry) => entry.isIntersecting)) return
      this.observer.disconnect()
      const start = performance.now()
      const values = [...this.el.querySelectorAll("[data-value]")]
      const tick = (now) => {
        const progress = Math.min((now - start) / 800, 1)
        for (const item of values)
          item.textContent =
            Math.round(Number(item.dataset.value) * progress).toLocaleString() + (item.dataset.suffix || "")
        if (progress < 1) this.animation = requestAnimationFrame(tick)
      }
      this.animation = requestAnimationFrame(tick)
    })
    this.observer.observe(this.el)
  },
  destroyed() {
    this.observer?.disconnect()
    cancelAnimationFrame(this.animation)
  },
}

export default { EventsCarousel, EventsCountdown, EventsSignup, EventsStats }
