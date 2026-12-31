import {createRequire} from "node:module"
import {resolve} from "node:path"
import {createInterface} from "node:readline"
import assert from "node:assert/strict"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT, "package.json"))
const {launch} = require("puppeteer-core")
const lines = createInterface({input: process.stdin})[Symbol.asyncIterator]()
const {port, cookie, learner, locale, a, b} = JSON.parse((await lines.next()).value)
const base = "http://localhost:" + port
const browser = await launch({executablePath: "/usr/bin/google-chrome", headless: true})
let stage = "participant"
try {
  const page = await browser.newPage()
  page.setDefaultTimeout(5000)
  const signIn = value => browser.setCookie({name: "_new_you_key", value, url: base, secure: true, httpOnly: true})
  await signIn(learner)
  await page.setViewport({width: locale === "af" ? 360 : 1280, height: 800})
  await page.emulateMediaFeatures([{name: "prefers-reduced-motion", value: "reduce"}])
  const ready = () => page.waitForSelector(".phx-connected #desk")
  const row = id => 'button[phx-value-id="' + id + '"]'
  const fit = async () => assert(await page.evaluate(() =>
    document.documentElement.scrollWidth <= innerWidth && document.documentElement.lang === document.querySelector("#desk").lang))
  const tab = async selector => {
    for (let i = 0; i < 15; i++) {
      await page.keyboard.press("Tab")
      if (await page.evaluate(s => document.activeElement.matches(s) && getComputedStyle(document.activeElement).outlineStyle !== "none", selector)) return
    }
    throw new Error()
  }
  await page.goto(base + "/participant/" + locale)
  await page.waitForSelector(".phx-connected #main-content")
  assert.equal(await page.$("a[href='/operations/studio']"), null)
  assert(!(await page.content()).includes(a))
  await page.goto(base + "/operations/studio")
  assert.equal(new URL(page.url()).pathname, "/login")
  assert.equal(await page.$("#desk"), null)
  stage = "overview"
  await signIn(cookie)
  await page.goto(base + "/operations")
  await ready()
  await fit()
  stage = "entry"
  await tab('a[href="/operations/studio"]')
  await Promise.all([page.waitForNavigation(), page.keyboard.press("Enter")])
  await ready()
  stage = "selection"
  await tab(row(a))
  await page.keyboard.press("Enter")
  await page.waitForSelector("#working-name")
  await fit()
  assert.equal(await page.$eval("label", el => el.textContent.trim()), locale === "af" ? "Privaat werknaam" : "Private working name")
  await tab("#working-name")
  await page.keyboard.type("Synthetic A ")
  await tab("[data-studio-rename] button")
  stage = "rename"
  await Promise.all([page.waitForNavigation(), page.keyboard.press("Enter")])
  await ready()
  assert((await page.$eval(row(a), el => el.textContent)).includes("Synthetic A"))
  assert.equal(await page.$eval("[role=status]", el => el.textContent.trim()),
    locale === "af" ? "Privaat werknaam verander." : "Private working name changed.")
  await page.click(row(a))
  await page.waitForSelector("[data-studio-rename]")
  stage = "revocation"
  console.log("revoke")
  assert.equal((await lines.next()).value, "ok")
  await page.click(row(a))
  await page.waitForSelector("[data-studio-rename]", {hidden: true})
  assert(!(await page.content()).includes("Synthetic A"))
  assert.equal(await page.$(row(b)), null)
  stage = "reconnect"
  await Promise.all([
    page.waitForNavigation(),
    page.evaluate(() => window.liveSocket.disconnect(() => window.liveSocket.connect()))
  ])
  assert.equal(new URL(page.url()).pathname, "/login")
  assert.equal(new URL(page.url()).searchParams.get("locale"), locale)
  assert.equal(await page.$("[data-studio-rename]"), null)
  assert.equal(await page.$(row(b)), null)
  stage = "sessionless preview after revocation"
  await page.goto(base + "/dev/operations")
  await page.waitForSelector(".phx-connected #dashboard-preview")
  assert.equal(await page.$eval("#dashboard-preview h1", el => el.textContent.trim()), "Command centre")
  assert.equal(await page.$('a[href="/operations/studio"]'), null)
  assert(!(await page.content()).includes("Synthetic A"))
  stage = "recovery"
  console.log("renew")
  assert.equal((await lines.next()).value, "ok")
  await page.goto(base + "/operations/studio")
  await ready()
  assert.equal(await page.$(row(a)), null)
  await page.click(row(b))
  await page.waitForSelector("[data-studio-rename]")
  await fit()
  await page.type("#working-name", "Synthetic B")
  await Promise.all([page.waitForNavigation(), page.click("[data-studio-rename] button")])
  await ready()
  assert((await page.$eval(row(b), el => el.textContent)).includes("Synthetic B"))
  assert(!(await page.content()).includes("Synthetic A"))
  await Promise.all([page.waitForNavigation(), page.click('a[href="/operations"]')])
  await ready()
  assert.equal(new URL(page.url()).pathname, "/operations")
  console.log("passed")
} catch {
  console.log("failed " + stage)
  process.exitCode = 1
} finally {
  await browser.close()
  process.stdin.destroy()
}
