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
  await page.setViewport({width: input.locale === 'af' ? 320 : 1440, height: 900});
  await page.emulateMediaFeatures([{name: 'prefers-reduced-motion', value: 'reduce'}]);
  await page.setRequestInterception(true);
  let retainedRedirect;
  page.on('request', request => {
    const url = new URL(request.url());
    if (url.origin === input.origin) return request.continue();
    if (url.origin === 'https://checkout.paystack.invalid' && request.isNavigationRequest()) {
      retainedRedirect = request.url();
      return request.respond({status: 200, contentType: 'text/html', body: '<main>Fixture</main>'});
    }
    return request.abort();
  });

  const exposedAccessibilityRoles = async ({includeIgnored = false} = {}) => {
    const session = await page.createCDPSession();
    try {
      const {nodes} = await session.send('Accessibility.getFullAXTree');
      return includeIgnored ? nodes : nodes.filter(node => !node.ignored);
    } finally {
      await session.detach();
    }
  };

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

  if (input.denied) {
    const anonymous = await page.goto(input.origin + input.path);
    assert.equal(anonymous.status(), 401);
    assert.equal(anonymous.headers()['cache-control'], 'no-store');
  }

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
  if (input.denied) {
    const foreign = await page.goto(input.origin + input.path);
    assert.equal(foreign.status(), 404);
    assert.equal(foreign.headers()['cache-control'], 'no-store');
    assert.equal(await page.$('form[action$="/handoff"]'), null);
  } else if (input.path) {
    const response = await page.goto(input.origin + input.path);
    assert.equal(response.status(), 200);
    await capture("status");
    assert(await page.$eval('[role="status"]', node => node.textContent.trim().length > 0));
    const accessible = await exposedAccessibilityRoles();
    assert(accessible.some(node => node.role?.value === 'main'));
    const liveStatus = accessible.find(node => node.role?.value === 'status');
    assert(liveStatus?.properties?.some(property =>
      property.name === 'live' && property.value.value === 'polite'));
    assert(accessible.some(node => node.role?.value === 'button' && node.name?.value?.trim()));
    assert(await page.evaluate(() =>
      matchMedia('(prefers-reduced-motion: reduce)').matches &&
      document.documentElement.scrollWidth <= innerWidth
    ));
    for (const message of input.messages) {
      assert(await page.evaluate(value => document.body.textContent.includes(value), message));
    }
  } else {
    const response = await page.goto(`${input.origin}/checkout/${input.locale}`);
    assert.equal(response.status(), 200);
    assert.equal(await page.$eval('html', element => element.lang), input.locale);
    result.stage = 'offer_card_order';
    const offersViewport = page.viewport();
    for (const width of [320, 1440]) {
      await page.setViewport({...offersViewport, width});
      assert(await page.evaluate(width => {
        const cards = [...document.querySelectorAll('form:has(input[name="product"])')];
        const products = cards.map(form => form.querySelector('input[name="product"]').value);
        const columns = getComputedStyle(cards[0].closest('ul')).gridTemplateColumns.split(' ');
        return products.join(',') === 'bundle,plan,assessment'
          && columns.length === (width === 320 ? 1 : 3)
          && document.documentElement.scrollWidth <= innerWidth
          && cards.every(form => {
            const button = form.querySelector('button');
            const heading = form.closest('li').querySelector('h2');
            return heading?.innerText.trim() === button.innerText.trim()
              && Math.abs(form.clientWidth - button.clientWidth) <= 2
              && !/compared with buying|teenoor die afsonderlike/i.test(form.closest('li').innerText);
          });
      }, width));
      if (process.env.WELL198_OFFER_SHOTS) {
        await page.evaluate(() => document.fonts.ready);
        await page.screenshot({path: join(process.env.WELL198_OFFER_SHOTS, `offers-${input.locale}-${width}.png`), fullPage: true});
      }
    }
    await page.setViewport(offersViewport);
    await capture('offers');
    const selector = `form:has(input[name="product"][value="${input.product}"])`;
    const offer = await page.$eval(selector, form => ({
      product: form.querySelector('button').textContent.trim(),
      amount: form.closest('li').querySelector('p').textContent.trim()
    }));
    const operation = await page.$eval(`${selector} input[name="operation"]`, field => field.value);
    // Report only an opaque operation ID so the caller can clean up on any later failure.
    result.operation = operation;
    result.stage = "review";
    // Both locales exercise the native review form without page scripts.
    if (input.product === 'bundle') await page.setJavaScriptEnabled(false);
    await submit(`${selector} button[type=submit]`);
    assert(await page.$('input[name="review"]'));
    assert.equal(
      await page.$eval('#checkout-review-heading', heading =>
        getComputedStyle(heading.closest('.grid')).gridTemplateColumns.split(' ').length),
      input.locale === 'af' ? 1 : 2
    );
    await capture('review');
    result.stage = 'disclosure_before_accept';
    const af = input.locale === 'af';
    const parties = af ? ['Betaler: Jy', 'Aankoop vir: Jy'] : ['Payer: You', 'Purchase for: You'];
    const total = (af ? 'Totaal: ' : 'Total: ') + offer.amount;
    const allocation = af ? ['ZAR 200,00', 'ZAR 349,00'] : ['ZAR 200.00', 'ZAR 349.00'];
    const viewport = page.viewport();
    for (const width of [1440, 320]) {
      await page.setViewport({...viewport, width});
      const review = await page.evaluate(() => {
        const summaries = document.querySelectorAll('main [data-checkout-review-summary]');
        const actions = document.querySelectorAll('main button, main input[type=submit]');
        if (summaries.length !== 1 || actions.length !== 1) return null;
        const [summary] = summaries, [action] = actions;
        const details = [...summary.querySelectorAll('p, #checkout-review-product')];
        const before = details.every(node =>
          node.getClientRects().length && node.innerText.trim() &&
          (node.compareDocumentPosition(action) & Node.DOCUMENT_POSITION_FOLLOWING) &&
          node.getBoundingClientRect().bottom <= action.getBoundingClientRect().top);
        if (!before || !summary.contains(action) || !action.matches('form[action$="/accept"] button[type=submit]:enabled')) return null;
        return {
          columns: getComputedStyle(summary).gridTemplateColumns.split(' ').length,
          fits: document.documentElement.scrollWidth <= innerWidth,
          fullWidth: Math.abs(action.clientWidth - action.closest('form').clientWidth) <= 2,
          lines: details.map(node => node.innerText.trim()),
          action: action.innerText.trim()
        };
      });
      assert(review?.fits);
      if (width === 320) assert(review.fullWidth);
      assert.equal(review.columns, width === 320 ? 1 : 2);
      assert.deepEqual(review.lines.slice(0, 4), [...parties, offer.product, total]);
      assert.equal(review.action, af ? 'Aanvaar bestelling en gaan voort na betaling' : 'Accept order and continue to payment');
      if (input.product === 'bundle') {
        assert.equal(review.lines.length, 8);
        assert(review.lines[6].endsWith(allocation[0]) && review.lines[7].endsWith(allocation[1]));
      }
      if (process.env.WELL198_REVIEW_SHOTS) {
        await page.evaluate(() => document.fonts.ready);
        await page.screenshot({path: join(process.env.WELL198_REVIEW_SHOTS, `${input.product}-${input.locale}-${width}.png`), fullPage: true});
      }
    }
    // The product and the only accept control are essential review content,
    // not complementary/secondary content. Inspect the actual Chromium AX tree
    // as well as DOM order; this complements rather than replaces human AT review.
    result.stage = 'review_accessibility_landmarks';
    const heading = await page.$eval('#checkout-review-heading', node => node.innerText.trim());
    const actionLabel = af ? 'Aanvaar bestelling en gaan voort na betaling' : 'Accept order and continue to payment';
    const nodes = await exposedAccessibilityRoles({includeIgnored: true});
    const byId = new Map(nodes.map(node => [node.nodeId, node]));
    const exposed = nodes.filter(node => !node.ignored);
    const ancestors = node => {
      const seen = new Set();
      const chain = [];
      for (let parent = byId.get(node.parentId); parent && !seen.has(parent.nodeId); parent = byId.get(parent.parentId)) {
        seen.add(parent.nodeId);
        chain.push(parent);
      }
      return chain;
    };
    const matching = (role, name) => exposed.filter(node => node.role?.value === role &&
      (name === undefined || node.name?.value?.trim() === name));
    const regions = matching('region', heading);
    const headings = matching('heading', heading);
    const products = matching('heading', offer.product);
    const actions = matching('button', actionLabel);
    assert.equal(regions.length, 1);
    assert.equal(headings.length, 1);
    assert.equal(products.length, 1);
    assert.equal(actions.length, 1);
    const [region] = regions;
    assert(ancestors(region).some(node => node.role?.value === 'main'));
    for (const entry of [headings[0], products[0], actions[0]]) {
      assert(ancestors(entry).some(node => node.nodeId === region.nodeId));
      assert(!ancestors(entry).some(node => node.role?.value === 'complementary'));
    }
    assert(!exposed.some(node => node.role?.value === 'complementary' &&
      ancestors(node).some(parent => parent.nodeId === region.nodeId)));
    await page.setViewport(viewport);
    result.stage = 'review_keyboard_focus';
    for (let step = 0; step < 8; step++) {
      await page.keyboard.press('Tab');
      if (await page.evaluate(() => document.activeElement.matches('form[action$="/accept"] button:focus-visible'))) break;
    }
    assert(await page.evaluate(() => document.activeElement.matches('form[action$="/accept"] button:focus-visible')));
    result.stage = 'review_zoom_reflow';
    // 200% browser zoom on a 1440px desktop leaves a 720 CSS-pixel viewport.
    // The human review also checks actual browser zoom.
    await page.setViewport({...viewport, width: 720, deviceScaleFactor: 2});
    assert(await page.$eval('main', main => main.scrollWidth <= main.clientWidth));
    await page.setViewport(viewport);
    result.stage = 'accept';
    const reviewForm = await page.$eval('form[action$="/accept"]', form => ({
      path: form.getAttribute('action'),
      fields: [...new FormData(form)]
    }));
    result.stage = 'lost_accept_acknowledgement';
    // Drop the response after Phoenix has processed the POST, then replay from the
    // original browser session. Intercepting the request would skip admission.
    const otherTab = await browser.newPage();
    await otherTab.setRequestInterception(true);
    otherTab.on('request', request => new URL(request.url()).origin === input.origin
      ? request.continue() : request.abort());
    await otherTab.goto(`${input.origin}/checkout/${input.locale}`);
    await page.bringToFront();
    const session = await otherTab.createCDPSession();
    await session.send('Fetch.enable', {
      patterns: [{urlPattern: '*checkout/*/accept', requestStage: 'Response'}]
    });
    let droppedResponse;
    session.on('Fetch.requestPaused', async event => {
      droppedResponse = {
        status: event.responseStatusCode,
        location: event.responseHeaders.find(header => header.name.toLowerCase() === 'location')?.value
      };
      await session.send('Fetch.failRequest', {
        requestId: event.requestId, errorReason: 'ConnectionClosed'
      });
    });
    const lost = await otherTab.evaluate(async ({path, fields}) => {
      try {
        await fetch(path, {method: 'POST', body: new URLSearchParams(fields)});
        return false;
      } catch {
        return true;
      }
    }, reviewForm);
    await session.detach();
    assert(lost);
    assert.equal(droppedResponse.status, 302);
    result.stage = 'concurrent_accept_replay';
    const [, replay] = await Promise.all([
      Promise.all([page.waitForNavigation(), page.keyboard.press('Enter')]),
      otherTab.evaluate(async ({path, fields}) => {
        const response = await fetch(path, {method: 'POST', body: new URLSearchParams(fields)});
        return {status: response.status, path: new URL(response.url).pathname};
      }, reviewForm)
    ]);
    const path = new URL(page.url()).pathname;
    result.acceptStatus = replay.status;
    result.samePurchase = replay.path === path && droppedResponse.location === path;
    assert.equal(replay.status, 200);
    assert(result.samePurchase);
    await otherTab.close();
    assert.match(path, /^\/checkout\/(en|af)\/status\/[a-f0-9-]+$/u);
    const switchedLocale = input.locale === 'en' ? 'af' : 'en';
    const switchedPath = path.replace(`/checkout/${input.locale}/`, `/checkout/${switchedLocale}/`);
    const switchLanguage = async () => {
      await submit(`a[hreflang="${switchedLocale}"]`);
      assert.equal(new URL(page.url()).pathname, switchedPath);
      assert.equal(await page.$eval('html', node => node.lang), switchedLocale);
    };
    result.stage = 'switch_before_handoff';
    await switchLanguage();
    result.stage = 'handoff_layout';
    await page.setViewport({...viewport, width: 320});
    assert(await page.$eval('form[action$="/handoff"]', form =>
      Math.abs(form.clientWidth - form.querySelector('button').clientWidth) <= 2
      && document.documentElement.scrollWidth <= innerWidth));
    await page.setViewport(viewport);
    result.stage = 'handoff';
    await submit('form[action$="/handoff"] button');
    assert(retainedRedirect);
    const originalRedirect = retainedRedirect;

    result.stage = 'unresolved';
    assert.equal((await page.goto(input.origin + path + '?status=success')).status(), 404);
    assert.equal((await page.goto(input.origin + path)).status(), 200);
    assert(await page.$('main [role="status"]'));
    result.stage = 'switch_before_resume';
    await switchLanguage();
    result.stage = 'resume_focus';
    const resume = 'form[action$="/handoff"] button';
    const focused = () => page.evaluate(selector =>
      document.activeElement.matches(selector + ':focus-visible'), resume);
    for (let step = 0; step < 8 && !(await focused()); step++) {
      await page.keyboard.press('Tab');
    }
    assert(await focused());
    result.stage = 'resume';
    retainedRedirect = undefined;
    await Promise.all([page.waitForNavigation(), page.keyboard.press('Enter')]);
    assert.equal(retainedRedirect, originalRedirect);
    result.path = path;
  }

  result.passed = true;
} catch {
  // Emit fixed proof facts only.
} finally {
  await browser.close();
  console.log(JSON.stringify(result));
}
