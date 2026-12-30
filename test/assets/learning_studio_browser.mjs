// Run against a loopback TEST preview using external browser tooling.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://localhost:4827"
assert.ok(["localhost", "127.0.0.1"].includes(new URL(base).hostname))
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
  headless: true,
})

try {
  const page = await browser.newPage()
  page.setDefaultTimeout(5000)
  await page.goto(`${base}/dev/learn`)
  await page.waitForSelector(".phx-connected")
  await page.click('nav [phx-value-screen="studio"]')
  await page.waitForSelector("#learn-create")
  await page.click("#learn-create")
  await page.waitForSelector("#learn-editor")

  for (const [name, edit] of [["duration", "2e"], ["cover", ""]]) {
    const input = `#learn-editor input[name="${name}"]`
    const original = await page.$eval(input, el => el.value)
    for (const action of ["preview", "publish"]) {
      await page.click(input, {clickCount: 3})
      await page.keyboard.press("Backspace")
      await page.keyboard.type(edit)
      await page.click(`#learn-editor [phx-click="${action}"]`)
      await page.waitForSelector(".learn-error[role=alert], #learn-player, form[phx-submit=manage-create]")
      assert.ok(await page.$(".learn-error[role=alert]"), `${action} must reject invalid ${name}`)
      assert.equal(await page.$eval(input, el => el.value), edit)
      await page.click("[phx-click=editor-discard]")
      await page.waitForSelector("[phx-click=editor-discard]", {hidden: true})
      assert.equal(await page.$eval(input, el => el.value), original)
    }
  }
  console.log("Studio preserved incomplete numbers and blank covers on Preview and Publish")

  const navigateManage = async current => {
    await current.click('nav [phx-value-screen="manage"]')
    await current.waitForSelector("#learning-management")
  }
  const addLearner = async (current, name, email) => {
    const form = 'form[phx-submit="manage-add"]'
    for (const [key, value] of [["name", name], ["email", email]]) {
      const selector = `${form} [name="${key}"]`
      await current.click(selector, {clickCount: 3})
      await current.keyboard.press("Backspace")
      await current.keyboard.type(value)
    }
    await current.click(`${form} button`)
  }
  const manageText = async (current, selector, text) => current.waitForFunction(
    (selector, text) => [...document.querySelectorAll(`#learning-management ${selector}`)]
      .some(element => element.textContent.includes(text)), {}, selector, text)

  await navigateManage(page)
  await page.click(".learn-language")
  await page.waitForSelector('.learn-shell[lang="af"]')
  await addLearner(page, "Invalid address", "sample@example.invalid")
  await manageText(page, "[role=alert]", "Voer ’n denkbeeldige naam en ’n adres wat op @example.test eindig in.")
  await addLearner(page, "Before", "before@example.test")
  await manageText(page, "li", "before@example.test")

  // The second browser tab intentionally retains an older workspace version.
  const stale = await browser.newPage()
  stale.setDefaultTimeout(5000)
  await stale.goto(`${base}/dev/learn`)
  await stale.waitForSelector(".phx-connected")
  await navigateManage(stale)
  await stale.waitForSelector('.learn-shell[lang="af"]')
  await addLearner(page, "Winning change", "winner@example.test")
  await manageText(page, "li", "winner@example.test")
  await addLearner(stale, "Stale change", "stale@example.test")
  await manageText(stale, "[role=alert]", "Kon nie stoor nie. Herlaai vir die nuutste weergawe.")
  assert.ok(!(await stale.$eval("#learning-management", el => el.textContent)).includes("stale@example.test"))
  await stale.reload()
  await stale.waitForSelector(".phx-connected")
  await navigateManage(stale)
  await manageText(stale, "li", "winner@example.test")
  assert.ok(!(await stale.$eval("#learning-management", el => el.textContent)).includes("stale@example.test"))
  await addLearner(stale, "Retried change", "stale@example.test")
  await manageText(stale, "li", "stale@example.test")
  await stale.close()
  console.log("Afrikaans Manage validation and stale recovery preserve the exact message and committed roster")
} finally {
  await browser.close()
}
