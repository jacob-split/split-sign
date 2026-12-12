import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { createContext, runInContext } from 'node:vm'

const client = readFileSync(process.env.SIGNATURE_CLIENT || new URL('../public/split-observability.js', import.meta.url), 'utf8')
const endpoint = 'https://www.split-llc.com/api/internal/incidents/client'
const marker = 'private-test-field'

function browser (origin) {
  const reports = []
  const logged = []
  const events = {}
  let mutate
  const failure = new Error(marker)
  class Element {
    textContent = 'Invalid field: ' + marker
    className = 'error'
    getAttribute () { return 'alert' }
    querySelectorAll () { return [] }
  }
  const page = createContext({
    URL, Element, Error,
    document: { readyState: 'complete', documentElement: {} },
    location: new URL(origin + '/s/' + marker + '?state=' + marker),
    console: { warn (...args) { logged.push(args) }, error (...args) { logged.push(args) } },
    MutationObserver: class {
      constructor (fn) { mutate = fn }
      observe () {}
    },
    addEventListener (name, fn) {
      assert.equal(events[name], undefined, 'install handlers once')
      events[name] = fn
    },
    async fetch (url, options) {
      if (url === endpoint) {
        reports.push(options)
        return { status: 202 }
      }
      if (String(url).includes('offline')) throw failure
      return { status: 503 }
    }
  })
  page.window = page
  runInContext(client, page)
  runInContext(client, page)
  return { page, reports, logged, events, failure, alert: () => mutate([{ addedNodes: [new Element()] }]) }
}

for (const origin of ['https://sign.split-llc.com', 'https://www.split-llc.com']) {
  test('no signing link, page text, stack, filename or referrer leaves ' + origin, async () => {
    const { page, reports, logged, events, failure, alert } = browser(origin)
    events.error({ error: failure, filename: '/disk/' + marker, lineno: 42, colno: 23 })
    events.unhandledrejection({ reason: failure })
    page.console.warn('error', { message: marker })
    page.console.error('error', marker)
    page.console.error('error', marker)
    alert()
    assert.equal((await page.fetch('/submitters/' + marker + '?code=' + marker)).status, 503)
    await assert.rejects(page.fetch('/offline/' + marker), error => error === failure)
    assert.equal(logged.length, 3)
    assert.equal(reports.length, 7)
    assert.doesNotMatch(JSON.stringify(reports), /private-test-field/)
    for (const options of reports) {
      assert.equal(options.referrerPolicy, 'no-referrer')
      assert.equal(options.credentials, 'omit')
      assert.equal(JSON.parse(options.body).url, '/s/redacted')
    }
    const bodies = reports.map(options => JSON.parse(options.body))
    assert.deepEqual(bodies.map(row => row.operation), [
      'window.error', 'unhandledrejection', 'console.warn', 'console.error', 'ui-notification', 'fetch', 'fetch'
    ])
    assert.equal(bodies[0].line, 42)
    assert.equal(bodies[5].status, 503)
    assert.equal(bodies[6].kind, 'network_error')
  })
}

test('normal warnings, observer noise and the receiver itself cannot create incidents', async () => {
  const { page, events, reports } = browser('https://sign.split-llc.com')
  events.error({ message: 'ResizeObserver loop completed with undelivered notifications.' })
  page.console.warn('ordinary warning')
  await page.fetch('/api/internal/incidents/client')
  assert.equal(reports.length, 0)
})

test('every relevant layout uses the same immutable client with integrity and no referrer', () => {
  const layouts = new URL('../app/views/layouts/', import.meta.url)
  for (const layout of ['plain', 'application', 'form', 'landing']) {
    const html = readFileSync(new URL(layout + '.html.erb', layouts), 'utf8')
    assert.match(html, /render 'layouts\/head_tags'/)
    assert.doesNotMatch(html, /split-observability\.js/)
  }
  const head = readFileSync(new URL('_head_tags.html.erb', layouts), 'utf8')
  const hash = createHash('sha256').update(client).digest()
  assert.ok(head.includes('/split-observability.js?v=' + hash.toString('hex').slice(0, 16)))
  assert.ok(head.includes('integrity="sha256-' + hash.toString('base64') + '"'))
  assert.match(head, /referrerpolicy="no-referrer"/)
})
