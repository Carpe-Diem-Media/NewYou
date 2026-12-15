const assert = require('node:assert/strict');
const {execSync} = require('node:child_process');
const puppeteer = require(execSync('npm root -g').toString().trim() + '/puppeteer-core');
const url = new URL(process.argv[2] || "http://localhost:4198/");
(async () => {
 const browser = await puppeteer.launch({executablePath:'/usr/bin/google-chrome',args:['--no-sandbox']});
 try {
  const page = await browser.newPage();
  const click = async selector => { await page.waitForSelector(selector, {visible:true}); await page.click(selector); };
  const errors = [];
  const external = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('request', request => { if (!request.url().startsWith(url.origin + '/')) external.push(request.url()); });
  for (const width of [1440,375]) {
   await page.setViewport({width,height:900});
   await page.emulateMediaFeatures([{name:'prefers-reduced-motion',value:'reduce'}]);
   await page.goto(url.href);
   await page.waitForSelector('.phx-connected');
   await page.focus('#browse');
   await page.keyboard.press('Enter');
   await page.waitForSelector('#offer-plan');
   await click('#offer-plan');
   await click('#checkout');
   await page.waitForSelector('#details');
   assert.equal(await page.$eval('#details', e => getComputedStyle(e.closest('.grid')).gridTemplateColumns.split(' ').length), width === 375 ? 1 : 2);
   assert.equal(await page.$eval('#details', e => getComputedStyle(e.closest('#checkout-prototype')).backgroundColor), 'oklch(0.970446 0.00605729 none)');
   assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
   await click('#details [type=submit]');
   await page.waitForSelector('#email[aria-invalid=true]');
   await page.waitForFunction(() => document.activeElement.id === 'email', {timeout:3000});
   await page.type('#email', 'alex@example.test');
   await click('#reviewed');
   await click('#details [type=submit]');
   await click('#handoff');
   await click('#exit-timeout');
   await page.waitForFunction(() => document.querySelector('main h2').textContent.includes('unresolved'));
   await click('summary');
   await click('#status-paid');
   await page.waitForFunction(() => document.querySelector('main h2').textContent.includes('Access pending'));
   if (!await page.$eval('main details', e => e.open)) await click('main summary');
   await click('#status-confirmed');
   await page.waitForFunction(() => document.querySelector('main h2').textContent.includes('Purchase confirmed'));
  }
  assert.deepEqual(errors, []);
  assert.deepEqual(external, []);
  console.log('PASS: connected LiveView, canonical Tailwind tokens, responsive layout, keyboard, validation focus, and payment fixtures at 1440 and 375px.');
 } finally { await browser.close(); }
})().catch(error => {console.error(error); process.exitCode=1;});
