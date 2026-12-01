// Run by the TEST checkout proof over a loopback Phoenix endpoint.
import assert from 'node:assert/strict';
import {writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {createRequire} from 'node:module';
import {createInterface} from 'node:readline';

const require = createRequire(import.meta.url);
const {launch} = require('puppeteer-core');
const inputReader = createInterface({input: process.stdin});
const input = await new Promise(resolve => inputReader.once('line', line => resolve(JSON.parse(line))));
inputReader.close();
process.stdin.pause();
const browser = await launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  args: ['--disable-background-networking', '--disable-sync']
});

const result = {passed: false};

try {
  const page = await browser.newPage();
  await page.setViewport({width: input.locale === 'af' ? 375 : 1440, height: 900});
  await page.setRequestInterception(true);
  let retainedRedirect = false;
  page.on('request', request => {
    const url = new URL(request.url());
    if (url.origin === input.origin) return request.continue();
    if (url.origin === 'https://checkout.paystack.invalid' && request.isNavigationRequest()) {
      retainedRedirect = true;
      return request.respond({status: 200, contentType: 'text/html', body: '<main>Fixture</main>'});
    }
    return request.abort();
  });

  const capture = async stage => {
    const directory = process.env.WELL198_HALLMARK_DIR;
    if (!directory) return;
    const html = await page.evaluate(() => {
      const copy = document.documentElement.cloneNode(true);
      copy.querySelectorAll('script, input[type="hidden"], meta[name="csrf-token"]').forEach(node => node.remove());
      for (const form of copy.querySelectorAll('form')) form.removeAttribute('action');
      return '<!DOCTYPE html>' + copy.outerHTML;
    });
    writeFileSync(join(directory, `${input.product}-${input.locale}-${stage}.html`), html, {mode: 0o600});
  };

  result.stage = 'login_page';
  await page.goto(`${input.origin}/login?locale=${input.locale}`);
  await page.type('[name=email]', input.email);
  await page.type('[name=password]', input.password);
  const submit = async selector => {
    await Promise.all([page.waitForNavigation(), page.click(selector)]);
  };
  result.stage = 'login_submit';
  await submit('button[type=submit]');

  result.stage = input.path ? "status" : "offers";
  if (input.path) {
    const response = await page.goto(input.origin + input.path);
    assert.equal(response.status(), 200);
    await capture("status");
    for (const message of input.messages) {
      assert(await page.evaluate(value => document.body.textContent.includes(value), message));
    }
  } else {
    const response = await page.goto(`${input.origin}/checkout/${input.locale}`);
    assert.equal(response.status(), 200);
    assert.equal(await page.$eval('html', element => element.lang), input.locale);
    await capture('offers');
    const selector = `form:has(input[name="product"][value="${input.product}"])`;
    const operation = await page.$eval(`${selector} input[name="operation"]`, field => field.value);
    // Report only an opaque operation ID so the caller can clean up on any later failure.
    result.operation = operation;
    result.stage = "review";
    await submit(`${selector} button[type=submit]`);
    assert(await page.$('input[name="review"]'));
    await capture('review');
    assert(await page.$eval('main', main => main.scrollWidth <= document.documentElement.clientWidth));
    result.stage = 'accept';
    await submit('button[type=submit]');
    const path = new URL(page.url()).pathname;
    assert.match(path, /^\/checkout\/(en|af)\/status\/[a-f0-9-]+$/u);
    result.stage = 'handoff';
    await submit('form[action$="/handoff"] button');
    assert(retainedRedirect);
    result.path = path;
  }

  result.passed = true;
} catch {
  // Emit fixed proof facts only.
} finally {
  await browser.close();
  console.log(JSON.stringify(result));
}
