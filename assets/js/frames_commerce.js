const CommerceCheckout = {
  mounted() {
    this.form = this.el.querySelector("[data-discount]")
    this.onSubmit = (event) => {
      event.preventDefault()
      const code = this.form.elements.code.value.trim().toUpperCase()
      const valid = code === "WALK10"
      this.el.querySelector("[data-discount-line]").hidden = !valid
      const total = valid ? "R314" : "R349"
      this.el.querySelector("[data-total]").textContent = total
      this.el
        .closest(".frame-preview")
        ?.querySelectorAll("[data-example-total]")
        .forEach((amount) => {
          amount.textContent = total
        })
      this.el.querySelector("[data-discount-message]").textContent = valid
        ? "Sample discount applied."
        : "Code not recognised. Try WALK10."
    }
    this.form.addEventListener("submit", this.onSubmit)
  },
  destroyed() {
    this.form.removeEventListener("submit", this.onSubmit)
  },
}

const CommerceMembership = {
  mounted() {
    this.button = this.el.querySelector("[data-membership-toggle]")
    this.onToggle = () => {
      const cancelled = this.button.dataset.cancelled !== "true"
      this.button.dataset.cancelled = String(cancelled)
      this.button.textContent = cancelled ? "Resume renewal" : "Cancel renewal"
      this.el.querySelector("[data-membership-status]").textContent = cancelled
        ? "Renewal cancelled"
        : "Active"
      this.el.querySelector("[data-membership-message]").textContent = cancelled
        ? "Example renewal cancelled. Access continues until 1 February 2027."
        : "Example renewal resumed. No account changes were made."
    }
    this.button.addEventListener("click", this.onToggle)
  },
  destroyed() {
    this.button.removeEventListener("click", this.onToggle)
  },
}

export default { CommerceCheckout, CommerceMembership }
