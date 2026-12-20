// Small IndexedDB wrapper. Everything stays on this device.
// Stores: trips (one record per drive), samples (1 Hz sensor snapshots, indexed by trip),
// scans (every trouble-code scan and clear).
const NAME = 'pulse-obd', VERSION = 1;
let dbp = null;

function open() {
  if (!dbp) {
    dbp = new Promise((res, rej) => {
      if (!('indexedDB' in self)) return rej(new Error('Storage is not available in this browser'));
      const r = indexedDB.open(NAME, VERSION);
      r.onupgradeneeded = () => {
        const d = r.result;
        if (!d.objectStoreNames.contains('trips')) d.createObjectStore('trips', { keyPath: 'id' });
        if (!d.objectStoreNames.contains('samples')) d.createObjectStore('samples', { autoIncrement: true }).createIndex('trip', 'tripId');
        if (!d.objectStoreNames.contains('scans')) d.createObjectStore('scans', { keyPath: 't' });
      };
      r.onsuccess = () => res(r.result);
      r.onerror = () => rej(r.error);
    });
    dbp.catch(() => { dbp = null; });
  }
  return dbp;
}
const rq = r => new Promise((res, rej) => { r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); });
const done = t => new Promise((res, rej) => { t.oncomplete = () => res(); t.onerror = () => rej(t.error); t.onabort = () => rej(t.error); });

export async function put(store, obj) {
  const t = (await open()).transaction(store, 'readwrite');
  t.objectStore(store).put(obj);
  return done(t);
}
export async function putMany(store, list) {
  if (!list.length) return;
  const t = (await open()).transaction(store, 'readwrite');
  const s = t.objectStore(store);
  for (const o of list) s.put(o);
  return done(t);
}
export async function get(store, key) {
  return rq((await open()).transaction(store).objectStore(store).get(key));
}
export async function getAll(store) {
  return rq((await open()).transaction(store).objectStore(store).getAll());
}
export async function count(store) {
  return rq((await open()).transaction(store).objectStore(store).count());
}
export async function samplesFor(tripId) {
  const list = await rq((await open()).transaction('samples').objectStore('samples').index('trip').getAll(tripId));
  return list.sort((a, b) => a.t - b.t);
}
export async function deleteTrip(id) {
  const t = (await open()).transaction(['trips', 'samples'], 'readwrite');
  t.objectStore('trips').delete(id);
  const s = t.objectStore('samples');
  s.index('trip').openKeyCursor(IDBKeyRange.only(id)).onsuccess = e => {
    const c = e.target.result;
    if (c) { s.delete(c.primaryKey); c.continue(); }
  };
  return done(t);
}
export async function clearAll() {
  const t = (await open()).transaction(['trips', 'samples', 'scans'], 'readwrite');
  for (const n of ['trips', 'samples', 'scans']) t.objectStore(n).clear();
  return done(t);
}
export async function available() {
  try { await open(); return true; } catch { return false; }
}
