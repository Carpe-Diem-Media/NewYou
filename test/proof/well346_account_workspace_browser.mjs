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
    for (const [width, js] of [[320,false],[320,true],[375,false],[1280,true]]) {
      const ctx = await browser.createBrowserContext()
      try {
        stage = 'login'
        const page = await ctx.newPage()
        await page.setViewport({width,height:800})
        await page.setJavaScriptEnabled(js)
        await page.setRequestInterception(true)
        let signedIn = false, unexpectedWrites = 0
        page.on('request', req => {
          if (new URL(req.url()).origin !== data.origin) return req.abort()
          if (signedIn && !['GET', 'HEAD'].includes(req.method())) {
            unexpectedWrites++
            return req.abort()
          }
          return req.continue()
        })
        await page.goto(data.origin+'/login?locale='+locale)
        await page.type('input[name=email]', data.email)
        await page.type('input[name=password]', data.password)
        await Promise.all([page.waitForNavigation(),page.click('button[type=submit]')])
        assert.equal(page.url(), data.origin+'/session/protected')
        signedIn = true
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
        const assertAction = async path => {
          const selector = 'main a.ds-design-link'
          if (width === 320) {
            // The workspace uses pixel-based type tokens, independent of the root size.
            const doubled = await page.$eval(selector + ' span', label => {
              const size = node => parseFloat(getComputedStyle(node).fontSize)
              const original = size(label)
              const text = [...document.querySelectorAll('main p, main h1, main a span')]
                .map(node => [node, size(node), parseFloat(getComputedStyle(node).lineHeight)])
              document.documentElement.style.fontSize = '200%'
              for (const [node, font, line] of text) {
                node.style.fontSize = font * 2 + 'px'
                if (Number.isFinite(line)) node.style.lineHeight = line * 2 + 'px'
              }
              return size(label) === original * 2
            })
            assert(doubled)
          }
          const count = await page.$$eval('a[href],button,input,[tabindex]', nodes => nodes.length)
          for (let n = 0; n < count && !(await page.$eval(selector, el => el === document.activeElement)); n++) {
            await page.keyboard.press('Tab')
          }
          assert.equal(await page.$$eval('main a', nodes => nodes.length), 1)
          assert(await page.$eval(selector, (el, href, narrow) => {
            const rect = el.getBoundingClientRect(), style = getComputedStyle(el)
            const panel = el.closest('.desk__panel')?.getBoundingClientRect()
            const outline = parseFloat(style.outlineWidth)
            const spread = Math.max(0, outline + parseFloat(style.outlineOffset))
            const sample = document.createElement('canvas')
            sample.width = sample.height = 1
            const paint = sample.getContext('2d')
            paint.fillStyle = "transparent"
            paint.fillStyle = style.outlineColor
            paint.fillRect(0, 0, 1, 1)
            const visibleOutline = paint.getImageData(0, 0, 1, 1).data[3] > 0
            const within = panel && rect.left - spread >= Math.max(0, panel.left) - 1 &&
              rect.right + spread <= Math.min(innerWidth, panel.right) + 1 &&
              rect.top - spread >= -1 && rect.bottom + spread <= innerHeight + 1
            return el.getAttribute('href') === href && el === document.activeElement &&
              el.matches(':focus-visible') && style.outlineStyle !== 'none' &&
              style.outlineStyle !== 'hidden' && outline >= 2 && visibleOutline &&
              rect.width >= 44 && rect.height >= 44 &&
              el.textContent.trim() && el.scrollWidth <= el.clientWidth + 1 &&
              (!narrow || (within && parseFloat(getComputedStyle(document.documentElement).fontSize) >= 30)) &&
              document.documentElement.scrollWidth <= innerWidth + 1
          }, path + '?locale=' + locale, width === 320))
        }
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
        stage = 'profile-action'
        await assertAction('/primary-email-change')
        await previousLink()
        assert.equal(await focusedLink(), '/account/security?locale='+locale)
        stage = 'security'
        await Promise.all([page.waitForNavigation(),page.keyboard.press('Enter')])
        assert.equal(await page.$eval('nav [aria-current=page]', n => n.getAttribute('href')),'/account/security?locale='+locale)
        assert.equal(await page.$eval('main a', n => n.getAttribute('href')),'/session/manage?locale='+locale)
        stage = 'security-action'
        await assertAction('/session/manage')
        await page.goBack()
        assert.equal(await page.$eval('main a', n => n.getAttribute('href')),'/primary-email-change?locale='+locale)
        await page.goForward()
        assert.equal(await page.$eval('nav [aria-current=page]', n => n.getAttribute('href')),'/account/security?locale='+locale)
        assert.equal(await page.$eval('main a', n => n.getAttribute('href')),'/session/manage?locale='+locale)

        for (const [section, path] of [['profile', '/primary-email-change'], ['security', '/session/manage']]) {
          stage = section + '-action-navigation'
          const workspace = '/account/' + section + '?locale=' + locale
          const destination = data.origin + path + '?locale=' + locale
          const source = await page.goto(data.origin + workspace)
          assert.equal(source.status(), 200)
          assert.equal(page.url(), data.origin + workspace)
          await assertAction(path)
          const [arrival] = await Promise.all([page.waitForNavigation(), page.keyboard.press('Enter')])
          assert.equal(arrival.status(), 200)
          assert.equal(arrival.request().method(), 'GET')
          assert.equal(arrival.request().redirectChain().length, 0)
          assert.equal(arrival.url(), destination)
          assert.equal(page.url(), destination)
          assert.equal(await page.$eval('html', n => n.lang), locale)
        }
        assert.equal(unexpectedWrites, 0)
      } finally { await ctx.close() }
    }
  }
  process.stdout.write(JSON.stringify({stage:'passed'}))
} catch {
  process.stdout.write(JSON.stringify({stage}))
} finally { await browser.close() }
