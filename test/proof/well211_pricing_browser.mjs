// Dependency-free Chromium DevTools driver for the runner-owned P8-05 cases.
// No screenshots, traces, page bodies, credentials or raw browser diagnostics
// leave this process. Only fixed facts, allow-listed error codes and opaque
// operation IDs are returned.
import { boundedProtocol, createBrowserContext, completeNavigation, settleBrowserExit, settleContextLoss, protocolError, boundedFailureCode, createSandboxStartupClassifier } from './browser_protocol.mjs';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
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
// A closed runner pipe or cancellation also terminates the browser child.
const cancel = () => { browser?.kill('SIGTERM'); try { rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); } catch {} process.exit(2); };
process.stdin.on('end', cancel);
process.on('SIGTERM', cancel);
process.on('SIGHUP', cancel);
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
          if (message.error) waiter.reject(protocolError(message.error));
          else waiter.resolve(message.result);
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
  const base = `http://localhost:${input.port}`;
  await cdp('Network.enable');
  await cdp('Network.setCookie', {name: '_new_you_key', value: input.cookie, url: base, secure: true, httpOnly: true, sameSite: 'Lax'});
  await navigation(() => cdp('Page.navigate', {url: `${base}/operations/pricing`}));
  const wait = async (expression, target = sessionId) => { for (let n=0;n<80;n++) {if (await evaluate(expression, target)) return true; await new Promise(r=>setTimeout(r,100));} return false; };
  checks.loaded = await wait(`!!document.querySelector('#pricing-draft') && !!document.querySelector('[data-phx-session].phx-connected')`);
  await cdp('Input.dispatchKeyEvent', {type:'keyDown',key:'Tab',code:'Tab',windowsVirtualKeyCode:9});
  await cdp('Input.dispatchKeyEvent', {type:'keyUp',key:'Tab',code:'Tab',windowsVirtualKeyCode:9});
  checks.history = await evaluate(`document.querySelector('article') !== null || document.querySelector('[aria-labelledby="offer-history-title"]').textContent.includes('No offers yet.')`);
  checks.keyboard = await evaluate(`(document.activeElement?.tagName === 'A' || document.activeElement?.tagName === 'BUTTON') && document.activeElement.matches(':focus-visible')`);
  await cdp('Emulation.setDeviceMetricsOverride', {width:320,height:900,deviceScaleFactor:1,mobile:true});
  checks.reflow = await evaluate(`document.documentElement.scrollWidth <= innerWidth`);
  if (checks.loaded) await evaluate(`document.querySelector('#pricing-draft').requestSubmit()`);
  checks.validation = await wait(`document.querySelector('[role=status]')?.textContent.includes('Enter a price above zero in ZAR')`);
  if (checks.loaded) await evaluate(`document.querySelector('[name="offer[product]"]').value='plan'; for (const [k,v] of Object.entries({amount_minor:'200',plan_list_minor:'200',assessment_list_minor:'0',plan_discount_minor:'0',assessment_discount_minor:'0'})) document.querySelector('[name="offer['+k+']"]').value=v; document.querySelector('#pricing-draft').requestSubmit()`);
  checks.draft = await wait(`!!Array.from(document.querySelectorAll('article')).find(e=>e.textContent.includes('Plan ·') && e.textContent.includes('200') && e.querySelector('[phx-value-action=publish]'))`);
  if (checks.draft) await evaluate(`Array.from(document.querySelectorAll('article')).find(e=>e.textContent.includes('Plan ·') && e.textContent.includes('200') && e.querySelector('[phx-value-action=publish]')).querySelector('[phx-value-action="publish"]').click()`);
  checks.confirmation = await wait(`!!document.querySelector('#decision-title') && document.querySelector('#decision-title').textContent.includes('Publish this version?')`);
  const second = await call('Target.createTarget', {url: 'about:blank', browserContextId: context.browserContextId});
  const secondAttached = await call('Target.attachToTarget', {targetId: second.targetId, flatten: true});
  const tab2 = secondAttached.sessionId;
  await call('Page.enable', {}, tab2);
  await call('Runtime.enable', {}, tab2);
  await navigation(() => call('Page.navigate', {url: `${base}/operations/pricing`}, tab2), tab2);
  const secondReady = await wait(`!!document.querySelector('[data-phx-session].phx-connected')`, tab2);
  if (secondReady) await evaluate(`document.querySelector('[name="offer[product]"]').value='plan'; for (const [k,v] of Object.entries({amount_minor:'300',plan_list_minor:'300',assessment_list_minor:'0',plan_discount_minor:'0',assessment_discount_minor:'0'})) document.querySelector('[name="offer['+k+']"]').value=v; document.querySelector('#pricing-draft').requestSubmit()`, tab2);
  const secondDraft = await wait(`!!Array.from(document.querySelectorAll('article')).find(e=>e.textContent.includes('Plan ·') && e.textContent.includes('300') && e.querySelector('[phx-value-action=publish]'))`, tab2);
  if (secondDraft) await evaluate(`Array.from(document.querySelectorAll('article')).find(e=>e.textContent.includes('Plan ·') && e.textContent.includes('300') && e.querySelector('[phx-value-action=publish]')).querySelector('[phx-value-action=publish]').click()`, tab2);
  const secondDecision = await wait(`!!document.querySelector('#decision-title')`, tab2);
  if (checks.confirmation) await evaluate(`document.querySelector('[aria-labelledby="decision-title"] [phx-click="confirm"]').click()`);
  checks.published = await wait(`document.querySelector('[role=status]')?.textContent.includes('This version was published.')`);
  if (secondDecision && checks.published) await evaluate(`document.querySelector('[aria-labelledby="decision-title"] [phx-click="confirm"]').click()`, tab2);
  checks.stale = await wait(`document.querySelector('[role=status]')?.textContent.includes('The offer has changed.')`, tab2);
  await cdp('Network.clearBrowserCookies');
  await navigation(() => cdp('Page.navigate', {url: `${base}/operations/pricing`}));
  checks.session_loss = await wait(`location.pathname !== '/operations/pricing' && !document.querySelector('#offer-history-title')`);
  await navigation(() => call('Page.navigate', {url:'about:blank'}, tab2), tab2);
  await navigation(() => cdp('Page.navigate', {url: 'about:blank'}));
  await call('Target.disposeBrowserContext', { browserContextId: context.browserContextId });
} catch (error) {
  failure = boundedFailureCode(error);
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
process.stdout.write(JSON.stringify({checks, operations, cleanup, failure}));
process.exit(0);
