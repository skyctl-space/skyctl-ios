// Phase 0 measurement. Same loops as web/src/sky/jitProbe.ts in skyctl (MIT). Body of an async function; returns a JSON string.
const WASM = new Uint8Array([0,0x61,0x73,0x6d,1,0,0,0,1,6,1,0x60,1,0x7f,1,0x7f,3,2,1,0,7,7,1,3,0x72,0x75,0x6e,0,0,0x0a,0x1e,1,0x1c,1,1,0x7f,3,0x40,0x20,1,0x41,0x1f,0x6c,0x20,0,0x6a,0x21,1,0x20,0,0x41,1,0x6b,0x22,0,0x0d,0,0x0b,0x20,1,0x0b]);
let sink = 0;
const js = () => { const a = performance.now(); let c = 0; for (let i = 4000000; i > 0; i--) c = (Math.imul(c, 31) + i) | 0; sink ^= c; return performance.now() - a; };
const ref = () => { const b = new Float64Array(1 << 20).fill(1.5); const a = performance.now(); let n = 0; for (let i = 0; i < 40; i++) n += b.indexOf(-1); sink ^= n; return performance.now() - a; };
const wasm = async () => { try { const { instance } = await WebAssembly.instantiate(WASM); const run = instance.exports.run; run(1000); const a = performance.now(); sink ^= run(8000000); return performance.now() - a; } catch (e) { return String(e); } };
const best = (a, b) => typeof a === 'number' && typeof b === 'number' ? Math.min(a, b) : a;
const r = Math.min(ref(), ref()), j = Math.min(js(), js()), w = best(await wasm(), await wasm());
const worst = Math.max(j, typeof w === 'number' ? w : 0);
const ws = await new Promise((done) => {
  try {
    const s = new WebSocket((location.protocol === 'https:' ? 'wss://' : 'ws://') + location.host + '/api/ws');
    const t = setTimeout(() => { done('timeout'); s.close(); }, 5000);
    s.onmessage = (e) => { clearTimeout(t); done('message, ' + String(e.data).length + ' chars'); s.close(); };
    s.onerror = () => { clearTimeout(t); done('error'); };
  } catch (e) { done(String(e)); }
});
const hello = await fetch('/api/hello').then((x) => x.json()).then((h) => ({ box_id: h.box_id, version: h.version, auth: h.auth })).catch((e) => String(e));
return JSON.stringify({ origin: location.origin, secure: isSecureContext, js_ms: +j.toFixed(1), wasm_ms: typeof w === 'number' ? +w.toFixed(1) : w, ref_ms: +r.toFixed(1), ratio: +(worst / r).toFixed(2), slow: worst / r >= 5, ws, hello, geolocation: 'geolocation' in navigator, wakeLock: 'wakeLock' in navigator, streams: [...document.images].filter((i) => i.src.includes('/stream.mjpg')).map((i) => i.naturalWidth + 'x' + i.naturalHeight), rootChildren: document.getElementById('root')?.childElementCount ?? null, ua: navigator.userAgent });
