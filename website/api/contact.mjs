import { inbox, messageLimit, site } from '../contact.mjs'

const maxBytes = 16384
const windowMs = 15 * 60 * 1000
// Short-lived, per-function-instance limits. Never log the client address or payload.
const attempts = new Map()
function allowed(ip) {
  const now = Date.now()
  let total = 0
  for (const [address, bucket] of attempts) {
    if (bucket.until <= now) attempts.delete(address)
    else total += bucket.count
  }
  const bucket = attempts.get(ip) ?? { until: now + windowMs, count: 0 }
  if (total >= 24 || bucket.count >= 3) return false
  bucket.count++
  attempts.set(ip, bucket)
  return true
}

function result(status) {
  return Response.json({ sent: status === 200 }, {
    status,
    headers: {
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
      'X-Content-Type-Options': 'nosniff',
      ...(status === 405 ? { Allow: 'POST' } : {})
    }
  })
}

async function readForm(request) {
  const chunks = []
  let size = 0
  for await (const chunk of request.body) {
    size += chunk.byteLength
    if (size > maxBytes) return null
    chunks.push(chunk)
  }
  return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks)))
}

function validEmail(email) {
  if (typeof email !== 'string' || email.length > 254 || /[\s\p{Cc}]/u.test(email)) return false
  const [name, domain, ...extra] = email.split('@')
  if (!domain || extra.length || name.length > 64 || !/^[a-z0-9_+%'-]+(?:\.[a-z0-9_+%'-]+)*$/i.test(name)) return false
  const labels = domain.split('.')
  return labels.length > 1 && labels.every(part => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(part))
}

export default {
  async fetch(request) {
    if (request.method !== 'POST') return result(405)
    if (request.headers.get('origin') !== site) return result(403)
    if (new URL(request.url).search) return result(400)
    if (request.headers.get('content-type')?.split(';')[0].trim() !== 'application/json') return result(415)
    if (Number(request.headers.get('content-length')) > maxBytes) return result(413)

    let data
    try {
      data = await readForm(request)
    } catch {
      return result(400)
    }
    if (data === null) return result(400)
    const { email, message, website } = data
    if (website !== '' || !validEmail(email) || typeof message !== 'string' ||
        message.length > messageLimit || !message.trim() || /[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/.test(message)) {
      return result(400)
    }
    const key = process.env.COST_LENS_CONTACT_KEY
    if (!key) return result(503)
    if (!allowed(request.headers.get('x-vercel-forwarded-for') || 'unknown')) return result(429)

    try {
      const response = await fetch(`https://api.agentmail.to/v0/inboxes/${encodeURIComponent(inbox)}/messages/send`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
        headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          to: [inbox], reply_to: [email], subject: 'Cost Lens website feedback',
          text: `Visitor message from the public Cost Lens form. The reply address is unverified.\n\nReply to: ${email}\n\n${message.trim()}`
        })
      })
      const sent = response.ok && (await response.json()).message_id
      return result(typeof sent === 'string' && sent.length ? 200 : 502)
    } catch {
      return result(502)
    }
  }
}
