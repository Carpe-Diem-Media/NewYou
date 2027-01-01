// Opt-in TEST only. This driver emits one closed JSON result. It does not print
// browser output, routes, received data or the transient synthetic proof.
import { createHash } from 'node:crypto';
import { createReadStream, lstatSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { createInterface } from 'node:readline';

const chrome = '/opt/google/chrome/chrome';
const need = ok => { if (!ok) throw new Error('bounded witness failure'); };
const abort = new AbortController();
const deadline = setTimeout(() => abort.abort(), 26_000);
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => abort.abort());
process.stdin.on('end', () => abort.abort());
process.stdout.on('error', () => abort.abort());
let browser, profile, profileStat, launchAttempt = false;
let failed = false;
const checks = {};

async function bounded(promise, timeout) {
  let timer;
  const overdue = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error('bounded witness deadline')), timeout);
  });
  try { return await Promise.race([promise, overdue]); }
  finally { clearTimeout(timer); }
}

async function parameterLine() {
  const lines = createInterface({ input: process.stdin });
  try {
    return await bounded(new Promise((resolve, reject) => {
      lines.once('line', resolve);
      lines.once('close', () => reject(new Error('closed stdin')));
    }), 1_500);
  } finally {
    lines.close();
    process.stdin.resume(); // Preserve the owning Port's end-of-input cancellation.
  }
}

function tool() {
  need(process.platform === 'linux' && process.getuid() !== 0);
  need(process.execPath === process.env.WELL452_NODE_BIN && process.versions.node === '26.2.0');
  const root = process.env.BROWSER_TOOLS_ROOT;
  need(typeof root === 'string' && realpathSync(root) === root);
  const pkg = join(root, 'node_modules', 'puppeteer-core');
  need(realpathSync(pkg) === pkg);
  const manifest = JSON.parse(readFileSync(join(pkg, 'package.json'), 'utf8'));
  need(manifest.name === 'puppeteer-core' && manifest.version === '24.43.1');
  const entry = join(pkg, 'lib/cjs/puppeteer/puppeteer-core.js');
  need(realpathSync(entry) === entry);
  return createRequire(join(root, 'package.json'))(entry);
}

async function checkChrome() {
  const expected = process.env.WELL452_CHROME_SHA256;
  need(/^[a-f0-9]{64}$/u.test(expected ?? '') && realpathSync(chrome) === chrome);
  const binary = lstatSync(chrome);
  need(binary.isFile() && binary.uid === 0 && (binary.mode & 0o022) === 0);
  const digest = createHash('sha256');
  for await (const bytes of createReadStream(chrome, { signal: abort.signal })) digest.update(bytes);
  need(digest.digest('hex') === expected);
}

async function cleanup() {
  try {
    if (launchAttempt) {
      // Only Puppeteer may close its own Chrome. An unknown process after launch
      // failure is not credited as cleaned; the outer native run retains custody.
      const owned = browser?.process();
      if (!owned) return false;
      await bounded(browser.close(), 5_500);
      if (owned.exitCode === null && owned.signalCode === null) return false;
    }
    if (!profile) return true;
    const now = lstatSync(profile);
    need(realpathSync(profile) === profile && now.isDirectory() && now.uid === process.getuid() &&
      (now.mode & 0o777) === 0o700 && now.dev === profileStat.dev && now.ino === profileStat.ino);
    rmSync(profile, { recursive: true, force: false, maxRetries: 0 });
    try { lstatSync(profile); return false; }
    catch (error) { return error.code === 'ENOENT'; }
  } catch {
    return false;
  }
}

function statusOK(response) {
  return response?.status() === 200 && response.request().redirectChain().length === 0;
}

async function witness(input, puppeteer) {
  const origin = `http://127.0.0.1:${input.port}`;
  const confirm = new URL('/verification/confirm', origin);
  confirm.searchParams.set('locale', input.locale);
  confirm.searchParams.set('proof', input.proof);
  const login = new URL(`/login?locale=${input.locale}`, origin);
  const wanted = [
    ['GET', confirm.href], ['POST', origin + '/verification/confirm'], ['GET', login.href],
  ];

  // Native admission must provide a short real owner-private path. The stock
  // /proc/<pid>/fd browser-dir alias is a symlink and is deliberately not accepted.
  const directory = process.env.NEWYOU_BROWSER_TMPDIR;
  need(typeof directory === 'string' && directory.length < 64 && realpathSync(directory) === directory);
  const owner = lstatSync(directory);
  need(owner.isDirectory() && owner.uid === process.getuid() && (owner.mode & 0o777) === 0o700);
  profile = mkdtempSync(join(directory, 'w452-'));
  profileStat = lstatSync(profile);
  launchAttempt = true;
  browser = await puppeteer.launch({
    browser: 'chrome', executablePath: chrome, headless: true, pipe: true, userDataDir: profile,
    signal: abort.signal, timeout: 8_000, protocolTimeout: 6_000, dumpio: false,
    env: { PATH: '/usr/bin:/bin', HOME: profile, TMPDIR: directory, LANG: 'C.UTF-8' },
    args: ['--disable-background-networking', '--disable-component-update', '--disable-sync',
      '--disable-breakpad', '--disable-crash-reporter', '--no-proxy-server'],
  });

  const args = browser.process()?.spawnargs ?? [];
  need(args.includes('--remote-debugging-pipe') &&
    !args.some(arg => /^--(no-sandbox|disable-(setuid|namespace|seccomp-filter|gpu)-sandbox|remote-debugging-(address|port))(=|$)/u.test(arg)));
  const context = await browser.createBrowserContext();
  const page = await context.newPage();
  page.setDefaultTimeout(4_000);
  await page.setViewport({ width: 320, height: 820, deviceScaleFactor: 1, isMobile: true });
  await page.setRequestInterception(true);
  let documents = 0, blocked = false;

  page.on('request', request => {
    try {
      const url = new URL(request.url());
      const method = request.method();
      const [nextMethod, nextURL] = wanted[documents] ?? [];
      const mainDocument = request.isNavigationRequest() && request.frame() === page.mainFrame();
      const next = mainDocument && method === nextMethod && url.href === nextURL;
      const assets = !request.isNavigationRequest() && method === 'GET' && url.origin === origin &&
        (['/assets/', '/fonts/', '/images/'].some(path => url.pathname.startsWith(path)) ||
          url.pathname === '/favicon.ico');
      if (next) documents++;
      if (!next && !assets) blocked = true;
      (next || assets ? request.continue() : request.abort('blockedbyclient'))
        .catch(() => { blocked = true; abort.abort(); });
    } catch {
      blocked = true;
      abort.abort();
    }
  });

  const navigation = async key => {
    const [response] = await Promise.all([page.waitForNavigation({ waitUntil: 'load' }),
      page.keyboard.press(key)]);
    need(statusOK(response));
  };

  need(statusOK(await page.goto(confirm.href, { waitUntil: 'load' })));
  checks.confirmation_form = await page.evaluate(locale => {
    const form = document.querySelector('form#email-confirmation[method="post"]');
    return document.documentElement.lang === locale && !!form?.querySelector('[name="_csrf_token"]')?.value &&
      document.querySelectorAll('main a[href]').length === 0;
  }, input.locale);
  need(checks.confirmation_form);

  await page.keyboard.press('Tab');
  need(await page.evaluate(() => document.activeElement.matches(
    'form#email-confirmation button[type="submit"]')));
  await navigation('Enter');
  checks.explicit_verification = await page.evaluate(({ locale, title, body }) =>
    location.pathname === '/verification/confirm' && location.search === '' &&
    document.documentElement.lang === locale && document.querySelector('h1')?.textContent.trim() === title &&
    document.querySelector('p[role="status"]')?.textContent.trim() === body &&
    document.querySelectorAll('main form, main input').length === 0,
  { locale: input.locale, title: input.verified_title, body: input.verified_body });
  need(checks.explicit_verification);

  const path = login.pathname + login.search;
  await page.keyboard.press('Tab');
  checks.native_login_focus = await page.evaluate(({ href, label }) => {
    const links = document.querySelectorAll('main a[href]');
    if (links.length !== 1) return false;
    const [link] = links;
    const rect = link.getBoundingClientRect();
    const style = getComputedStyle(link);
    const loadedAppCss = [...document.querySelectorAll('link[rel="stylesheet"]')].some(link => {
      try {
        const sheet = link.sheet;
        return sheet?.href === new URL('/assets/css/app.css', location.origin).href &&
          sheet.cssRules.length > 0;
      } catch {
        return false;
      }
    });
    const pixel = document.createElement('canvas');
    pixel.width = pixel.height = 1;
    const paint = pixel.getContext('2d');
    if (!paint) return false;
    paint.fillStyle = style.outlineColor;
    paint.fillRect(0, 0, 1, 1);
    const outlineHasAlpha = paint.getImageData(0, 0, 1, 1).data[3] > 0;
    return loadedAppCss && link.getAttribute('href') === href && link.textContent.trim() === label &&
      link === document.activeElement && link.matches(':focus-visible') && style.outlineStyle !== 'none' &&
      outlineHasAlpha && parseFloat(style.outlineWidth) >= 2 && rect.height >= 44 && rect.left >= 0 &&
      rect.right <= 320 && rect.top >= 0 && rect.bottom <= innerHeight &&
      innerWidth === 320 && document.documentElement.scrollWidth <= 320;
  }, { href: path, label: input.login_label });
  need(checks.native_login_focus);

  await navigation('Enter');
  checks.same_locale_login = await page.evaluate(({ href, locale, title }) =>
    location.pathname + location.search === href && document.documentElement.lang === locale &&
    document.querySelector('h1')?.textContent.trim() === title &&
    document.querySelector('form#password-login[action="/login"] input[name="email"]')?.value === '' &&
    document.querySelector('form#password-login[action="/login"] input[name="password"]')?.value === '',
  { href: path, locale: input.locale, title: input.login_title });
  need(checks.same_locale_login && documents === wanted.length && !blocked && !abort.signal.aborted);
  await context.close();
}

try {
  const line = await parameterLine();
  need(line.length <= 12_288);
  const input = JSON.parse(line);
  need(Number.isInteger(input.port) && input.port > 1023 && input.port < 65_536 &&
    ['en', 'af'].includes(input.locale) && typeof input.proof === 'string' &&
    input.proof.length > 0 && input.proof.length <= 8192);
  for (const key of ['login_label', 'verified_title', 'verified_body', 'login_title']) {
    need(typeof input[key] === 'string' && input[key].length > 0 && input[key].length <= 512);
  }
  const puppeteer = tool(); // The qualified host independently pins the entire external toolchain.
  await checkChrome();
  await witness(input, puppeteer);
} catch {
  failed = true;
}

const clean = await cleanup();
clearTimeout(deadline);
process.stdin.pause();
process.stdout.write(JSON.stringify(
  clean && !failed && !abort.signal.aborted ? { cleanup: true, checks } :
    { failure: clean ? 'browser.evaluation' : 'browser.stopped' },
));
