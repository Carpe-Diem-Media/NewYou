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
  await page.goto(input.origin + '/login?locale=en')
  await page.type('[name=email]',input.email)
  await page.type('[name=password]',input.password)
  await follow('button[type=submit]')
  stage = 'entry'
  const response = await page.goto(input.origin + '/temperament/en')
  assert.equal(response.status(),200)
  assert.equal(response.headers()['cache-control'],'no-store')
  assert.equal(await page.$('input:checked, #choose, #continue'),null)
  stage = 'keyboard'
  await page.keyboard.press('Tab')
  assert(await page.evaluate(() => document.activeElement.matches('nav a:focus-visible')))
  await page.keyboard.press('Tab')
  assert(await page.evaluate(() => document.activeElement.matches('input[name=origin]:focus-visible')))
  await page.keyboard.press('ArrowRight')
  await page.click('[name=origin][value=book_derived]')
  await page.click('[name=primary][value=blue]')
  await page.click('[name=secondary][value=green]')
  stage = 'save'
  await follow('#save button')
  assert.equal(await page.$('#current'),null)
  assert(await page.$('#saved'))
  await follow('nav a')
  assert.equal(await page.evaluate(() => document.documentElement.lang),'af')
  stage = 'reflow'
  for (const width of [320,390,744,1440]) {
    await page.setViewport({width,height:900})
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  }
  await page.setViewport({width:320,height:900})
  await page.evaluate(() => {document.documentElement.style.fontSize = '200%'})
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  stage = 'choice'
  await follow('#choose button')
  assert(await page.$('#current'))
  assert.equal(await page.$('#choose'),null)
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  stage = 'handoff'
  await follow('#continue button')
  assert(await page.$('#handoff'))
  assert.equal(page.url(),input.origin+'/temperament/af/continue')
  assert(await page.evaluate(() => !sessionStorage.length && Object.keys(localStorage).every(key => key === 'phx:theme')))
  stage = 'passed'
} catch {
  console.error("Declaration browser proof stopped at " + stage)
  // Do not expose navigation, DOM or credentials on error.
} finally {
  await browser.close()
  console.log(JSON.stringify({stage}))
}
