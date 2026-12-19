// Read-only package tree path cache for bundled /opt/dsh and /opt/node assets.
// Based on the immutable-root caching approach: components inside ROOTS are
// never modified at runtime, while writable user paths (/root, /tmp, workspaces)
// always pass straight through to node:fs.
import fs from 'node:fs';
import { syncBuiltinESMExports } from 'node:module';
import { posix } from 'node:path';
import { isMainThread } from 'node:worker_threads';

export const ROOTS = ['/opt/dsh/', '/opt/node/', '/opt/cangjie/'];
export const PASS = Symbol('pass');

export function createReadOnlyTreeCache({ roots = ROOTS, fsImpl = fs } = {}) {
  const lstat = fsImpl.lstatSync.bind(fsImpl);
  const canonical = fsImpl.realpathSync.native.bind(fsImpl.realpathSync);
  const logical = fsImpl.realpathSync.bind(fsImpl);
  const normalizedRoots = roots.map((r) => (r.endsWith('/') ? r : r + '/'));
  const MAX_CACHE_ENTRIES = 16_384;
  const components = new Map();
  const missPaths = new Map();
  const manifests = new Map();
  const setBounded = (map, k, v) => {
    if (map.size >= MAX_CACHE_ENTRIES) map.clear();
    map.set(k, v);
  };
  const inRoots = (p) => normalizedRoots.some((r) => (p + '/').startsWith(r));
  const cacheable = (p) => inRoots(p) || normalizedRoots.some((r) => r.startsWith(p + '/'));
  const eligible = (p) =>
    typeof p === 'string' &&
    p.startsWith('/') &&
    !p.includes('//') &&
    !p.endsWith('/') &&
    !/(?:^|\/)\.{1,2}(?:\/|$)/u.test(p) &&
    inRoots(p);

  function real(p) {
    const cached = components.get(p);
    if (cached !== undefined) {
      return typeof cached === 'string'
        ? cached
        : cached.code !== undefined
          ? cached
          : cached.link;
    }
    const miss = missPaths.get(p);
    if (miss !== undefined) return miss;
    const parts = posix.resolve(p).split('/');
    const last = parts.length - 1;
    let cur = '';
    for (let i = 1; i <= last; i++) {
      const key = cur + '/' + parts[i];
      let hit = components.get(key);
      if (hit === undefined) {
        let st;
        try {
          st = lstat(key);
        } catch (error) {
          if (error?.code !== 'ENOENT' && error?.code !== 'ENOTDIR') return PASS;
          hit = { code: error.code, at: key };
          if (cacheable(cur)) {
            setBounded(components, key, hit);
            if (key !== p) setBounded(missPaths, p, hit);
          }
          return hit;
        }
        if (st.isSymbolicLink()) {
          let target;
          try {
            target = canonical(key);
            if (!inRoots(target) || logical(key) !== target) return PASS;
          } catch {
            return PASS;
          }
          hit = { link: target };
        } else {
          hit = key;
        }
        if (cacheable(key)) setBounded(components, key, hit);
      }
      if (typeof hit === 'object') {
        if (hit.code !== undefined) {
          if (key !== p) setBounded(missPaths, p, hit);
          return hit;
        }
        cur = hit.link;
        continue;
      }
      cur = hit;
    }
    return cur || '/';
  }

  return {
    real(p) {
      return eligible(p) ? real(p) : PASS;
    },
    manifest(p, read) {
      if (!eligible(p) || !(p.endsWith('/package.json') || p.endsWith('/cordis.patch.yml'))) {
        return PASS;
      }
      let text = manifests.get(p);
      if (text === undefined) {
        if (typeof real(p) !== 'string') return PASS;
        text = read();
        manifests.set(p, text);
      }
      return text;
    },
  };
}

function missing(code, syscall, path) {
  const text = code === 'ENOTDIR' ? 'not a directory' : 'no such file or directory';
  return Object.assign(new Error(`${code}: ${text}, ${syscall} '${path}'`), {
    errno: code === 'ENOTDIR' ? -20 : -2,
    code,
    syscall,
    path,
  });
}

const utf8 = (o) =>
  (typeof o === 'string' && /^utf-?8$/i.test(o)) ||
  (o !== null && typeof o === 'object' && o.signal == null && /^utf-?8$/i.test(o.encoding ?? '') && o.flag === undefined);

const stringResult = (o) =>
  o === undefined ||
  o === null ||
  (typeof o === 'string' && /^utf-?8$/i.test(o)) ||
  (o !== null && typeof o === 'object' && (o.encoding === undefined || o.encoding === null || /^utf-?8$/i.test(o.encoding)));

export function installReadOnlyCache({ roots = ROOTS, fsImpl = fs } = {}) {
  const cache = createReadOnlyTreeCache({ roots, fsImpl });
  const original = {
    realpathSync: fsImpl.realpathSync,
    native: fsImpl.realpathSync.native,
    existsSync: fsImpl.existsSync,
    readFileSync: fsImpl.readFileSync,
  };

  function realpathSync(p, options) {
    if (stringResult(options)) {
      const hit = cache.real(p);
      if (typeof hit === 'string') return hit;
      if (hit !== PASS) throw missing(hit.code, 'lstat', hit.at);
    }
    return Reflect.apply(original.realpathSync, this, arguments);
  }
  realpathSync.native = function native(p, options) {
    if (stringResult(options)) {
      const hit = cache.real(p);
      if (typeof hit === 'string') return hit;
      if (hit !== PASS) throw missing(hit.code, 'realpath', p);
    }
    return Reflect.apply(original.native, this, arguments);
  };
  function existsSync(p) {
    const hit = cache.real(p);
    if (hit !== PASS) return typeof hit === 'string';
    return Reflect.apply(original.existsSync, this, arguments);
  }
  function readFileSync(p, options) {
    if (utf8(options)) {
      const args = arguments;
      const text = cache.manifest(p, () => Reflect.apply(original.readFileSync, this, args));
      if (text !== PASS) return text;
    }
    return Reflect.apply(original.readFileSync, this, arguments);
  }

  fsImpl.realpathSync = realpathSync;
  fsImpl.existsSync = existsSync;
  fsImpl.readFileSync = readFileSync;
  if (fsImpl === fs) syncBuiltinESMExports();
}

if (isMainThread && process.env.CANGJIE_BOOT_CACHE !== '0') {
  try {
    installReadOnlyCache();
  } catch {
    // Non-fatal: fall back cleanly to raw node:fs.
  }
}
