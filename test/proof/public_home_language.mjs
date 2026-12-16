import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"
import {createInterface} from "node:readline"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const input = await new Promise(resolve => createInterface({input:process.stdin}).once("line", line => resolve(JSON.parse(line))))
const base = "http://127.0.0.1:" + input.port
const browser = await require("puppeteer-core").launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome", headless: true
})
try {
  const page = await browser.newPage()
  let posts = 0
  page.on("request", request => {
    if (request.method() === "POST" && request.url() === base + "/language") posts++
  })
  await page.setRequestInterception(true)
  page.on("request", request => new URL(request.url()).origin === base ? request.continue() : request.abort())
  page.setDefaultTimeout(10000)
  await page.goto(base + "/login?locale=en")
  await page.type('[name="email"]', input.email)
  await page.type('[name="password"]', input.password)
  await Promise.all([page.waitForNavigation(), page.evaluate(() => document.querySelector('form[action="/login"]').requestSubmit())])
  const state = name => page.waitForSelector('#language-choice[data-state="' + name + '"]')
  const check = async (display, preference) => {
    assert.equal(page.url(), base + "/" + display + "#faq")
    assert.equal(await page.evaluate(() => document.documentElement.lang), display)
    assert.equal(await page.$eval("#language-choice", el => el.dataset.preference), preference)
  }
  await page.goto(base + "/af#faq")
  await state("current")
  await check("af", "en")
  await page.goto(base + "/en#faq")
  await state("applied")
  // Drop the first request before dispatch, then lose only the second response.
  await page.evaluate(() => {
    const send = window.fetch.bind(window)
    window.writes = []
    window.fetch = async (url, opts) => {
      if (opts?.method === "POST") {
        window.writes.push(opts.body.get("locale"))
        if (window.writes.length === 2 && (await send(url, opts)).status !== 204) throw Error("commit failed")
        throw Error("no acknowledgement")
      }
      if (window.offline) throw Error("read unavailable")
      return send(url, opts)
    }
  })
  const preference = async () => page.evaluate(async () => {
    const response = await fetch("/en", {cache: "no-store"})
    const doc = new DOMParser().parseFromString(await response.text(), "text/html")
    return doc.querySelector('#language-choice[data-owner="account"]').dataset.preference
  })
  const select = () => page.click('#language-choice a[hreflang="af"]')
  const recover = () => page.click("#language-retry")
  await select()
  await state("uncertain")
  await recover()
  await state("failed")
  await check("en", "en")
  assert.equal(await preference(), "en")
  await select()
  await state("uncertain")
  assert.equal(await preference(), "af")
  await page.evaluate(() => { window.offline = true })
  await recover()
  await state("uncertain")
  assert.equal(page.url(), base + "/en#faq")
  assert.deepEqual(await page.evaluate(() => window.writes), ["af", "af"])
  await page.evaluate(() => { window.offline = false })
  await Promise.all([page.waitForNavigation(), recover()])
  await state("applied")
  await check("af", "af")
  assert.equal(posts, 1)
  console.log(JSON.stringify({recovered:true}))
} finally {
  await browser.close()
  process.stdin.destroy()
}
