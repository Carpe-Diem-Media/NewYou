// Local-only TEST physical proof. Fixed private protocol; no raw browser diagnostics.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {existsSync, lstatSync, readFileSync, readdirSync} from 'node:fs';
import {dirname} from 'node:path';
import {setTimeout as delay} from 'node:timers/promises';
import {boundedProtocol, createBrowserContext, settleBrowserExit, settleContextLoss} from '../proof/browser_protocol.mjs';

const reader = createInterface({input: process.stdin});
const iterator = reader[Symbol.asyncIterator]();
const deadline = performance.now() + 85_000;
let browser, profile, closed, protocol, exit;
let cancelled = false;
// Fixed stage numbers only; no exception text or input may escape.
let stage = 11, asynchronousFailure = false;
const pending = new Map();
const contexts = [];
const observed = new Map();
const timeout = () => Math.max(0, deadline - performance.now());
const bounded = async (promise, ms = 12_000) => {
  let timer;
  try {
    return await Promise.race([promise, new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error('deadline')), Math.min(ms, timeout()));
    })]);
  } finally { clearTimeout(timer); }
};
const receive = async () => {
  const {value, done} = await bounded(iterator.next());
  assert(!done && typeof value === 'string' && value.length <= 4096);
  return value;
};
const phase = async frame => {
  assert(frame.length <= 160 && timeout() > 0);
  if(browser && protocol) assert(await inspectProcesses());
  const previous = stage; stage = 27;
  process.stdout.write(frame + '\n');
  assert.equal(await receive(), 'ACK');
  stage = previous;
};
function cgroup(pid) {
  return readFileSync(`/proc/${pid}/cgroup`, 'utf8').trim();
}
const scope = (()=>{try{return cgroup('self');}catch{return '';}})();
if(!/^0::\/.*\/newyou-dual-dot-[0-9a-f]{32}\.scope$/.test(scope)) process.exit(10);
const scopePath = '/sys/fs/cgroup' + scope.slice(3);
function processes(path = scopePath) {
  const result = readFileSync(path + '/cgroup.procs', 'utf8').trim().split(/\s+/).filter(Boolean);
  for (const entry of readdirSync(path, {withFileTypes:true})) {
    if (entry.isDirectory()) result.push(...processes(path + '/' + entry.name));
  }
  return [...new Set(result)];
}
function identity(pid) {
  const stat = readFileSync(`/proc/${pid}/stat`, 'utf8');
  return stat.slice(stat.lastIndexOf(')') + 2).split(' ')[19];
}
async function inspectProcesses() {
  // Native CDP process inventory identifies this browser and all reported
  // renderers. Also inspect the actual inherited owned scope
  // because Chrome's own detached crashpad may be absent from CDP.
  const previous = stage; stage = 17;
  const {processInfo} = await protocol('SystemInfo.getProcessInfo');
  assert(processInfo.some(p => p.type === 'browser' && p.id === browser.pid));
  const renderers = processInfo.filter(p => p.type === 'renderer');
  assert(renderers.length > 0);
  for (const p of processInfo) {
    assert.equal(cgroup(p.id), scope);
    observed.set(String(p.id), identity(p.id));
  }
  stage = 18;
  for (const p of renderers) {
    const status = readFileSync(`/proc/${p.id}/status`, 'utf8');
    assert(/^Seccomp:\s+2$/m.test(status) && /^NoNewPrivs:\s+1$/m.test(status));
  }
  stage = 17;
  for (const pid of processes()) {
    try {
      const cmd = readFileSync(`/proc/${pid}/cmdline`, 'utf8');
      if (!cmd.includes('chrome') && !cmd.includes('chromium')) continue;
      assert.equal(cgroup(pid), scope);
      observed.set(pid, identity(pid));
    } catch (error) {
      if (error.code !== 'ENOENT' && error.code !== 'ESRCH') throw error;
    }
  }
  stage = previous;
  return true;
}
async function stop() {
  if (!browser) return;
  try { if (protocol) await bounded(protocol('Browser.close'), 1500); } catch {}
  if (browser.exitCode === null && browser.signalCode === null) browser.kill('SIGTERM');
  try { await bounded(closed, 1500); } catch {
    if (browser.exitCode === null && browser.signalCode === null) browser.kill('SIGKILL');
    await bounded(closed, 1500);
  }
  // Do not claim an old process identity is absent based only on Node exit.
  const cleanupDeadline = performance.now() + 1500;
  for (const [pid, start] of observed) {
    while (true) {
      try { if (identity(pid) !== start) break; }
      catch (error) { if (error.code === 'ENOENT' || error.code === 'ESRCH') break; throw error; }
      assert(performance.now() < cleanupDeadline);
      await delay(25);
    }
  }
  // Only the fixture owner removes the known profile after actual scope cleanup.
}
const cancel = () => {
  cancelled = true;
  reader.close();
  if (browser?.exitCode === null && browser?.signalCode === null) browser.kill('SIGTERM');
};
process.on('SIGTERM', cancel);
process.on('SIGHUP', cancel);
process.on('uncaughtException', () => { asynchronousFailure=true; cancel(); });
process.on('unhandledRejection', () => { asynchronousFailure=true; cancel(); });

try {
  const childEnv = new Set(['PATH','HOME','TMPDIR','USER','LOGNAME','LANG','LC_ALL','XDG_RUNTIME_DIR','PWD','SHLVL','_']);
  assert(Object.keys(process.env).every(key => childEnv.has(key)));
  stage = 12;
  const input = JSON.parse(await receive());
  const loss = input.mode === 'loss';
  if (!loss) {
    assert(/^http:\/\/localhost:\d+$/.test(input.origin));
    assert(['en','af'].includes(input.locale));
    assert(input.payer.email.endsWith('@example.test') && input.foreign.email.endsWith('@example.test'));
  }
  stage = 14;
  const executable = ['/usr/bin/google-chrome', '/opt/google/chrome/chrome'].find(existsSync);
  assert(executable);
  stage = 13;
  profile = input.profile;
  const metadata = lstatSync(profile);
  assert(metadata.isDirectory() && !metadata.isSymbolicLink() && (metadata.mode & 0o777) === 0o700 && dirname(profile) === process.env.TMPDIR);
  stage = 14;
  browser = spawn(executable, ['--headless=new', '--disable-gpu', '--disable-background-networking',
    '--disable-component-update', '--no-first-run', '--remote-debugging-pipe',
    '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost', `--user-data-dir=${profile}`, 'about:blank'],
    {detached:false, stdio:['ignore','ignore','ignore','pipe','pipe']});
  closed = new Promise(resolve => browser.once('close', () => { settleBrowserExit(pending); resolve(); }));
  browser.on('error', () => settleBrowserExit(pending));
  stage = 15;
  assert.equal(cgroup(browser.pid), scope);
  observed.set(String(browser.pid), identity(browser.pid));
  let seq = 0, buffer = '', retained = false, fixtureIntercepted = false, violation = false;
  const websocket = new Map();
  const socketRequests = new Map();
  const documents = new Map();
  browser.stdio[3].on('error', () => {});
  browser.stdio[4].on('data', chunk => {
    try {
    buffer += chunk.toString();
    if (buffer.length > 4 * 1024 * 1024) { violation = true; return cancel(); }
    let end;
    while ((end = buffer.indexOf('\0')) >= 0) {
      const msg = JSON.parse(buffer.slice(0, end)); buffer = buffer.slice(end + 1);
      if (msg.id) {
        const waiter = pending.get(msg.id);
        if (waiter) {
          pending.delete(msg.id); clearTimeout(waiter.timer);
          if (msg.error) waiter.reject(new Error('protocol')); else waiter.resolve(msg.result);
        }
      } else if (msg.method === 'Runtime.executionContextsCleared') {
        settleContextLoss(pending, msg.sessionId);
      } else if (msg.method === 'Fetch.requestPaused') {
        const url = new URL(msg.params.request.url);
        const requestId = msg.params.requestId;
        let action = 'Fetch.failRequest', params = {requestId, errorReason:'BlockedByClient'};
        if (url.origin === input.origin || (loss && url.href === 'about:blank')) {
          action = 'Fetch.continueRequest'; params = {requestId};
        } else if (!fixtureIntercepted && url.origin === 'https://checkout.paystack.invalid' && msg.params.resourceType === 'Document') {
          fixtureIntercepted = true;
          action = 'Fetch.fulfillRequest';
          params = {requestId, responseCode:200, responseHeaders:[{name:'Content-Type', value:'text/html'}],
            body:Buffer.from('<link rel="icon" href="data:,"><main>Fixture</main>').toString('base64')};
        } else { violation = true; }
        protocol(action, params, msg.sessionId).then(()=>{if(action==='Fetch.fulfillRequest')retained=true;}).catch(() => { asynchronousFailure = true; violation = true; cancel(); });
      } else if (msg.method === 'Network.responseReceived' && msg.params.type === 'Document') {
        documents.set(msg.sessionId, {url:msg.params.response.url, status:msg.params.response.status});
      } else if (msg.method === 'Network.webSocketCreated') {
        const url = new URL(msg.params.url);
        if (url.origin !== input.origin.replace(/^http/, 'ws') || url.pathname !== '/live/websocket') violation = true;
        else socketRequests.set(msg.sessionId+':'+msg.params.requestId, msg.sessionId);
      } else if (msg.method === 'Network.webSocketHandshakeResponseReceived') {
        const session = socketRequests.get(msg.sessionId+':'+msg.params.requestId);
        if (session && msg.params.response.status === 101) websocket.set(session,(websocket.get(session)||0)+1);
      }
    }
    } catch { asynchronousFailure = true; violation = true; cancel(); }
  });
  function request(method, params = {}, sessionId, ms = 8000) {
    return new Promise((resolve,reject) => {
      const id = ++seq;
      const timer = setTimeout(() => { pending.delete(id); reject(new Error('protocol timeout')); }, Math.min(ms, timeout()));
      pending.set(id, {resolve,reject,timer,method,sessionId});
      browser.stdio[3].write(JSON.stringify({id,method,params,...(sessionId ? {sessionId} : {})}) + '\0');
    });
  }
  stage = 16;
  protocol = boundedProtocol(request);
  async function page() {
    const {browserContextId} = await createBrowserContext(protocol);
    contexts.push(browserContextId);
    const {targetId} = await protocol('Target.createTarget', {url:'about:blank', browserContextId});
    const {sessionId} = await protocol('Target.attachToTarget', {targetId, flatten:true});
    const call = (method,params={}) => protocol(method,params,sessionId);
    await call('Page.enable'); await call('Runtime.enable'); await call('Network.enable');
    await call('Fetch.enable', {patterns:[{urlPattern:'*'}]});
    const evaluate = async expression => {
      const result = await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});
      assert(!result.exceptionDetails); return result.result.value;
    };
    const wait = async expression => {
      for (let i=0; i<160 && timeout()>0; i++) {
        try { if (await evaluate(expression)) return; } catch {}
        await delay(50);
      }
      throw new Error('page deadline');
    };
    const navigate = async (path, expected = path.split('?')[0]) => {
      const response = await call('Page.navigate',{url:input.origin + path});
      assert(!response.errorText);
      await wait(`location.origin === ${JSON.stringify(input.origin)} && location.pathname === ${JSON.stringify(expected)} && document.readyState === 'complete'`);
    };
    const documentStatus = path => { const row = documents.get(sessionId); return row?.url === input.origin + path ? row.status : null; };
    const click = async selector => {
      const point = await evaluate(`(() => {
        const node=document.querySelector(${JSON.stringify(selector)});
        if(!node||node.disabled)return null;
        node.scrollIntoView({block:'center',inline:'center'});
        const box=node.getBoundingClientRect();
        return box.width>0&&box.height>0?{x:box.x+box.width/2,y:box.y+box.height/2}:null;
      })()`);
      assert(point);
      await call('Input.dispatchMouseEvent',{type:'mousePressed',...point,button:'left',clickCount:1});
      await call('Input.dispatchMouseEvent',{type:'mouseReleased',...point,button:'left',clickCount:1});
    };
    return {call,evaluate,wait,navigate,click,sessionId,documentStatus};
  }
  if (loss) {
    const owned = await page();
    await owned.wait("document.readyState === 'complete'");
    assert(await inspectProcesses());
    await phase('ready');
    throw new Error('owner-loss not interrupted');
  }
  const L = input.locale, home = '/participant/' + L;
  async function login(p, credentials) {
    await p.navigate('/login?locale=' + L);
    await p.wait("!!document.querySelector('#password-login button[type=submit]')");
    await p.evaluate(`document.querySelector('#email').value=${JSON.stringify(credentials.email)};
      document.querySelector('#password').value=${JSON.stringify(credentials.password)}; true`);
    await p.click('#password-login button[type=submit]');
    await p.wait("location.pathname === '/session/protected'");
  }
  const p = await page();
  stage = 19;
  await login(p,input.payer);
  stage = 20;
  await p.navigate('/checkout/' + L);
  const selected = 'form:has(input[name="product"][value="bundle"])';
  await p.wait(`!!document.querySelector(${JSON.stringify(selected + ' input[name="operation"]')})`);
  const op = await p.evaluate(`document.querySelector(${JSON.stringify(selected + ' input[name="operation"]')}).value`);
  assert(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(op));
  await phase('operation:' + op);
  await p.click(selected + ' button[type=submit]');
  await p.wait("!!document.querySelector('form[action$=\"/accept\"] input[name=\"review\"]')");
  const partyLabels = L === 'af' ? ['Betaler: Jy','Aankoop vir: Jy'] : ['Payer: You','Purchase for: You'];
  assert(await p.evaluate(`(() => {
    const summary=document.querySelector('[data-checkout-review-summary]');
    const buttons=document.querySelectorAll('main form[action$="/accept"] button[type=submit]');
    const amounts=${JSON.stringify([input.amount, ...partyLabels])};
    return !!summary && buttons.length===1 && amounts.every(text=>summary.innerText.includes(text)) &&
      !!summary.querySelector('#checkout-review-heading') &&
      [...summary.querySelectorAll('p')].every(node=>node.compareDocumentPosition(buttons[0]) & Node.DOCUMENT_POSITION_FOLLOWING);
  })()`));
  await p.click('form[action$="/accept"] button[type=submit]');
  await p.wait("!!document.querySelector('form[action$=\"/handoff\"] button[type=submit]')");
  const statusPath = await p.evaluate('location.pathname');
  assert(statusPath.startsWith('/checkout/') && !statusPath.endsWith('/accept'));
  await p.click('form[action$="/handoff"] button[type=submit]');
  for(let i=0;i<160 && !retained && timeout()>0;i++) await delay(50);
  assert(retained);
  await p.wait("location.origin === 'https://checkout.paystack.invalid' && document.readyState === 'complete'");
  await phase('handoff');
  stage = 21;
  await p.navigate(statusPath);
  await p.wait("document.readyState === 'complete' && !document.querySelector('form[action$=\"/handoff\"]')");
  assert.equal(p.documentStatus(statusPath),200);
  for (const message of input.status_messages) assert(await p.evaluate(`document.body.innerText.includes(${JSON.stringify(message)})`));
  const prePurposeSocket = websocket.get(p.sessionId)||0;
  await p.navigate(home);
  await p.wait("!!document.querySelector('[data-phx-session].phx-connected')");
  assert(websocket.get(p.sessionId)>prePurposeSocket);
  assert(websocket.get(p.sessionId) > 0);
  assert(!await p.evaluate("!!document.querySelector('#assessment-start, #assessment-continue, #assessment-question, #assessment-deadline')"));
  assert(await p.evaluate(`document.querySelector('section[role=status]')?.innerText.includes(${JSON.stringify(input.unavailable)})`));
  assert(await inspectProcesses());
  await phase('denied');
  stage = 22;
  const beforeAllowedSocket = websocket.get(p.sessionId)||0;
  await p.navigate(home);
  await p.wait("!!document.querySelector('[data-phx-session].phx-connected #assessment-start, #assessment-start') && !!document.querySelector('[data-phx-session].phx-connected')");
  assert(websocket.get(p.sessionId)>beforeAllowedSocket);
  const beforeStartSocket = websocket.get(p.sessionId)||0;
  await p.click('#assessment-start');
  await p.wait("!!document.querySelector('[data-phx-session].phx-connected') && !!document.querySelector('#assessment-question')");
  assert(websocket.get(p.sessionId)>beforeStartSocket);
  const q1 = L==='af'?'Vraag 1 van 25':'Question 1 of 25';
  const q2 = L==='af'?'Vraag 2 van 25':'Question 2 of 25';
  assert(await p.evaluate(`document.querySelector('#assessment-question-heading').innerText.trim()===${JSON.stringify(q1)}`));
  const initialDeadline = await p.evaluate("document.querySelector('#assessment-deadline').dateTime");
  assert(initialDeadline && await p.evaluate(`document.querySelector('#main-content').lang === ${JSON.stringify(L)}`));
  await phase('started');
  stage = 23;
  // The second label maps to the stable neutral choice o2; the actual input event
  // and native form acknowledgement are exercised in the connected browser.
  await p.click('#assessment-question label:nth-of-type(2) input[type=radio]');
  await p.click('#assessment-question button[type=submit]');
  await p.wait("document.querySelector('#assessment-save-status')?.dataset.saveStatus === 'saved'");
  assert(await p.evaluate(`document.querySelector('#assessment-save-status').innerText.trim() === ${JSON.stringify(input.saved)}`));
  await phase('saved');
  stage = 24;
  const beforeHomeSocket = websocket.get(p.sessionId)||0;
  await p.click('button[phx-click="home"]');
  await p.wait("!!document.querySelector('#assessment-continue') && !!document.querySelector('[data-phx-session].phx-connected')");
  assert(websocket.get(p.sessionId)>beforeHomeSocket);
  const beforeResumeSocket = websocket.get(p.sessionId)||0;
  await p.click('#assessment-continue');
  await p.wait("!!document.querySelector('[data-phx-session].phx-connected') && !!document.querySelector('#assessment-question')");
  assert(websocket.get(p.sessionId)>beforeResumeSocket);
  assert.equal(await p.evaluate("document.querySelector('#assessment-deadline').dateTime"), initialDeadline);
  assert(await p.evaluate(`document.querySelector('#assessment-question-heading').innerText.trim()===${JSON.stringify(q2)}`));
  await p.wait("!!document.querySelector('#assessment-question input[type=radio]')");
  await p.click('button[phx-click="back"]');
  await p.wait(`document.querySelector('#assessment-question-heading').innerText.trim()===${JSON.stringify(q1)} && !!document.querySelectorAll('#assessment-question input[type=radio]')[1]?.checked`);
  assert(await p.evaluate("document.querySelectorAll('#assessment-question input[type=radio]')[1].checked"));
  assert(!await p.evaluate("!!document.querySelector('[phx-click=\"submit\"],[phx-submit=\"submit\"]')"));
  await phase('resumed');
  stage = 25;
  const foreign = await page();
  await login(foreign,input.foreign);
  await foreign.navigate(statusPath);
  assert.equal(foreign.documentStatus(statusPath), 404);
  assert(!await foreign.evaluate("!!document.querySelector('form[action$=\"/handoff\"]')"));
  await foreign.navigate(home + '/assessment');
  await foreign.wait("!!document.querySelector('[data-phx-session].phx-connected')");
  assert.equal(foreign.documentStatus(home + '/assessment'),200);
  assert(websocket.get(foreign.sessionId)>0);
  assert(await foreign.evaluate(`document.querySelector('section[role=status]')?.innerText.includes(${JSON.stringify(input.unavailable)})`));
  assert(!await foreign.evaluate("!!document.querySelector('#assessment-start,#assessment-continue,#assessment-question,#assessment-deadline,[data-save-status]')"));
  await phase('foreign');
  assert(!violation && !cancelled && await inspectProcesses());
  for (const id of contexts) await protocol('Target.disposeBrowserContext',{browserContextId:id});
  stage = 26;
  await stop();
  browser = undefined;
  await phase('done');
} catch {
  exit = asynchronousFailure ? 28 : stage;
} finally {
  if (asynchronousFailure && !exit) exit = 28;
  try { await stop(); } catch { exit = (exit || 26) + 64; }
  reader.close();
  process.stdin.pause();
  if (exit) process.exitCode = exit;
}
