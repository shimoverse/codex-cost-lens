const paths = {
  download: '<path d="M12 3v12m-5-5 5 5 5-5M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4"/>',
  apple: '<path fill="currentColor" stroke="none" d="M17.1 12.7c0-2.5 2-3.8 2.1-3.9a4.7 4.7 0 0 0-3.7-2c-1.6-.2-3.1.9-3.9.9-.8 0-2.1-.9-3.4-.9-1.8 0-3.6 1.1-4.5 2.8-1.9 3.4-.5 8.5 1.4 11.2.9 1.3 2 2.7 3.4 2.6 1.3 0 1.9-.8 3.6-.8s2.2.8 3.6.8c1.5 0 2.4-1.4 3.3-2.7a12 12 0 0 0 1.5-3.2c-.1 0-3.4-1.2-3.4-4.8M14.8 5a5.2 5.2 0 0 0 1.3-3.8 5.3 5.3 0 0 0-3.6 1.9 5 5 0 0 0-1.3 3.6c1.3.1 2.7-.7 3.6-1.7"/>',
  arrow: '<path d="M4 12h16m-7-7 7 7-7 7"/>',
  external: '<path d="M5 19 19 5M6 5h13v13"/>',
  down: '<path d="M12 4v16m-7-7 7 7 7-7"/>',
  menu: '<path d="M3 8h18M3 16h18"/>',
  close: '<path d="m5 5 14 14M5 19 19 5"/>',
  check: '<path d="m4 12.5 5 5L20 6.5"/>',
  zoom: '<circle cx="10.5" cy="10.5" r="7.5"/><path d="m16 16 5 5M7 10.5h7m-3.5-3.5v7"/>',
  wifi: '<path stroke-width="3" d="M2 8q10-9 20 0M5.5 12q6.5-6 13 0M9 16q3-3 6 0M12 19.5h.01"/>',
  battery: '<rect x="1" y="6" width="19" height="12" rx="3"/><rect x="4" y="9" width="12" height="6" rx="1" fill="currentColor"/><path d="M23 11v2"/>',
  controls: '<rect x="2" y="3" width="20" height="7" rx="3.5"/><rect x="2" y="14" width="20" height="7" rx="3.5"/><circle cx="6" cy="6.5" r="1.4" fill="currentColor"/><circle cx="18" cy="17.5" r="1.4" fill="currentColor"/>',
  orbit: '<path stroke-width="3.6" d="M16 4a9 9 0 1 0 3.6 12.7"/><path fill="currentColor" stroke-width="1.3" d="M12.7 9.3 22 9l-8.6 5.4a2.75 2.75 0 1 1-.7-5.1Z"/>',
  calendar: '<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 3v4m10-4v4M3 10h18M7 14h1m4 0h1m4 0h.1m-10 3h1m4 0h1"/>',
  history: '<path d="M3 5v5h5m-5 0a9 9 0 1 1 1 7m8-10v5l3 2"/>',
  chart: '<path stroke-width="3.5" d="M5 20v-6m7 6V9m7 11V4"/>',
  chats: '<path d="M14 15H8l-5 4v-5a4 4 0 0 1-1-3V7a4 4 0 0 1 4-4h8a4 4 0 0 1 4 4v4a4 4 0 0 1-4 4Zm6-7a4 4 0 0 1 2 4v9l-4-3h-7a4 4 0 0 1-3-2"/>',
  chip: '<rect x="5" y="5" width="14" height="14" rx="3"/><path d="M9 2v3m6-3v3M9 19v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3M9 9h6v6H9z"/>',
  lock: '<rect x="4" y="10" width="16" height="12" rx="3"/><path d="M7 10V7a5 5 0 0 1 10 0v3M12 15v2"/>',
  mac: '<rect x="2" y="3" width="20" height="14" rx="2"/><path d="M9 17v4m6-4v4M6 21h12"/>',
  sync: '<path d="M3 4v6h6M3 10a9 9 0 0 1 17-2m1 12v-6h-6m6 0a9 9 0 0 1-17 2"/>',
  plus: '<path d="M4 12h16M12 4v16"/>',
}
export function icon(name) {
  return `<svg aria-hidden="true" class="i i-${name}" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">${paths[name]}</svg>`
}
