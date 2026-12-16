// Only the first protected response after password or magic-link sign-in opts in.
const handoff = document.getElementById("language-handoff")
if (handoff) transferPreference(handoff)

async function transferPreference(status) {
  const key = "newyou.interface.language"
  try {
    const locale = localStorage.getItem(key)
    if (locale !== "en" && locale !== "af") return

    // Consume once. A lost response must not replay this choice on another Account.
    localStorage.removeItem(key)
    const response = await fetch("/language", {
      method: "POST",
      headers: {"x-csrf-token": status.dataset.csrf},
      body: new URLSearchParams({locale})
    })
    // Only a fresh Identity read matching the requested language yields 204.
    if (response.status === 204) {
      status.dataset.state = "applied"
      return
    }
    status.dataset.state = response.status >= 500 ? "uncertain" : "failed"
  } catch {
    status.dataset.state = "uncertain"
  }
  status.hidden = false
  status.textContent = status.dataset[status.dataset.state]
}
