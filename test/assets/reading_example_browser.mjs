import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"
import {pathToFileURL} from "node:url"
import {contrastRatio} from "../../assets/js/design_system.js"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT, "package.json"))
const puppeteer = require("puppeteer-core")
const directory = process.env.READING_BROWSER_DIR
const url = name => pathToFileURL(resolve(directory, name)).href
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH ?? "/usr/bin/google-chrome",
  headless: true,
  defaultViewport: null,
  args: ["--allow-file-access-from-files", "--window-size=1440,1000"]
})

try {
  const page = await browser.newPage()
  await page.emulateMediaFeatures([{name: "prefers-reduced-motion", value: "reduce"}])
  for (const width of [320, 1440]) {
    await page.setViewport({width, height: 900})
    for (const locale of ["en", "af"]) {
      for (const variant of ["primary", "alternate"]) {
        await page.goto(url(`${locale}-${variant}.html`))
        assert.equal(await page.$eval("article", node => node.lang), locale)
        assert.equal(await page.$$("main article > h1 + p").then(nodes => nodes.length), 1)
        assert.equal(await page.$$("main article > p").then(nodes => nodes.length), 1)
        assert.equal(await page.$$("main script, main a, main button").then(nodes => nodes.length), 0)
        assert.ok(await page.$eval("article", node => node.scrollWidth <= node.clientWidth + 1))
        assert.ok(await page.$eval("article", node => getComputedStyle(node).display === "flow-root"))
      }
    }
  }

  await page.goto(url("en-primary.html"))
  await page.keyboard.press("Tab")
  assert.equal(await page.evaluate(() => document.activeElement.textContent), "EN")
  assert.ok(await page.evaluate(() => {
    const style = getComputedStyle(document.activeElement)
    return document.activeElement.matches(":focus-visible") && style.outlineStyle !== "none" && parseFloat(style.outlineWidth) > 0
  }))
  await page.keyboard.press("Tab")
  assert.equal(await page.evaluate(() => document.activeElement.textContent), "AF")
  await Promise.all([page.waitForNavigation(), page.keyboard.press("Enter")])
  assert.equal(await page.$eval("article", node => node.lang), "af")

  await page.setViewport({width: 320, height: 900})
  const initial = await page.$eval("article p", node => parseFloat(getComputedStyle(node).fontSize))
  await page.$$eval("article h1, article p", nodes => {
    for (const node of nodes) node.style.fontSize = `${parseFloat(getComputedStyle(node).fontSize) * 2}px`
  })
  assert.equal(await page.$eval("article p", node => parseFloat(getComputedStyle(node).fontSize)), initial * 2)
  assert.ok(await page.$eval("article", node => node.scrollWidth <= node.clientWidth + 1))

  const colors = await page.evaluate(() => {
    const canvas = document.createElement("canvas")
    const context = canvas.getContext("2d")
    const rgba = color => {
      context.clearRect(0, 0, 1, 1)
      context.fillStyle = color
      context.fillRect(0, 0, 1, 1)
      return [...context.getImageData(0, 0, 1, 1).data]
    }
    const paragraph = document.querySelector("article p")
    let alpha = 0
    const background = [0, 0, 0]
    for (let node = paragraph; node && alpha < 1; node = node.parentElement) {
      const style = getComputedStyle(node)
      if (style.backgroundImage !== "none" || Number(style.opacity) !== 1) return null
      const [red, green, blue, opacity] = rgba(style.backgroundColor)
      const contribution = (opacity / 255) * (1 - alpha)
      for (const [index, channel] of [red, green, blue].entries()) background[index] += channel * contribution
      alpha += contribution
    }
    if (alpha < 1) return null
    const [red, green, blue, opacity] = rgba(getComputedStyle(paragraph).color)
    const ink = [red, green, blue].map((channel, index) => channel * (opacity / 255) + background[index] * (1 - opacity / 255))
    return {ink, background}
  })
  assert.ok(colors, "an opaque background must be established from rendered ancestors")
  const contrast = contrastRatio(colors.ink, colors.background)
  assert.ok(contrast >= 4.5)

  const before = await page.evaluate(() => ({width: innerWidth, dpr: devicePixelRatio}))
  await page.keyboard.down("Control")
  await page.keyboard.press("+")
  await page.keyboard.up("Control")
  const after = await page.evaluate(() => ({width: innerWidth, dpr: devicePixelRatio}))
  await page.goto(url("withdrawn.html"))
  assert.equal(await page.$$("article, main p, main h1").then(nodes => nodes.length), 0)
  await page.goto(url("en-primary.html"))
  assert.equal(await page.$$("main article > h1 + p").then(nodes => nodes.length), 1)

  const zoomPage = await browser.newPage()
  const settings = await browser.newPage()
  const selector = "pierce/select#zoomLevel"
  let zoomEvidence
  let baseline
  try {
    await zoomPage.goto(url("en-primary.html"))
    baseline = await zoomPage.evaluate(() => ({outer: outerWidth, inner: innerWidth, dpr: devicePixelRatio, scale: visualViewport.scale, text: parseFloat(getComputedStyle(document.querySelector("article p")).fontSize)}))
    await settings.goto("chrome://settings/appearance")
    await settings.waitForSelector(selector, {visible: true})
    await settings.select(selector, "2")
    await zoomPage.waitForFunction(() => Math.abs(devicePixelRatio - 2) < 0.01, {timeout: 3000})
    zoomEvidence = await zoomPage.evaluate(() => ({outer: outerWidth, inner: innerWidth, dpr: devicePixelRatio, scale: visualViewport.scale, text: parseFloat(getComputedStyle(document.querySelector("article p")).fontSize)}))
    assert.equal(zoomEvidence.outer, baseline.outer)
    assert.ok(Math.abs(zoomEvidence.inner * 2 - baseline.inner) <= 1)
    assert.equal(zoomEvidence.scale, 1)
    assert.equal(zoomEvidence.text, baseline.text)
    for (const locale of ["en", "af"]) {
      await zoomPage.goto(url(`${locale}-primary.html`))
      assert.equal(await zoomPage.$eval("article", node => node.lang), locale)
      assert.ok(await zoomPage.$eval("article", node => node.scrollWidth <= node.clientWidth + 1 && node.getBoundingClientRect().width > 0 && node.getBoundingClientRect().right <= innerWidth + 1 && devicePixelRatio === 2))
      assert.equal(await zoomPage.$$("article > h1 + p").then(nodes => nodes.length), 1)
    }
  } finally {
    await settings.select(selector, "1")
    await zoomPage.waitForFunction(() => Math.abs(devicePixelRatio - 1) < 0.01, {timeout: 3000})
    if (baseline) assert.equal(await zoomPage.evaluate(() => innerWidth), baseline.inner)
    await settings.close()
    await zoomPage.close()
  }
  console.log(JSON.stringify({status: "PASS", browser: await browser.version(), widths: [320, 1440], keyboard: true, textEnlargement: "200% computed text sizes", contrast: {ratio: contrast, ...colors}, staticWithheldPage: true, zoomShortcut: {before, after}, nativeZoom200: zoomEvidence}))
} finally {
  await browser.close()
}
