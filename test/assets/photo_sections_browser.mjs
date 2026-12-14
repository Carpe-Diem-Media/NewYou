// Run with the guide's external Puppeteer installation and DESIGN_SYSTEM_URL.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const browser = await require("puppeteer-core").launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome"
})
const url = (process.env.DESIGN_SYSTEM_URL || "http://127.0.0.1:4237") + "/dev/design-system#photo-sections"
const track = "#trail-views ul"
const status = "#trail-views [role=status]"
try {
  const page = await browser.newPage()
  const errors = []
  page.on("pageerror", error => errors.push(error.message))
  await page.setViewport({width: 1440, height: 900, hasTouch: true})
  await page.goto(url, {waitUntil: "networkidle0"})
  const expectSlide = n => page.waitForFunction((selector, n) =>
    document.querySelector(selector).textContent === n + " / 3", {}, status, n)
  await expectSlide(1)
  assert.equal(await page.$eval(".photo-faq", el => getComputedStyle(el).gridTemplateColumns.split(" ").length), 2)
  await page.focus("#morning-walk a")
  await page.keyboard.press("Tab")
  assert.equal(await page.evaluate(() => document.activeElement.matches('[data-step="-1"]:focus-visible') &&
    getComputedStyle(document.activeElement).outlineStyle !== "none"), true)
  await page.keyboard.press("Enter")
  await expectSlide(3)
  await page.emulateMediaFeatures([{name: "prefers-reduced-motion", value: "reduce"}])
  assert.equal(await page.$eval(track, el => getComputedStyle(el).scrollBehavior), "auto")
  await page.click('[data-step="1"]')
  await expectSlide(1)
  await page.setViewport({width: 390, height: 844, hasTouch: true})
  await page.$eval(track, el => el.scrollIntoView({block: "center"}))
  const {x,y,width} = await (await page.$(track)).boundingBox()
  await page.touchscreen.touchStart(x + width - 20, y + 80)
  for (let i = 1; i <= 8; i++) await page.touchscreen.touchMove(x + width - 20 - i * width / 10, y + 80)
  await page.touchscreen.touchEnd()
  await page.waitForFunction(selector => document.querySelector(selector).scrollLeft > 100, {}, track)
  await page.focus(".photo-faq summary")
  await page.keyboard.press("Space")
  assert.ok(await page.$(".photo-faq details[open]"))
  await page.setViewport({width: 320, height: 800, hasTouch: true})
  await page.evaluate(() => { document.documentElement.style.fontSize = "200%" })
  assert.ok(await page.$$eval("#photo-sections section", sections =>
    sections.length === 3 && sections.every(el => el.scrollWidth <= el.clientWidth + 1)))
  assert.equal(await page.$eval(".photo-faq", el => getComputedStyle(el).gridTemplateColumns.split(" ").length), 1)
  await page.setJavaScriptEnabled(false)
  await page.reload({waitUntil: "networkidle0"})
  assert.ok(await page.$(".photo-gallery__controls[hidden]"))
  assert.equal((await page.$$(track + " li")).length, 3)
  await page.click(".photo-faq summary")
  assert.ok(await page.$(".photo-faq details[open]"))
  assert.deepEqual(errors, [])
  console.log("Photo sections passed in Chrome")
} finally {
  await browser.close()
}
