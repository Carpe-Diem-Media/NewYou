// WELL-144: an explicit disposable TEST-only witness for the real rejected form.
// The normal read-only product focus suite keeps its all-POST block.
import assert from 'node:assert/strict'
import {createRequire} from 'node:module'
import {resolve} from 'node:path'

assert.equal(process.env.WELL144_INVALID_BROWSER_TEST, '1', 'explicit invalid-form proof is required')
assert.equal(process.env.MIX_ENV, 'test', 'the application must be isolated TEST')
assert.match(process.env.NEWYOU_DISPOSABLE_TEST_ID || '', /^[a-f0-9]{32}$/, 'owned disposable execution required')
const base = new URL(process.env.DESIGN_SYSTEM_URL || '')
assert.equal(base.protocol, 'http:')
assert.equal(base.hostname, '127.0.0.1')
assert.ok(Number(base.port) >= 1024)
assert.ok(!base.username && !base.password && !base.search && !base.hash && base.pathname === '/')
const endpoint = new URL('/register', base).href
const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || '.', 'package.json'))
const ids = ['registration-first-name', 'registration-surname', 'registration-email', 'registration-password']
const surname = 'Synthetic Example'
const expected = locale => new Map([
  ['_csrf_token', null],
  ['registration[operation_id]', null],
  ['registration[preferred_language]', locale],
  ['registration[first_name]', ''],
  ['registration[surname]', surname],
  ['registration[email]', ''],
  ['registration[password]', '']
])

function exactInvalidForm(body, locale) {
  if (typeof body !== 'string' || body.length > 2048) return false
  const params = new URLSearchParams(body)
  const fields = expected(locale)
  return params.size === fields.size && [...fields].every(([key, value]) => {
    const entries = params.getAll(key)
    return entries.length === 1 && (value === null ? entries[0].length > 0 : entries[0] === value)
  })
}

const labelCopy = ids => ids.map(id => {
  const input = document.getElementById(id)
  const label = input?.closest('label.ds-floating-control')
  return label?.htmlFor === id ? label.querySelector('.ds-floating-label')?.textContent?.trim() : null
})

let browser, count = 0
try {
  browser = await require('puppeteer-core').launch({
    headless: true, executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome'
  })
  for (const route of ['/', '/register']) for (const locale of ['en', 'af']) {
    const context = await browser.createBrowserContext()
    try {
      const page = await context.newPage()
      let armed = false, released = 0, deniedWrites = 0, interceptionFailure = false, pageErrors = 0
      page.on('pageerror', () => {pageErrors++})
      await page.setViewport({width: 320, height: 1000})
      await page.setRequestInterception(true)
      page.on('request', request => {
        void (async () => {
          const method = request.method()
          const sameOrigin = new URL(request.url()).origin === base.origin
          if (method === 'GET' || method === 'HEAD') {
            if (sameOrigin) await request.continue()
            else await request.abort()
            return
          }
          const type = (request.headers()['content-type'] || '').split(';', 1)[0]
          if (armed && method === 'POST' && request.url() === endpoint &&
              type === 'application/x-www-form-urlencoded' && request.isNavigationRequest()) {
            // Consume the single allowance before awaiting the exact body so
            // another request cannot race the one permitted rejected attempt.
            armed = false
            if (typeof request.fetchPostData === 'function' &&
                exactInvalidForm(await request.fetchPostData(), locale)) {
              released++
              await request.continue()
              return
            }
          }
          deniedWrites++
          await request.abort()
        })().catch(async () => {
          interceptionFailure = true
          if (!request.isInterceptResolutionHandled()) await request.abort().catch(() => {})
        })
      })
      const entry = await page.goto(new URL(`${route}?locale=${locale}`, base).href, {waitUntil: 'networkidle0'})
      assert.equal(entry.status(), 200)
      const initialCopy = await page.evaluate(labelCopy, ids)
      assert.ok(initialCopy.every(Boolean), 'the actual governed labels are present before rejection')
      await page.$eval('#registration-form', (form, fixtureSurname) => {
        for (const name of ['first_name', 'email', 'password']) form.elements.namedItem(`registration[${name}]`).value = ''
        form.elements.namedItem('registration[surname]').value = fixtureSurname
        for (const name of ['confirmed_age_18', 'terms_accepted', 'privacy_accepted']) {
          form.elements.namedItem(`registration[${name}]`).checked = false
        }
        // Exercise the server's rejection path, not native browser validation.
        // The network guard above refuses any other form, including valid input.
        form.noValidate = true
      }, surname)
      armed = true
      const [response] = await Promise.all([
        page.waitForNavigation({waitUntil: 'networkidle0'}),
        page.click('#registration-submit')
      ])
      assert.equal(response.status(), 200)
      assert.equal(response.url(), endpoint)
      assert.equal(response.request().method(), 'POST')
      assert.equal(released, 1)
      assert.equal(deniedWrites, 0)
      assert.equal(interceptionFailure, false)
      assert.equal(pageErrors, 0)
      assert.deepEqual(await page.evaluate(labelCopy, ids), initialCopy)
      const rejection = await page.evaluate(() => {
        const first = document.getElementById('registration-first-name')
        const password = document.getElementById('registration-password')
        const error = document.getElementById('registration-first-name-error')
        return {
          language: document.documentElement.lang,
          hasForm: !!document.querySelector('#registration-form'),
          invalid: first?.getAttribute('aria-invalid'),
          errorId: first?.getAttribute('aria-describedby'),
          nativeError: error?.getAttribute('role') === 'alert' && !!error.textContent.trim(),
          surname: document.getElementById('registration-surname')?.value,
          unfilledPassword: !!password && password.value === '' && !password.hasAttribute('value'),
          pending: !!document.querySelector('[data-registration-submitted], #verification-resend-form')
        }
      })
      assert.deepEqual(rejection, {
        language: locale, hasForm: true, invalid: 'true', errorId: 'registration-first-name-error',
        nativeError: true, surname, unfilledPassword: true, pending: false
      })
      count++
    } finally {await context.close()}
  }
  console.log(JSON.stringify({status: 'PASS', invalidOnlyCases: count, validSubmissions: 0}))
} finally {if (browser) await browser.close()}
