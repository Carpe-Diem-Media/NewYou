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
  const errors = []
  page.on("pageerror", error => errors.push(error.message))
  page.setDefaultTimeout(8000)
  await page.setViewport({width: 1440, height: 1050})
  const wait = selector => page.waitForSelector(selector, {visible: true})
  const click = async selector => {
    await wait(selector)
    await page.click(selector)
  }
  const go = name => click(`nav [phx-value-screen="${name}"]`)
  const fill = async (selector, value) => {
    await page.click(selector, {clickCount: 3})
    await page.keyboard.press("Backspace")
    await page.keyboard.type(value)
  }
  const checkLayout = async () => {
    for (const width of [320, 390, 768, 1024, 1440]) {
      await page.setViewport({width, height: 1050})
      const shape = await page.evaluate(() => [
        document.documentElement.scrollWidth, document.querySelectorAll("main").length,
        document.querySelectorAll("h1").length,
      ])
      assert.deepEqual(shape, [width, 1, 1])
    }
  }
  await page.goto(`${base}/dev/operations`)
  await page.waitForSelector(".phx-connected")
  const studioLink = 'nav a[href="/dev/learn/studio"]'
  const team = name => click(`button[phx-value-team="${name}"]`)
  await wait(studioLink)
  await page.evaluate(() => { window.__learningOperationsView = true })
  await team("Nutrition team")
  await wait("#operations-results-centre-Nutrition-team")
  assert.equal(await page.$(studioLink), null)
  assert.equal(await page.$("#bmi-preview"), null)
  await team("Care team")
  await wait("#operations-results-centre-Care-team")
  assert.equal(await page.$(studioLink), null)
  await click('nav a[href="/dev/operations/health"]')
  await wait("#bmi-preview fieldset:enabled")
  assert.equal(await page.$(studioLink), null)
  const bmiForm = "#bmi-preview form:not([hidden])"
  await page.type(bmiForm + " input[name=height]", "170")
  await page.type(bmiForm + " input[name=weight]", "70")
  await click(bmiForm + ' button[type=submit]')
  await page.waitForFunction(selector => document.querySelector(selector)?.value === "24.2 kg/m²", {}, bmiForm + " output")
  await team("All teams")
  await wait("#operations-results-centre-All-teams")
  assert.equal(await page.$("#bmi-preview"), null)
  assert.ok(await page.evaluate(() => window.__learningOperationsView))
  await click(studioLink)
  await wait(".phx-connected .learning-overview")
  await checkLayout()
  await click("[data-phx-theme=dark]")
  await page.waitForSelector("html[data-theme=dark]")
  const contrast = await page.evaluate(() => {
    const ctx = document.createElement("canvas").getContext("2d", {willReadFrequently: true})
    const luminance = color => {
      ctx.fillStyle = color
      ctx.fillRect(0, 0, 1, 1)
      const channels = Array.from(ctx.getImageData(0, 0, 1, 1).data, n => n / 255)
      const [r, g, b] = channels.map(n => n <= 0.04045 ? n / 12.92 : ((n + 0.055) / 1.055) ** 2.4)
      return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
    const panel = luminance(getComputedStyle(document.querySelector(".lo-panel")).backgroundColor)
    const text = luminance(getComputedStyle(document.querySelector(".lo-panel strong")).color)
    return (Math.max(panel, text) + 0.05) / (Math.min(panel, text) + 0.05)
  })
  assert.ok(contrast >= 4.5, `Dark Studio course text contrast was ${contrast}`)
  await click("[data-phx-theme=light]")
  await go("studio")
  await click("#learn-challenge")
  await wait("#learn-editor")
  await checkLayout()
  const lesson = '[data-outline-kind="lessons"]'
  assert.equal(await page.$$eval(lesson, rows => rows.length), 50)
  const [first, second] = await page.$$(lesson)
  const handle = await first.$("[data-outline-handle]")
  const from = await handle.boundingBox()
  const to = await second.boundingBox()
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2)
  await page.mouse.down()
  await page.mouse.move(to.x + to.width / 2, to.y + to.height * 0.8, {steps: 8})
  await page.mouse.up()
  const firstId = await first.evaluate(el => el.id)
  const position = index => page.waitForFunction((selector, id, i) =>
    document.querySelectorAll(selector)[i].id === id, {}, lesson, firstId, index)
  await position(1)
  await page.focus(`#${firstId} [phx-click=editor-up]`)
  await page.keyboard.press("Enter")
  await position(0)
  await click("#learning-outline > [phx-click=editor-select]")
  await wait("input[name=duration]")
  await fill("#learn-editor input[name=title]", "Browser practice")
  await page.waitForFunction(() => document.querySelector("#studio-saved") && document.querySelector(".studio-title")?.textContent.trim() === "Browser practice")
  await page.reload()
  await wait(".phx-connected .learning-overview")
  await go("studio")
  await click(".learn-grid article:first-child [phx-click=edit]")
  await wait("#learn-editor")
  assert.equal(await page.$eval("#learn-editor input[name=title]", input => input.value), "Browser practice")
  assert.ok(await page.$eval("#learn-editor form[phx-submit=editor-save]", form =>
    form.elements.namedItem("item_id")?.value && form.elements.namedItem("editor_generation") &&
    ["preview", "publish"].every(intent => {
      const button = document.querySelector(`#learn-editor button[type=submit][name=intent][value="${intent}"]`)
      return button?.form === form && button.formNoValidate
    })))
  await click("#learn-editor [phx-click=schedule]")
  await wait("#learning-schedule")
  await checkLayout()
  await click("#learning-schedule [phx-click=publish]")
  await wait("form[phx-submit=manage-create]")
  await click("form[phx-submit=manage-create] .learn-btn")
  await wait(".learn-notice")
  await go("home")
  await wait("#learn-resume")
  await checkLayout()
  await click("[phx-click=path]")
  await wait(".journey-calendar")
  assert.equal(await page.$$eval(".journey-calendar-list li", items => items.length), 50)
  assert.equal(await page.$$eval(".learn-trail button:disabled", items => items.length), 49)
  await click(".learn-trail button:enabled")
  await wait(".learn-player")
  await checkLayout()
  await page.type("textarea[name=note]", "Practice reminder")
  await click(".learn-study-topic button")
  await wait('.learn-study-topic button[aria-pressed="true"]')
  await go("resources")
  await wait("#study-library button")
  assert.ok(await page.$eval("#study-library", el => el.innerText.includes("Practice reminder")))
  await go("overview")
  await go("reports")
  await wait("a[download]")
  assert.ok(!await page.$eval("main", el => el.innerText.includes("Practice reminder")))
  assert.deepEqual(errors, [])
  console.log("Operations, 50-day outline, drag and keyboard ordering, autosave, publication, learner release, private notes and reporting passed.")
} finally {
  await browser.close()
}
