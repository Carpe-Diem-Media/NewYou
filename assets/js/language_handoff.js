import {languageKey, readAccountLanguage} from "./account_language"

// Only the first protected response after password or magic-link sign-in opts in.
const handoff = document.getElementById("language-handoff")
if (handoff) transferPreference(handoff)

async function transferPreference(status) {
  const retry = document.getElementById("language-handoff-retry")
  let locale

  function show(state) {
    status.dataset.state = state
    status.textContent = status.dataset[state] || ""
    status.hidden = state === "applied"
    retry.hidden = state === "applied" || !locale
  }

  retry.addEventListener("click", async () => {
    // A confirmed mismatch returns to the normal language controls. Only an
    // explicit selection there can issue a new write.
    if (status.dataset.state === "failed") return location.assign("/" + locale)
    retry.disabled = true
    try {
      const stored = await readAccountLanguage("/" + locale)
      if (!stored) return show("uncertain")
      show(stored === locale ? "applied" : "failed")
    } catch {
      show("uncertain")
    } finally {
      retry.disabled = false
    }
  })

  try {
    locale = localStorage.getItem(languageKey)
    if (locale !== "en" && locale !== "af") return

    // Consume once. A lost response must not replay this choice on another Account.
    localStorage.removeItem(languageKey)
    const response = await fetch("/language", {
      method: "POST",
      headers: {"x-csrf-token": status.dataset.csrf},
      body: new URLSearchParams({locale})
    })
    // Only a fresh Identity read matching the requested language yields 204.
    if (response.status === 204) return show("applied")
    show(response.status >= 500 ? "uncertain" : "failed")
  } catch {
    show("uncertain")
  }
}
