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
} finally {
  await browser.close()
}
