// Run against an isolated DEV or TEST preview with external browser tooling.
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://127.0.0.1:4237"
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
  headless: true,
})

try {
  const page = await browser.newPage()
  const expectPage = (path, language, heading) => page.waitForFunction(
    (path, language, heading) =>
      location.pathname === path &&
      document.documentElement.lang === language &&
      document.querySelector("#desk")?.lang === language &&
      document.querySelector("#workspace h1")?.textContent.trim() === heading &&
      document.title === heading,
    {},
    path, language, heading
  )

  await page.goto(`${base}/dev/participant`, {waitUntil: "networkidle0"})
  await page.waitForFunction(() => window.liveSocket?.isConnected())
  await expectPage("/dev/participant", "en", "Today")
  await page.click("#water-add")
  await page.waitForFunction(() => document.querySelector("#water")?.textContent.startsWith("3 ×"))

  await page.click('nav a[href="/dev/participant/track"]')
  await expectPage("/dev/participant/track", "en", "Track")
  await page.click('button[phx-click="language"]')
  await expectPage("/dev/participant/track", "af", "Teken aan")
  await page.click('nav a[href="/dev/participant/progress"]')
  await expectPage("/dev/participant/progress", "af", "Vordering")
  await page.click('button[phx-click="language"]')
  await expectPage("/dev/participant/progress", "en", "Progress")

  // A full remount would reset the water count to two.
  await page.click('nav a[href="/dev/participant"]')
  await expectPage("/dev/participant", "en", "Today")
  await page.waitForFunction(() => document.querySelector("#water")?.textContent.startsWith("3 ×"))
  console.log("Participant document metadata proof PASS")
} finally {
  await browser.close()
}
