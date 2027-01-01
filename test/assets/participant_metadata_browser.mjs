// Run against an isolated DEV or TEST preview with external browser tooling.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://127.0.0.1:4237"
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
  await page.setViewport({width: 1440, height: 900})
  const routes = [
    ["/dev/participant", "Today", "Vandag"],
    ["/dev/participant/week", "My week", "My week"],
    ["/dev/participant/track", "Track", "Teken aan"],
    ["/dev/participant/progress", "Progress", "Vordering"],
    ["/dev/participant/health", "Health profile", "Gesondheidsprofiel"],
    ["/dev/participant/care", "My care", "My sorg"],
  ]
  const expectPage = (path, language, heading) => page.waitForFunction(
    (path, language, heading) =>
      location.pathname === path &&
      location.search === "" &&
      document.documentElement.lang === language &&
      document.querySelector("#desk")?.lang === language &&
      document.querySelector("#workspace h1")?.textContent.trim() === heading &&
      document.title === heading &&
      document.querySelector('nav a[aria-current="page"]')?.getAttribute("href") === path &&
      document.querySelector(".desk__badge")?.textContent.trim() === (language === "af" ? "Voorbeelddata" : "Demo data") &&
      document.querySelectorAll("main").length === 1,
    {},
    path, language, heading
  )
  const visit = async (path, language, heading) => {
    await page.click('nav a[href="' + path + '"]')
    await expectPage(path, language, heading)
  }
  const checkLayout = async () => {
    for (const width of [320, 375, 768, 1440]) {
      await page.setViewport({width, height: 900})
      assert.ok(await page.evaluate(() =>
        document.documentElement.scrollWidth <= innerWidth && document.querySelectorAll("main").length === 1
      ), `Participant has horizontal overflow at ${width}px`)
    }
  }
  const openByKeyboard = async (selector, check) => {
    await page.waitForSelector(selector, {visible: true})
    await page.focus(selector)
    await page.keyboard.press("Enter")
    await page.waitForFunction(() => {
      const dialog = document.querySelector("dialog[open]")
      return dialog?.matches(":modal") && dialog.contains(document.activeElement) &&
        dialog.getAnimations().every(animation => animation.playState !== "running" && !animation.pending)
    })
    assert.ok(await page.$eval("dialog", dialog =>
      dialog.getAttribute("role") === "dialog" && document.getElementById(dialog.getAttribute("aria-labelledby")) !== null
    ))
    await check()
    assert.ok(await page.$eval("dialog", dialog =>
      dialog.open && dialog.matches(":modal") && dialog.contains(document.activeElement)
    ), "The native modal and focus must survive any acknowledged inner update")
    await page.keyboard.press("Escape")
    await page.waitForFunction(() => !document.querySelector("dialog"))
    await page.waitForFunction(selector => document.activeElement?.matches(selector), {}, selector)
  }

  await page.goto(base + "/dev/participant", {waitUntil: "networkidle0"})
  await page.waitForFunction(() => window.liveSocket?.isConnected())
  await expectPage("/dev/participant", "en", "Today")
  await page.evaluate(() => { window.__participantPreviewMount = true })
  await page.click("#water-add")
  await page.waitForFunction(() => document.querySelector("#water")?.textContent.startsWith("3 ×"))

  const meal = 'button[phx-value-detail="meal"]'
  const shopping = 'button[phx-value-detail="shopping"]'
  const journal = 'button[phx-value-detail="journal"]'
  const mealTitle = await page.$eval("#workspace .meal-photo + p + h2", el => el.textContent.trim())
  await page.click('[phx-click="style"]')
  await page.waitForSelector("#workspace .desk__steps")
  assert.equal(await page.$eval("#workspace .meal-photo + p + h2", el => el.textContent.trim()), mealTitle)
  await openByKeyboard(meal, async () => {
    assert.ok(await page.$eval("dialog", el => el.textContent.includes("120 g roasted chicken breast")))
  })

  await visit("/dev/participant/week", "en", "My week")
  await page.click('button[phx-value-day="1"]')
  await page.waitForFunction(() => document.querySelector('#participant-menu li:nth-child(2) p')?.textContent.trim() === "Lentil and tomato salad")
  const menu = () => page.$$eval("#participant-menu li p", els => els.map(el => el.textContent.trim()))
  const originalMenu = await menu()
  await page.click('button[phx-click="preference"]')
  await page.waitForSelector('button[phx-click="preference"][aria-pressed="true"]')
  assert.deepEqual(await menu(), originalMenu)
  await openByKeyboard(shopping, async () => {
    const checkbox = 'dialog input[phx-value-item="0"]'
    await page.waitForFunction(selector => {
      const input = document.querySelector(selector)
      if (!input || input.disabled) return false
      const rect = input.getBoundingClientRect()
      const target = document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2)
      return !!rect.width && !!rect.height && target === input
    }, {}, checkbox)
    await page.click(checkbox)
    await page.waitForFunction(selector => {
      const input = document.querySelector(selector)
      return input?.checked && input.hasAttribute("checked")
    }, {}, checkbox)
  })
  await openByKeyboard(shopping, async () => {
    assert.ok(await page.$eval('dialog input[phx-value-item="0"]', el => el.checked))
  })

  await visit("/dev/participant/track", "en", "Track")
  assert.deepEqual(await page.$$eval('button[phx-click="energy"]', buttons =>
    buttons.map(button => [button.type, button.value, button.getAttribute("phx-value-value")])
  ), [["button", "low", "low"], ["button", "steady", "steady"], ["button", "high", "high"]])
  await page.click('button[phx-value-value="high"]')
  await page.waitForSelector('button[phx-value-value="high"][aria-pressed="true"]')
  assert.deepEqual(await page.$$eval('button[phx-click="energy"][aria-pressed="true"]', buttons =>
    buttons.map(button => button.value)
  ), ["high"])
  await openByKeyboard(journal, async () => {
    assert.ok(await page.$eval("dialog", el => el.textContent.includes("Private sample only") && !el.querySelector("input, textarea, form")))
  })
  await page.click('button[phx-click="language"]')
  await expectPage("/dev/participant/track", "af", "Teken aan")
  await openByKeyboard(journal, async () => {
    assert.ok(await page.$eval("dialog", el => el.textContent.includes("Slegs ’n private voorbeeld")))
  })

  await visit("/dev/participant/progress", "af", "Vordering")
  await page.click('button[phx-click="period"]')
  await page.waitForFunction(() => document.querySelector("#workspace .desk__panel")?.textContent.includes("21 / 30"))
  assert.ok(await page.$eval("#participant-progress-note", el => el.textContent.includes("Slegs voorbeeldgeskiedenis")))
  await visit("/dev/participant/health", "af", "Gesondheidsprofiel")
  await page.focus("#participant-health details summary")
  await page.keyboard.press("Enter")
  await page.waitForSelector("#participant-health details[open]")
  assert.ok(await page.$eval("#participant-health", el => el.textContent.includes("Slegs ’n voorbeeldprofiel") && !el.querySelector("input, form")))
  await visit("/dev/participant/care", "af", "My sorg")
  assert.ok(await page.$eval("#participant-care", el => el.textContent.includes("Niks is met ’n werklike professionele persoon gedeel nie") && !el.querySelector("button, input, textarea, form")))

  for (const [path, , af] of routes) {
    await visit(path, "af", af)
    await checkLayout()
  }
  await page.click('button[phx-click="language"]')
  await expectPage("/dev/participant/care", "en", "My care")
  for (const [path, en] of routes) {
    await visit(path, "en", en)
    await checkLayout()
  }

  // A full remount would reset water to two; the same-mount marker also excludes a silent reload.
  await visit("/dev/participant", "en", "Today")
  await page.waitForFunction(() => document.querySelector("#water")?.textContent.startsWith("3 ×"))
  assert.ok(await page.evaluate(() => window.__participantPreviewMount))
  assert.ok(await page.evaluate(() => {
    const stores = JSON.stringify([Object.entries(localStorage), Object.entries(sessionStorage)])
    return !stores.includes("Lentil and tomato salad") && !stores.includes("Preparing lunch early") && location.search === ""
  }))

  const other = await browser.createBrowserContext()
  try {
    const fresh = await other.newPage()
    await fresh.goto(base + "/dev/participant")
    await fresh.waitForFunction(() =>
      window.liveSocket?.isConnected() && document.querySelector("#water")?.textContent.startsWith("2 ×") &&
      document.documentElement.lang === "en" && !window.__participantPreviewMount
    )
  } finally {
    await other.close()
  }
  assert.deepEqual(errors, [])
  console.log("Participant document metadata, six bilingual routes, scoped interactions and keyboard dialog proof PASS")
} finally {
  await browser.close()
}
