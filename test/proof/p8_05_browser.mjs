// Dependency-free Chromium DevTools driver for the runner-owned P8-05 cases.
// No screenshots, traces, page bodies, credentials or raw browser diagnostics
// leave this process. Only fixed facts, allow-listed error codes and opaque
// operation IDs are returned.
import { boundedProtocol, createBrowserContext, completeNavigation, waitForCompletedHistoryDocument, settleBrowserExit, settleContextLoss, protocolError, boundedFailureCode, createSandboxStartupClassifier } from './browser_protocol.mjs';
import { createHash, randomUUID } from 'node:crypto';
import { spawn } from 'node:child_process';
import { existsSync, readFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir, homedir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';

const input = await new Promise(resolve => createInterface({ input: process.stdin }).once('line', line => resolve(JSON.parse(line))));
const candidates = ['/usr/bin/google-chrome', '/opt/google/chrome/chrome', '/usr/bin/chromium', '/usr/bin/chromium-browser', join(homedir(), '.cache/ms-playwright/chromium-1234/chrome-linux64/chrome')];
const executable = candidates.find(existsSync);
const profile = mkdtempSync(join(tmpdir(), 'p805-browser-'));
let browser;
let browserStopped;
let closeBrowser;
let browserReady = false;
let cleanup = false;
let failure;
let checkpoint;
// A closed runner pipe or cancellation also terminates the browser child.
const cancel = () => { browser?.kill('SIGTERM'); try { rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); } catch {} process.exit(2); };
process.stdin.on('end', cancel);
process.on('SIGTERM', cancel);
process.on('SIGHUP', cancel);
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const operations = [];
const checks = {};
try {
  if (!executable) throw new Error('browser.unavailable');
  browser = spawn(executable, ['--headless=new', '--disable-gpu', '--disable-background-networking', '--disable-component-update', '--no-first-run', '--remote-debugging-pipe', `--user-data-dir=${profile}`, 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe', 'pipe', 'pipe'] });
  let sequence = 0;
  let buffer = '';
  const pending = new Map();
  const events = new Map();
  const startup = createSandboxStartupClassifier();
  browser.stderr.on('data', chunk => { if (!browserReady) startup.observe(chunk); });
  browserStopped = new Promise(resolve => browser.once('close', () => {
    settleBrowserExit(pending, browserReady ? undefined : startup.code());
    resolve();
  }));
  browser.on('error', () => settleBrowserExit(pending, 'browser.unavailable'));
  // The process close handler reports the bounded startup failure if the pipe
  // closes as Chromium rejects its sandbox configuration.
  browser.stdio[3].on('error', () => {});
  browser.stdio[4].on('data', chunk => {
    buffer += chunk.toString();
    let end;
    while ((end = buffer.indexOf('\0')) >= 0) {
      const message = JSON.parse(buffer.slice(0, end));
      buffer = buffer.slice(end + 1);
      if (message.id) {
        const waiter = pending.get(message.id);
        if (waiter) {
          clearTimeout(waiter.timer);
          pending.delete(message.id);
          if (message.error) {
            const supportMethod = input.mode === 'support_lookup' ? waiter.method : undefined;
            waiter.reject(protocolError(message.error, supportMethod));
          } else waiter.resolve(message.result);
        }
      } else if (message.method) {
        if (message.method === 'Runtime.executionContextsCleared') {
          settleContextLoss(pending, message.sessionId);
        }
        const key = `${message.sessionId}:${message.method}`;
        const waiter = events.get(key);
        if (waiter) { clearTimeout(waiter.timer); events.delete(key); waiter.resolve(message.params); }
      }
    }
  });
  function requestProtocol(method, params = {}, sessionId, timeout = 20000) {
    return new Promise((resolve, reject) => {
      const id = ++sequence;
      const timer = setTimeout(() => { pending.delete(id); reject(new Error(`browser.protocol_timeout.${method}`)); }, timeout);
      pending.set(id, { resolve, reject, timer, method, sessionId });
      browser.stdio[3].write(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }) + '\0');
    });
  }
  const call = boundedProtocol(requestProtocol);
  // Leave shutdown time inside the outer 45-second browser-process deadline,
  // even when the bounded cold-start readiness check has failed.
  closeBrowser = () => call('Browser.close', {}, undefined, browserReady ? 20000 : 1000);
  const context = await createBrowserContext(call);
  browserReady = true;
  const { targetId } = await call('Target.createTarget', { url: 'about:blank', browserContextId: context.browserContextId });
  const { sessionId } = await call('Target.attachToTarget', { targetId, flatten: true });
  const cdp = (method, params) => call(method, params, sessionId);
  await cdp('Page.enable');
  await cdp('Runtime.enable');
  const evaluate = async (expression, targetSession = sessionId) => {
    const value = await call('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true }, targetSession);
    if (value.exceptionDetails) throw new Error('browser.evaluation');
    return value.result.value;
  };
  const navigation = async (action, targetSession = sessionId) => {
    const key = `${targetSession}:Page.loadEventFired`;
    let timer;
    const loaded = new Promise((resolve, reject) => {
      timer = setTimeout(() => { events.delete(key); reject(new Error('browser.navigation_timeout')); }, 20000);
      events.set(key, { resolve, timer });
    });
    try { await completeNavigation(action, loaded); }
    finally { clearTimeout(timer); events.delete(key); }
  };
  const base = `http://127.0.0.1:${input.port}`;
  const loginUrl = new URL('/login', base);
  loginUrl.searchParams.set('locale', input.locale);
  const loginPath = `${loginUrl.pathname}${loginUrl.search}`;
  const loginPathLiteral = JSON.stringify(loginPath);
  if (input.mode === 'login') {
    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    checks.login_form = await evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && !!document.querySelector('form[action="/login"] [name="_csrf_token"]')`);
    await evaluate(`document.querySelector('[name="email"]').value=${JSON.stringify(input.email)}; document.querySelector('[name="password"]').value=${JSON.stringify(input.password)};`);
    await navigation(() => evaluate(`document.querySelector('form[action="/login"]').requestSubmit()`));
    checks.protected_access = await evaluate(`location.pathname === '/session/protected'`);
    checks.reloaded_access = await evaluate(`fetch('/session/protected').then(r => r.status === 200)`);
    if (input.pmr) {
      const pmr = JSON.stringify(input.pmr);
      const label = input.locale === 'en' ? 'Platform Member Reference' : 'Platformlidverwysing';
      const otherLocale = input.locale === 'en' ? 'af' : 'en';
      const otherLabel = otherLocale === 'en' ? 'Platform Member Reference' : 'Platformlidverwysing';
      const copy = input.locale === 'en' ? 'Copy reference' : 'Kopieer verwysing';
      const copied = input.locale === 'en' ? 'Reference copied.' : 'Verwysing gekopieer.';
      await cdp('Emulation.setDeviceMetricsOverride', {width: 320, height: 900, deviceScaleFactor: 1, mobile: true});
      await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
      checks.member_reference = await evaluate(`document.querySelector('#member-reference-value')?.textContent === ${pmr}
        && document.querySelector('#member-reference-label')?.textContent === ${JSON.stringify(label)}
        && !location.href.includes(${pmr}) && document.documentElement.scrollWidth <= innerWidth
        && document.getAnimations().length === 0`);
      await call('Browser.grantPermissions', {
        origin: base, browserContextId: context.browserContextId,
        permissions: ['clipboardReadWrite', 'clipboardSanitizedWrite']
      });
      for (let tab = 0; tab < 7 && !(await evaluate(`document.activeElement.id === 'copy-member-reference'`)); tab++) {
        await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
        await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
      }
      checks.member_reference_keyboard = await evaluate(`document.activeElement.id === 'copy-member-reference'
        && document.activeElement.matches(':focus-visible')
        && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2
        && document.activeElement.textContent.trim() === ${JSON.stringify(copy)}`);
      await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: ' ', code: 'Space', windowsVirtualKeyCode: 32, text: ' '});
      await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: ' ', code: 'Space', windowsVirtualKeyCode: 32});
      checks.member_reference_announced = await evaluate(`(async () => {
        const status = document.querySelector('#member-reference-copy-status[role="status"]');
        for (let frame = 0; status && !status.textContent.trim() && frame < 60; frame++) {
          await new Promise(resolve => requestAnimationFrame(resolve));
        }
        return status?.textContent === ${JSON.stringify(copied)};
      })()`);
      checks.member_reference_copied = await evaluate(`navigator.clipboard.readText().then(text => text === ${pmr}, () => false)`);
      await navigation(() => evaluate(`document.querySelector('a[lang="${otherLocale}"]').click()`));
      checks.member_reference_locale_switch = await evaluate(`document.documentElement.lang === ${JSON.stringify(otherLocale)}
        && document.querySelector('#member-reference-label')?.textContent === ${JSON.stringify(otherLabel)}
        && document.querySelector('#member-reference-value')?.textContent === ${pmr}`);
      await navigation(() => evaluate(`document.querySelector('#session-logout').requestSubmit()`));
      checks.member_reference_reconnect_denied = await evaluate(`fetch('/session/protected', {cache: 'no-store'})
        .then(async response => response.status === 401 && !(await response.text()).includes(${pmr}))`);
      await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
      await evaluate(`document.querySelector('[name="email"]').value=${JSON.stringify(input.email)};
        document.querySelector('[name="password"]').value=${JSON.stringify(input.password)};`);
      await navigation(() => evaluate(`document.querySelector('form[action="/login"]').requestSubmit()`));
      checks.member_reference_reauthenticated = await evaluate(`document.querySelector('#member-reference-value')?.textContent === ${pmr}`);
    }
  } else if (input.mode === 'stale_session') {
    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    checks.login_form = await evaluate(`!!document.querySelector('form[action="/login"] [name="_csrf_token"]')`);
    await evaluate(`document.querySelector('[name="email"]').value=${JSON.stringify(input.email)}; document.querySelector('[name="password"]').value=${JSON.stringify(input.password)};`);
    await navigation(() => evaluate(`document.querySelector('form[action="/login"]').requestSubmit()`));
    checks.protected_page_loaded = await evaluate(`location.pathname === '/session/protected'`);
    checks.logout_completed = await evaluate(`(async () => { const html = await fetch(${loginPathLiteral}, {cache: 'no-store'}).then(r => r.text()); const form = new DOMParser().parseFromString(html, 'text/html'); const csrf = form.querySelector('form[action="/login"] [name="_csrf_token"]')?.value; if (!csrf) return false; const response = await fetch('/session/logout', {method: 'POST', headers: {'content-type': 'application/x-www-form-urlencoded'}, body: new URLSearchParams({_csrf_token: csrf})}); const doc = new DOMParser().parseFromString(await response.text(), 'text/html'); return response.status === 200 && doc.querySelector('h1')?.textContent.trim() === ${JSON.stringify(JSON.parse(readFileSync('docs/development/fixtures/well134-c01-v0.1.json', 'utf8')).entries['identity.session.logout.confirmed.title'][input.locale].text)}; })()`);
    checks.reconnect_denied = await evaluate(`fetch('/session/protected', {cache: 'no-store'}).then(r => r.status === 401)`);
    checks.stale_page_retained = await evaluate(`location.pathname === '/session/protected'`);
  } else if (input.mode === 'signin') {
    const approved = JSON.parse(readFileSync('docs/development/fixtures/well134-c01-v0.1.json', 'utf8'));
    const text = key => approved.entries[key][input.locale].text;
    const literal = key => JSON.stringify(text(key));
    const hasTitle = key => evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && document.querySelector('h1')?.textContent.trim() === ${literal(key)}`);
    const passwordSubmit = async password => {
      await evaluate(`document.querySelector('[name="email"]').value=${JSON.stringify(input.input.email)}; document.querySelector('[name="password"]').value=${JSON.stringify(password)};`);
      await navigation(() => evaluate(`document.querySelector('#password-login').requestSubmit()`));
    };
    await navigation(() => cdp('Page.navigate', {url: `${base}/?locale=${input.locale}`}));
    checks.normal_navigation = await evaluate(`!!document.querySelector('a[href="/login?locale=${input.locale}"]')`);
    await navigation(() => evaluate(`document.querySelector('a[href="/login?locale=${input.locale}"]').click()`));
    checks.locale = await hasTitle('identity.login.title');
    for (let tab = 0; tab < 5 && !(await evaluate(`document.activeElement.id === 'email'`)); tab++) {
      await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
      await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    }
    checks.focus = await evaluate(`document.activeElement.id === 'email' && document.activeElement.matches(':focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2 && !!document.querySelector('label[for="email"]') && !!document.querySelector('label[for="password"]')`);
    checks.responsive = true;
    checks.text_resize = true;
    await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
    checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);
    checks.stylesheet_loaded = await evaluate(`document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
    for (const width of [320, 375, 768, 1280, 1920]) {
      await cdp('Emulation.setDeviceMetricsOverride', {width, height: 900, deviceScaleFactor: 1, mobile: width < 768});
      checks.responsive = checks.responsive && await evaluate(`document.documentElement.scrollWidth <= innerWidth && document.querySelector('button').getBoundingClientRect().width > 0`);
      const resized = await evaluate(`(async () => {
        const nodes = [...document.querySelectorAll('h1,p,a,button,input:not([type="hidden"]),label')];
        const original = nodes.map(el => ({el, style: el.getAttribute('style'), size: parseFloat(getComputedStyle(el).fontSize), height: parseFloat(getComputedStyle(el).lineHeight)}));
        try {
          for (const {el, size, height} of original) {
            el.style.fontSize = (size * 2) + 'px';
            if (Number.isFinite(height)) el.style.lineHeight = (height * 2) + 'px';
          }
          await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
          return nodes.length > 0 && document.documentElement.scrollWidth <= innerWidth && nodes.every(el => {
            const rect = el.getBoundingClientRect();
            return rect.width === 0 || (rect.left >= -0.5 && rect.right <= innerWidth + 0.5 && el.scrollWidth <= el.clientWidth + 1);
          });
        } finally {
          for (const {el, style} of original) {
            if (style === null) el.removeAttribute('style'); else el.setAttribute('style', style);
          }
        }
      })()`);
      checks.text_resize = checks.text_resize && resized;
    }
    await passwordSubmit('incorrect-test-password');
    checks.invalid_correction = await evaluate(`document.querySelector('#sign-in-error')?.textContent.trim() === ${literal('identity.login.credential_failure')} && document.querySelector('#password').value === ''`);
    await passwordSubmit(input.input.password);
    checks.password = await hasTitle('identity.session.protected.title');
    await navigation(() => cdp('Page.reload'));
    checks.protected_reload = await hasTitle('identity.session.protected.title') && await evaluate(`fetch('/session/protected').then(r => r.status === 200)`);
    checks.unfinished = await evaluate(`Promise.all(['/checkout','/assessment','/health','/support'].map(path => fetch(path).then(r => [401,404].includes(r.status)))).then(values => values.every(Boolean))`);
    const {cookies: priorCookies} = await cdp('Network.getCookies', {urls: [base]});
    await navigation(() => evaluate(`document.querySelector('#session-logout').requestSubmit()`));
    checks.logout = await hasTitle('identity.session.logout.confirmed.title');
    await cdp('Network.setCookies', {cookies: priorCookies.map(cookie => ({name: cookie.name, value: cookie.value, url: base, path: cookie.path, secure: cookie.secure, httpOnly: cookie.httpOnly, sameSite: cookie.sameSite, ...(cookie.expires > 0 ? {expires: cookie.expires} : {})}))});
    await navigation(() => cdp('Page.navigate', {url: `${base}/session/protected?locale=${input.locale}`}));
    checks.stale_cookie = await evaluate(`document.querySelector('#sign-in-error')?.textContent.trim() === ${literal('identity.session.reauthentication_required')} && !!document.querySelector('#password-login')`);
    await navigation(() => evaluate(`document.querySelector('a[href="/login/magic?locale=${input.locale}"]').click()`));
    const operation = await evaluate(`document.querySelector('[name="operation_id"]').value`);
    operations.push(operation);
    await evaluate(`document.querySelector('[name="email"]').value=${JSON.stringify(input.input.email)}`);
    await navigation(() => evaluate(`document.querySelector('#magic-login-request').requestSubmit()`));
    checks.magic_request = await hasTitle('identity.magic.request.result.title');
    const response = await fetch(`${base}/__well134/delivery?${new URLSearchParams({operation})}`);
    if (!response.ok) throw new Error('browser.protocol');
    const {proof} = await response.json();
    const confirmation = `${base}/login/magic/confirm?${new URLSearchParams({proof, locale: input.locale})}`;
    const head = await fetch(confirmation, {method: 'HEAD'});
    await navigation(() => cdp('Page.navigate', {url: confirmation}));
    checks.passive_confirmation = head.status === 200 && await hasTitle('identity.magic.confirm.title');
    await navigation(() => evaluate(`document.querySelector('#magic-login-confirmation').requestSubmit()`));
    checks.magic_sign_in = await hasTitle('identity.session.protected.title');
    await navigation(() => evaluate(`document.querySelector('#session-logout').requestSubmit()`));
    await navigation(() => cdp('Page.navigate', {url: confirmation}));
    await navigation(() => evaluate(`document.querySelector('#magic-login-confirmation').requestSubmit()`));
    checks.magic_replay = await hasTitle('identity.magic.confirm.unavailable.title');
    await navigation(() => evaluate(`document.querySelector('a[href="/login/magic?locale=${input.locale}"]').click()`));
    await navigation(() => evaluate(`document.querySelector('a[href="/login?locale=${input.locale}"]').click()`));
    await passwordSubmit(input.input.password);
    checks.recovery = await hasTitle('identity.session.protected.title');
  } else if (input.mode === 'session_management') {
    const second = await createBrowserContext(call);
    try {
      const target = await call('Target.createTarget', {url: 'about:blank', browserContextId: second.browserContextId});
      const attached = await call('Target.attachToTarget', {targetId: target.targetId, flatten: true});
      const otherSession = attached.sessionId;
      await call('Page.enable', {}, otherSession);
      await call('Runtime.enable', {}, otherSession);

      const signIn = async targetSession => {
        await navigation(() => call('Page.navigate', {url: `${base}/login?locale=${input.locale}`}, targetSession), targetSession);
        await evaluate(`document.querySelector('#email').value=${JSON.stringify(input.email)}; document.querySelector('#password').value=${JSON.stringify(input.password)};`, targetSession);
        await navigation(() => evaluate(`document.querySelector('#password-login').requestSubmit()`, targetSession), targetSession);
      };

      checkpoint = "session_management.other_login";
      await signIn(otherSession);
      checkpoint = "session_management.initiator_login";
      await signIn(sessionId);
      checkpoint = "session_management.list";
      const link = 'a[href^="/session/manage?"]';
      checks.protected_entry = await evaluate(`location.pathname === '/session/protected' && !!document.querySelector('${link}')`);
      await navigation(() => evaluate(`document.querySelector('${link}').click()`));

      const packet = JSON.parse(readFileSync('docs/delivery/content-evidence/copy/evidence/FP001_SESSION_AND_TRUSTED_DEVICE_BROWSER_COPY_APPROVED_v0.1.1.json', 'utf8'));
      const copy = key => JSON.stringify(packet.copy_items.find(item => item.key === 'identity.sessions.' + key)[input.locale].text);
      const unrelated = input.unrelated_session;
      if (input.trusted_devices) {
        const deviceText = key => JSON.stringify(packet.copy_items.find(item => item.key === 'identity.trusted_devices.' + key)[input.locale].text);
        const form = operation => `document.querySelector('#trusted-devices').closest('section').querySelector('input[name="operation"][value="${operation}"]').form`;
        checkpoint = 'trusted_devices.consent';
        await cdp('Emulation.setDeviceMetricsOverride', {width: 375, height: 740, deviceScaleFactor: 1, mobile: true});
        checks.empty = await evaluate(`document.querySelector('#trusted-devices').closest('section').textContent.includes(${deviceText('active.empty')})`);
        checks.responsive = await evaluate('document.documentElement.scrollWidth <= innerWidth');
        await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
        checks.reduced_motion = await evaluate("matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0");
        await navigation(() => evaluate(`${form('consent')}.requestSubmit()`));
        checkpoint = 'trusted_devices.granted';
        checks.cookie_private = await evaluate('!document.cookie.includes("new_you_device")');
        checks.current = await evaluate(`!!${form('rename')} && !document.querySelector('input[name="device_proof"]')`);

        checkpoint = 'trusted_devices.rename';
        await evaluate(`${form('rename')}.elements.device_name.value = 'Synthetic laptop'`);
        await navigation(() => evaluate(`${form('rename')}.requestSubmit()`));
        checks.name_saved = await evaluate(`${form('rename')}.elements.device_name.value === 'Synthetic laptop'`);

        checkpoint = 'trusted_devices.remove';
        const detail = "document.querySelector('#trusted-devices').closest('section').querySelector('details')";
        await evaluate(`${detail}.querySelector('summary').focus()`);
        await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Enter', code: 'Enter', text: '\r', windowsVirtualKeyCode: 13});
        await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13});
        checks.explicit_confirm = await evaluate(`${detail}.open && ${detail}.textContent.includes(${deviceText('revoke.confirm.body')})`);
        await navigation(() => evaluate(`${form('revoke')}.requestSubmit()`));
        checkpoint = 'trusted_devices.removed';
        checks.removed = await evaluate(`document.querySelector('#trusted-devices')?.closest('section').querySelector('[role="status"]')?.textContent.trim() === ${deviceText('revoke.completed')}`);
        await navigation(() => cdp('Page.navigate', {url: `${base}/session/manage?locale=${input.locale}`}));
        checks.refreshed = await evaluate(`!document.querySelector('input[name="device_id"]') && !!document.querySelector('input[name="device_proof"]')`);
        await navigation(() => cdp('Page.navigate', {url: `${base}/session/protected`}));
        checks.session_survives = await evaluate(`!!document.querySelector('#session-logout')`);
      } else if (input.global_revocation) {
        const all = 'a[href^="/session/manage/all?"]';
        const confirmation = '#revoke-all-sessions';
        const protectedStatus = status => `fetch('/session/protected', {cache: 'no-store'}).then(response => response.status === ${status})`;
        await navigation(() => evaluate(`document.querySelector('${all}').click()`));
        checks.confirmation = await evaluate(`document.documentElement.lang === '${input.locale}' && document.querySelector('h1')?.textContent.trim() === ${copy('all.confirm.title')}`);

        await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
        checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);
        checks.responsive = true;
        for (const width of [320, 768, 1280]) {
          await cdp('Emulation.setDeviceMetricsOverride', {width, height: 900, deviceScaleFactor: 1, mobile: width < 768});
          checks.responsive &&= await evaluate(`document.documentElement.scrollWidth <= innerWidth && document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
        }

        for (let tab = 0; tab < 7 && !(await evaluate(`document.activeElement.matches('#sign-out-password')`)); tab++) {
          await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
          await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
        }
        checks.focus = await evaluate(`document.activeElement.matches('#sign-out-password:focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
        await navigation(() => evaluate(`document.querySelector('${confirmation} a').click()`));
        checks.cancel = await evaluate(`location.pathname === '/session/manage' && !!document.querySelector('${all}')`) &&
          await evaluate(protectedStatus(200), otherSession);
        await navigation(() => evaluate(`document.querySelector('${all}').click()`));
        await evaluate(`document.querySelector('#sign-out-password').value = ${JSON.stringify(input.password)}`);

        const submit = () => navigation(() => evaluate(`document.querySelector('${confirmation}').requestSubmit()`));
        if (input.lose_response) {
          const eventKey = `${sessionId}:Fetch.requestPaused`;
          await cdp('Fetch.enable', {patterns: [{urlPattern: `${base}/session/manage/all`, requestStage: 'Response'}]});
          let timer;
          try {
            const lost = new Promise((resolve, reject) => {
              timer = setTimeout(() => reject(new Error('browser.protocol_timeout')), 20000);
              events.set(eventKey, {resolve, timer});
            }).then(async ({requestId, request, responseStatusCode}) => {
              if (request.method !== 'POST' || responseStatusCode !== 200) throw new Error('browser.protocol');
              await cdp('Fetch.failRequest', {requestId, errorReason: 'ConnectionClosed'});
            });
            await Promise.all([lost, submit()]);
          } finally {
            clearTimeout(timer);
            events.delete(eventKey);
            await cdp('Fetch.disable');
          }
          checks.response_lost = await evaluate(`location.protocol === 'chrome-error:' && !document.querySelector('[role="status"]')`);
          await navigation(() => cdp('Page.navigate', {url: `${base}/login?locale=${input.locale}`}));
        } else {
          await submit();
          checks.completed = await evaluate(`document.querySelector('[role="status"]')?.textContent.trim() === ${copy('all.completed')}`);
        }

        checks.target_denied = await evaluate(protectedStatus(401), otherSession);
        await navigation(() => cdp('Page.navigate', {url: `${base}/session/protected?locale=${input.locale}`}));
        checks.initiator_denied = await evaluate(`!!document.querySelector('#password-login') && !document.querySelector('#session-logout')`);
        await signIn(sessionId);
        await navigation(() => evaluate(`document.querySelector('${link}').click()`));
        checks.reconciled = await evaluate(`document.querySelectorAll('li').length === 1 && document.documentElement.lang === '${input.locale}'`);
      } else if (unrelated) {
        const form = `form[data-session-revoke-form]:not(:has(input[name="target"][value="${unrelated}"]))`;
        const fields = await evaluate(`[...new FormData(document.querySelector(${JSON.stringify(form)}))]`);
        const targetId = fields.find(([name]) => name === 'target')[1];
        const protectedStatus = status => `fetch('/session/protected', {cache: 'no-store'}).then(response => response.status === ${status})`;
        checks.target_usable_before_submit = fields.length === 3 && await evaluate(protectedStatus(200), otherSession);
        await evaluate(`document.querySelector(${JSON.stringify(form)}).closest('details').open = true`);
        // Let the ordinary POST finish on the server, then fail the browser
        // request at the response boundary before the page sees any result.
        const revokeUrl = `${base}/session/manage/revoke`;
        const eventKey = `${sessionId}:Fetch.requestPaused`;
        await cdp('Fetch.enable', {patterns: [{urlPattern: revokeUrl, requestStage: 'Response'}]});
        let timer;
        try {
          const cutResponse = new Promise((resolve, reject) => {
            timer = setTimeout(() => reject(new Error('browser.protocol_timeout')), 20000);
            events.set(eventKey, {resolve, timer});
          }).then(async ({requestId, request, responseStatusCode}) => {
            if (request.method !== 'POST' || responseStatusCode !== 200) throw new Error('browser.protocol');
            await cdp('Fetch.failRequest', {requestId, errorReason: 'ConnectionClosed'});
          });
          await Promise.all([
            cutResponse,
            navigation(() => evaluate(`document.querySelector(${JSON.stringify(form)}).requestSubmit()`))
          ]);
        } finally {
          clearTimeout(timer);
          events.delete(eventKey);
          await cdp('Fetch.disable');
        }
        checks.response_lost = await evaluate(`location.protocol === 'chrome-error:' && !document.querySelector('[role="status"]')`);

        await navigation(() => cdp('Page.navigate', {url: `${base}/session/manage?locale=${input.locale}`}));
        const targetField = id => `input[name="target"][value="${id}"]`;
        checks.refreshed_inventory = await evaluate(`location.pathname === '/session/manage' &&
          !document.querySelector(${JSON.stringify(targetField(targetId))}) &&
          !!document.querySelector(${JSON.stringify(targetField(unrelated))}) &&
          !document.querySelector('[role="status"]')`);
        checks.target_denied = await evaluate(protectedStatus(401), otherSession);

        await navigation(() => evaluate(`(() => {
          const replay = document.createElement('form');
          replay.method = 'POST';
          replay.action = '/session/manage/revoke';
          for (const [name, value] of ${JSON.stringify(fields)}) {
            const field = document.createElement('input');
            Object.assign(field, {type: 'hidden', name, value});
            replay.appendChild(field);
          }
          document.body.appendChild(replay);
          replay.requestSubmit();
        })()`));
        checks.replay_already_ended = await evaluate(`document.querySelector('[role="status"]')?.textContent.trim() === ${copy('revoke.already_ended')}`);
        await navigation(() => cdp('Page.navigate', {url: `${base}/session/protected`}));
        checks.initiator_survives = await evaluate(`!!document.querySelector('#session-logout')`);
      } else {
        checks.locale = await evaluate(`document.documentElement.lang === '${input.locale}' && document.querySelector('h1')?.textContent.trim() === ${copy('page.title')}`);
        checks.active_list = await evaluate(`document.querySelectorAll('li').length === 2 && document.querySelectorAll('form[data-session-revoke-form]').length === 1 && [...document.querySelectorAll('h3')].some(heading => heading.textContent.trim() === ${copy('item.current.label')})`);

        await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
        checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);
        checks.responsive = true;
        for (const width of [320, 768, 1280]) {
          await cdp('Emulation.setDeviceMetricsOverride', {width, height: 900, deviceScaleFactor: 1, mobile: width < 768});
          checks.responsive &&= await evaluate(`document.documentElement.scrollWidth <= innerWidth && document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
        }

        for (let tab = 0; tab < 7 && !(await evaluate(`document.activeElement.matches('summary')`)); tab++) {
          await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
          await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
        }
        checks.focus = await evaluate(`document.activeElement.matches('summary:focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
        await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Enter', code: 'Enter', text: '\r', windowsVirtualKeyCode: 13});
        await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13});
        checks.explicit_confirm = await evaluate(`document.querySelector('details').open && document.querySelector('details h4')?.textContent.trim() === ${copy('revoke.confirm.title')}`);
        checkpoint = 'session_management.cancel';
        await navigation(() => evaluate(`document.querySelector('details a').click()`));
        checks.cancel = await evaluate(`!document.querySelector('details').open`) &&
          await evaluate(`fetch('/session/protected').then(response => response.status === 200)`, otherSession);

        checkpoint = 'session_management.confirm';
        await evaluate(`document.querySelector('details summary').click()`);
        await navigation(() => evaluate(`document.querySelector('form[data-session-revoke-form]').requestSubmit()`));
        checks.revoked = await evaluate(`document.querySelector('[role="status"]')?.textContent.trim() === ${copy('revoke.completed')} && !document.querySelector('form[data-session-revoke-form]')`);
        checks.target_denied = await evaluate(`fetch('/session/protected').then(response => response.status === 401)`, otherSession);
        checkpoint = "session_management.initiator_reload";
        await navigation(() => cdp('Page.navigate', {url: `${base}/session/protected`}));
        checks.initiator_survives = await evaluate(`!!document.querySelector('#session-logout')`);
      }
    } finally {
      await call('Target.disposeBrowserContext', {browserContextId: second.browserContextId});
    }
  } else if (input.mode === 'operator_reconciliation') {
    const path = '/dev/support/reconciliation';
    const result = state => `document.querySelector('#case-status')?.textContent.trim() === ${JSON.stringify(state)}`;
    const wait = (condition, session) => evaluate(`(async () => {
      const deadline = performance.now() + 7000;
      while (performance.now() < deadline) {
        if (${condition}) return true;
        await new Promise(resolve => setTimeout(resolve, 25));
      }
      return false;
    })()`, session);
    const open = (pathname, session = sessionId) =>
      navigation(() => call('Page.navigate', {url: base + pathname}, session), session);
    const signIn = async (account, session = sessionId) => {
      await open(loginPath, session);
      await evaluate(`
        document.querySelector('#email').value = ${JSON.stringify(account.email)};
        document.querySelector('#password').value = ${JSON.stringify(account.password)};
      `, session);
      await navigation(() => evaluate("document.querySelector('#password-login').requestSubmit()", session), session);
      await open(path, session);
      return wait("!!document.querySelector('#detect button:enabled')", session);
    };

    const history = async () => {
      const entries = await cdp('Page.getNavigationHistory');
      return entries.entries[entries.currentIndex].id;
    };
    let requestCount = 0;
    const submit = async (form, values, condition, session = sessionId, decision = '') => {
      checkpoint = `operator_reconciliation.${decision || form}`;
      const selector = decision ? `button[value="${decision}"]` : 'button[type="submit"]';
      const payload = {...values};
      if ('password' in payload) payload.code = input.codes[requestCount];
      requestCount++;
      const started = await evaluate(`(() => {
        const form = document.getElementById(${JSON.stringify(form)});
        if (!form) return false;
        form.closest('details')?.setAttribute('open', '');
        for (const [name, value] of Object.entries(${JSON.stringify(payload)})) {
          form.elements.namedItem(name).value = value;
        }
        form.querySelector(${JSON.stringify(selector)}).click();
        return true;
      })()`, session);
      if (!started || !await wait(`(${condition}) && !document.querySelector('#reconciliation[aria-busy]')`, session)) {
        throw new Error('browser.evaluation');
      }
      return true;
    };

    checkpoint = 'operator_reconciliation.sign_in';
    checks.signed_in = await signIn(input.operator);
    await cdp('Emulation.setDeviceMetricsOverride', {width: 320, height: 900, deviceScaleFactor: 1, mobile: true});
    await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
    checks.reflow = await evaluate('document.documentElement.scrollWidth <= innerWidth && document.getAnimations().length === 0');
    for (let tab = 0; tab < 3 && !(await evaluate("document.activeElement.id === 'detect-candidate_id'")); tab++) {
      await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
      await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    }
    checks.keyboard = await evaluate(`document.activeElement.id === 'detect-candidate_id'
      && document.activeElement.labels.length === 1 && document.activeElement.matches(':focus-visible')
      && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
    const authority = {...input.grants, password: input.operator.password};
    checks.detected = await submit('detect', {...authority, ...input.pair}, result('Detected'));
    const reference = await evaluate("document.querySelector('#case-reference')?.textContent");
    checks.focused_result = await evaluate("document.activeElement.id === 'reconciliation-result'");
    checks.candidate = await submit('progress-case', {}, result('Candidate'), sessionId, 'candidate');
    checks.review = await submit('progress-case', {}, result('In review'), sessionId, 'review');
    checks.conflict = await submit('progress-case', {}, result('Conflict recorded'), sessionId, 'conflict');
    checks.review_again = await submit('progress-case', {}, result('In review'), sessionId, 'review');

    const controls = [];
    for (const account of input.accounts) {
      const controlContext = await createBrowserContext(call);
      try {
        const target = await call('Target.createTarget', {url: 'about:blank', browserContextId: controlContext.browserContextId});
        const {sessionId: controlSession} = await call('Target.attachToTarget', {targetId: target.targetId, flatten: true});
        await call('Page.enable', {}, controlSession);
        await call('Runtime.enable', {}, controlSession);
        const signedIn = await signIn(account, controlSession);
        const issued = signedIn && await submit('control', {case_id: reference}, "!!document.querySelector('#control-proof')", controlSession);
        if (issued) controls.push(await evaluate("document.querySelector('#control-proof').value", controlSession));
      } finally {
        await call('Target.disposeBrowserContext', {browserContextId: controlContext.browserContextId});
      }
    }
    checks.independent_controls = controls.length === 2 && controls[0] !== controls[1];
    if (!checks.independent_controls) throw new Error('browser.evaluation');

    checks.approved = await submit('progress-case', {
      candidate_control: controls[0], canonical_control: controls[1],
    }, result('Approved'), sessionId, 'approved');

    const confirmation = "!!document.querySelector('#apply-case button:enabled')";
    checks.confirmation = await submit('progress-case', {password: input.operator.password}, confirmation);
    checks.confirmed_pair = await evaluate(`Object.values(${JSON.stringify(input.pair)})
      .every(id => document.querySelector('#reconciliation-result dl')?.textContent.includes(id))
      && document.documentElement.scrollWidth <= innerWidth`);
    checkpoint = 'operator_reconciliation.cancel';
    await navigation(() => evaluate("document.querySelector('#apply-case [data-operator-reset]').click()"));
    checks.cancelled = await wait("!!document.querySelector('#detect button:enabled') && !document.querySelector('#apply-case')");
    const firstEntry = await history();
    checks.resumed_approved = await submit('resume', {...authority, case_id: reference}, result('Approved'));
    checks.reconfirmed = await submit('progress-case', {password: input.operator.password}, confirmation);
    const applyState = await evaluate("document.querySelector('#apply-case [name=state]').value");
    checks.applied = await submit('apply-case', {}, result('Applied'));

    checks.private_history = (await history()) === firstEntry && await evaluate(`location.pathname === ${JSON.stringify(path)}
      && !location.search && history.state === null && sessionStorage.length === 0 && localStorage.length === 0
      && ${JSON.stringify([...Object.values(input.grants), ...Object.values(input.pair), input.operator.password, ...controls, applyState])}
        .every(value => !document.body.innerHTML.includes(value))`);
    await evaluate(`window.addEventListener('pagehide', () => {
      sessionStorage.setItem('well174_cleared', String(!document.querySelector('#case-reference')));
    }, {once: true})`);
    await open('/legal/privacy');
    checks.scrubbed_on_leave = await evaluate("sessionStorage.getItem('well174_cleared') === 'true'");
    const neutralEntry = await history();
    checkpoint = 'operator_reconciliation.history';
    const traverse = async (entryId, condition) => {
      const previous = await evaluate('performance.timeOrigin');
      await cdp('Page.navigateToHistoryEntry', {entryId});
      const deadline = performance.now() + 5000;
      while (performance.now() < deadline) {
        try {
          if (await evaluate(`performance.timeOrigin !== ${previous} && (${condition})`)) return true;
        } catch (error) {
          if (error.message !== 'browser.context_lost') throw error;
        }
        await new Promise(resolve => setTimeout(resolve, 25));
      }
      return false;
    };
    checks.back_blank = await traverse(firstEntry, "!!document.querySelector('#detect button:enabled') && !document.querySelector('#case-reference')");
    checks.forward = await waitForCompletedHistoryDocument(
      condition => traverse(neutralEntry, condition), '/legal/privacy'
    );
    await open(path);
    checks.resumed_applied = await submit('resume', {...authority, case_id: reference}, result('Applied'));
  } else if (input.mode === 'support_lookup') {
    const path = '/dev/support/account-access';
    const openLookup = () => navigation(() => cdp('Page.navigate', {url: base + path}));
    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    await evaluate(`document.querySelector('#email').value=${JSON.stringify(input.email)}; document.querySelector('#password').value=${JSON.stringify(input.password)};`);
    await navigation(() => evaluate(`document.querySelector('#password-login').requestSubmit()`));
    checks.signed_in = await evaluate(`location.pathname === '/session/protected'`);
    await openLookup();

    await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    checks.keyboard = await evaluate(`document.activeElement.id === 'grant_id' &&
      document.activeElement.matches(':focus-visible') &&
      document.activeElement.labels.length === 1 &&
      getComputedStyle(document.activeElement).outlineStyle !== 'none'`);

    await cdp('Emulation.setDeviceMetricsOverride', {width: 320, height: 900, deviceScaleFactor: 1, mobile: true});
    checks.reflow = await evaluate(`document.documentElement.scrollWidth <= innerWidth`);
    await cdp('Emulation.clearDeviceMetricsOverride');

    const fillLookup = code => {
      const values = {grant_id: input.grant_id, target_account_id: input.target_account_id,
        email: input.target_email, password: input.password, code};
      return evaluate(`Object.entries(${JSON.stringify(values)}).forEach(([id, value]) => {
        document.getElementById(id).value = value;
      });`);
    };
    const submitLookup = async code => {
      await fillLookup(code);
      await navigation(() => evaluate(`document.querySelector('#support-lookup').requestSubmit()`));
    };
    const cleanLookup = `!document.querySelector('#support-diagnostics') &&
      [...document.querySelectorAll('#support-lookup input:not([type=hidden])')].every(input => input.value === '')`;
    const loadedAt = pathname => `location.pathname === ${JSON.stringify(pathname)} && document.readyState === 'complete'`;
    const open = pathname => navigation(() => cdp('Page.navigate', {url: base + pathname}));
    const currentEntry = async () => {
      const entries = await cdp('Page.getNavigationHistory');
      return entries.entries[entries.currentIndex].id;
    };
    const waitForPage = async (previous, condition) => {
      const deadline = performance.now() + 5000;
      while (performance.now() < deadline) {
        try {
          if (await evaluate(`performance.timeOrigin !== ${previous} && (${condition})`)) return true;
        } catch (error) {
          if (error.message !== 'browser.context_lost') throw error;
        }
        await new Promise(resolve => setTimeout(resolve, 25));
      }
      return false;
    };
    const traverse = async (entryId, condition) => {
      const previous = await evaluate('performance.timeOrigin');
      await cdp('Page.navigateToHistoryEntry', {entryId});
      return waitForPage(previous, condition);
    };
    const observePagehide = () => evaluate(`
      sessionStorage.removeItem('lookup_pagehide');
      window.addEventListener('pagehide', () => sessionStorage.setItem('lookup_pagehide', String(${cleanLookup})), {once: true});
    `);
    const authorizeBlankForm = `${loadedAt(path)} && !!document.querySelector('#support-lookup') && (${cleanLookup})`;

    const form = await currentEntry();
    const formDocument = await evaluate('performance.timeOrigin');
    await fillLookup(input.codes[0]);
    await observePagehide();
    await open('/legal/privacy');
    checks.form_cleared_on_leave = await evaluate(`sessionStorage.getItem('lookup_pagehide') === 'true'`);
    const neutral = await currentEntry();
    checks.form_back_blank = await traverse(form, `${authorizeBlankForm} && performance.timeOrigin !== ${formDocument}`);
    const restoredForm = await currentEntry();
    const restoredDocument = await evaluate('performance.timeOrigin');
    await fillLookup(input.codes[0]);
    await observePagehide();
    checks.form_forward = await traverse(neutral, loadedAt('/legal/privacy')) &&
      await evaluate(`sessionStorage.getItem('lookup_pagehide') === 'true'`);
    checks.form_back_again_blank = await traverse(restoredForm, `${authorizeBlankForm} && performance.timeOrigin !== ${restoredDocument}`);

    await submitLookup(input.codes[0]);
    checks.diagnostics = await evaluate(`document.querySelector('#support-diagnostics')?.textContent.includes('Email verified')`);
    const sensitive = [input.grant_id, input.target_account_id, input.target_email, input.password, ...input.codes];
    checks.private_response = await evaluate(`location.pathname === ${JSON.stringify(path)} && !location.search &&
      ${JSON.stringify(sensitive)}.every(value => !document.body.innerHTML.includes(value))`);

    // Exercise the persisted event on the actual POST document even when
    // Chromium elects not to retain a no-store history entry.
    await fillLookup(input.codes[1]);
    checks.result_cleared_on_leave = await evaluate(`
      window.dispatchEvent(new PageTransitionEvent('pagehide', {persisted: true}));
      ${cleanLookup};
    `);
    const resultDocument = await evaluate('performance.timeOrigin');
    await evaluate(`window.dispatchEvent(new PageTransitionEvent('pageshow', {persisted: true}));`)
      .catch(error => { if (error.message !== 'browser.context_lost') throw error; });
    checks.result_restored_as_get = await waitForPage(resultDocument, authorizeBlankForm);

    const cleanResultEntry = await currentEntry();
    const cleanResultDocument = await evaluate('performance.timeOrigin');
    await open('/legal/privacy');
    const afterResult = await currentEntry();
    checks.revoked_back_blank = await traverse(cleanResultEntry,
      `${authorizeBlankForm} && performance.timeOrigin !== ${cleanResultDocument}`);
    const restoredResultEntry = await currentEntry();
    const restoredResultDocument = await evaluate('performance.timeOrigin');
    checks.revoked_forward = await traverse(afterResult, loadedAt('/legal/privacy'));
    checks.revoked_back_again_blank = await traverse(restoredResultEntry,
      `${authorizeBlankForm} && performance.timeOrigin !== ${restoredResultDocument}`);

    await submitLookup(input.codes[1]);
    checks.revoked = await evaluate(`document.querySelector('[role="alert"]')?.textContent.includes('Lookup unavailable') &&
      !document.querySelector('#support-diagnostics')`);

    await openLookup();
    const firstBeforeLogout = await currentEntry();
    await fillLookup(input.codes[0]);
    await open('/legal/privacy');
    await openLookup();
    const secondBeforeLogout = await currentEntry();
    await fillLookup(input.codes[1]);
    await open('/session/protected');
    await navigation(() => evaluate(`document.querySelector('#session-logout').requestSubmit()`));
    const restoreSignedOut = async entry => {
      const blank = await traverse(entry, `document.readyState === 'complete' &&
        !document.querySelector('#support-lookup') && (${cleanLookup})`);
      // Chromium may present its internal error document for an empty 404.
      const {frameTree: {frame}} = await cdp('Page.getFrameTree');
      return blank && (frame.unreachableUrl || frame.url) === base + path;
    };
    checks.logout_back_denied = await restoreSignedOut(firstBeforeLogout);
    checks.logout_forward_denied = await restoreSignedOut(secondBeforeLogout);
  } else if (input.mode === 'commercial_case') {
    // WELL-264: the TEST-only Finance view in one locale. Facts only; no page
    // bodies, identifiers or credentials leave this process.
    const path = `/dev/operator/commercial-case/${input.locale}`;
    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    await evaluate(`document.querySelector('#email').value=${JSON.stringify(input.email)}; document.querySelector('#password').value=${JSON.stringify(input.password)};`);
    await navigation(() => evaluate(`document.querySelector('#password-login').requestSubmit()`));
    checks.signed_in = await evaluate(`location.pathname === '/session/protected'`);
    await navigation(() => cdp('Page.navigate', {url: base + path}));
    checks.language = await evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} &&
      document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(input.expect.title)}`);

    const tab = async () => {
      await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
      await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    };
    // Tab forward until the target is focused; every stop must show a visible
    // focus indicator and every focused field must have exactly one label.
    const keyboardReaches = async (target, limit) => {
      for (let step = 0; step < limit; step += 1) {
        await tab();
        const stop = await evaluate(`(() => {
          const element = document.activeElement;
          if (!element || element === document.body) return 'none';
          const style = getComputedStyle(element);
          const visible = element.matches(':focus-visible') && style.outlineStyle !== 'none' && parseFloat(style.outlineWidth) > 0;
          const labelled = !('labels' in element) || element.type === 'submit' || element.labels.length === 1;
          if (!visible || !labelled) return 'invalid';
          return element.id === ${JSON.stringify(target)} ? 'target' : 'next';
        })()`);
        if (stop === 'target') return true;
        if (stop === 'invalid') return false;
      }
      return false;
    };
    const reflows = async () => {
      let fits = true;
      for (const [width, mobile] of [[320, true], [1280, false]]) {
        await cdp('Emulation.setDeviceMetricsOverride', {width, height: 900, deviceScaleFactor: 1, mobile});
        fits = fits && await evaluate(`document.documentElement.scrollWidth <= innerWidth`);
      }
      await cdp('Emulation.clearDeviceMetricsOverride');
      return fits;
    };
    const structure = `(() => {
      const ids = [...document.querySelectorAll('[id]')].map(element => element.id);
      const fields = [...document.querySelectorAll('input:not([type=hidden])')];
      return new Set(ids).size === ids.length && document.querySelectorAll('h1').length === 1 &&
        fields.every(field => field.labels.length === 1) &&
        [...document.querySelectorAll('button')].every(button => button.textContent.trim() !== '');
    })()`;

    checks.start_keyboard = await keyboardReaches('case-open-case', 8);
    checks.start_reflow = await reflows();
    checks.start_structure = await evaluate(structure);

    const sensitive = [input.password, input.grant_id, input.propose_grant, input.code];
    const fill = values => evaluate(`Object.entries(${JSON.stringify(values)}).forEach(([id, value]) => {
      document.getElementById(id).value = value;
    });`);
    await fill({'case-open-case': input.case_id, 'case-open-grant': input.grant_id,
      'case-open-password': input.password, 'case-open-code': input.code});
    await navigation(() => evaluate(`document.querySelector('#case-open').requestSubmit()`));
    checks.case_open = await evaluate(`!!document.querySelector('#commercial-case') &&
      document.querySelector('#case-summary-heading')?.textContent.trim() === ${JSON.stringify(input.expect.view)} &&
      document.body.textContent.includes(${JSON.stringify(input.expect.amount)})`);
    checks.case_reflow = await reflows();
    checks.case_structure = await evaluate(structure);
    checks.case_keyboard = await keyboardReaches('case-propose-grant', 40);

    // Choose the component with the keyboard, then submit the proposal.
    await evaluate(`document.querySelector('#case-propose input[name=component][value=plan]').focus()`);
    await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: ' ', code: 'Space', windowsVirtualKeyCode: 32});
    await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: ' ', code: 'Space', windowsVirtualKeyCode: 32});
    checks.component_keyboard = await evaluate(`document.querySelector('#case-propose input[value=plan]').checked`);
    await fill({'case-propose-grant': input.propose_grant});
    await navigation(() => evaluate(`document.querySelector('#case-propose').requestSubmit()`));
    checks.proposed = await evaluate(`document.querySelector('#case-result[role=status]')?.textContent.trim() === ${JSON.stringify(input.expect.proposed)} &&
      document.querySelectorAll('article[aria-current=true]').length === 1 &&
      document.querySelector('#case-open-decisions')?.textContent.trim() === ${JSON.stringify(input.expect.open)}`);
    checks.result_reflow = await reflows();
    checks.result_structure = await evaluate(structure);
    checks.private_response = await evaluate(`location.pathname === ${JSON.stringify(path)} && !location.search &&
      ${JSON.stringify(sensitive)}.every(value => !document.body.innerHTML.includes(value))`);
  } else if (input.mode === 'ordinary_email_change') {
    const packet = JSON.parse(readFileSync('docs/delivery/content-evidence/copy/evidence/FP001_PRIMARY_EMAIL_CHANGE_PHASE9_BROWSER_COPY_APPROVED_v0.1.1.json', 'utf8'));
    const copy = key => JSON.stringify(packet.copy_items.find(item => item.semantic_key === `identity.change_email.${key}`)[input.locale]);
    const title = key => evaluate(`document.querySelector('h1')?.textContent.trim() === ${copy(key)}`);
    const path = `/primary-email-change?locale=${input.locale}`;
    const submit = selector => navigation(() => evaluate(`document.querySelector(${JSON.stringify(selector)}).requestSubmit()`));
    const signIn = async email => {
      await evaluate(`document.querySelector('#email').value=${JSON.stringify(email)}; document.querySelector('#password').value=${JSON.stringify(input.password)};`);
      await submit('#password-login');
    };

    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    await signIn(input.email);
    await navigation(() => evaluate(`document.querySelector('a[href="${path}"]').click()`));
    checks.entry = await title('start.title') && await evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)}`);
    checks.stylesheet = await evaluate(`document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
    checks.accessible_form = await evaluate(`!!document.querySelector('main section[aria-labelledby="primary-email-change-heading"]') && !!document.querySelector('label[for="email-change-target"]') && !!document.querySelector('input[name="_csrf_token"]')`);
    const focus = async selector => {
      const focused = () => evaluate(`document.activeElement.matches(${JSON.stringify(selector)}) && document.activeElement.matches(':focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
      for (let tab = 0; tab < 8 && !(await focused()); tab++) {
        await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
        await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
      }
      return focused();
    };
    const layout = async () => {
      await cdp('Emulation.setDeviceMetricsOverride', {width: 320, height: 900, deviceScaleFactor: 1, mobile: true});
      const reflow = await evaluate(`document.documentElement.scrollWidth <= innerWidth`);
      const resize = await evaluate(`(() => {
        const nodes = [...document.querySelectorAll('h1, p, a, label, button, dd, dt')];
        const styles = nodes.map(node => ({node, size: parseFloat(getComputedStyle(node).fontSize), line: parseFloat(getComputedStyle(node).lineHeight)}));
        try {
          for (const {node, size, line} of styles) {
            node.style.fontSize = (size * 2) + 'px';
            if (Number.isFinite(line)) node.style.lineHeight = (line * 2) + 'px';
          }
          return document.documentElement.scrollWidth <= innerWidth && nodes.every(node => node.scrollHeight <= node.clientHeight + 1);
        } finally { for (const {node} of styles) node.removeAttribute('style'); }
      })()`);
      await cdp('Emulation.clearDeviceMetricsOverride');
      return {reflow, resize};
    };
    const openStatus = () => navigation(() => cdp('Page.navigate', {url: base + path}));
    const request = async (target, operation) => {
      await evaluate(`document.querySelector('#email-change-target').value=${JSON.stringify(target)}; document.querySelector('[name="operation_id"]').value=${JSON.stringify(operation)};`);
      await submit('#email-change-request');
    };
    const advance = async () => {
      await evaluate(`document.querySelector('#email-change-password').value=${JSON.stringify(input.password)};`);
      await submit('#email-change-advance');
    };
    const proofUrl = async operation => {
      const response = await fetch(`${base}/__well156/proof/${operation}`);
      const {proof} = await response.json();
      return `${base}/primary-email-change/confirmation?${new URLSearchParams({locale: input.locale, proof})}`;
    };
    const fixtureTransition = async (action, operation) => {
      const response = await fetch(`${base}/__well156/${action}/${operation}`, {method: 'POST'});
      if (response.status !== 204) throw new Error('browser.evaluation');
    };
    const operations = input.operations;
    checks.keyboard_focus = await focus('#email-change-target');
    await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
    checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);
    const startLayout = await layout();
    checks.reflow = startLayout.reflow;
    checks.text_resize = startLayout.resize;

    await request(input.email, operations.cancel);
    checks.rejected = await evaluate(`document.querySelector('#email-change-target').getAttribute('aria-invalid') === 'true' &&
      document.querySelector('#email-change-target').getAttribute('aria-describedby') === 'email-change-error' &&
      document.querySelector('[role="alert"]')?.textContent.includes(${copy('request.neutral')})`);
    checks.error_focus = await focus('#email-change-target');
    const errorLayout = await layout();
    checks.error_layout = errorLayout.reflow && errorLayout.resize;

    await request(input.target, operations.cancel);
    checks.requested = await evaluate(`document.querySelector('[role="status"]')?.textContent.trim() === ${copy('request.neutral')}`);
    checks.reauthentication_label = await evaluate(`document.querySelector('#email-change-advance button')?.textContent.trim() === ${JSON.stringify(input.locale === 'af' ? 'Bevestig jou identiteit' : 'Confirm your identity')}`);
    await submit('#email-change-cancel');
    checks.cancelled = await title('cancelled.title');

    await request(input.target, operations.expire);
    await fixtureTransition('expire', operations.expire);
    await openStatus();
    checks.expired = await title('uncertain.title') && await evaluate(`!!document.querySelector('#email-change-request') && !document.querySelector('#email-change-advance')`);

    await request(input.target, operations.apply);
    await advance();
    checks.pending = await title('pending.title');
    const confirmation = await proofUrl(operations.apply);
    await navigation(() => cdp('Page.navigate', {url: confirmation}));
    checks.confirm = await title('confirm.title');
    await submit('#phase9-email-change-confirmation');
    checks.confirmed = await title('confirmed.title') && await evaluate(`!document.querySelector('input[name="proof"]')`);
    await navigation(() => cdp('Page.navigate', {url: confirmation}));
    await submit('#phase9-email-change-confirmation');
    checks.replay_unavailable = await title('unavailable.title') && await evaluate(`document.querySelector('[role="status"]')?.textContent.trim() === ${copy('unavailable.body')} && !document.querySelector('input[name="proof"]')`);

    await openStatus();
    checks.delayed = await title('review.title') && await evaluate(`!document.querySelector('#email-change-advance') && !!document.querySelector('#email-change-cancel')`);
    await fixtureTransition('due', operations.apply);
    await openStatus();
    checks.review = await evaluate(`!!document.querySelector('label[for="email-change-password"]') && !!document.querySelector('#email-change-advance')`);
    const reviewLayout = await layout();
    checks.review_layout = reviewLayout.reflow && reviewLayout.resize && await focus('#email-change-password');
    await advance();
    checks.reviewed = await title('review.title') && await evaluate(`!!document.querySelector('#email-change-advance') && document.querySelector('dd').textContent.trim() === ${JSON.stringify(input.email)}`);
    await advance();
    checks.applied = await title('applied.title');
    await navigation(() => evaluate(`document.querySelector('a[href="/login?locale=${input.locale}"]').click()`));
    await signIn(input.target);
    checks.fresh_sign_in = await evaluate(`location.pathname === '/session/protected'`);

    await openStatus();
    await request(input.email, operations.hold);
    await advance();
    const heldConfirmation = await proofUrl(operations.hold);
    await fixtureTransition('hold', operations.hold);
    await openStatus();
    checks.held_denial = await title('uncertain.title') && await evaluate(`!!document.querySelector('a[href="/login?locale=${input.locale}"]') && !document.querySelector('form') && !document.querySelector('dd')`);
    await navigation(() => cdp('Page.navigate', {url: heldConfirmation}));
    await submit('#phase9-email-change-confirmation');
    checks.held_confirmation = await title('unavailable.title');
    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    await signIn(input.target);
    checks.held_login = await evaluate(`location.pathname === '/login' && !!document.querySelector('#password-login')`);
  } else if (input.mode === 'ordinary_recovery') {
    const approved = JSON.parse(readFileSync('docs/delivery/content-evidence/copy/evidence/FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED_v0.6.0.json', 'utf8'));
    const text = key => JSON.stringify(approved.candidate.copy_items.find(item => item.key === key).locales[input.locale].text);
    const stage = name => evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && document.querySelector('h1')?.textContent.trim() === ${text(`identity.recovery.${name}.title`)} && document.querySelector('[role="status"]')?.textContent.trim() === ${text(`identity.recovery.${name}.body`)}`);
    const navigate = url => navigation(() => cdp('Page.navigate', {url}));
    const submit = selector => navigation(() => evaluate(`document.querySelector(${JSON.stringify(selector)}).requestSubmit()`));
    const fill = (selector, value) => evaluate(`document.querySelector(${JSON.stringify(selector)}).value = ${JSON.stringify(value)}`);
    const operation = async () => {
      const id = await evaluate(`document.querySelector('[name="operation_id"]').value`);
      operations.push(id);
      return id;
    };
    const requestUrl = `${base}/recovery?locale=${input.locale}`;

    checkpoint = 'recovery.sign_in_discovery';
    await navigate(`${base}/login?locale=${input.locale}`);
    const recoveryLink = `a[href="/recovery?locale=${input.locale}"]`;
    const linkSelector = JSON.stringify(recoveryLink);
    checks.discovery_copy = await evaluate(`document.querySelector(${linkSelector})?.textContent.trim() === ${text('identity.recovery.request.title')}`);
    const key = async (name, code) => {
      await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: name, code: name, text: name === 'Enter' ? '\r' : undefined, windowsVirtualKeyCode: code});
      await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: name, code: name, windowsVirtualKeyCode: code});
    };
    for (let step = 0; step < 16; step++) {
      await key('Tab', 9);
      if (await evaluate(`document.activeElement.matches(${linkSelector})`)) break;
    }
    checks.discovery_keyboard = await evaluate(`document.activeElement.matches(${linkSelector} + ':focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
    await navigation(() => key('Enter', 13));
    checks.discovery_destination = await evaluate(`location.href === ${JSON.stringify(requestUrl)}`);
    checkpoint = 'recovery.request';
    checks.request_copy = await stage('request');
    checks.usable_form = await evaluate(`!!document.querySelector('#recovery-form[method="post"] [name="_csrf_token"]') && document.querySelector('label[for="email"]')?.textContent.trim() === ${text('identity.registration.email.label')} && document.querySelector('#email')?.autocomplete === 'email' && document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
    await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    checks.keyboard_focus = await evaluate(`document.activeElement.matches('#email:focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
    checks.responsive = true;
    for (const width of [320, 768, 1280]) {
      await cdp('Emulation.setDeviceMetricsOverride', {width, height: 900, deviceScaleFactor: 1, mobile: width < 768});
      checks.responsive &&= await evaluate(`document.documentElement.scrollWidth <= innerWidth && document.querySelector('#email').getBoundingClientRect().right <= innerWidth`);
    }
    await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
    checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);

    await operation();
    await fill('#email', `unknown-${randomUUID()}@example.test`);
    await submit('#recovery-form');
    const unknown = await stage('requested');
    await navigate(requestUrl);
    const requestId = await operation();
    await fill('#email', input.email);
    await submit('#recovery-form');
    checks.neutral_request = unknown && await stage('requested');

    checkpoint = 'recovery.delivery';
    const {proof} = await fetch(`${base}/__well183/delivery?operation=${requestId}`).then(response => response.json());
    checks.real_delivery = typeof proof === 'string';
    const confirmationUrl = `${base}/recovery/confirm?${new URLSearchParams({locale:input.locale, proof})}`;

    checkpoint = 'recovery.confirm';
    const head = await fetch(confirmationUrl, {method: 'HEAD'});
    const prefetch = await fetch(confirmationUrl, {headers: {purpose: 'prefetch'}});
    await navigate(confirmationUrl);
    checks.confirmation_copy = await stage('confirmation') && await evaluate(`!document.querySelector('#password')`);
    await operation();
    await submit('#recovery-form');
    checks.credential_copy = await stage('credential') && await evaluate(`document.querySelector('label[for="password"]')?.textContent.trim() === ${text('identity.registration.password.label')} && document.querySelector('#password')?.autocomplete === 'new-password'`);
    checks.passive_safe = head.status === 200 && prefetch.status === 200 && checks.credential_copy;

    if (!checks.credential_copy) {
      checkpoint = await stage('unavailable') ? 'recovery.confirm_denied' : 'recovery.credential_missing';
      throw new Error('browser.evaluation');
    }
    checkpoint = 'recovery.complete';
    await operation();
    await fill('#password', input.replacement);
    await submit('#recovery-form');
    checks.completed_copy = await stage('completed') && await evaluate(`!document.querySelector('[name="proof"]')`);
    await navigate(`${base}/session/protected?locale=${input.locale}`);
    checks.no_automatic_login = await evaluate(`!!document.querySelector('#password-login #password') && !!document.querySelector('#sign-in-error')`);

    checkpoint = 'recovery.replay';
    await navigate(confirmationUrl);
    await submit('#recovery-form');
    checks.replay_denied = await stage('unavailable') && await evaluate(`!document.querySelector('#password')`);

    checkpoint = 'recovery.sign_in';
    await navigate(loginUrl.toString());
    await fill('#email', input.email);
    await fill('#password', input.password);
    await submit('#password-login');
    checks.old_password_denied = await evaluate(`!!document.querySelector('#sign-in-error')`);
    await fill('#email', input.email);
    await fill('#password', input.replacement);
    await submit('#password-login');
    checks.fresh_sign_in = await evaluate(`location.pathname === '/session/protected' && fetch('/session/protected').then(r => r.status === 200)`);
  } else if (input.mode === 'ordinary_reset') {
    const approved = JSON.parse(readFileSync('docs/development/fixtures/well136-c02-v0.1.json', 'utf8'));
    const text = key => approved.entries[key][input.locale].text;
    const literal = key => JSON.stringify(text(key));
    const title = key => evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && document.querySelector('h1')?.textContent.trim() === ${literal(key)}`);
    const snapshot = () => fetch(`${base}/__well136/snapshot`).then(r => r.json());
    const login = async password => {
      await evaluate(`document.querySelector('#email').value=${JSON.stringify(input.email)}; document.querySelector('#password').value=${JSON.stringify(password)};`);
      await navigation(() => evaluate(`document.querySelector('#password-login').requestSubmit()`));
    };
    checkpoint = 'reset.public_entry';
    await navigation(() => cdp('Page.navigate', {url: `${base}/?locale=${input.locale}`}));
    checks.public_entry = await evaluate(`!!document.querySelector('a[href="/login?locale=${input.locale}"]')`);
    await navigation(() => evaluate(`document.querySelector('a[href="/login?locale=${input.locale}"]').click()`));
    checkpoint = 'reset.prior_login';
    await login(input.password);
    checks.prior_session = await evaluate(`location.pathname === '/session/protected'`);
    const {cookies: oldCookies} = await cdp('Network.getCookies', {urls: [base]});
    checkpoint = 'reset.request_entry';
    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    checks.forgot_password = await evaluate(`document.querySelector('a[href="/password/reset?locale=${input.locale}"]')?.textContent.trim() === ${literal('identity.login.forgot_password')}`);
    await navigation(() => evaluate(`document.querySelector('a[href="/password/reset?locale=${input.locale}"]').click()`));
    checkpoint = 'reset.request_layout';
    checks.approved_request = await title('identity.password_reset.request.title');
    checks.labels = await evaluate(`document.querySelector('label[for="email"]')?.textContent.trim() === ${literal('identity.login.email.label')} && !!document.querySelector('[name="_csrf_token"]') && document.querySelector('#email').autocomplete === 'email'`);
    checks.stylesheet = await evaluate(`document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
    checks.responsive = true;
    checks.text_resize = true;
    await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
    checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);
    for (const width of [320, 375, 768, 1280, 1920]) {
      await cdp('Emulation.setDeviceMetricsOverride', {width, height: 900, deviceScaleFactor: 1, mobile: width < 768});
      checks.responsive &&= await evaluate(`document.documentElement.scrollWidth <= innerWidth`);
      checks.text_resize &&= await evaluate(`(async () => {
        const nodes = [...document.querySelectorAll('h1,p,a,button,input:not([type="hidden"]),label')];
        const original = nodes.map(el => ({el, font: el.style.fontSize, line: el.style.lineHeight, size: parseFloat(getComputedStyle(el).fontSize), height: parseFloat(getComputedStyle(el).lineHeight)}));
        try {
          for (const {el, size, height} of original) { el.style.fontSize = (size * 2) + 'px'; if (Number.isFinite(height)) el.style.lineHeight = (height * 2) + 'px'; }
          await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
          globalThis.resetResizeFailures = nodes.filter(el => { const r=el.getBoundingClientRect(); return r.width > 0 && !(r.left >= -0.5 && r.right <= innerWidth + 0.5 && el.scrollWidth <= el.clientWidth + 1 && el.scrollHeight <= el.clientHeight + 1); }).map(el=>({tag:el.tagName,id:el.id,width:innerWidth,clientWidth:el.clientWidth,scrollWidth:el.scrollWidth,clientHeight:el.clientHeight,scrollHeight:el.scrollHeight}));
          return document.documentElement.scrollWidth <= innerWidth && globalThis.resetResizeFailures.length === 0;
        } finally { for (const {el, font, line} of original) { el.style.fontSize = font; el.style.lineHeight = line; } }
      })()`);
      if (!checks.text_resize) checks.resize_diagnostics = await evaluate(`globalThis.resetResizeFailures`);
    }
    for (let tab = 0; tab < 6 && !(await evaluate(`document.activeElement.id === 'email'`)); tab++) {
      await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
      await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    }
    checks.keyboard_focus = await evaluate(`document.activeElement.id === 'email' && document.activeElement.matches(':focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
    checkpoint = 'reset.request_csrf';
    checks.csrf = await evaluate(`fetch('/password/reset', {method:'POST', headers:{'content-type':'application/x-www-form-urlencoded'}, body:new URLSearchParams({locale:${JSON.stringify(input.locale)}, email:${JSON.stringify(input.email)}, operation_id:crypto.randomUUID()})}).then(r=>r.status===403)`);
    let neutral;
    for (const email of [`unknown-${randomUUID()}@example.test`, input.email]) {
      checkpoint = 'reset.request_submit';
      if (neutral) await navigation(() => cdp('Page.navigate', {url:`${base}/password/reset?locale=${input.locale}`}));
      operations.push(await evaluate(`document.querySelector('[name="operation_id"]').value`));
      await evaluate(`document.querySelector('#email').value=${JSON.stringify(email)}`);
      await navigation(() => evaluate(`document.querySelector('#password-reset-request').requestSubmit()`));
      const result = await evaluate(`JSON.stringify([document.querySelector('h1')?.textContent.trim(),document.querySelector('[role="status"]')?.textContent.trim()])`);
      checks.neutral_request = !neutral || neutral === result;
      neutral = result;
      checks.accepted_copy = await title('identity.password_reset.request.accepted.title') && await evaluate(`document.querySelector('[role="status"]')?.textContent.trim() === ${literal('identity.password_reset.request.accepted.body')}`);
    }
    checkpoint = 'reset.delivery';
    const delivered = await fetch(`${base}/__well136/delivery?${new URLSearchParams({operation:operations.at(-1)})}`).then(r=>r.json());
    checks.real_delivery = typeof delivered.proof === 'string';
    checkpoint = 'reset.confirm_entry';
    const url = `${base}/password/reset/confirm?${new URLSearchParams({proof:delivered.proof,locale:input.locale})}`;
    const before = JSON.stringify(await snapshot());
    const head = await fetch(url,{method:'HEAD'});
    await fetch(url,{headers:{purpose:'prefetch'}});
    await navigation(() => cdp('Page.navigate',{url}));
    checks.scanner_safe = head.status === 200 && JSON.stringify(await snapshot()) === before;
    checks.confirmation_copy = await title('identity.password_reset.confirm.title') && await evaluate(`document.querySelector('#reset-instructions')?.textContent.trim() === ${literal('identity.password_reset.confirm.body')} && document.querySelector('label[for="password"]')?.textContent.trim() === ${literal('identity.password_reset.confirm.password.label')}`);
    checkpoint = 'reset.confirm_submit';
    operations.push(await evaluate(`document.querySelector('[name="operation_id"]').value`));
    await evaluate(`document.querySelector('#password').value=${JSON.stringify(input.replacement)}`);
    await navigation(() => evaluate(`document.querySelector('#password-reset-confirmation').requestSubmit()`));
    checks.completed_copy = await title('identity.password_reset.confirm.complete.title') && await evaluate(`document.querySelector('[role="status"]')?.textContent.trim() === ${literal('identity.password_reset.confirm.complete.body')}`);
    checks.no_automatic_login = await evaluate(`fetch('/session/protected').then(r=>r.status===401)`);
    checks.proof_not_rendered = await evaluate(`!document.querySelector('[name="proof"]') && !document.body.textContent.includes(${JSON.stringify(delivered.proof)})`);
    const reset = await snapshot();
    checks.persisted_reset = reset.credential_version === 2 && reset.current_proofs === 0 && reset.active_sessions === 0;
    checkpoint = 'reset.session_revocation';
    await cdp('Network.setCookies',{cookies:oldCookies.map(cookie=>({name:cookie.name,value:cookie.value,url:base,path:cookie.path,secure:cookie.secure,httpOnly:cookie.httpOnly,sameSite:cookie.sameSite,...(cookie.expires>0?{expires:cookie.expires}:{})}))});
    checks.stale_session_denied = await evaluate(`fetch('/session/protected').then(r=>r.status===401)`);
    checkpoint = 'reset.replay_submit';
    await navigation(() => cdp('Page.navigate',{url}));
    operations.push(await evaluate(`document.querySelector('[name="operation_id"]').value`));
    await evaluate(`document.querySelector('#password').value=${JSON.stringify(input.replacement)}`);
    await navigation(() => evaluate(`document.querySelector('#password-reset-confirmation').requestSubmit()`));
    checks.replay_denied = await title('identity.password_reset.confirm.unavailable.title');
    checkpoint = 'reset.retry_navigation';
    await navigation(() => evaluate(`document.querySelector('a[href="/password/reset?locale=${input.locale}"]').click()`));
    checks.retry_navigation = await title('identity.password_reset.request.title');
    await navigation(() => evaluate(`document.querySelector('a[href="/login?locale=${input.locale}"]').click()`));
    checkpoint = 'reset.old_login';
    await login(input.password);
    checks.old_password_denied = await evaluate(`!!document.querySelector('#sign-in-error')`);
    checkpoint = 'reset.fresh_login';
    await login(input.replacement);
    checks.fresh_sign_in = await evaluate(`location.pathname==='/session/protected' && fetch('/session/protected').then(r=>r.status===200)`);
    const newRequest = async () => {
      checkpoint = 'reset.new_request';
      await navigation(() => cdp('Page.navigate',{url:`${base}/password/reset?locale=${input.locale}`}));
      const operation = await evaluate(`document.querySelector('[name="operation_id"]').value`);
      operations.push(operation);
      await evaluate(`document.querySelector('#email').value=${JSON.stringify(input.email)}`);
      await navigation(() => evaluate(`document.querySelector('#password-reset-request').requestSubmit()`));
      return operation;
    };
    const expiringOperation = await newRequest();
    checkpoint = 'reset.expired_link';
    const expiring = await fetch(`${base}/__well136/delivery?${new URLSearchParams({operation:expiringOperation})}`).then(r=>r.json());
    await fetch(`${base}/__well136/expire?${new URLSearchParams({operation:expiringOperation})}`);
    await navigation(() => cdp('Page.navigate',{url:`${base}/password/reset/confirm?${new URLSearchParams({proof:expiring.proof,locale:input.locale})}`}));
    operations.push(await evaluate(`document.querySelector('[name="operation_id"]').value`));
    await evaluate(`document.querySelector('#password').value='expired attempt replacement'`);
    await navigation(() => evaluate(`document.querySelector('#password-reset-confirmation').requestSubmit()`));
    checks.expired_link = await title('identity.password_reset.confirm.unavailable.title');
    const withdrawnOperation = await newRequest();
    checkpoint = 'reset.withdrawal';
    await fetch(`${base}/__well136/withdraw`);
    const held = await fetch(`${base}/__well136/delivery?${new URLSearchParams({operation:withdrawnOperation})}`).then(r=>r.json());
    checks.withdrawal_blocks_delivery = held.held === true && !held.proof;
    checks.failed_attempts_preserve_credential = (await snapshot()).credential_version === 2;
  } else if (input.mode === 'password_reset') {
    await cdp('Emulation.setDeviceMetricsOverride', {width: 375, height: 800, deviceScaleFactor: 1, mobile: true});
    await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
    const url = `${base}/password/reset/confirm?${new URLSearchParams({proof: input.proof, locale: input.locale})}`;
    await navigation(() => cdp('Page.navigate', {url}));
    checks.explicit_form = await evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && !!document.querySelector('#password-reset-confirmation [name="_csrf_token"]') && document.querySelector('[name="password"]').autocomplete === 'new-password'`);
    checks.stylesheet_loaded = await evaluate(`document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
    operations.push(await evaluate(`document.querySelector('[name="operation_id"]').value`));
    await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    checks.keyboard_focus = await evaluate(`document.activeElement.name === 'password' && document.activeElement.matches(':focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
    checks.responsive = await evaluate(`document.documentElement.scrollWidth <= innerWidth`);
    checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);
    await evaluate(`document.querySelector('[name="password"]').value=${JSON.stringify(input.password)}`);
    await navigation(() => evaluate(`document.querySelector('#password-reset-confirmation').requestSubmit()`));
    checks.reset_complete = await evaluate(`document.querySelector('h1').textContent.trim() === ${JSON.stringify(input.complete_title)} && !!document.querySelector('a[href="/login?locale=${input.locale}"]') && !document.querySelector('[name="proof"]') && !document.body.textContent.includes(${JSON.stringify(input.proof)}) && !document.body.textContent.includes(${JSON.stringify(input.password)})`);
    await navigation(() => cdp('Page.navigate', {url}));
    operations.push(await evaluate(`document.querySelector('[name="operation_id"]').value`));
    await evaluate(`document.querySelector('[name="password"]').value=${JSON.stringify(input.password)}`);
    await navigation(() => evaluate(`document.querySelector('#password-reset-confirmation').requestSubmit()`));
    checks.replay_denied = await evaluate(`document.querySelector('h1').textContent.trim() === ${JSON.stringify(input.unavailable_title)} && !document.querySelector('[name="proof"]')`);
  } else if (input.mode === 'verification') {
    const file = 'docs/development/fixtures/p8-07-copy-v1.json';
    const fixture = JSON.parse(readFileSync(file, 'utf8'));
    const text = (state, part) => fixture.entries[`identity.verification.result.${state}.${part}`][input.locale].text;
    const hasState = state => evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && document.querySelector('h1').textContent.trim() === ${JSON.stringify(text(state, 'title'))} && document.body.textContent.includes(${JSON.stringify(text(state, 'body'))})`);
    const url = `${base}/verification/confirm?${new URLSearchParams({proof: input.proof, locale: input.locale})}`;
    await navigation(() => cdp('Page.navigate', {url}));
    checks.temporary_copy = sha256(readFileSync(file)) === '146eeb3399c96fd0bc995fc905161a4a70f90bbf21fa77f395b2e427e840b1fa' && await hasState('confirm');
    checks.explicit_form = await evaluate(`(() => { const form = document.querySelector('#email-confirmation'); return form?.method === 'post' && !!form.querySelector('[name="_csrf_token"]').value && form.querySelector('button').textContent.trim() === ${JSON.stringify(text('confirm', 'action'))}; })()`);
    await navigation(() => evaluate(`document.querySelector('#email-confirmation button').click()`));
    checks.verified_result = await hasState('verified') && await evaluate(`!document.querySelector('[name="proof"]') && !document.body.textContent.includes(${JSON.stringify(input.proof)})`);
    await navigation(() => cdp('Page.navigate', {url}));
    await navigation(() => evaluate(`document.querySelector('#email-confirmation button').click()`));
    checks.safe_replay = await hasState('unavailable') && await evaluate(`!document.querySelector('[name="proof"]') && !document.body.textContent.includes(${JSON.stringify(input.proof)})`);
  } else {
  const entry = input.mode === 'entry';
  await navigation(() => cdp('Page.navigate', { url: `${base}${entry ? '/' : '/register'}?locale=${input.locale}` }));
  if (entry) {
    checks.root_entry = await evaluate(`location.pathname === '/' && document.documentElement.lang === ${JSON.stringify(input.locale)} && !!document.querySelector('#registration-form')`);
    const other = input.locale === 'af' ? 'en' : 'af';
    await navigation(() => evaluate(`document.querySelector('nav a[lang="${other}"]').click()`));
    checks.locale_switch = await evaluate(`document.documentElement.lang === ${JSON.stringify(other)}`);
    await navigation(() => evaluate(`document.querySelector('nav a[lang="${input.locale}"]').click()`));
    checks.locale_switch &&= await evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)}`);
    await cdp('Emulation.setEmulatedMedia', {features: [{name: 'prefers-reduced-motion', value: 'reduce'}]});
    checks.responsive = true;
    for (const width of [320, 375, 768, 1280, 1920]) {
      await cdp('Emulation.setDeviceMetricsOverride', {width, height: 800, deviceScaleFactor: 1, mobile: false});
      checks.responsive &&= await evaluate('document.documentElement.scrollWidth <= innerWidth');
    }
    await cdp('Emulation.setDeviceMetricsOverride', {width: 1280, height: 800, deviceScaleFactor: 1, mobile: false});
    checks.reduced_motion = await evaluate(`matchMedia('(prefers-reduced-motion: reduce)').matches && document.getAnimations().length === 0`);
    checks.stylesheet_loaded = await evaluate(`document.querySelector('link[rel="stylesheet"]')?.sheet?.cssRules.length > 0`);
    checks.associated_labels = await evaluate(`Array.from(document.querySelectorAll('#registration-form input:not([type="hidden"])')).every(input => input.labels.length > 0)`);
    await evaluate(`document.querySelector('nav a:last-child').focus()`);
    await cdp('Input.dispatchKeyEvent', {type: 'keyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    await cdp('Input.dispatchKeyEvent', {type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9});
    checks.keyboard_focus = await evaluate(`document.activeElement.name === 'registration[first_name]' && document.activeElement.matches(':focus-visible') && parseFloat(getComputedStyle(document.activeElement).outlineWidth) >= 2`);
    await evaluate(`document.querySelector('#registration-form').noValidate = true`);
    await navigation(() => evaluate(`document.querySelector('#registration-form').requestSubmit()`));
    checks.validation_errors = await evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && document.querySelector('[name="registration[first_name]"]').getAttribute('aria-invalid') === 'true' && document.querySelector('[name="registration[first_name]"]').getAttribute('aria-describedby') === 'registration-first-name-error' && document.querySelector('[name="registration[password]"]').value === '' && !!document.querySelector('[role="alert"]')`);
  }
  const registry = JSON.parse(readFileSync('docs/delivery/content-evidence/copy/COPY_REGISTRY.json', 'utf8'));
  const text = (key, locale) => registry.entries.find(entry => entry.key === key)[locale].text.replaceAll('{{platform_name}}', input.platform_name);
  const registrationKeys = ['public.entry.launch.title', 'public.entry.launch.body', 'public.entry.safety.body', 'identity.registration.title', 'identity.registration.intro', 'identity.registration.first_name.label', 'identity.registration.surname.label', 'identity.registration.email.label', 'identity.registration.password.label', 'identity.registration.preferred_language.label', 'identity.registration.preferred_language.help', 'identity.registration.age_confirmation', 'legal.shared.document_language_disclosure', 'identity.registration.terms_acceptance', 'identity.registration.terms_link', 'identity.registration.privacy_presentation', 'identity.registration.privacy_link', 'identity.registration.privacy_acceptance', 'identity.registration.submit'];
  const pendingKeys = ['identity.verification.pending.title', 'identity.verification.pending.explanation', 'identity.verification.pending.check_inbox', 'identity.verification.pending.address_label', 'identity.verification.pending.not_arrived.title', 'identity.verification.pending.not_arrived.body', 'identity.verification.resend.action', 'identity.verification.pending.access_limitation', 'identity.verification.pending.browse_public', 'identity.verification.pending.home'];
  const hasCopy = async (keys, locale) => evaluate(`(${JSON.stringify(keys.map(key => text(key, locale)))}).every(text => document.body.innerText.includes(text))`);
  const noFallback = async keys => {
    const other = input.locale === 'af' ? 'en' : 'af';
    const alternatives = keys.filter(key => text(key, other) !== text(key, input.locale)).map(key => text(key, other));
    // Exact rendered text nodes keep a short AF label such as "Van" from
    // matching part of another word or an opaque CSRF/attribute value.
    return evaluate(`(() => { const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); const texts = []; while (walker.nextNode()) { const node = walker.currentNode; if (!['SCRIPT', 'STYLE'].includes(node.parentElement.tagName)) texts.push(node.textContent.trim()); } return document.documentElement.lang === ${JSON.stringify(input.locale)} && (${JSON.stringify(alternatives)}).every(text => !texts.includes(text)); })()`);
  };
  checks.approved_copy = sha256(readFileSync('docs/delivery/content-evidence/copy/COPY_REGISTRY.json')) === '744f1a34ad80c0158c86395f3f66227622714969526f5e9d69ee62314fd48635' && await hasCopy(registrationKeys, input.locale);
  checks.approved_copy &&= await evaluate(`document.body.innerText.indexOf(${JSON.stringify(text('public.entry.safety.body', input.locale))}) < document.body.innerText.indexOf(${JSON.stringify(text('identity.registration.title', input.locale))})`);
  const registrationLocale = await noFallback(registrationKeys);
  const form = await evaluate(`(() => { const form = document.querySelector('form[action="/register"]'); return { action: form?.getAttribute('action'), fields: [...form.elements].filter(el => el.name).map(el => ({ name: el.name, type: el.type, required: el.required, value: el.type === 'hidden' ? el.value : null })) }; })()`);
  const fieldNames = ['first_name', 'surname', 'email', 'password', 'confirmed_age_18', 'terms_accepted', 'privacy_accepted'];
  checks.required_form = fieldNames.every(name => form.fields.some(field => field.name === `registration[${name}]` && field.required));
  operations.push(form.fields.find(field => field.name === 'registration[operation_id]').value);
  checks.legal_artifacts = await evaluate(`Promise.all(['/legal/terms', '/legal/privacy'].map(async path => { const link = document.querySelector('a[href=\"'+path+'\"]'); if (!link) return {status: 0, body: ''}; const response = await fetch(link.href); return {status: response.status, body: await response.text()}; }))`)
    .then(pages => pages.every((page, index) => page.status === 200 && sha256(page.body) === ['6feb2d016f30e889c08995990a863429db0034af49fc6b6bd3467b90cda03937', 'ac603377eaafce20bf5e425f64cfc97fbc855b20bd66deca481401f0f6efd43e'][index] && page.body === readFileSync(`docs/delivery/content-evidence/content_media/legal_baselines/NEWYOU-${index === 0 ? 'TERMS' : 'PRIVACY'}-EN-DEV-BASELINE-2026-10-27-001.html`, 'utf8')));
  await evaluate(`(() => { const values = ${JSON.stringify({first_name: input.input.first_name, surname: input.input.surname, email: input.input.email, password: input.input.password, preferred_language: input.locale})}; for (const [name,value] of Object.entries(values)) document.querySelector('[name="registration['+name+']"]').value=value; for (const name of ['confirmed_age_18','terms_accepted','privacy_accepted']) document.querySelector('[name="registration['+name+']"]').checked=true; })()`);
  checks.submitted_acceptances = await evaluate(`(() => { const form = document.querySelector('form[action="/register"]'); const data = new FormData(form); return form.checkValidity() && ['confirmed_age_18','terms_accepted','privacy_accepted'].every(name => data.get('registration['+name+']') === 'true') && data.get('registration[preferred_language]') === ${JSON.stringify(input.locale)}; })()`);
  await navigation(() => evaluate(`document.querySelector('form[action="/register"]').requestSubmit()`));
  checks.pending_copy = await hasCopy([...pendingKeys, 'identity.registration.accepted_neutral'], input.locale);
  const pendingLocale = await noFallback(pendingKeys);
  const resendOperation = await evaluate(`document.querySelector('[name="resend[operation_id]"]')?.value`);
  if (resendOperation) operations.push(resendOperation);
  await navigation(() => evaluate(`document.querySelector('form[action="/verification/resend"]').requestSubmit()`));
  const nextOperation = await evaluate(`document.querySelector('[name="resend[operation_id]"]')?.value`);
  checks.explicit_resend = operations[0] !== resendOperation && nextOperation !== resendOperation && await hasCopy([...pendingKeys, 'identity.verification.resend.accepted_neutral'], input.locale);
  checks.locale_no_fallback = registrationLocale && pendingLocale && await noFallback(pendingKeys);
  checks.no_session = await evaluate(`!document.body.textContent.includes(${JSON.stringify(input.input.password)}) && !document.querySelector('a[href*="consume"]')`);
  if (input.mode === 'spine' || entry) {
    checks['spine.registration'] = true;
    const delivered = await evaluate(`fetch('/__proof/delivery?' + new URLSearchParams({operation: ${JSON.stringify(resendOperation)}})).then(r => { if (!r.ok) throw new Error('delivery'); return r.json(); })`);
    checks['spine.delivery'] = true;
    const verifyUrl = `${base}/verification/confirm?${new URLSearchParams({proof: delivered.proof, locale: input.locale})}`;
    await navigation(() => cdp('Page.navigate', {url: verifyUrl}));
    checks.explicit_verification = await evaluate(`!!document.querySelector('form[action="/verification/confirm"] [name="_csrf_token"]')`);
    checks['spine.verification_form'] = checks.explicit_verification;
    await navigation(() => evaluate(`document.querySelector('form[action="/verification/confirm"]').requestSubmit()`));
    checks['spine.verification_submitted'] = true;
    if (entry) {
      const fixture = JSON.parse(readFileSync('docs/development/fixtures/p8-07-copy-v1.json', 'utf8'));
      const resultText = state => fixture.entries[`identity.verification.result.${state}.title`][input.locale].text;
      const hasResult = state => evaluate(`document.documentElement.lang === ${JSON.stringify(input.locale)} && document.querySelector('h1').textContent.trim() === ${JSON.stringify(resultText(state))} && !document.querySelector('[name="proof"]') && !document.body.textContent.includes(${JSON.stringify(delivered.proof)})`);
      checks.verified_result = await hasResult('verified');
      await navigation(() => cdp('Page.navigate', {url: verifyUrl}));
      await navigation(() => evaluate(`document.querySelector('form[action="/verification/confirm"]').requestSubmit()`));
      checks.safe_replay = await hasResult('unavailable');
      await navigation(() => evaluate(`document.querySelector('a[href="/register?locale=${input.locale}"]').click()`));
      checks.return_locale = await evaluate(`location.pathname === '/register' && document.documentElement.lang === ${JSON.stringify(input.locale)}`);
      checks.protected_access_denied = await evaluate(`fetch('/session/protected').then(r => r.status === 401)`);
    } else {
    await navigation(() => cdp('Page.navigate', {url: loginUrl.toString()}));
    checks.login_form = await evaluate(`!!document.querySelector('form[action="/login"] [name="_csrf_token"]')`);
    await evaluate(`document.querySelector('[name="email"]').value=${JSON.stringify(input.input.email)}; document.querySelector('[name="password"]').value=${JSON.stringify(input.input.password)};`);
    await navigation(() => evaluate(`document.querySelector('form[action="/login"]').requestSubmit()`));
    checks.protected_access = await evaluate(`location.pathname === '/session/protected'`);
    checks['spine.login_submitted'] = true;
    await navigation(() => cdp('Page.reload'));
    checks.reloaded_access = await evaluate(`location.pathname === '/session/protected' && fetch('/session/protected').then(r => r.status === 200)`);
    }
  }

  }
  checkpoint = undefined;
  await call('Target.disposeBrowserContext', { browserContextId: context.browserContextId });
} catch (error) {
  failure = boundedFailureCode(error);
  if (input.mode === 'support_lookup' && failure === 'browser.protocol') checkpoint = error.checkpoint;
  checks.browser_completed = false;
} finally {
  try {
    if (browser && browser.exitCode === null && browser.signalCode === null && browser.pid) {
      // Browser.close completes the normal Chromium shutdown path before the
      // profile is removed. Abrupt parent termination races child profile writes.
      try { await closeBrowser(); } catch { browser.kill('SIGTERM'); }
      await browserStopped;
    }
    rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
    cleanup = !existsSync(profile) && (!browser || !browser.pid || browser.exitCode !== null || browser.signalCode !== null);
  } catch {
    cleanup = false;
  }
}
process.stdout.write(JSON.stringify({checks, operations, cleanup, failure, checkpoint}));
process.exit(0);
