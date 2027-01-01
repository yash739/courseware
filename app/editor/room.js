// A study room: one host, guests connected straight to it. The host passes each message on to everyone else.
import { Peer } from 'peerjs'
const post = m => window.webkit?.messageHandlers?.room?.postMessage(m) ?? window.onroom?.(m)
const PRE = 'courseware-study-', MAX = 8
let peer, host = false, me = '', links = new Map(), up, tries = 0, over = false
const people = () => [...links.values()].map(l => l.name).filter(Boolean)
const say = (c, m) => { try { c.open && c.send(m) } catch {} }
const clean = m => { const o = {}; if (m && typeof m === 'object') { if (m.feed && typeof m.feed === 'object') o.feed = m.feed; if (typeof m.call === 'string') o.call = m.call.slice(0, 300) } return o }
const everyone = () => { for (const [c, l] of links) say(c, { people: [me, ...[...links].filter(([d]) => d !== c).map(([, x]) => x.name).filter(Boolean)] }); post({ people: people() }) }
function end(why) { if (over) return; over = true; peer?.destroy(); post({ status: why }) }
function answer(c) {
  if (links.size >= MAX) { c.on('open', () => { say(c, { end: 'This room is full.' }); setTimeout(() => c.close(), 500) }); return }
  links.set(c, { name: '' })
  c.on('data', m => { if (typeof m?.name === 'string') { links.get(c).name = m.name.slice(0, 40) || 'Guest'; everyone(); return }
    const o = clean(m); if (!Object.keys(o).length) return; post(o); for (const d of links.keys()) if (d !== c) say(d, o) })
  const gone = () => { if (links.delete(c)) everyone() }; c.on('close', gone); c.on('error', gone)
}
function reach(code) {
  up = peer.connect(PRE + code, { reliable: true }); const c = up; let ok = false
  const slow = setTimeout(() => { if (!ok) end("Couldn't connect to the room. Some office and campus networks block direct connections.") }, 15000)
  c.on('open', () => { ok = true; tries = 0; clearTimeout(slow); say(c, { name: me }); post({ status: 'open' }) })
  c.on('data', m => { if (typeof m?.end === 'string') return end(m.end.slice(0, 200)); if (Array.isArray(m?.people)) post({ people: m.people.filter(x => typeof x === 'string').map(x => x.slice(0, 40)) }); const o = clean(m); if (Object.keys(o).length) post(o) })
  c.on('close', () => { clearTimeout(slow); if (over || c !== up) return; if (ok && tries++ < 4) setTimeout(() => !over && reach(code), 1500 * tries); else end('The room has closed.') })
}
window.room = {
  open(code, name, h) {
    host = h; me = name; peer = h ? new Peer(PRE + code) : new Peer()
    peer.on('open', () => h ? post({ status: 'open' }) : reach(code)); if (h) peer.on('connection', answer)
    peer.on('disconnected', () => { if (!over) setTimeout(() => { if (!over && peer.disconnected && !peer.destroyed) peer.reconnect() }, 2000) })
    peer.on('error', e => { if (e.type === 'peer-unavailable') { if (tries && tries < 4) return; end("There's no open room with that code. Check it, and that the person who started it is still there.") } else if (['network', 'server-error', 'socket-error', 'socket-closed'].includes(e.type)) { if (!links.size && !up?.open) end("Couldn't reach the connection service. Check your internet connection.") } else if (e.type !== 'webrtc') end('The room had a problem: ' + e.type) })
  },
  send(m) { const o = clean(m); if (host) for (const c of links.keys()) say(c, o); else if (up) say(up, o) },
  close() { over = true; if (host) for (const c of links.keys()) say(c, { end: 'The room has closed.' }); setTimeout(() => peer?.destroy(), 300) },
}
addEventListener('pagehide', () => window.room.close())
