(() => {
  'use strict';
  if (window.__splitObservabilityInstalled || typeof window.fetch !== 'function') return;
  window.__splitObservabilityInstalled = true;

  const endpoint = 'https://www.split-llc.com/api/internal/incidents/client';
  const originalFetch = window.fetch.bind(window);
  const seen = new Map();
  const errorWords = /error|fail(?:ed|ure)?|exception|invalid|timeout|timed out|not found|forbidden|unauthori[sz]ed|disconnect(?:ed)?|socket|query|unavailable|crash|panic|fatal/i;
  const observerNoise = /ResizeObserver loop (?:completed with undelivered notifications|limit exceeded)/i;

  function position(value) {
    return Number.isInteger(value) && value > 0 && value <= 1000000 ? value : 0;
  }

  // Page content, exception text, request paths and filenames can all contain
  // signing links or merchant data. Only send fixed categories and numbers.
  function send(kind, operation, status = 0, line = 0, column = 0) {
    try {
      const report = {
        kind, operation,
        message: 'Signature client error',
        url: '/s/redacted',
        status: Number.isInteger(status) && status >= 100 && status <= 599 ? status : 0,
        line: position(line), column: position(column),
      };
      const body = JSON.stringify(report);
      const now = Date.now();
      if (seen.has(body) && now - seen.get(body) < 60000) return;
      if (seen.size >= 160) seen.delete(seen.keys().next().value);
      seen.set(body, now);
      void originalFetch(endpoint, {
        method: 'POST',
        mode: 'cors',
        credentials: 'omit',
        referrerPolicy: 'no-referrer',
        headers: { 'content-type': 'application/json' },
        body,
        keepalive: true,
      }).catch(() => undefined);
    } catch {
      // Reporting must never affect signing.
    }
  }

  window.addEventListener('error', (event) => {
    if (observerNoise.test(event.message || '')) return;
    send('browser_error', 'window.error', 0, event.lineno, event.colno);
  });
  window.addEventListener('unhandledrejection', () => send('unhandled_rejection', 'unhandledrejection'));

  window.fetch = async (...args) => {
    const request = args[0];
    const url = typeof request === 'string' ? request : request instanceof URL ? request.href : request?.url;
    if (url?.includes('/api/internal/incidents/client')) return originalFetch(...args);
    try {
      const response = await originalFetch(...args);
      if (response.status >= 500) send('http_5xx', 'fetch', response.status);
      return response;
    } catch (error) {
      send('network_error', 'fetch');
      throw error;
    }
  };

  const originalError = console.error.bind(console);
  const originalWarn = console.warn.bind(console);
  console.error = (...args) => {
    if (!observerNoise.test(typeof args[0] === 'string' ? args[0] : '')) send('ui_error', 'console.error');
    originalError(...args);
  };
  console.warn = (...args) => {
    if (args.some(arg => typeof arg === 'string' && errorWords.test(arg) && !observerNoise.test(arg))) {
      send('ui_error', 'console.warn');
    }
    originalWarn(...args);
  };

  function inspectNode(node) {
    if (!(node instanceof Element)) return;
    const candidates = node.querySelectorAll('[role="alert"],[aria-live="assertive"],[class*="toast" i],[class*="snackbar" i],[class*="notification" i],[class*="error" i]');
    for (let i = -1; i < Math.min(candidates.length, 39); i++) {
      const el = i < 0 ? node : candidates[i];
      const classes = typeof el.className === 'string' ? el.className : '';
      if (el.getAttribute('role') !== 'alert' && !/error|danger|snackbar|toast/i.test(classes)) continue;
      const text = el.textContent?.slice(0, 1800);
      if (text && (errorWords.test(text) || /error|danger/i.test(classes))) {
        send('ui_error', 'ui-notification');
        return;
      }
    }
  }

  function startObserver() {
    if (!document.documentElement || typeof MutationObserver !== 'function') return;
    const observer = new MutationObserver((mutations) => {
      try {
        for (const mutation of mutations) for (const node of mutation.addedNodes) inspectNode(node);
      } catch {}
    });
    observer.observe(document.documentElement, { childList: true, subtree: true });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', startObserver, { once: true });
  else startObserver();
})();
