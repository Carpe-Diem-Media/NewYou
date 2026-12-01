const assert = require('node:assert/strict');
const {pathToFileURL} = require('node:url');
const {execSync} = require('node:child_process');
const puppeteer = require(execSync('npm root -g').toString().trim() + '/puppeteer-core');
(async () => {
  const browser = await puppeteer.launch({executablePath:'/usr/bin/google-chrome',args:['--no-sandbox']});
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', request => assert.ok(request.url().startsWith('file:')));
    const open = pathToFileURL(process.cwd() + '/index.html').href;
    const click = action => page.click('[data-action=' + action + ']');
    for (const width of [1440,375]) {
      await page.setViewport({width,height:900});
      await page.emulateMediaFeatures([{name:'prefers-reduced-motion',value:'reduce'}]);
      await page.goto(open);
      await page.keyboard.press('Tab');
      assert.equal(await page.evaluate(() => document.activeElement.id), 'language');
      await page.keyboard.press('Tab');
      await page.keyboard.press('Enter');
      await click('choose-bundle');
      assert.equal(await page.$('[data-action=checkout]'), null);
      await click('remove');
      await click('offers');
      await click('choose-assessment');
      await page.click('#fixtures');
      await click('unavailable');
      assert.equal(await page.$('[data-action=checkout]'), null);
      await click('offers');
      await click('choose-plan');
      await click('checkout');
      assert.equal(await page.$eval('h1', h => h === document.activeElement), true);
      await page.click('button[type=submit]');
      assert.equal(await page.$eval('#email', h => h === document.activeElement && h.getAttribute('aria-invalid') === 'true'), true);
      await page.type('#email','alex@example.test');
      await page.click('#review');
      await page.click('button[type=submit]');
      assert.equal(await page.$eval('h1', e => e.textContent), 'Review your order');
      await click('checkout');
      assert.equal(await page.$eval('#email', e => e.value), 'alex@example.test');
      assert.equal(await page.$eval('#review', e => e.checked), true);
      await page.click('button[type=submit]');
      await click('hosted');
      await click(width === 375 ? 'missing' : 'return');
      await click('refresh');
      assert.match(await page.$eval('#feedback', e => e.textContent), /Status checked/);
      for (const outcome of ['ambiguous','paid','confirmed']) {
        if (!await page.$eval('footer details', e => e.open)) await page.click('#fixtures');
        await click('outcome-' + outcome);
        await page.reload();
        assert.match(page.url(), new RegExp('outcome=' + outcome));
        assert.equal(await page.$eval('main h2', e=>e.textContent === 'Purchase confirmed'), outcome === 'confirmed');
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
      }
      await page.click('#language');
      assert.equal(await page.$eval('html', e => e.lang), 'af');
      assert.equal(await page.$eval('main h2', e => e.textContent), 'Aankoop bevestig');
    }
    for (const exit of ['cancel', 'timeout']) {
      await page.goto(open);
      await click('offers');
      await click('choose-assessment');
      await click('checkout');
      await click('use-sample');
      await page.click('#review');
      await page.click('button[type=submit]');
      await click('hosted');
      await click(exit);
      assert.match(page.url(), new RegExp('outcome=ambiguous&origin=' + exit));
      assert.equal(await page.$('[data-action=hosted]'), null);
      await page.reload();
      assert.equal(await page.$eval('main h2', e => e.textContent), 'Payment outcome unresolved');
    }
    assert.deepEqual(errors, []);
    console.log('PASS: 1440 and 375px fixture flows, keyboard, focus, validation, reload, Afrikaans, reduced-motion emulation, and local-only requests.');
  } finally { await browser.close(); }
})().catch(error => {console.error(error); process.exitCode = 1;});
