// Keep pasted examples literal even when the editor contains Elixir interpolation.
const literal = value => JSON.stringify(value).replaceAll("#{", "\\#{")

export const FrameLibrary = {
  mounted() {
    const find = selector => this.el.querySelector(selector)
    const buttons = [...this.el.querySelectorAll("[data-frame]")]
    const stage = find(".frames__stage")
    const iframe = find("iframe")
    const status = find("[data-status]")
    const code = find("code")
    const dark = find("[data-dark]")
    const controller = new AbortController()
    const {signal} = controller
    let selected = buttons[0]
    let editor = find("[data-editor]")
    let preview

    const resize = () => {
      if (!preview || !iframe.offsetWidth) return
      const scale = Math.min(1, stage.clientWidth / iframe.offsetWidth)
      // The article needs a scrolling viewport for its sticky rail and bottom menu.
      const height = selected.dataset.frame === "patel_article"
        ? Math.min(preview.offsetHeight, Math.round(window.innerHeight * .78 / scale), 900)
        : preview.offsetHeight
      iframe.style.transform = "scale(" + scale + ")"
      iframe.style.height = height + "px"
      stage.style.height = Math.ceil(height * scale) + "px"
      find("[data-dimensions]").textContent = iframe.offsetWidth + " px · " + Math.round(scale * 100) + "%"
    }
    const observer = new ResizeObserver(resize)
    observer.observe(stage)
    window.addEventListener("resize", resize, {signal})

    const render = () => {
      const sample = preview?.querySelector("[data-example=" + selected.dataset.frame + "]")
      const values = {}
      for (const input of editor.querySelectorAll("[data-target]")) {
        const target = sample?.querySelector(input.dataset.target)
        values[input.name] = input.value
        if (input.tagName === "SELECT") {
          const alt = input.selectedOptions[0].dataset.alt
          values[input.name.replace("image", "alt")] = alt
          if (target) {
            if (target.getAttribute("src") !== input.value) target.src = input.value
            if (target.alt && target.alt !== alt) target.alt = alt
          }
        } else if (target?.tagName === "VIDEO") {
          if (target.getAttribute("src") !== input.value) target.src = input.value
        } else if (target) {
          target.textContent = input.value
          if (target.matches(".field-guide__story section h3")) {
            sample.querySelector('nav a[href="#' + target.parentElement.id + '"]').textContent = input.value
          }
        }
      }
      code.textContent = editor.querySelector("[data-template]").textContent
        .replace(/\{@(\w+)\}/g, (_, key) => "{" + literal(values[key]) + "}")
      status.textContent = ""
      resize()
    }
    const select = button => {
      preview?.querySelector("dialog[open]")?.close()
      preview?.querySelectorAll("video").forEach(video => video.pause())
      iframe.contentWindow?.scrollTo(0, 0)
      selected = button
      for (const item of buttons) item.setAttribute("aria-pressed", item === button)
      find("[data-name]").textContent = button.querySelector("[data-label]").textContent
      editor.hidden = true
      editor = find("[data-editor=" + button.dataset.frame + "]")
      editor.hidden = false
      for (const example of preview?.children || []) {
        example.hidden = example.dataset.example !== button.dataset.frame
      }
      render()
    }
    const connect = () => {
      const root = iframe.contentDocument?.querySelector(".frame-preview")
      if (!root || preview === root) return
      if (preview) observer.unobserve(preview)
      preview = root
      observer.observe(preview)
      preview.dataset.dark = dark.getAttribute("aria-pressed")
      preview.addEventListener("click", event => {
        const anchor = event.target.closest("a[href^='#']")
        if (!anchor) return
        const example = preview.querySelector(anchor.hash)?.closest("[data-example]")
        if (!example || example.contains(anchor)) return
        event.preventDefault()
        find("[type=search]").value = ""
        find("[data-category-filter]").value = ""
        for (const button of buttons) button.hidden = false
        find("[data-empty]").hidden = true
        select(buttons.find(button => button.dataset.frame === example.dataset.example))
      }, {signal})
      select(selected)
    }
    iframe.addEventListener("load", connect, {signal})
    connect()
    if (!preview) render()

    this.el.addEventListener("input", event => {
      if (editor.contains(event.target)) return render()
      const query = find("[type=search]").value.trim().toLowerCase()
      const category = find("[data-category-filter]").value
      for (const button of buttons) {
        button.hidden = (category && category !== button.dataset.category) ||
          !button.textContent.toLowerCase().includes(query)
      }
      const first = buttons.find(button => !button.hidden)
      find("[data-empty]").hidden = Boolean(first)
      if (first && selected.hidden) select(first)
    }, {signal})

    this.el.addEventListener("click", async event => {
      const button = event.target.closest("button")
      if (!button) return
      if (button.dataset.frame) select(button)
      if (button.dataset.width) {
        stage.dataset.size = button.dataset.width
        for (const item of this.el.querySelectorAll("[data-width]")) {
          item.setAttribute("aria-pressed", item === button)
        }
        resize()
      }
      if (button === dark) {
        dark.setAttribute("aria-pressed", dark.getAttribute("aria-pressed") !== "true")
        if (preview) preview.dataset.dark = dark.getAttribute("aria-pressed")
      }
      if (button.hasAttribute("data-reset")) {
        for (const input of editor.querySelectorAll("input, textarea")) input.value = input.defaultValue
        for (const option of editor.querySelectorAll("option")) option.selected = option.defaultSelected
        render()
      }
      if (button.hasAttribute("data-copy")) {
        try {
          await navigator.clipboard.writeText(code.textContent)
          status.textContent = "HEEx copied"
        } catch {
          find("details").open = true
          window.getSelection().selectAllChildren(code)
          status.textContent = "Source selected. Copy with Ctrl+C or ⌘C."
        }
      }
    }, {signal})
    if (window.matchMedia("(width < 744px)").matches) find("[data-width=phone]").click()
    this.cleanup = () => {
      controller.abort()
      observer.disconnect()
    }
  },
  destroyed() { this.cleanup() }
}

export const EmailPreview = {
  mounted() {
    const status = this.el.querySelector("[role=status]")
    this.el.onsubmit = event => {
      event.preventDefault()
      this.el.reset()
      status.textContent = "Valid email format. This preview didn’t send or save your address."
    }
    this.el.oninput = () => { status.textContent = "" }
  },
  destroyed() {
    this.el.onsubmit = this.el.oninput = null
  }
}
