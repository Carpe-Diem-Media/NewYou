// Test-only coordination for the existing Chromium proof driver. No page data
// or raw protocol errors cross this boundary.
export function boundedProtocol(call, {now = () => performance.now()} = {}) {
  const started = now();
  return (method, params = {}, sessionId, timeout = 20000) => {
    // Share one work budget across startup and commands. Reserve shutdown time
    // inside the owning Elixir process's independent 45-second deadline.
    const deadline = started + (method === 'Browser.close' ? 44000 : 40000);
    const remaining = Math.min(timeout, Math.max(0, deadline - now()));
    if (remaining === 0) return Promise.reject(new Error(`browser.protocol_timeout.${method}`));
    return call(method, params, sessionId, remaining);
  };
}

export async function createBrowserContext(call) {
  // Cold Chromium startup precedes the normal protocol-command budget. The
  // caller still bounds the complete browser process independently.
  await call('Browser.getVersion', {}, undefined, 40000);
  return call('Target.createBrowserContext');
}

export async function completeNavigation(action, loaded) {
  // A load can fail before the action settles. Observe rejection immediately,
  // then propagate it below rather than creating an unhandled rejection.
  loaded.catch(() => {});
  try {
    await action();
  } catch (error) {
    if (error.message !== 'browser.context_lost') throw error;
  }
  // Context loss alone never proves navigation. Destination checks still run
  // after the required load event, and all other action failures propagate.
  await loaded;
}

// The restored URL can be visible before its document finishes loading. Keep
// the caller's existing deadline and do not start a competing navigation.
export async function waitForCompletedHistoryDocument(traverse, pathname) {
  const complete = await traverse(
    'location.pathname === ' + JSON.stringify(pathname) + " && document.readyState === 'complete'"
  );
  if (!complete) throw new Error('browser.navigation_timeout');
  return true;
}

// Chromium may refuse to start when the existing host cannot provide a
// usable sandbox. Return a fixed code only; never emit raw Chromium stderr.
export function createSandboxStartupClassifier() {
  let tail = '';
  let refused = false;
  return {
    observe(chunk) {
      if (refused) return;
      const next = tail + String(chunk);
      refused = /No usable sandbox!|SUID sandbox helper binary was found, but is not configured correctly|Running as root without --no-sandbox is not supported|Failed to move to new namespace.*Operation not permitted/i.test(next);
      tail = refused ? '' : next.slice(-512);
    },
    code() { return refused ? 'browser.sandbox_unavailable' : 'browser.stopped'; }
  };
}

export function settleBrowserExit(pending, code = 'browser.stopped') {
  for (const waiter of pending.values()) {
    clearTimeout(waiter.timer);
    waiter.reject(new Error(code));
  }
  pending.clear();
}

export function protocolError(error) {
  const lostContext = error.code === -32000 && [
    'Execution context was destroyed.',
    'Cannot find context with specified id'
  ].includes(error.message);
  return new Error(lostContext ? 'browser.context_lost' : 'browser.protocol');
}

export function boundedFailureCode(error) {
  const codes = new Set([
    'browser.unavailable', 'browser.protocol', 'browser.protocol_timeout',
    'browser.context_lost', 'browser.evaluation', 'browser.navigation_timeout',
    'browser.stopped', 'browser.sandbox_unavailable'
  ]);
  const methods = [
    'Browser.getVersion',
    'Target.createBrowserContext', 'Target.createTarget', 'Target.attachToTarget',
    'Page.enable', 'Runtime.enable', 'Runtime.evaluate', 'Page.navigate',
    'Target.disposeBrowserContext', 'Browser.close'
  ];
  for (const method of methods) codes.add(`browser.protocol_timeout.${method}`);
  return codes.has(error?.message) ? error.message : 'browser.unclassified';
}

export function settleContextLoss(pending, sessionId) {
  for (const [id, waiter] of pending) {
    if (waiter.method === 'Runtime.evaluate' && waiter.sessionId === sessionId) {
      clearTimeout(waiter.timer);
      pending.delete(id);
      waiter.reject(new Error('browser.context_lost'));
    }
  }
}
