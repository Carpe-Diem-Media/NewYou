export const languageKey = "newyou.interface.language"

// The private homepage projection checks current Session authority without
// refreshing activity. Missing or signed-out projections cannot confirm a save.
export async function readAccountLanguage(destination) {
  const response = await fetch(destination, {cache: "no-store"})
  if (!response.ok) return null
  const page = new DOMParser().parseFromString(await response.text(), "text/html")
  const stored = page.querySelector('#language-choice[data-owner="account"]')?.dataset.preference
  return ["en", "af"].includes(stored) ? stored : null
}
