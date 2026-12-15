// Compose with the mounted sections so hooks, form state and IDs stay unique.
function catalogue(root, navigate, signal) {
  const pages = JSON.parse(root.dataset.pages)
  const items = new Map([...root.children].map(node => [node.dataset.example, node]))
  const view = root.ownerDocument.defaultView
  function show(id) {
    if (!Object.hasOwn(pages, id) && !items.has(id)) id = "home"
    const parts = Object.hasOwn(pages, id) ? pages[id] : [id]
    root.querySelectorAll("dialog[open]").forEach(dialog => dialog.close())
    root.querySelectorAll("video").forEach(video => video.pause())
    root.querySelectorAll(".site-nav details[open]").forEach(menu => menu.open = false)
    for (const item of items.values()) item.hidden = true
    if (parts.length > 1) root.dataset.page = id
    else delete root.dataset.page
    for (const part of parts) {
      const item = items.get(part)
      root.append(item)
      item.hidden = false
    }
    view.scrollTo(0, 0)
    return parts
  }
  root.addEventListener("frame:navigate", event => navigate(event.detail), {signal})
  root.addEventListener("click", event => {
    const anchor = event.target.closest('a[href^="#"]')
    if (!anchor || event.defaultPrevented || event.ctrlKey || event.metaKey) return
    const hash = anchor.hash.slice(1)
    const target = root.ownerDocument.getElementById(hash)
    const item = target?.closest("[data-example]")
    const id = item?.dataset.example || hash.replace(/^frame-/, "")
    if (!item && !Object.hasOwn(pages, id)) return
    event.preventDefault()
    anchor.closest("dialog")?.close()
    root.querySelectorAll(".site-nav details[open]").forEach(menu => menu.open = false)
    if (item && !item.hidden) {
      target.scrollIntoView()
      if (target.hasAttribute("tabindex")) target.focus({preventScroll: true})
    }
    else navigate(id)
  }, {signal})
  return show
}

export const FramePreview = {
  mounted() {
    if (window !== window.parent) {
      window.frameElement?.dispatchEvent(new Event("frame:ready"))
      return
    }
    this.controller = new AbortController()
    const {signal} = this.controller
    const show = catalogue(this.el, id => window.location.hash = id, signal)
    const follow = () => show(window.location.hash.slice(1).replace(/^frame-/, ""))
    window.addEventListener("hashchange", follow, {signal})
    follow()
  },
  destroyed() { this.controller?.abort() }
}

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
      const height = preview.dataset.page || selected.dataset.frame === "patel_article"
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

    const part = find("[data-part]")
    const byId = new Map(buttons.map(btn => [btn.dataset.frame, btn]))
    const label = id => byId.get(id).querySelector("[data-label]").textContent
    let compose
    let parts = []
    const source = id => {
      const fields = find("[data-editor=" + id + "]")
      const sample = preview.querySelector("[data-example=" + id + "]")
      const values = {}
      for (const input of fields.querySelectorAll("[data-target]")) {
        const target = sample.querySelector(input.dataset.target)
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
        } else if (target && target.textContent !== input.value) {
          target.textContent = input.value
          if (target.matches(".field-guide__story section h3")) {
            sample.querySelector('nav a[href="#' + target.parentElement.id + '"]').textContent = input.value
          }
        }
      }
      const template = fields.querySelector("[data-template]").textContent
        .replace(/\{@(\w+)\}/g, (_, key) => "{" + literal(values[key]) + "}")
      return parts.length === 1 ? template :
        `<div id="${sample.id}" class="${sample.className}"${sample.hasAttribute("data-edge") ? " data-edge" : ""}>\n${template}</div>`
    }
    const render = () => {
      code.textContent = parts.map(source).join("\n\n")
      status.textContent = ""
      resize()
    }
    const edit = id => {
      editor.hidden = true
      editor = find("[data-editor=" + id + "]")
      editor.hidden = false
    }
    const select = (button, remember = true) => {
      selected = button
      const id = button.dataset.frame
      if (remember && location.hash !== "#" + id) history.pushState(null, "", "#" + id)
      if (button.hidden) {
        find("[type=search]").value = find("[data-category-filter]").value = ""
        for (const item of buttons) item.hidden = false
        find("[data-empty]").hidden = true
      }
      for (const item of buttons) item.setAttribute("aria-pressed", item === button)
      find("[data-name]").textContent = label(id)
      find("[data-open]").href = "/dev/frames/preview#" + id
      if (!compose) return
      parts = compose(id)
      part.replaceChildren(...parts.map(key => new Option(label(key), key)))
      part.hidden = parts.length === 1
      edit(parts[0])
      render()
    }
    const follow = () => select(byId.get(location.hash.slice(1).replace(/^frame-/, "")) || buttons[0], false)
    const connect = () => {
      const root = iframe.contentDocument?.querySelector(".frame-preview")
      if (!root) return
      if (preview !== root) {
        if (preview) observer.unobserve(preview)
        preview = root
        observer.observe(preview)
        compose = catalogue(root, id => select(byId.get(id)), signal)
      }
      preview.dataset.dark = dark.getAttribute("aria-pressed")
      follow()
    }
    window.addEventListener("hashchange", follow, {signal})
    iframe.addEventListener("load", connect, {signal})
    iframe.addEventListener("frame:ready", connect, {signal})
    connect()

    this.el.addEventListener("input", event => {
      if (event.target === part) {
        edit(part.value)
        preview.ownerDocument.getElementById("frame-" + part.value).scrollIntoView()
        return
      }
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
