// Sample measurements never leave this hook or enter LiveView events.
export function measurement(text) {
  const value = text.trim().replace(",", ".")
  if (!/^\d+(\.\d+)?$/.test(value)) return null
  const number = Number(value)
  return number > 0 && Number.isFinite(number) ? number : null
}

export function bmi(heightCm, weightKg) {
  return weightKg / (heightCm / 100) ** 2
}

export const BmiPreview = {
  mounted() {
    const forms = this.el.querySelectorAll("form")
    const language = this.el.querySelector("select")
    language.onchange = () => {
      for (const form of forms) {
        form.hidden = form.lang !== language.value
        if (form.hidden) form.reset()
      }
    }

    for (const form of forms) {
      const {height, weight} = form.elements
      const output = form.querySelector("output")
      const format = new Intl.NumberFormat(form.lang, {
        minimumFractionDigits: 1, maximumFractionDigits: 1,
      })
      const mark = (field, invalid) => {
        const error = form.querySelector(`#${field.id}-error`)
        error.hidden = !invalid
        if (invalid) {
          field.setAttribute("aria-invalid", "true")
          field.setAttribute("aria-describedby", error.id)
        } else {
          field.removeAttribute("aria-invalid")
          field.removeAttribute("aria-describedby")
        }
      }

      form.oninput = event => {
        if (event.target !== height && event.target !== weight) return
        output.value = ""
        mark(event.target, false)
      }
      form.onreset = () => {
        output.value = ""
        mark(height, false)
        mark(weight, false)
      }
      form.onsubmit = event => {
        event.preventDefault()
        const cm = measurement(height.value)
        const kg = measurement(weight.value)
        mark(height, cm === null)
        mark(weight, kg === null)
        if (cm === null || kg === null) {
          output.value = ""
          return (cm === null ? height : weight).focus()
        }
        output.value = `${format.format(bmi(cm, kg))} kg/m²`
      }
    }
    this.el.querySelector("fieldset").disabled = false
  },
}
