import assert from 'node:assert/strict'
import test from 'node:test'
import contact from './api/contact.mjs'
import { inbox, site, messageLimit } from './contact.mjs'

const sample = { email: "o'brien+feedback@example.org", message: 'Example feedback', website: '' }
const request = async (status, values = {}, headers = {}, method = 'POST', search = '') => {
  const body = typeof values === 'string' ? values : JSON.stringify({ ...sample, ...values })
  const response = await contact.fetch(new Request(site + '/api/contact/' + search, {
    method, headers: { origin: site, 'content-type': 'application/json', ...headers },
    body: method === 'GET' ? undefined : body
  }))
  assert.equal(response.status, status)
  assert.equal(response.headers.get('cache-control'), 'no-store')
  assert.equal(response.headers.get('referrer-policy'), 'no-referrer')
  assert.equal(response.headers.get('x-content-type-options'), 'nosniff')
  assert.deepEqual(await response.json(), { sent: status === 200 })
}

test('reject invalid requests before contacting AgentMail', async t => {
  const send = t.mock.method(globalThis, 'fetch', () => { throw Error('unexpected call') })
  process.env.COST_LENS_CONTACT_KEY = 'test-only'
  await request(405, {}, {}, 'GET')
  await request(403, {}, { origin: 'https://example.org' })
  await request(400, {}, {}, 'POST', '?message=test')
  await request(415, {}, { 'content-type': 'text/plain' })
  await request(413, {}, { 'content-length': '16385' })
  for (const bad of ['null', '[]', '{}', '{', ' '.repeat(16385) + JSON.stringify(sample), { website: 'bot' },
    { message: '  ' }, { message: [] }, { message: 'a'.repeat(messageLimit + 1) }, { message: 'hi\0' }]) {
    await request(400, bad)
  }
  for (const email of [null, [], 'a@b', 'a@test.org\r\nBcc: x@example.org', 'a@b.org,d@e.org',
    'alex..m@test.org', 'a@bad-.org', 'a@localhost', 'a'.repeat(65) + '@example.org']) {
    await request(400, { email })
  }
  delete process.env.COST_LENS_CONTACT_KEY
  await request(503)
  assert.equal(send.mock.callCount(), 0)
})

test('use only the fixed inbox, send plain text and limit requests', async t => {
  process.env.COST_LENS_CONTACT_KEY = 'test-only'
  const send = t.mock.method(globalThis, 'fetch', async () => Response.json({ message_id: 'test' }))
  const message = 'a'.repeat(messageLimit)
  const headers = { 'x-vercel-forwarded-for': '192.0.2.1' }
  await request(200, { message, to: 'other@example.org', cc: ['other@example.org'], subject: 'override' }, headers)
  const [url, init] = send.mock.calls[0].arguments
  assert.equal(url, 'https://api.agentmail.to/v0/inboxes/shimo%40agentmail.to/messages/send')
  assert.equal(init.headers.Authorization, 'Bearer test-only')
  assert.equal(init.redirect, 'error')
  const email = JSON.parse(init.body)
  assert.deepEqual(Object.keys(email).sort(), ['reply_to', 'subject', 'text', 'to'])
  assert.deepEqual(email.to, [inbox])
  assert.deepEqual(email.reply_to, [sample.email])
  assert.equal(email.subject, 'Cost Lens website feedback')
  assert(email.text.endsWith(message))
  await request(200, {}, headers)
  await request(200, {}, headers)
  await request(429, {}, headers)
  assert.equal(send.mock.callCount(), 3)
})

test('handle provider failures without echoing mail or exception details', async t => {
  process.env.COST_LENS_CONTACT_KEY = 'test-only'
  const send = t.mock.method(globalThis, 'fetch', async () => new Response('private', { status: 403 }))
  await request(502)
  send.mock.mockImplementation(async () => Response.json({}))
  await request(502)
  send.mock.mockImplementation(async () => { throw Error('private') })
  await request(502)
  assert.equal(send.mock.callCount(), 3)
})
