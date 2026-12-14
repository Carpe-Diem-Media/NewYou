const FrameChoices = {
  mounted() {
    const root = this.el
    const steps = [...root.querySelectorAll("fieldset")]
    const status = root.querySelector("[role=status]")
    const next = root.querySelector("[data-next]")
    const finish = root.querySelector("a")
    const back = root.querySelector("[data-back]")
    const resume = root.querySelector("[data-resume]")
    const actions = root.querySelector(".site-flow__actions")
    let index = 0
    const update = () => {
      const answered = steps[index].querySelector(":checked")
      steps.forEach((step, i) => (step.hidden = i !== index))
      root.querySelector("progress").value = index + 1
      status.textContent = `Question ${index + 1} of ${steps.length}`
      back.disabled = index === 0
      next.disabled = !answered
      next.hidden = Boolean(answered && index === steps.length - 1)
      finish.hidden = !next.hidden
      resume.hidden = true
      actions.hidden = false
    }
    root.onchange = update
    next.onclick = () => {
      index++
      update()
      steps[index].querySelector("input").focus()
    }
    back.onclick = () => {
      index--
      update()
      steps[index].querySelector("input").focus()
    }
    root.querySelector("[data-save]").onclick = () => {
      status.textContent = "Your choices are saved in this preview until you reload."
      steps[index].hidden = actions.hidden = true
      resume.hidden = false
      resume.focus()
    }
    resume.onclick = () => {
      update()
      steps[index].querySelector("input").focus()
    }
    update()
  },
}

const FrameFeedback = {
  mounted() {
    const root = this.el
    const status = root.querySelector("[role=status]")
    const notice = root.querySelector(".site-notice")
    root.onclick = (event) => {
      const button = event.target.closest("button")
      if (!button) return
      const data = button.dataset
      if ("dismiss" in data) notice.hidden = true
      if ("banner" in data) notice.hidden = false
      if ("toast" in data) {
        clearTimeout(this.timer)
        status.hidden = false
        this.timer = setTimeout(() => (status.hidden = true), 3500)
      }
      if ("resend" in data) status.textContent = "Preview only. No email was sent."
      if (data.dialog) {
        const dialog = root.querySelector('[data-modal="' + data.dialog + '"]')
        dialog.returnValue = ""
        dialog.onclose = () => {
          if (dialog.returnValue === "yes") status.textContent = "Place confirmed in this preview."
        }
        dialog.showModal()
      }
    }
    root.onsubmit = (event) => {
      if (event.target.closest("dialog")) return
      event.preventDefault()
      if (event.target.hasAttribute("data-signup")) {
        event.target.reset()
        root.dispatchEvent(new CustomEvent("frame:navigate", { bubbles: true, detail: "verification" }))
      } else status.textContent = "Preferences saved for this preview only."
    }
  },
  destroyed() {
    clearTimeout(this.timer)
  },
}

export default { FrameChoices, FrameFeedback }
