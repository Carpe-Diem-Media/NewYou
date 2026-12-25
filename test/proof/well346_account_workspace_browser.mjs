// Opt-in local Chromium proof. Emit only fixed success/failure stages.
import { createRequire } from 'node:module'
import { createInterface } from 'node:readline'
import assert from 'node:assert/strict'

const input = createInterface({ input: process.stdin })
const data = await new Promise(resolve => input.once('line', line => resolve(JSON.parse(line))))
input.close()
process.stdin.pause()
const { launch } = createRequire(import.meta.url)('puppeteer-core')
const browser = await launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true, args: ['--disable-background-networking','--disable-sync'] })
let stage = 'login'
try {
  for (const locale of ['en','af']) {
    for (const [width, js] of [[375,false],[1280,true]]) {
      const ctx = await browser.createBrowserContext()
      try {
        stage = 'login'
        const page = await ctx.newPage()
        await page.setViewport({width,height:800})
        await page.setJavaScriptEnabled(js)
        await page.setRequestInterception(true)
        page.on('request', req => new URL(req.url()).origin === data.origin ? req.continue() : req.abort())
        await page.goto(data.origin+'/login?locale='+locale)
        await page.type('input[name=email]', data.email)
        await page.type('input[name=password]', data.password)
        await Promise.all([page.waitForNavigation(),page.click('button[type=submit]')])
        assert.equal(page.url(), data.origin+'/session/protected')
        stage = 'protected account link'
        const href = '/account/profile?locale='+locale
        const link = 'a[href="'+href+'"]'
        assert.equal(await page.$$eval(link, nodes => nodes.map(n => n.innerText.trim()).join('|')),
          locale === 'en' ? 'My account' : 'My rekening')
        const focusableCount = await page.$$eval('a[href],button,input,select,textarea,[tabindex]', nodes => nodes.length)
        for (let n = 0; n < focusableCount; n++) {
          await page.keyboard.press('Tab')
          if (await page.$eval(link, node => node === document.activeElement)) break
        }
        assert(await page.$eval(link, node => node.matches(':focus-visible') &&
          parseFloat(getComputedStyle(node).outlineWidth) >= 2))
        const [response] = await Promise.all([page.waitForNavigation(),page.keyboard.press('Enter')])
        stage = 'profile'
        assert.equal(response.status(),200)
        assert.equal(page.url(),data.origin+href)
        assert.equal(await page.$eval('html', n => n.lang),locale)
        assert.equal(await page.$eval('nav [aria-current=page]', n => n.getAttribute('href')),'/account/profile?locale='+locale)
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
        stage = 'skip'
        await page.keyboard.press('Tab')
        assert(await page.evaluate(() => document.activeElement.matches('a[href="#workspace"]')))
        await page.keyboard.press('Enter')
        assert(await page.evaluate(() => document.activeElement.id === 'workspace'))
        stage = 'navigation'
        // Start at the skip link's real destination. Traverse the two native
        // menu links in both directions; do not assign focus with script.
        const focusedLink = () => page.evaluate(() => document.activeElement.closest('nav') &&
          document.activeElement.getAttribute('href'))
        const previousLink = async () => {
          await page.keyboard.down('Shift')
          try { await page.keyboard.press('Tab') } finally { await page.keyboard.up('Shift') }
        }
        await previousLink()
        assert.equal(await focusedLink(), '/account/security?locale='+locale)
        await previousLink()
        assert.equal(await focusedLink(), '/account/profile?locale='+locale)
        await page.keyboard.press('Tab')
        assert.equal(await focusedLink(), '/account/security?locale='+locale)
        assert(await page.evaluate(() => document.activeElement.matches(':focus-visible') &&
          parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2))
        await Promise.all([page.waitForNavigation(),page.keyboard.press('Enter')])
        assert.equal(await page.$eval('nav [aria-current=page]', n => n.getAttribute('href')),'/account/security?locale='+locale)
        assert.equal(await page.$eval('main a', n => n.getAttribute('href')),'/session/manage?locale='+locale)
        await page.goBack()
        assert.equal(await page.$eval('main a', n => n.getAttribute('href')),'/primary-email-change?locale='+locale)
        await page.goForward()
        assert.equal(await page.$eval('nav [aria-current=page]', n => n.getAttribute('href')),'/account/security?locale='+locale)
        assert.equal(await page.$eval('main a', n => n.getAttribute('href')),'/session/manage?locale='+locale)
      } finally { await ctx.close() }
    }
  }
  process.stdout.write(JSON.stringify({stage:'passed'}))
} catch {
  process.stdout.write(JSON.stringify({stage}))
} finally { await browser.close() }
