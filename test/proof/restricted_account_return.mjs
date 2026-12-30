import { resolve } from 'node:path'
// Opt-in synthetic Chromium proof. Only fixed stage names are emitted.
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { createInterface } from 'node:readline'

const input = createInterface({ input: process.stdin })
const data = await new Promise(resolve => input.once('line', line => resolve(JSON.parse(line))))
input.close()
process.stdin.pause()
const { launch } = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || '.', 'package.json'))('puppeteer-core')
const browser = await launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true, args: ['--disable-background-networking', '--disable-sync'] })
let stage = 'start'
try {
  for (const [brand, title] of [['nuwe-jy', 'Nuwe Jy'], ['demo-b', 'Demo B']]) {
    for (const locale of ['en', 'af']) {
      for (const width of [375, 1280]) {
        const context = await browser.createBrowserContext()
        try {
          const page = await context.newPage()
          await page.setViewport({ width, height: 800 })
          let unsafeUrl = false
          await page.setRequestInterception(true)
          page.on('request', request => {
            const url = new URL(request.url())
            if (url.origin !== data.origin) return request.abort()
            if ([data.email, data.password].some(secret => decodeURIComponent(url.search).includes(secret))) unsafeUrl = true
            return request.continue()
          })
          stage = 'entry selection'
          await page.goto(`${data.origin}/start/${brand}?locale=${locale}`)
          assert.equal(page.url(), `${data.origin}/login?locale=${locale}`)
          assert.equal(await page.$eval('html', node => node.lang), locale)
          assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))

          stage = 'accessible sign-in failure'
          await page.type('#email', data.email)
          await page.type('#password', 'incorrect password')
          await Promise.all([page.waitForNavigation(), page.keyboard.press('Enter')])
          stage = 'error alert'
          assert(await page.$eval('#sign-in-error', node => node.getAttribute('role') === 'alert' && node.textContent.trim().length > 0))
          assert(await page.$eval('#email', node => node.getAttribute('aria-describedby') === 'sign-in-error'))
          assert(await page.$eval('#password', node => node.getAttribute('aria-describedby') === 'sign-in-error'))
          stage = 'error autofocus'
          await page.waitForFunction(() => document.activeElement.id === 'sign-in-error', {timeout: 3000})

          stage = 'keyboard sign-in'
          await page.keyboard.press('Tab')
          assert.equal(await page.evaluate(() => document.activeElement.id), 'email')
          assert(await page.$eval('#email', node => node.matches(':focus-visible') && parseFloat(getComputedStyle(node).outlineWidth) >= 2))
          await page.type('#email', data.email)
          await page.keyboard.press('Tab')
          assert.equal(await page.evaluate(() => document.activeElement.id), 'password')
          await page.type('#password', data.password)
          await Promise.all([page.waitForNavigation(), page.keyboard.press('Enter')])
          assert.equal(page.url(), `${data.origin}/entry/${brand}?locale=${locale}`)
          assert.equal((await page.$eval('h1', node => node.textContent)).trim(), title)
          assert.equal(await page.$eval('html', node => node.lang), locale)
          assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))

          stage = 'restricted navigation'
          for (const path of ['/account/profile', '/account/security', '/session/manage', '/primary-email-change']) {
            assert.equal(await page.$$eval('a[href]', (nodes, path) => nodes.filter(node => new URL(node.href).pathname === path).length, path), 0)
          }
          assert.equal(unsafeUrl, false)
          stage = 'logout'
          const logout = '#session-logout button[type=submit]'
          const focusableCount = await page.$$eval('a[href],button,input,select,textarea,[tabindex]', nodes => nodes.length)
          for (let n = 0; n < focusableCount; n++) {
            await page.keyboard.press('Tab')
            if (await page.$eval(logout, node => node === document.activeElement)) break
          }
          assert(await page.$eval(logout, node => node === document.activeElement))
          assert(await page.$eval('#session-logout button[type=submit]', node => node.matches(':focus-visible') && parseFloat(getComputedStyle(node).outlineWidth) >= 2))
          await Promise.all([page.waitForNavigation(), page.keyboard.press('Enter')])
          const denied = await page.goto(`${data.origin}/entry/${brand}?locale=${locale}`)
          assert(denied.status() !== 200 || new URL(page.url()).pathname !== `/entry/${brand}`)
          assert.equal(unsafeUrl, false)
        } finally {
          await context.close()
        }
      }
    }
  }
  process.stdout.write(JSON.stringify({ stage: 'passed' }))
} catch {
  console.error(stage)
  process.stdout.write(JSON.stringify({ stage }))
} finally {
  await browser.close()
}
