const NavigationPreview = {
  mounted() {
    this.controller = new AbortController()
    const { signal } = this.controller
    this.el.addEventListener(
      "keydown",
      (event) => {
        if (event.key !== "Escape") return
        const menu = event.target.closest("details[open]")
        if (menu) {
          menu.open = false
          menu.querySelector("summary").focus()
        }
      },
      { signal },
    )
    document.addEventListener(
      "click",
      (event) => {
        for (const menu of this.el.querySelectorAll("details[open]")) {
          if (!menu.contains(event.target)) menu.open = false
        }
      },
      { signal },
    )
    const search = this.el.querySelector("form")
    if (search)
      search.onsubmit = (event) => {
        event.preventDefault()
        this.el.dispatchEvent(new CustomEvent("frame:navigate", { bubbles: true, detail: "explore_page" }))
        const input = document.querySelector("#discovery-query")
        if (!input) return
        input.value = search.querySelector("input").value
        input.dispatchEvent(new Event("input"))
      }
    this.onClick = (event) => {
      const button = event.target.closest("[data-lang]")
      if (!button || !this.el.contains(button)) return
      const language = button.dataset.lang
      this.el.querySelectorAll("[data-en][data-af]").forEach((item) => {
        item.textContent = item.dataset[language]
      })
      this.el.querySelectorAll("[data-lang]").forEach((item) => {
        item.setAttribute("aria-pressed", String(item.dataset.lang === language))
      })
      this.el.lang = language
    }
    this.el.addEventListener("click", this.onClick)
  },
  destroyed() {
    this.controller.abort()
    this.el.removeEventListener("click", this.onClick)
  },
}

export default { NavigationPreview }
