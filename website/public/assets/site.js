const menu = document.querySelector('#menu')
const nav = document.querySelector('#nav')
function setNav(open) {
  menu.setAttribute('aria-expanded', open)
  nav.classList.toggle('visible', open)
}
menu.addEventListener('click', () => setNav(!nav.classList.contains('visible')))
document.addEventListener('click', event => {
  if (!menu.contains(event.target)) setNav(false)
})
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && nav.classList.contains('visible')) {
    setNav(false)
    menu.focus()
  }
})

const toggle = document.querySelector('#toggle')
toggle?.addEventListener('click', () => {
  const panel = document.querySelector('#panel')
  panel.inert = !panel.inert
  toggle.setAttribute('aria-expanded', !panel.inert)
})

function selectButtons(selector, onSelect) {
  const buttons = document.querySelectorAll(selector)
  for (const button of buttons) {
    button.addEventListener('click', () => {
      for (const peer of buttons) peer.setAttribute('aria-pressed', peer === button)
      onSelect(button)
    })
  }
}
selectButtons('.period button', button => {
  document.querySelector('.total span').textContent = button.dataset.range
  document.querySelector('.total b').textContent = button.dataset.cost
})
selectButtons('.choices button', button => {
  for (const figure of document.querySelectorAll('#tour figure')) {
    figure.hidden = figure.id !== button.getAttribute('aria-controls')
  }
})

// Only narrow screens hide columns. Without JS the full table scrolls horizontally.
const comparison = document.querySelector('#compare')
if (comparison) {
  const picker = comparison.querySelector('select')
  const rows = comparison.querySelector('table').rows
  function chooseProduct() {
    for (const row of rows) {
      for (let index = 2; index < row.cells.length; index++) {
        row.cells[index].classList.toggle('alternate', index !== picker.selectedIndex + 2)
      }
    }
  }
  picker.addEventListener('change', chooseProduct)
  chooseProduct()
  comparison.classList.add('interactive')
}

const contact = document.querySelector('#contact-form')
if (contact) {
  const button = contact.querySelector('button')
  const status = contact.querySelector('[role="status"]')
  const message = contact.elements.message
  contact.addEventListener('input', () => {
    message.setCustomValidity('')
    status.textContent = ''
    status.className = ''
  })
  contact.addEventListener('submit', async event => {
    event.preventDefault()
    if (button.disabled) return
    if (!message.value.trim()) {
      message.setCustomValidity('Please enter a message.')
      message.reportValidity()
      return
    }
    const data = Object.fromEntries(new FormData(contact))
    button.disabled = true
    message.readOnly = contact.elements.email.readOnly = true
    status.className = ''
    status.textContent = 'Sending…'
    try {
      const response = await fetch(contact.action, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(data), signal: AbortSignal.timeout(15000),
        credentials: 'omit', referrerPolicy: 'same-origin', mode: 'same-origin'
      })
      if (response.ok && (await response.json()).sent === true) {
        contact.reset()
        document.dispatchEvent(new Event('costlens:contact-sent'))
        status.className = 'success'
        status.textContent = 'Message sent. Thanks for getting in touch!'
      } else {
        status.className = 'error'
        status.textContent = response.status === 429 ? 'Please try again later or email us directly.'
          : response.status === 400 ? 'Check your email address and message, then try again.'
          : 'We couldn’t send your message. Please email us directly.'
      }
    } catch {
      status.className = 'error'
      status.textContent = 'We couldn’t confirm delivery. Your message is still here. You can email us directly.'
    } finally {
      message.readOnly = contact.elements.email.readOnly = false
      button.disabled = false
    }
  })
  contact.hidden = false
}

const dialog = document.querySelector('dialog')
const viewport = dialog.querySelector('.viewport')
const zoom = dialog.querySelector('.large-shot')
const large = dialog.querySelector('img')
const scale = dialog.querySelector('.scale')
function setScale(mode) {
  const fit = mode === 'fit'
  zoom.dataset.scale = mode
  zoom.setAttribute('aria-pressed', !fit)
  scale.textContent = fit ? 'Zoom in' : 'Fit to screen'
  zoom.setAttribute('aria-label', scale.textContent)
}
for (const img of document.querySelectorAll('article figure img')) {
  const link = document.createElement('a')
  link.className = 'shot'
  link.href = img.src
  link.setAttribute('aria-label', 'Enlarge screenshot. ' + img.alt)
  img.replaceWith(link)
  link.append(img)
}
for (const link of document.querySelectorAll('.shot')) {
  link.addEventListener('click', event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey) return
    event.preventDefault()
    const img = link.querySelector('img')
    large.src = img.src
    large.alt = img.alt
    // A visitor can tap a newly selected screen before its image has loaded.
    const dashboard = img.getAttribute('width') === '1960'
    const reading = innerWidth < 760 && dashboard
    dialog.querySelector('p').textContent = reading ? 'Swipe to explore the screenshot.' : img.alt
    setScale(reading ? 'read' : 'fit')
    dialog.showModal()
    viewport.scrollTo(0, 0)
    // On phones, start beside the dashboard sidebar once the layout is ready.
    if (reading) {
      const showChart = () => {
        if (zoom.dataset.scale === 'read') viewport.scrollLeft = 253
      }
      if (large.complete) showChart()
      else large.addEventListener('load', showChart, { once: true })
    }
  })
}
dialog.addEventListener('click', event => {
  if (event.target === dialog || event.target === viewport) dialog.close()
})
scale.addEventListener('click', () => zoom.click())
zoom.addEventListener('click', event => {
  const { x, y, width, height } = large.getBoundingClientRect()
  const fx = event.detail ? (event.clientX - x) / width : 0.5
  const fy = event.detail ? (event.clientY - y) / height : 0.5
  const expand = zoom.getAttribute('aria-pressed') !== 'true'
  setScale(expand ? 'full' : 'fit')
  if (expand) viewport.scrollTo(large.width * fx - viewport.clientWidth / 2, large.height * fy - viewport.clientHeight / 2)
})
