// Run against an isolated DEV checkout with normal FP-001 entry enabled.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"
import {mkdir} from "node:fs/promises"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const base = process.env.DESIGN_SYSTEM_URL || "http://127.0.0.1:4236"
const output = process.env.PUBLIC_HOME_OUTPUT || "/tmp/well-335"
await mkdir(output, {recursive: true})
const browser = await require("puppeteer-core").launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome", headless: true
})
try {
  for (const locale of ["en", "af"]) {
    for (const [device, width, height] of [["phone",390,844],["tablet",820,1180],["desktop",1440,900]]) {
      const context = await browser.createBrowserContext()
      const page = await context.newPage()
      const errors = []
      page.on("pageerror", error => errors.push(error.message))
      // Omit the injected DEV tooling overlay from captures, leaving the application untouched.
      await page.setRequestInterception(true)
      page.on("request", request => {
        if (new URL(request.url()).pathname === "/tc/toolbar.js") request.abort()
        else request.continue()
      })
      await page.setViewport({width, height})
      await page.emulateMediaFeatures([{name:"prefers-reduced-motion", value:"reduce"}])
      await page.goto(base + "/" + locale, {waitUntil:"networkidle2"})
      const fits = () => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)
      assert(await fits())
      assert.equal(await page.evaluate(() => document.documentElement.lang), locale)
      assert.equal(await page.evaluate(() => localStorage.getItem("newyou.interface.language")), null)
      assert.equal(await page.$$eval("h1", nodes => nodes.length), 1)
      assert.equal(await page.$$eval("#faq summary", nodes => nodes.length), 2)
      await page.evaluate(async () => {
        await Promise.all([...document.images].map(img => {img.loading = "eager"; return img.decode()}))
        await document.fonts.ready
      })
      const lowContrast = await page.evaluate(() => {
        function luminance(color) {
          const rgb = color.match(/[0-9.]+/g).slice(0,3).map(n => Number(n)/255)
          const [r,g,b] = rgb.map(c => c <= 0.04045 ? c/12.92 : ((c+0.055)/1.055)**2.4)
          return 0.2126*r + 0.7152*g + 0.0722*b
        }
        const failures = []
        for (const el of document.querySelectorAll("#public-top *")) {
          if (!el.checkVisibility() || ![...el.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())) continue
          let bg = el
          while (bg && getComputedStyle(bg).backgroundColor === "rgba(0, 0, 0, 0)") bg = bg.parentElement
          if (!bg) continue
          const style = getComputedStyle(el)
          const [dark,light] = [luminance(style.color), luminance(getComputedStyle(bg).backgroundColor)].sort((a,b)=>a-b)
          const ratio = (light+0.05)/(dark+0.05)
          const large = parseFloat(style.fontSize) >= (Number(style.fontWeight) >= 700 ? 18.67 : 24)
          if (ratio < (large ? 3 : 4.5)) failures.push([el.className,style.color,getComputedStyle(bg).backgroundColor,ratio])
        }
        return failures
      })
      assert.deepEqual(lowContrast, [])
      await page.screenshot({path:resolve(output,locale + "-" + device + ".png"), fullPage:true})
      await page.keyboard.press("Tab")
      assert(await page.evaluate(() => document.activeElement.matches(".public-shell__skip")))
      if (device !== "desktop") {
        await page.focus("#menu-toggle")
        await page.keyboard.press("Enter")
        assert.equal(await page.$eval("#menu-toggle", el => el.ariaExpanded), "true")
        await page.keyboard.press("Tab")
        await page.keyboard.press("Escape")
        assert(await page.evaluate(() => document.activeElement.id === "menu-toggle" && document.querySelector("#public-menu").hidden))
        await page.click("#menu-toggle")
      }
      await page.focus('#public-menu a[href="#faq"]')
      await page.keyboard.press("Enter")
      if (device !== "desktop") {
        assert(await page.evaluate(() => document.activeElement.id === "faq" && document.querySelector("#public-menu").hidden))
      }
      assert.equal(new URL(page.url()).hash, "#faq")
      await page.click("#faq summary")
      assert(await page.$("#faq details[open]"))
      const other = locale === "en" ? "af" : "en"
      await Promise.all([page.waitForNavigation(), page.click('#language-choice a[hreflang="' + other + '"]')])
      assert.equal(page.url(), base + "/" + other + "#faq")
      assert.equal(await page.evaluate(() => localStorage.getItem("newyou.interface.language")), other)
      await page.reload()
      await page.waitForSelector('#language-choice[data-state="applied"]')
      await page.evaluate(() => {
        const elements = Array.from(document.querySelectorAll("#public-top *"))
        const sizes = elements.map(el => parseFloat(getComputedStyle(el).fontSize))
        elements.forEach((el,i) => { el.style.fontSize = 2*sizes[i] + "px" })
      })
      assert(await fits(), "200% text overflow " + device)
      assert.deepEqual(errors, [])
      console.log(locale, device, "passed")
      await context.close()
    }
  }
  const local = await browser.newPage()
  await local.goto(base + "/en#faq")
  await local.evaluate(() => {
    const read = Storage.prototype.getItem
    Storage.prototype.getItem = function(key) {
      if (window.denyRead) throw Error("unavailable")
      return read.call(this, key)
    }
    window.denyRead = true
  })
  await local.click('#language-choice a[hreflang="af"]')
  await local.waitForSelector('#language-choice[data-state="uncertain"]')
  await local.click("#language-retry")
  assert.equal(local.url(), base + "/en#faq")
  assert.equal(await local.$eval("#language-choice", el => el.dataset.state), "uncertain")
  await local.evaluate(() => { window.denyRead = false })
  assert.equal(await local.evaluate(() => localStorage.getItem("newyou.interface.language")), "af")
  await Promise.all([local.waitForNavigation(), local.click("#language-retry")])
  assert.equal(local.url(), base + "/af#faq")
  await local.waitForSelector('#language-choice[data-state="applied"]')
  await local.goto(base + "/en#faq")
  await local.waitForSelector('#language-choice[data-state="current"]')
  assert.equal(await local.evaluate(() => document.documentElement.lang), "en")
  assert.equal(await local.evaluate(() => localStorage.getItem("newyou.interface.language")), "af")
  await local.$eval('#language-choice a[hreflang="af"]', link => { link.hreflang = ""; link.click() })
  await local.waitForSelector('#language-choice[data-state="unavailable"]')
  assert.equal(await local.evaluate(() => localStorage.getItem("newyou.interface.language")), "af")
  console.log("local read recovery and passive navigation passed")

  const page = await browser.newPage()
  await page.evaluateOnNewDocument(() => {
    Object.defineProperty(window, "localStorage", {get() { throw new Error("storage unavailable") }})
  })
  await page.goto(base + "/en")
  await page.waitForSelector('#language-choice[data-state="uncertain"]')
  await page.click('#language-choice a[hreflang="af"]')
  await page.waitForSelector('#language-choice[data-state="failed"]')
  await Promise.all([page.waitForNavigation(),page.click('#language-choice a[hreflang="af"]')])
  assert.equal(page.url(),base + "/af")
  console.log("storage unavailable passed")
} finally {
  await browser.close()
}
