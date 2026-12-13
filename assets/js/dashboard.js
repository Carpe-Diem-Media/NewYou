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
