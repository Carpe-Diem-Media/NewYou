import {languageKey, readAccountLanguage} from "./account_language"

// Registration submits its own preferred_language. The neutral response is
// identical for new and existing addresses and says nothing about Account state.
if (document.querySelector("[data-registration-submitted]")) {
  try {
    localStorage.removeItem(languageKey)
  } catch {
    // Registration and email verification must work without browser storage.
  }
}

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
    const link = event.target.closest("a")
    if (!link || !narrow.matches) return
    setMenu(false)
    if (link.hash) {
      const section = document.getElementById(link.hash.slice(1))
      section.tabIndex = -1
      section.focus({preventScroll: true})
    }
  })
  const retry = shell.querySelector("[data-checking]")
  retry?.addEventListener("click", () => { retry.textContent = retry.dataset.checking })

  const choice = shell.querySelector("#language-choice")
  const help = choice.querySelector("#language-help")
  const feedback = choice.querySelector("[role=status]")
  const owner = choice.dataset.owner
  const recovery = choice.querySelector("#language-retry")
  let pending
  const announce = state => {
    choice.dataset.state = state
    feedback.textContent = choice.dataset[state] || ""
    recovery.hidden = state !== "uncertain"
  }
  const current = document.documentElement.lang
  function showPreference(stored) {
    help.hidden = owner !== "local" || ["af", "en"].includes(stored)
    announce(stored === current ? "applied" : "current")
  }
  try {
    showPreference(owner === "local" ? localStorage.getItem(languageKey) : choice.dataset.preference)
  } catch {
    announce("uncertain")
  }

  recovery.addEventListener("click", async () => {
    announce("changing")
    try {
      let stored
      if (owner === "account") {
        stored = await readAccountLanguage(pending.destination)
        if (!stored) return announce("uncertain")
      } else {
        stored = localStorage.getItem(languageKey)
      }
      if (!pending) return showPreference(stored)
      if (stored !== pending.locale) return announce("failed")
      location.assign(pending.destination)
    } catch {
      announce("uncertain")
    }
  })

  choice.querySelector("nav").addEventListener("click", async event => {
    const link = event.target.closest("a")
    if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    event.preventDefault()
    if (choice.dataset.state === "changing") return
    const locale = link.hreflang
    if (!["en", "af"].includes(locale)) return announce("unavailable")
    const destination = link.pathname + location.hash
    pending = {locale, destination}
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
        localStorage.setItem(languageKey, locale)
      } catch {
        announce("failed")
        // Leave explicit locale navigation usable without browser storage.
        help.hidden = false
        choice.dataset.owner = "unavailable"
        return
      }
      try {
        if (localStorage.getItem(languageKey) !== locale) return announce("uncertain")
      } catch {
        return announce("uncertain")
      }
    }
    location.assign(destination)
  })
}
