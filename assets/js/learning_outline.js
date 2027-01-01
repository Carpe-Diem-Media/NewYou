// The server owns the outline. A completed pointer drag sends one validated move.
export const LearningOutline = {
  mounted() {
    this.onPointerDown = (event) => {
      const handle = event.target.closest('[data-outline-handle]')
      if (!handle || event.button !== 0) return
      const row = handle.closest('[data-outline-id]')
      this.drag = { id: row.dataset.outlineId, kind: row.dataset.outlineKind, pointer: event.pointerId }
      handle.setPointerCapture(event.pointerId)
      handle.classList.add('is-dragging')
      event.preventDefault()
    }
    this.onPointerUp = (event) => {
      if (!this.drag || this.drag.pointer !== event.pointerId) return
      const target = document.elementFromPoint(event.clientX, event.clientY)?.closest('[data-outline-id]')
      const drag = this.drag
      this.clearDrag()
      if (!target || target.dataset.outlineKind !== drag.kind || target.dataset.outlineId === drag.id) return
      const after = event.clientY > target.getBoundingClientRect().top + target.offsetHeight / 2
      this.pushEvent('editor-move', {
        id: drag.id,
        target_id: target.dataset.outlineParent,
        position: String(Number(target.dataset.outlinePosition) + (after ? 1 : 0))
      })
    }
    this.clearDrag = () => {
      this.el.querySelectorAll('.is-dragging').forEach((el) => el.classList.remove('is-dragging'))
      this.drag = null
    }
    this.el.addEventListener('pointerdown', this.onPointerDown)
    this.el.addEventListener('pointerup', this.onPointerUp)
    this.el.addEventListener('pointercancel', this.clearDrag)
  },
  destroyed() {
    this.el.removeEventListener('pointerdown', this.onPointerDown)
    this.el.removeEventListener('pointerup', this.onPointerUp)
    this.el.removeEventListener('pointercancel', this.clearDrag)
  }
}

// LiveView changes screens in place. Move focus only when the destination changes.
export const LearningWorkspace = {
  mounted() {
    this.screen = this.el.dataset.screen
    this.step = this.el.dataset.step
    this.syncRequiredErrors()
  },
  updated() {
    this.syncRequiredErrors()
    const {screen, step} = this.el.dataset
    if (screen === this.screen && step === this.step) return
    this.screen = screen
    this.step = step
    this.el.querySelector("#workspace")?.focus({preventScroll: true})
    window.scrollTo({top: 0, behavior: "instant"})
  },
  // Preserve browser-owned text values yet update server-owned error associations.
  syncRequiredErrors() {
    this.el.querySelectorAll("input[data-required-error]").forEach((input) => {
      if (input.dataset.requiredError === "true") {
        input.setAttribute("aria-describedby", "learning-error")
        input.setAttribute("aria-invalid", "true")
      } else {
        input.removeAttribute("aria-describedby")
        input.removeAttribute("aria-invalid")
      }
    })
  },
}
