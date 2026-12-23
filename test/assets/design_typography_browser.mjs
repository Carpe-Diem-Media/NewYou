// Read-only font delivery and token propagation proof. Uses the guide's external tooling.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://127.0.0.1:4237"
const browser = await puppeteer.launch({executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome", headless: true})
const page = await browser.newPage()
const errors = []
page.on("pageerror", error => errors.push(error.message))

async function checkRegistrationFocus(page, path) {
  const controls = await page.$$eval(".registration-page a[href], .registration-page button:not([disabled]), .registration-page input:not([type='hidden']):not([disabled])", elements => elements.filter(element => element.getClientRects().length && element.tabIndex >= 0).length)
  assert.ok(controls > 0, `registration controls: ${path}`)
  for (let index = 0; index < controls; index++) {
    await page.keyboard.press("Tab")
    assert.equal(await page.evaluate(() => {
      const control = document.activeElement
      const style = getComputedStyle(control)
      return Boolean(control.closest(".registration-page")) && control.matches(":focus-visible") && style.outlineStyle !== "none" && parseFloat(style.outlineWidth) > 0
    }), true, `visible product focus ${index + 1}: ${path}`)
  }
}

try {
  for (const path of ["/dev/dashboard", "/dev/design-system", "/dev/design-system/preview", "/register?locale=en", "/register?locale=af", "/register", "/"]) {
    await page.setViewport({width: 1440, height: 900})
    const response = await page.goto(`${base}${path}`, {waitUntil: "networkidle0"})
    assert.equal(response.status(), 200, path)
    const delivery = await page.evaluate(async () => {
      const loaded = await Promise.all(["Inter", '"Black Mango"'].flatMap(family =>
        [100, 400, 500, 700, 900].map(weight => document.fonts.load(`${weight} 16px ${family}`, "Afrikaans: ë é ê ô ŉ"))))
      return loaded.map(faces => faces.length > 0 && faces.every(face => face.status === "loaded"))
    })
    assert.deepEqual(delivery, Array(10).fill(true), `self-hosted font delivery: ${path}`)

    const propagation = await page.evaluate(() => {
      const root = document.documentElement
      const scope = document.querySelector(".ds-guide, .registration-page, main") || document.body
      const headings = [...scope.querySelectorAll("h1, h2, h3, h4, h5, h6, .font-ny-display, .ds-type-row:is([data-type^=display-], [data-type^=heading-]) .ds-type-sample")]
      const controls = [...scope.querySelectorAll("input:not([type=hidden]), select, textarea, button")]
      const text = [...scope.querySelectorAll("p, a")]
      const family = element => getComputedStyle(element).fontFamily
      const display = el => family(el).startsWith('"Black Mango"')
      const bodyText = text.filter(el => !display(el))
      const displayText = text.filter(display)
      const initial = headings.every(display) && bodyText.every(el => family(el).startsWith("Inter")) &&
        family(document.body).includes("Inter") && controls.every(el => family(el).includes("Inter"))
      root.style.setProperty("--font-body", "monospace")
      const independent = headings.every(display) && bodyText.every(el => family(el) === "monospace") &&
        family(document.body) === "monospace"
      root.style.setProperty("--font-display", "serif")
      const separateHeading = [...headings, ...displayText].every(el => family(el) === "serif")
      const bodyUnchanged = family(document.body) === "monospace" && controls.every(el => family(el) === "monospace")
      root.style.removeProperty("--font-body")
      root.style.removeProperty("--font-display")
      return {count: headings.length, initial, independent, separateHeading, bodyUnchanged}
    })
    assert.ok(propagation.count > 0, `real headings: ${path}`)
    assert.equal(propagation.initial, true, `heading and body families: ${path}`)
    assert.equal(propagation.independent, true, `body changes leave headings intact: ${path}`)
    assert.equal(propagation.separateHeading, true, `display role: ${path}`)
    assert.equal(propagation.bodyUnchanged, true, `display override preserves body role: ${path}`)

    for (const width of [320, 390, 460, 744, 840, 1128, 1920]) {
      await page.setViewport({width, height: 900})
      if (path === "/register?locale=af") {
        const splitWords = await page.$eval("#launch-heading", heading => {
          const range = document.createRange()
          const text = heading.firstChild
          return [...text.data.matchAll(/\p{L}+/gu)].filter(match => {
            range.setStart(text, match.index)
            range.setEnd(text, match.index + match[0].length)
            return range.getClientRects().length > 1
          }).map(match => match[0])
        })
        assert.deepEqual(splitWords, [], `Afrikaans heading wraps between words at ${width}px`)
      }
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth > innerWidth), false, `font reflow: ${path} at ${width}`)
    }

    if (path.startsWith("/register")) {
      await checkRegistrationFocus(page, path)
    }
  }

  // Check the rendered glyphs, since the computed family list survives a failed download.
  for (const locale of ["en", "af"]) {
    const path = `/register?locale=${locale}`
    const fallback = await browser.newPage()
    await fallback.setViewport({width: 320, height: 900})
    await fallback.setJavaScriptEnabled(false)
    await fallback.setCacheEnabled(false)
    await fallback.setRequestInterception(true)
    let blockedHeadingFont = false
    fallback.on("request", request => {
      if (new URL(request.url()).pathname === "/fonts/black-mango/BlackMangoVariable.woff2") {
        blockedHeadingFont = true
        return request.abort()
      }
      return request.continue()
    })
    const response = await fallback.goto(`${base}${path}`, {waitUntil: "networkidle0"})
    assert.equal(response.status(), 200, path)
    assert.ok(blockedHeadingFont, `Black Mango request intercepted: ${path}`)
    const recovery = await fallback.evaluate(async () => {
      await document.fonts.ready
      const status = name => [...document.fonts].find(face => face.family.replaceAll('"', "") === name)?.status
      return {
        locale: document.documentElement.lang,
        heading: status("Black Mango"),
        body: status("Inter"),
        inputVisible: document.querySelector("#registration-first-name").getBoundingClientRect().width > 0,
        overflow: document.documentElement.scrollWidth > innerWidth
      }
    })
    assert.deepEqual(recovery, {locale, heading: "error", body: "loaded", inputVisible: true, overflow: false}, path)

    const session = await fallback.createCDPSession()
    await session.send("DOM.enable")
    await session.send("CSS.enable")
    const {root} = await session.send("DOM.getDocument")
    for (const selector of ["#launch-heading", "#registration-heading"]) {
      const {nodeId} = await session.send("DOM.querySelector", {nodeId: root.nodeId, selector})
      const {fonts} = await session.send("CSS.getPlatformFontsForNode", {nodeId})
      assert.ok(fonts.some(font => font.isCustomFont && /^Inter( ?Variable)?$/.test(font.familyName) && font.glyphCount > 0),
        `Inter renders ${selector}: ${path}`)
      assert.ok(await fallback.$eval(selector, heading => heading.getBoundingClientRect().height > 0),
        `visible ${selector}: ${path}`)
    }
    await checkRegistrationFocus(fallback, path)
    await fallback.close()
  }

  // A font network failure must preserve usable server-rendered content.
  const fallback = await browser.newPage()
  await fallback.setViewport({width: 320, height: 900})
  await fallback.setJavaScriptEnabled(false)
  await fallback.setRequestInterception(true)
  fallback.on("request", request => request.resourceType() === "font" ? request.abort() : request.continue())
  await fallback.goto(`${base}/register?locale=af`, {waitUntil: "networkidle0"})
  const recovery = await fallback.evaluate(async () => {
    await document.fonts.ready
    return {
      failedFont: ["Inter", "Black Mango"].every(name => [...document.fonts].some(face =>
        face.family.replaceAll('"', "") === name && face.status === "error")),
      headingVisible: document.querySelector("h1").getBoundingClientRect().height > 0,
      inputVisible: document.querySelector("#registration-first-name").getBoundingClientRect().width > 0,
      overflow: document.documentElement.scrollWidth > innerWidth
    }
  })
  assert.deepEqual(recovery, {failedFont: true, headingVisible: true, inputVisible: true, overflow: false})
  await fallback.close()
  assert.deepEqual(errors, [])
  console.log("Typography proof passed: local variable font delivery, seven public/reference pages, live body/display token propagation, seven widths, visible registration focus, and no-JavaScript font failure recovery.")
} finally {
  await browser.close()
}
