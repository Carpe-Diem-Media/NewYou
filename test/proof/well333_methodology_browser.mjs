// Opt-in, like the checkout browser proof. Only fixed stage names leave Chrome.
import {createRequire} from 'node:module'
import {createInterface} from 'node:readline'
import assert from 'node:assert/strict'

const reader = createInterface({input: process.stdin})
const input = await new Promise(resolve => reader.once('line', line => resolve(JSON.parse(line))))
reader.close()
process.stdin.pause()
const {launch} = createRequire(import.meta.url)('puppeteer-core')
const browser = await launch({executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true, args: ['--disable-background-networking', '--disable-sync']})
let stage = 'login'
try {
  const page = await browser.newPage()
  await page.setRequestInterception(true)
  page.on('request', request => new URL(request.url()).origin === input.origin ? request.continue() : request.abort())
  await page.emulateMediaFeatures([{name: 'prefers-reduced-motion', value: 'reduce'}])
  const follow = async selector => {
    const [response] = await Promise.all([page.waitForNavigation(), page.click(selector)])
    assert.equal(response.status(), 200)
  }
  await browser.setCookie({url: input.origin, name: '_new_you_key', value: input.cookie, httpOnly: true})
  const response = await page.goto(input.origin + '/operations/methodology/en')
  assert.equal(response.status(), 200)
  stage = 'keyboard'
  await page.keyboard.press('Tab')
  await page.keyboard.press('Tab')
  assert(await page.evaluate(() => document.activeElement.matches('#open-publish button:focus-visible') &&
    parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2))
  await Promise.all([page.waitForNavigation(), page.keyboard.press('Enter')])
  stage = 'pending'
  await page.evaluate(() => {
    document.addEventListener('submit', event => {
      event.preventDefault()
      document.body.dataset.waiting = String(!document.querySelector('#pending').hidden)
    }, {once:true})
  })
  await page.click('#publish button')
  assert.equal(await page.evaluate(() => document.body.dataset.waiting), 'true')
  stage = 'timeout recovery'
  await page.waitForSelector('#recover:not([hidden]) button', {visible:true, timeout:20000})
  assert(await page.$eval('#publish button', button => button.disabled))
  assert(await page.evaluate(() => document.activeElement.matches('#recover button')))
  await follow('#recover button')
  assert((await page.$eval('[role=alert]', el => el.innerText)).includes('not been confirmed'))
  assert(await page.$('#publish button'))
  stage = 'publication'
  await follow('#publish button')
  await follow('#preview-action button')
  assert((await page.$eval('#preview', el => el.innerText)).includes('One'))
  stage = 'language'
  await follow('#language button')
  await follow('#preview-action button')
  assert.equal(await page.evaluate(() => document.documentElement.lang), 'af')
  assert((await page.$eval('#preview', el => el.innerText)).includes('Toets'))
  stage = 'reflow'
  await page.setViewport({width:320, height:800})
  for (const theme of ['light', 'dark']) {
    assert(await page.evaluate(theme => {
      document.documentElement.dataset.theme = theme
      document.documentElement.style.fontSize = '200%'
      const context = document.createElement('canvas').getContext('2d')
      const luminance = color => {
        context.fillStyle = color
        context.fillRect(0, 0, 1, 1)
        return Array.from(context.getImageData(0, 0, 1, 1).data).slice(0, 3)
          .map(v => v / 255)
          .map(v => v <= .04045 ? v/12.92 : ((v+.055)/1.055)**2.4)
          .reduce((sum,v,i) => sum + v*[.2126,.7152,.0722][i], 0)
      }
      const contrast = el => {
        const style = getComputedStyle(el)
        const a = luminance(style.color), b = luminance(style.backgroundColor)
        return (Math.max(a,b)+.05)/(Math.min(a,b)+.05) >= 4.5
      }
      return matchMedia('(prefers-reduced-motion: reduce)').matches &&
        document.documentElement.scrollWidth <= innerWidth && contrast(document.querySelector('main').parentElement) &&
        [...document.querySelectorAll('main button')].every(contrast)
    }, theme))
  }
  stage = 'withdrawal'
  await follow('#retire button')
  assert.equal(await page.$('#preview-action'), null)
  await follow('#withdraw button')
  assert.equal(await page.$('#withdraw'), null)
  assert.equal(await page.$('#preview'), null)
  assert(await page.evaluate(() => !sessionStorage.length && Object.keys(localStorage).every(k => k === 'phx:theme')))
  stage = 'passed'
} catch {
  console.error('Methodology browser proof stopped at ' + stage)
} finally {
  await browser.close()
  console.log(JSON.stringify({stage}))
}
