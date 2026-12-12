const ParticipantJournal = {
  mounted() {
    this.el.addEventListener("submit", (event) => {
      event.preventDefault()
      const entry = this.el.querySelector("textarea")
      this.el.querySelector('[role="status"]').textContent = entry.value.trim()
        ? "Note saved for this visit."
        : "Write a note before saving."
    })
  },
}

export default { ParticipantJournal }
