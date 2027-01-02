import {createRequire} from 'node:module'
import {createInterface} from 'node:readline'
import assert from 'node:assert/strict'

const reader = createInterface({input: process.stdin})
const next = () => new Promise(resolve => reader.once('line', resolve))
const input = JSON.parse(await next())
const {launch} = createRequire(import.meta.url)('puppeteer-core')
const browser = await launch({executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true, args: ['--disable-background-networking', '--disable-sync']})
let stage = 'setup'

try {
  const context = await browser.createBrowserContext()
  const device = await browser.createBrowserContext()
  const other = await browser.createBrowserContext()
  const page = await context.newPage()
  const resumed = await device.newPage()
  const foreign = await other.newPage()
  const path = locale => input.origin + '/health-fixture/' + locale
  const login = async (p,email,password,label) => {
    stage='login-'+label+'-get'
    await p.setRequestInterception(true)
    p.on('request', r => new URL(r.url()).origin === input.origin ? r.continue() : r.abort())
    const entry = await p.goto(input.origin+'/login?locale=en')
    assert.equal(entry.status(),200)
    stage='login-'+label+'-controls'
    assert(await p.$('[name=email]'))
    assert(await p.$('[name=password]'))
    await p.type('[name=email]',email)
    await p.type('[name=password]',password)
    stage='login-'+label+'-post'
    const [landed] = await Promise.all([p.waitForNavigation(),p.click('button[type=submit]')])
    assert.equal(landed.status(),200)
    stage='login-'+label+'-landing'
    assert(new URL(p.url()).pathname === '/session/protected')
  }
  const navigate = async (p,l,expected=200) => {
    const previous = stage
    stage=previous+'-entry-status'
    const r = await p.goto(path(l))
    assert.equal(r.status(),expected)
    stage=previous+'-entry-cache'
    assert.equal(r.headers()['cache-control'],'private, no-store')
    stage=previous+'-entry-referrer'
    assert.equal(r.headers()['referrer-policy'],'no-referrer')
    stage=previous+'-entry-response-path'
    assert.equal(r.url(),path(l))
    // Chrome may show an internal error document for the deliberately empty
    // denied HTTP response. Verify its exact response URL and absence of
    // protected DOM; only successful pages have a product-document URL.
    if (expected === 200) {
      stage=previous+'-entry-document-path'
      assert.equal(p.url(),path(l))
    } else {
      stage=previous+'-entry-denied-dom'
      assert.equal(await p.$('#field-1'),null)
    }
    stage=previous
    return r
  }

  await login(page,input.email,input.password,'owner-first')
  await login(resumed,input.email,input.password,'owner-device')
  await login(foreign,input.foreign_email,input.foreign_password,'foreign')
  stage='owner'
  await navigate(page,'en')
  stage='foreign'
  await navigate(foreign,'en',404)
  assert.equal(await foreign.$('#field-1'),null)

  stage='keyboard'
  await page.keyboard.press('Tab')
  assert(await page.evaluate(() => document.activeElement.matches('nav a:focus-visible')))
  await page.keyboard.press('Tab')
  assert(await page.evaluate(() => document.activeElement.matches('#observe-1 select:focus-visible')))
  await page.select('#observe-1 select','present')
  const formBody = await page.$eval('#observe-1', form => new URLSearchParams(new FormData(form)).toString())
  const state = p => p.$eval('#field-1',el => el.dataset.state)
  assert.equal(await state(page),'missing')
  await navigate(resumed,'af')
  assert.equal(await state(resumed),'missing')

  // The application intentionally allows native self forms but not script
  // network connections. Prove that boundary rather than relaxing CSP for
  // the automation. Preserve exact native form bytes for a browser retry.
  stage='csp-connect-denial'
  assert(await page.evaluate(async () => {
    try { await fetch(location.pathname); return false }
    catch (error) { return error instanceof TypeError }
  }))
  const submitBytes = async (p,body) => {
    const [response] = await Promise.all([
      p.waitForNavigation(),
      p.evaluate(encoded => {
        const form = document.createElement('form')
        form.method = 'post'
        form.action = location.pathname
        for (const [name,value] of new URLSearchParams(encoded)) {
          const input = document.createElement('input')
          input.type='hidden'
          input.name=name
          input.value=value
          form.appendChild(input)
        }
        document.body.appendChild(form)
        form.submit()
      },body)
    ])
    return response
  }

  stage='lost-ack-native-form'
  // Commit through actual browser form navigation and intentionally discard
  // the acknowledgement. Only a new isolated context observes the effect.
  await Promise.all([page.waitForNavigation(),page.click('#observe-1 button')])
  stage='lost-ack-fresh-device'
  await navigate(resumed,'af')
  assert.equal(await state(resumed),'present')
  stage='lost-ack-exact-browser-replay'
  const replay = await submitBytes(page,formBody)
  assert.equal(replay.status(),200)
  await navigate(page,'en')
  assert.equal(await state(page),'present')
  await Promise.all([page.waitForNavigation(),page.click('nav a')])
  assert.equal(await state(page),'present')
  assert.equal(await page.evaluate(() => document.documentElement.lang),'af')

  stage='reflow'
  for (const width of [320,390,744,1440]) {
    await page.setViewport({width,height:900})
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  }
  await page.setViewport({width:320,height:900})
  await page.evaluate(() => {document.documentElement.style.fontSize = '200%'})
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  assert(await page.evaluate(() => !sessionStorage.length && Object.keys(localStorage).every(k => k === 'phx:theme')))
  assert(await page.evaluate(() => [...document.forms].every(f => f.autocomplete === 'off')))
  assert(await page.evaluate(() => [...document.querySelectorAll('script')].length === 1
    && !!document.querySelector('script').nonce
    && !document.querySelector('script').src))

  stage='error'
  const pending = await page.$eval('#observe-2', form => {
    form.querySelector('select').value = 'present'
    return new URLSearchParams(new FormData(form)).toString()
  })
  const invalid = new URLSearchParams(pending)
  invalid.set('value','invalid-fixture-token')
  const err = await submitBytes(page,invalid.toString())
  assert.equal(err.status(),422)
  assert(await page.$('#operation-error[role=alert]'))
  assert(await page.evaluate(() => !document.body.innerText.includes('invalid-fixture-token')))

  // Put a previously authorized independent device on an ordinary landing.
  // Back navigation after withdrawal must not restore that prior protected GET.
  stage='device-leaves-protected'
  const safe = await resumed.goto(input.origin+'/session/protected')
  assert.equal(safe.status(),200)
  assert.equal(await resumed.$('#field-1'),null)

  stage='withdraw'
  process.stdout.write('WITHDRAW\n')
  assert.equal(await next(),'CONTINUE')
  stage='withdraw-stale-native-form'
  const denied = await submitBytes(page,pending)
  assert.equal(denied.status(),404)
  assert.equal(denied.url(),path('af'))
  assert.equal(await page.$('#field-1'),null)
  stage='withdraw-back'
  await resumed.goBack()
  // A bfcache restore is hidden immediately by pagehide; a persisted restore
  // reloads with current server authority. Wait for actual denied DOM.
  await resumed.waitForFunction(() => !document.querySelector('#field-1'), {timeout: 10000})
  assert.equal(await resumed.$('#field-1'),null)
  stage='withdraw-reconnect'
  await navigate(page,'af',404)
  await navigate(resumed,'en',404)
  assert.equal(await page.$('#field-1'),null)
  assert.equal(await resumed.$('#field-1'),null)
  process.stdout.write('PASS\n')
} catch (error) {
  // Only fixed stage names and numeric assertion statuses may leave Chrome.
  // Never print DOM, tokens, URLs, response values or identity details.
  console.error('Health fixture browser proof stopped at '+stage+
    (Number.isInteger(error?.actual) ? ' (observed code '+error.actual+')' : ''))
  process.exitCode=1
} finally {
  reader.close()
  process.stdin.pause()
  await browser.close()
}
