// A locale URL controls the displayed page. Only a deliberate choice persists it.
const shell = document.querySelector("#public-top")
if (shell) {
  const toggle = shell.querySelector("#menu-toggle")
  const menu = shell.querySelector("#public-menu")
  const desktop = getComputedStyle(shell).getPropertyValue("--design-preview-desktop").trim()
  const narrow = matchMedia(`(width < ${desktop})`)
  function setMenu(open) {
    toggle.hidden = !narrow.matches
    menu.hidden = narrow.matches && !open
    toggle.setAttribute("aria-expanded", String(open))
    toggle.textContent = open ? toggle.dataset.close : toggle.dataset.open
  }
  setMenu(false)
  narrow.addEventListener("change", () => setMenu(false))
  toggle.addEventListener("click", () => setMenu(menu.hidden))
  shell.addEventListener("keydown", event => {
    if (event.key === "Escape" && narrow.matches && !menu.hidden) {
      setMenu(false)
      toggle.focus()
    }
  })
  menu.addEventListener("click", event => {
    if (event.target.closest("a")) setMenu(false)
  })
  const retry = shell.querySelector("[data-checking]")
  retry?.addEventListener("click", () => { retry.textContent = retry.dataset.checking })

  const choice = shell.querySelector("#language-choice")
  const help = choice.querySelector("#language-help")
  const feedback = choice.querySelector("[role=status]")
  const key = "newyou.interface.language"
  const owner = choice.dataset.owner
  const announce = state => {
    choice.dataset.state = state
    feedback.textContent = choice.dataset[state] || ""
    choice.querySelector("#language-retry").hidden = state !== "uncertain"
  }
  const current = document.documentElement.lang
  announce("current")
  if (owner === "local") {
    try {
      const stored = localStorage.getItem(key)
      help.hidden = ["af", "en"].includes(stored)
      if (stored === current) announce("applied")
    } catch {
      announce("uncertain")
    }
  } else {
    help.hidden = true
    if (choice.dataset.preference === current) announce("applied")
  }
  choice.addEventListener("click", async event => {
    const link = event.target.closest("a")
    if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    event.preventDefault()
    if (choice.dataset.state === "changing") return
    const locale = link.hreflang
    const destination = link.pathname + location.hash
    announce("changing")
    if (owner === "account") {
      try {
        const response = await fetch("/language", {
          method: "POST",
          headers: {"x-csrf-token": document.querySelector("meta[name=csrf-token]").content},
          body: new URLSearchParams({locale})
        })
        if (response.status === 422) return announce("unavailable")
        if (response.status !== 204) return announce(response.status === 503 ? "uncertain" : "failed")
      } catch {
        return announce("uncertain")
      }
    } else if (choice.dataset.owner === "local") {
      try {
        localStorage.setItem(key, locale)
        if (localStorage.getItem(key) !== locale) return announce("uncertain")
      } catch {
        announce("failed")
        // Leave explicit locale navigation usable without browser storage.
        help.hidden = false
        choice.dataset.owner = "unavailable"
        return
      }
    }
    location.assign(destination)
  })
}
