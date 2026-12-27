export const DashboardDetail = {
  mounted() {
    this.trigger = document.activeElement
    this.el.addEventListener("cancel", event => {
      event.preventDefault()
      this.pushEvent("close", {})
    })
    this.el.showModal()
  },
  destroyed() {
    this.trigger?.focus()
  },
}

// Operations rows are fictional and already rendered. Typed text stays in
// the browser and is not included in LiveView events, URLs or diagnostics.
export const DashboardPreviewSearch = {
  mounted() {
    this.query = ""
    this.onInput = event => {
      if (!event.target.matches("[data-preview-search]")) return
      this.query = event.target.value
      this.applySearch()
    }
    this.el.addEventListener("input", this.onInput)
    this.applySearch()
  },
  updated() {
    this.applySearch()
  },
  destroyed() {
    this.el.removeEventListener("input", this.onInput)
  },
  applySearch() {
    const input = this.el.querySelector("[data-preview-search]")
    if (input.value !== this.query) input.value = this.query
    const query = this.query.trim().toLowerCase()
    let any = false
    for (const row of this.el.querySelectorAll("[data-preview-results] tbody tr")) {
      const contents = Array.from(row.cells, cell => cell.textContent.trim()).join(" ")
      row.hidden = !contents.toLowerCase().includes(query)
      any ||= !row.hidden
    }
    const region = this.el.querySelector("[data-preview-results]")
    if (region) region.hidden = !any
    this.el.querySelector("[data-preview-no-matches]").hidden = any
  },
}
