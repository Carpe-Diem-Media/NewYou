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
  page.on("request", request => {
    if (new URL(request.url()).origin !== base) return request.abort()
    if (input.mode === "uncertain" && request.url() === base + "/language") {
      return request.respond({status: 503})
    }
    return request.continue()
  })
  if (input.mode === "lost") {
    await page.evaluateOnNewDocument(() => {
      const send = window.fetch.bind(window)
      window.fetch = async (url, options) => {
        const response = await send(url, options)
        if (url === "/language" && response.status === 204) throw Error("lost acknowledgement")
        return response
      }
    })
  }
  page.setDefaultTimeout(10000)
  if (input.mode === "recovery") {
    await recovery(page, () => posts)
  } else {
    await handoff(page, () => posts)
  }
  console.log(JSON.stringify({recovered:true}))
} finally {
  await browser.close()
  process.stdin.destroy()
}

async function handoff(page, posts) {
  const target = input.initial === "en" ? "af" : "en"
  const deliberate = input.mode !== "passive"
  const follow = selector => Promise.all([page.waitForNavigation(), page.click(selector)])
  const login = async password => {
    await page.type("#email", input.email)
    await page.type("#password", password)
    await follow('#password-login button[type="submit"]')
  }
  const stored = () => page.evaluate(() => localStorage.getItem("newyou.interface.language"))
  if (deliberate) {
    await page.goto(base + "/" + input.initial)
    await follow('#language-choice a[hreflang="' + target + '"]')
    assert.equal(await stored(), target)
  } else {
    await page.goto(base + "/" + target)
  }
  if (input.mode === "transfer") {
    await follow('footer a[href="/register?locale=' + target + '"]')
    assert.equal(await page.$eval('[name="registration[preferred_language]"]', el => el.value), target)
    // Displaying the original locale again must not replace the deliberate choice.
    await page.goto(base + "/" + input.initial)
  }
  if (input.mode === "register") {
    await follow('footer a[href="/register?locale=' + target + '"]')
    await follow('nav a[lang="' + input.initial + '"]')
    await register(page)
    await page.goto(base + "/" + input.initial)
  }
  const displayed = await page.evaluate(() => document.documentElement.lang)
  await follow('footer a[href="/login?locale=' + displayed + '"]')
  if (input.mode === "transfer") {
    await login("incorrect password")
    assert(await page.$("#sign-in-error"))
    assert.equal(posts(), 0)
    assert.equal(await stored(), target)
  }
  await login(input.password)
  assert.equal(page.url(), base + "/session/protected")
  if (deliberate && input.mode !== "register") {
    const outcome = input.mode === "transfer" ? "applied" : "uncertain"
    await page.waitForSelector('#language-handoff[data-state="' + outcome + '"]')
    if (outcome === "uncertain") {
      assert(await page.$eval("#language-handoff", el => el.checkVisibility() && el.textContent === el.dataset.uncertain))
      await page.setOfflineMode(true)
      await Promise.all([
        page.waitForRequest(r => r.method() === "GET" && r.url() === base + "/" + target),
        page.click("#language-handoff-retry")
      ])
      await page.waitForSelector('#language-handoff-retry:enabled', {visible: true})
      assert.equal(await page.$eval("#language-handoff", el => el.dataset.state), "uncertain")
      await page.setOfflineMode(false)
      await page.click("#language-handoff-retry")
      const resolved = input.mode === "lost" ? "applied" : "failed"
      await page.waitForSelector('#language-handoff[data-state="' + resolved + '"]')
      assert.equal(posts(), 1)
      if (resolved === "failed") {
        await follow("#language-handoff-retry")
        assert.equal(page.url(), base + "/" + target)
        assert.equal(posts(), 1)
      }
    }
    assert.equal(await stored(), null)
  }
  await page.goto(base + "/" + target)
  const expected = ["transfer", "lost"].includes(input.mode) ? target : input.initial
  assert.equal(await page.$eval("#language-choice", el => el.dataset.preference), expected)
  assert.equal(await page.evaluate(() => document.documentElement.lang), target)
  await page.goto(base + "/session/protected")
  assert.equal(await page.$("#language-handoff"), null)
  const writes = deliberate && input.mode !== "register" ? 1 : 0
  assert.equal(posts(), writes)
  if (input.magic) {
    await follow('#session-logout button[type="submit"]')
    await page.goto(base + "/en")
    assert.equal(await page.$eval("#language-choice", el => el.dataset.owner), "local")
    assert.equal(await stored(), null)
    // The second Account starts in Afrikaans. Only a new choice may replace it.
    const fresh = input.mode === "transfer"
    if (fresh) await follow('#language-choice a[hreflang="en"]')
    const query = new URLSearchParams({locale: "en", proof: input.magic})
    await page.goto(base + "/login/magic/confirm?" + query)
    await follow('#magic-login-confirmation button[type="submit"]')
    assert.equal(new URL(page.url()).pathname, "/session/protected")
    if (fresh) await page.waitForSelector('#language-handoff[data-state="applied"]')
    await page.goto(base + "/en")
    assert.equal(await page.$eval("#language-choice", el => el.dataset.preference), fresh ? "en" : "af")
    assert.equal(posts(), writes + Number(fresh))
  }
}

async function register(page) {
  const operation = await page.$eval('#registration-form [name="registration[operation_id]"]', el => el.value)
  await page.type("#registration-first-name", "Proof")
  await page.type("#registration-surname", "Participant")
  await page.type("#registration-email", input.email)
  await page.type("#registration-password", input.password)
  for (const id of ["age", "terms", "privacy"]) await page.click("#registration-" + id)
  const submit = selector => Promise.all([page.waitForNavigation(), page.$eval(selector, form => form.requestSubmit())])
  await submit("#registration-form")
  assert(await page.$("#pending-heading"))
  assert.equal(await page.evaluate(() => localStorage.getItem("newyou.interface.language")), null)
  const proof = await page.evaluate(async operation => {
    const response = await fetch("/__proof/delivery?" + new URLSearchParams({operation}))
    return (await response.json()).proof
  }, operation)
  await page.goto(base + "/verification/confirm?" + new URLSearchParams({proof, locale: input.initial}))
  await submit("#email-confirmation")
}

async function recovery(page, posts) {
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
  assert.equal(posts(), 1)
}
