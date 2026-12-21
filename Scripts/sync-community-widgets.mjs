#!/usr/bin/env bun
/**
 * Sync the community widget catalog.
 *
 *   bun Scripts/sync-community-widgets.mjs             # sync (cached, resumable)
 *   bun Scripts/sync-community-widgets.mjs --check     # validate catalog on disk
 *   bun Scripts/sync-community-widgets.mjs --reconcile # rebuild derived metadata from widgets.json
 *
 * Sources:
 *   1. tracesof.net/uebersicht-widgets/widgets.json  (the published gallery feed)
 *   2. felixhageloh/uebersicht-widgets                (superproject gitlinks)
 *
 * Only the superproject is cloned (shallow, into $TMPDIR). Per-widget files are
 * fetched from raw.githubusercontent.com at the submodule commit for gitlinks and
 * at the default branch (HEAD) for feed-only widgets. Text responses are cached
 * in Scripts/.cache/http; thumbnails are their own cache.
 */
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const run = promisify(execFile);
import { CATEGORY_ORDER, classify } from './lib/categorize.mjs';

const SCRIPT_DIR = path.dirname(new URL(import.meta.url).pathname);
const ROOT = path.resolve(SCRIPT_DIR, '..');
const OUT_DIR = path.join(ROOT, 'catalog');
const THUMB_DIR = path.join(ROOT, 'media', 'thumbs');
const WIDGETS_DIR = path.join(ROOT, 'widgets');
const RAW_BASE = 'https://raw.githubusercontent.com/wakilibaraka/Wijeti/main';
const CACHE_DIR = path.join(SCRIPT_DIR, '.cache');
const HTTP_CACHE = path.join(CACHE_DIR, 'http');
const STAGE = path.join(os.tmpdir(), 'wijeti-widget-sync');
const REPO_DIR = path.join(STAGE, 'uebersicht-widgets');
const SOURCE_REPO = 'https://github.com/felixhageloh/uebersicht-widgets';
const FEED_URL = 'https://tracesof.net/uebersicht-widgets/widgets.json';
const MAX_IMAGE_BYTES = 10 * 1024 * 1024;
const MAX_TEXT_BYTES = 80000;
const META_CONCURRENCY = 8;
const THUMB_CONCURRENCY = 6;

/** Curated front of the gallery (matched on normalized id / path). */
const FEATURED = [
  'AnalogClock', 'Today', 'SimpleDate', 'FancyDateTime', 'battery', 'NetworkInfo',
  'WorldClock', 'SmoothAnalogClock.widget', 'Spotify-Current-Track', 'Playbox',
  'Sidebar', 'Black-Bar-Widget', 'binari-clock', 'apod-view', 'simple-stocks',
  'inspirational-quote', 'Hangu-Word-Clock', 'batteryDetails.widget',
  'DiskUsage-Bar', 'Strava.widget',
];

const DESTRUCTIVE = /\b(rm|rmdir|mv|dd|sudo|chmod|chown|killall|pkill|kill|launchctl|defaults\s+write|osascript|shutdown|reboot|halt|mkfs|csrutil|spctl|tccutil|chflags)\b/;
const NETWORK = /\b(curl|wget|ping|nc|netcat|ssh|scp|rsync|ftp|https?:\/\/|api\.|git\s+(clone|pull|fetch))\b/;
const READ_ONLY_COMMANDS = new Set([
  'date', 'cal', 'echo', 'printf', 'uptime', 'whoami', 'hostname', 'uname', 'sw_vers',
  'df', 'du', 'ps', 'top', 'vm_stat', 'sysctl', 'ioreg', 'pmset', 'system_profiler',
  'ifconfig', 'netstat', 'route', 'scutil', 'networksetup',
  'ls', 'cat', 'head', 'tail', 'wc', 'grep', 'awk', 'sed', 'tr', 'cut', 'sort', 'uniq',
  'find', 'stat', 'mdls', 'mdfind', 'plutil', 'jq', 'lsappinfo', 'lsof', 'diskutil', 'nvram',
  'battery', 'acpi', 'say', 'which', 'type', 'env', 'id',
]);

/* ── helpers ────────────────────────────────────────────────────────── */

const sha1 = s => createHash('sha1').update(s).digest('hex');
const exists = async p => { try { await fs.access(p); return true; } catch { return false; } };
const normUrl = u => (u || '').trim().replace(/\.git$/, '').replace(/\/+$/, '').toLowerCase();
const normRepoKey = key => (key || '').toLowerCase();

function slugId(raw) {
  return String(raw)
    .replace(/[^A-Za-z0-9._-]+/g, '-')
    .replace(/^[-.]+|[-.]+$/g, '')
    .slice(0, 90) || 'widget';
}

function titleCase(dir) {
  return dir
    .replace(/\.widget$/i, '')
    .replace(/[-_]+/g, ' ')
    .replace(/([a-z])([A-Z])/g, '$1 $2')
    .replace(/\s+/g, ' ')
    .trim()
    .replace(/\b\w/g, c => c.toUpperCase());
}

function githubUserRepo(url) {
  if (!url) return null;
  const cleaned = url.trim().replace(/\.git$/, '').replace(/\/$/, '');
  const ssh = cleaned.match(/^git@github\.com:([^/]+)\/(.+)$/i);
  if (ssh) return { user: ssh[1], repo: ssh[2] };
  const https = cleaned.match(/^https?:\/\/[^/]*github\.com\/([^/]+)\/([^/]+)/i);
  if (https) return { user: https[1], repo: https[2] };
  return null;
}

/** Derive owner/repo/branch/path from a raw.githubusercontent URL. */
function githubRawParts(url) {
  if (!url) return null;
  const m = url.match(/^https?:\/\/raw\.githubusercontent\.com\/([^/]+)\/([^/]+)\/([^/]+)\/(.+)$/i);
  if (!m) return null;
  return { user: m[1], repo: m[2], ref: m[3], filePath: m[4] };
}

/* ── HTTP cache (text + HEAD only) ──────────────────────────────────── */

const inflight = new Map();

async function cachedFetch(url, { method = 'GET', maxBytes = MAX_TEXT_BYTES } = {}) {
  const key = sha1(`${method} ${url} ${maxBytes}`);
  if (inflight.has(key)) return inflight.get(key);
  const task = (async () => {
    const metaPath = path.join(HTTP_CACHE, `${key}.json`);
    const bodyPath = path.join(HTTP_CACHE, `${key}.bin`);
    if (await exists(metaPath)) {
      try {
        const meta = JSON.parse(await fs.readFile(metaPath, 'utf8'));
        const body = meta.status === 200 && (await exists(bodyPath)) ? await fs.readFile(bodyPath) : null;
        return { status: meta.status, body, size: meta.size ?? body?.length ?? 0, cached: true };
      } catch { /* corrupt entry: refetch */ }
    }
    let lastError = null;
    for (let attempt = 1; attempt <= 3; attempt++) {
      try {
        const res = await fetch(url, { method, headers: { 'user-agent': 'wijeti-catalog-sync' } });
        const size = Number(res.headers.get('content-length') || 0);
        let body = null;
        if (method !== 'HEAD' && res.ok) {
          const buf = Buffer.from(await res.arrayBuffer());
          body = buf.length > maxBytes ? buf.subarray(0, maxBytes) : buf;
        }
        await fs.mkdir(HTTP_CACHE, { recursive: true });
        await fs.writeFile(metaPath, JSON.stringify({ status: res.status, size: size || body?.length || 0 }));
        if (body) await fs.writeFile(bodyPath, body);
        return { status: res.status, body, size: size || body?.length || 0, cached: false };
      } catch (err) {
        lastError = err;
        await new Promise(r => setTimeout(r, 500 * attempt));
      }
    }
    throw lastError ?? new Error(`fetch failed: ${url}`);
  })();
  inflight.set(key, task);
  try { return await task; } finally { inflight.delete(key); }
}

async function fetchImage(url) {
  let lastError = null;
  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      const res = await fetch(url, { headers: { 'user-agent': 'wijeti-catalog-sync' } });
      if (!res.ok) return { status: res.status, body: null, size: 0 };
      const size = Number(res.headers.get('content-length') || 0);
      if (size > MAX_IMAGE_BYTES) return { status: 413, body: null, size, tooLarge: true };
      const buf = Buffer.from(await res.arrayBuffer());
      if (buf.length > MAX_IMAGE_BYTES) return { status: 413, body: null, size: buf.length, tooLarge: true };
      return { status: 200, body: buf, size: buf.length };
    } catch (err) {
      lastError = err;
      await new Promise(r => setTimeout(r, 600 * attempt));
    }
  }
  throw lastError ?? new Error(`image fetch failed: ${url}`);
}

async function pool(items, limit, worker) {
  const results = new Array(items.length);
  let cursor = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (true) {
      const i = cursor++;
      if (i >= items.length) return;
      results[i] = await worker(items[i], i);
    }
  }));
  return results;
}

/* ── source repo ────────────────────────────────────────────────────── */

async function ensureSource() {
  if (!(await exists(path.join(REPO_DIR, '.git')))) {
    await fs.mkdir(STAGE, { recursive: true });
    console.log(`cloning ${SOURCE_REPO} → ${REPO_DIR}`);
    await run('git', ['clone', '--depth', '1', '--single-branch', SOURCE_REPO, REPO_DIR], { maxBuffer: 1 << 26 });
  } else {
    console.log('refreshing source checkout');
    try {
      await run('git', ['-C', REPO_DIR, 'fetch', '--depth', '1', 'origin', 'master'], { maxBuffer: 1 << 26 });
      await run('git', ['-C', REPO_DIR, 'reset', '--hard', 'origin/master'], { maxBuffer: 1 << 26 });
    } catch (err) {
      console.warn('  refresh failed, using existing checkout:', err.message.split('\n')[0]);
    }
  }
  const { stdout } = await run('git', ['-C', REPO_DIR, 'rev-parse', 'HEAD']);
  return stdout.trim();
}

async function readGitmodules() {
  const file = path.join(REPO_DIR, '.gitmodules');
  if (!(await exists(file))) return new Map();
  const text = await fs.readFile(file, 'utf8');
  const map = new Map();
  let current = null;
  for (const rawLine of text.split('\n')) {
    const line = rawLine.trim();
    const header = line.match(/^\[submodule\s+"(.+)"\]$/);
    if (header) { current = { name: header[1] }; continue; }
    if (!current) continue;
    const kv = line.match(/^(\w+)\s*=\s*(.*)$/);
    if (!kv) continue;
    current[kv[1]] = kv[2].trim();
    if (current.path && current.url) {
      map.set(current.path, { name: current.name, url: current.url });
      current = null;
    }
  }
  return map;
}

async function enumerate(commit) {
  const { stdout } = await run('git', ['-C', REPO_DIR, 'ls-tree', 'HEAD'], { maxBuffer: 1 << 26 });
  const modules = await readGitmodules();
  const entries = [];
  for (const line of stdout.split('\n')) {
    if (!line.trim()) continue;
    const m = line.match(/^(\d{6})\s+(\w+)\s+([0-9a-f]+)\t(.+)$/);
    if (!m) continue;
    const [, mode, type, sha, p] = m;
    if (p.startsWith('.')) continue;
    if (mode === '160000') {
      const mod = modules.get(p);
      const gh = githubUserRepo(mod?.url);
      if (!gh) continue;
      entries.push({
        path: p, kind: 'submodule', ref: sha, prefix: '',
        user: gh.user, repo: gh.repo, repoKey: normRepoKey(`${gh.user}/${gh.repo}`),
        repoUrl: `https://github.com/${gh.user}/${gh.repo}`,
      });
    } else if (type === 'tree') {
      entries.push({
        path: p, kind: 'tree', ref: commit, prefix: `${p}/`,
        user: 'felixhageloh', repo: 'uebersicht-widgets',
        repoKey: 'felixhageloh/uebersicht-widgets',
        repoUrl: `${SOURCE_REPO}/tree/master/${p}`,
      });
    }
  }
  return entries;
}

/* ── feed ───────────────────────────────────────────────────────────── */

async function loadFeed() {
  const res = await cachedFetch(FEED_URL, { maxBytes: 16 * 1024 * 1024 });
  if (res.status !== 200 || !res.body) throw new Error(`gallery feed responded ${res.status}`);
  const data = JSON.parse(res.body.toString('utf8'));
  return Array.isArray(data.widgets) ? data.widgets : [];
}

/* ── metadata extraction ────────────────────────────────────────────── */

async function firstHit(entry, names) {
  // raw.githubusercontent.com does not resolve HEAD, so feed-only widgets try
  // the common default branches; pinned submodule commits are exact.
  const refs = entry.kind === 'submodule'
    ? [entry.ref]
    : [...new Set([entry.ref, 'master', 'main'].filter(Boolean))];
  for (const ref of refs) {
    for (const name of names) {
      const pathPart = name.split('/').map(encodeURIComponent).join('/');
      const url = `https://raw.githubusercontent.com/${entry.user}/${entry.repo}/${ref}/${entry.prefix}${pathPart}`;
      const res = await cachedFetch(url);
      if (res.status === 200) return { name, url, res, ref };
    }
  }
  return null;
}

function unescapeQuoted(value) {
  return value
    .replace(/\\n/g, '\n')
    .replace(/\\t/g, '\t')
    .replace(/\\"/g, '"')
    .replace(/\\'/g, "'")
    .replace(/\\\\/g, '\\');
}

/** Read a quoted string / template literal / CoffeeScript triple-quote at `start`. */
function readQuoted(text, start, multiline = false) {
  const quote = text[start];
  if (quote !== '"' && quote !== "'" && quote !== '`') return null;
  const triple = quote.repeat(3);
  if (quote !== '`' && text.slice(start, start + 3) === triple) {
    const end = text.indexOf(triple, start + 3);
    if (end !== -1) return { value: text.slice(start + 3, end), end: end + 3 };
  }
  let i = start + 1;
  let out = '';
  while (i < text.length) {
    const c = text[i];
    if (c === '\\') { out += c + (text[i + 1] ?? ''); i += 2; continue; }
    if (c === quote) return { value: quote === '`' ? out : unescapeQuoted(out), end: i + 1 };
    if (c === '\n' && quote !== '`' && !multiline) return null;
    out += c;
    i += 1;
  }
  return null;
}

/** Read a value expression, honouring nested brackets and quoted strings. */
function readExpression(text, start, multiline = false) {
  let i = start;
  let depth = 0;
  let out = '';
  while (i < text.length) {
    const c = text[i];
    if (c === '"' || c === "'" || c === '`') {
      const q = readQuoted(text, i, multiline);
      if (q) { out += text.slice(i, q.end); i = q.end; continue; }
    }
    if (c === '(' || c === '[' || c === '{') depth += 1;
    if (c === ')' || c === ']' || c === '}') depth = Math.max(0, depth - 1);
    if (c === '\n' && depth === 0) break;
    out += c;
    i += 1;
  }
  return out.trim();
}

function collectSymbols(sources) {
  const symbols = new Map();
  for (const { file, text } of sources) {
    const re = /(?:^|\n)[ \t]*(?:export\s+)?(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*/g;
    let m;
    const multiline = /\.coffee$/i.test(file);
    while ((m = re.exec(text))) {
      if (!symbols.has(m[1])) symbols.set(m[1], readExpression(text, m.index + m[0].length, multiline));
    }
    if (multiline) {
      const re2 = /(?:^|\n)[ \t]*([A-Za-z_$][\w$]*)\s*=\s*/g;
      while ((m = re2.exec(text))) {
        if (!symbols.has(m[1])) symbols.set(m[1], readExpression(text, m.index + m[0].length, true));
      }
    }
  }
  return symbols;
}

function stringLiterals(text) {
  const out = [];
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (c === '"' || c === "'" || c === '`') {
      const q = readQuoted(text, i, true);
      if (!q) { i += 1; continue; }
      if (q.value.trim()) out.push(q.value.trim());
      i = q.end;
      continue;
    }
    i += 1;
  }
  return out;
}

function resolveScalar(rhs, symbols, depth = 0) {
  const v = String(rhs || '').trim().replace(/[,;]$/, '').split(/\s+\/\//)[0].trim();
  if (!v) return null;
  if (/^false$/i.test(v)) return 'false';
  if (/^true$/i.test(v)) return 'true';
  if (/^-?\d+(?:\.\d+)?$/.test(v)) return v;
  if (v[0] === '"' || v[0] === "'" || v[0] === '`') {
    const q = readQuoted(v, 0, true);
    if (q) return q.value;
  }
  if (/^-?[\d\s+*/()._-]+$/.test(v)) {
    try {
      const n = Function(`"use strict";return (${v.replace(/_/g, '')})`)();
      if (Number.isFinite(n)) return String(n);
    } catch { /* not arithmetic */ }
  }
  const id = v.match(/^([A-Za-z_$][\w$]*)$/);
  if (id && depth < 4 && symbols.has(id[1])) return resolveScalar(symbols.get(id[1]), symbols, depth + 1);
  return null;
}

function resolveCommandRHS(rhs, symbols, depth = 0) {
  const v = String(rhs || '').trim().replace(/[,;]$/, '');
  if (!v) return { kind: 'none' };
  if (/^(\/\/|\/\*|#)/.test(v)) return { kind: 'none' };
  if (/^(null|undefined|false|true)\b/i.test(v)) return { kind: 'empty' };
  if (/^(async\s+)?function\b/.test(v) || /->/.test(v)
    || /^(async\s+)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>/.test(v)) {
    return { kind: 'function' };
  }
  if (v[0] === '"' || v[0] === "'" || v[0] === '`') {
    const q = readQuoted(v, 0, true);
    if (q) {
      const value = q.value.trim();
      return value ? { kind: 'shell', value } : { kind: 'empty' };
    }
  }
  const indexed = v.match(/^([A-Za-z_$][\w$]*)\s*\[([^\]]*)\]\s*$/);
  if (indexed && depth < 4 && symbols.has(indexed[1])) {
    const literals = stringLiterals(symbols.get(indexed[1]));
    if (literals.length) {
      const rawIndex = indexed[2].trim();
      const n = /^-?\d+$/.test(rawIndex) ? Number(rawIndex) : 0;
      return {
        kind: 'shell',
        value: literals[Math.max(0, Math.min(n, literals.length - 1))],
        resolvedFrom: indexed[1],
      };
    }
  }
  const id = v.match(/^([A-Za-z_$][\w$]*)$/);
  if (id && depth < 4 && symbols.has(id[1])) {
    return { ...resolveCommandRHS(symbols.get(id[1]), symbols, depth + 1), resolvedFrom: id[1] };
  }
  return { kind: 'expression', value: v };
}

function normalizeRefresh(raw) {
  if (raw == null) return null;
  const value = String(raw).trim().replace(/^['"]|['"]$/g, '');
  if (/^false$/i.test(value)) return 'paused';
  if (/^\d+$/.test(value)) return `${value} ms`;
  return value;
}

/** Parse every script that belongs to one widget and report how it was determined. */
function parseWidgetSources(sources) {
  const clean = (sources || []).filter(s => s && typeof s.text === 'string' && s.text.length);
  const symbols = collectSymbols(clean);
  const evidence = [];
  let command = null;
  let commandKind = 'none';
  let commandSource = null;
  let commandExpression = null;
  let explicitEmpty = false;
  let sawFunction = false;
  let sawExpression = false;

  for (const { file, text } of clean) {
    const multiline = /\.coffee$/i.test(file);
    const re = /(?<![.\w$@])command\s*[:=]\s*/g;
    let m;
    while ((m = re.exec(text))) {
      let rhs = readExpression(text, m.index + m[0].length, multiline);
      if (!rhs) continue;
      if (/^(\/\/|\/\*|#)/.test(rhs)) {
        const nextLine = text.indexOf('\n', m.index + m[0].length);
        rhs = nextLine === -1 ? '' : readExpression(text, nextLine + 1, multiline);
        if (!rhs) continue;
      }
      const line = text.slice(0, m.index).split('\n').length;
      evidence.push(`${file}:${line}: command = ${rhs.replace(/\s+/g, ' ').slice(0, 120)}`);
      const res = resolveCommandRHS(rhs, symbols);
      if (res.kind === 'shell' && res.value) {
        command = res.value.slice(0, 1200);
        commandKind = /[#$]\{/.test(res.value) ? 'template' : 'shell';
        commandSource = file;
        if (res.resolvedFrom) evidence.push(`${file}:${line}: resolved ${res.resolvedFrom}`);
        break;
      }
      if (res.kind === 'function') { sawFunction = true; commandSource ||= file; }
      else if (res.kind === 'expression') { sawExpression = true; commandExpression ||= rhs; commandSource ||= file; }
      else if (res.kind === 'empty') explicitEmpty = true;
    }
    if (command) break;
  }

  if (!command) {
    commandKind = sawFunction ? 'function' : sawExpression ? 'expression' : 'none';
  }

  let refreshRaw = null;
  for (const { text } of clean) {
    const m = text.match(/\brefreshFrequency\s*[:=]\s*([^\n]+)/);
    if (!m) continue;
    refreshRaw = resolveScalar(m[1], symbols);
    if (refreshRaw != null) break;
  }

  const anchor = {};
  for (const { text } of clean) {
    for (const side of ['top', 'left', 'right', 'bottom']) {
      const m = text.match(new RegExp(`\\b${side}\\s*:\\s*(-?\\d+(?:\\.\\d+)?)`));
      if (m && anchor[side] == null) anchor[side] = Number(m[1]);
    }
  }

  const verdict = command ? 'shell'
    : sawFunction ? 'function-command'
    : sawExpression ? 'unresolved-expression'
    : explicitEmpty ? 'explicit-empty'
    : clean.length ? 'no-command-key'
    : 'no-source';

  return {
    command,
    commandKind,
    commandSource,
    commandExpression: commandExpression ? String(commandExpression).slice(0, 200) : null,
    refresh: normalizeRefresh(refreshRaw),
    anchor: Object.keys(anchor).length ? anchor : null,
    evidence: evidence.slice(0, 6),
    verdict,
    filesScanned: clean.map(s => s.file),
  };
}

function parseWidget(code) {
  return parseWidgetSources([{ file: 'entry', text: code || '' }]);
}

function anchorLabel(anchor) {
  if (!anchor) return 'Centered';
  const vertical = anchor.bottom != null ? 'bottom' : anchor.top != null ? 'top' : '';
  const horizontal = anchor.right != null ? 'right' : anchor.left != null ? 'left' : '';
  if (vertical && horizontal) return `${vertical}-${horizontal}`;
  return vertical || horizontal || 'Centered';
}

function riskOf(command) {
  if (!command) return 'none';
  if (DESTRUCTIVE.test(command)) return 'destructive';
  if (NETWORK.test(command)) return 'network';
  const cleaned = String(command)
    .replace(/(?:^|\s)[12]?>\s*\/dev\/null\b/g, ' ')
    .replace(/(?:^|\s)2>&1\b/g, ' ');
  if (/[>]|\$\(|`/.test(cleaned)) return 'unclassified';
  const segments = cleaned.split(/\s*(?:\|\||&&|\||;|\n)\s*/).filter(Boolean);
  if (!segments.length) return 'none';
  for (const segment of segments) {
    const tokens = segment
      .replace(/[<()]/g, ' ')
      .split(/\s+/)
      .filter(Boolean)
      .map(t => t.replace(/^["']|["']$/g, ''));
    const nonEnvTokens = [];
    let skippingEnv = true;
    for (const token of tokens) {
      if (skippingEnv && /^[A-Za-z_][A-Za-z0-9_]*=/.test(token)) continue;
      skippingEnv = false;
      nonEnvTokens.push(token);
    }
    if (!nonEnvTokens.length) return 'unclassified';
    const head = path.posix.basename(nonEnvTokens[0]);
    if (!READ_ONLY_COMMANDS.has(head)) return 'unclassified';
    if (nonEnvTokens.some(t => /^(sudo|rm|mv|chmod|launchctl|osascript|dd)$/.test(t))) {
      return 'unclassified';
    }
  }
  return 'read-only';
}

function licenseOf(text) {
  if (!text) return 'No license specified';
  const head = text.slice(0, 400);
  const spdx = head.match(/SPDX-License-Identifier:\s*([^\n*]+)/i);
  if (spdx) return spdx[1].trim();
  if (/MIT License/i.test(head)) return 'MIT';
  if (/Apache License/i.test(head)) return 'Apache-2.0';
  if (/GNU (GENERAL PUBLIC|LESSER GENERAL)/i.test(head)) return /LESSER/i.test(head) ? 'LGPL' : 'GPL';
  if (/BSD (2|3)-Clause/i.test(head)) return 'BSD';
  if (/ISC License/i.test(head)) return 'ISC';
  if (/The Unlicense/i.test(head)) return 'Unlicense';
  if (/CC0|Creative Commons Zero/i.test(head)) return 'CC0';
  if (/Creative Commons/i.test(head)) return 'Creative Commons';
  return head.split('\n').map(l => l.trim()).find(Boolean)?.slice(0, 60) || 'License file present';
}

/* ── packaged widgets (.widget.zip) ─────────────────────────────────── */

const ZIP_CACHE = path.join(CACHE_DIR, 'zip');
const PARSER_VERSION = 4;

const entryTypeOf = file => (/\.jsx$/i.test(file) ? 'jsx' : /\.coffee$/i.test(file) ? 'coffee' : /\.tsx?$/i.test(file) ? 'ts' : 'js');

/**
 * Many catalogue entries ship their code only inside `<Name>.widget.zip`.
 * A shallow pass reads the most likely entry script; a deep pass reads every
 * script (and LICENSE) in the archive so indirect commands can be resolved.
 */
async function inspectArchive(url, { deep = false } = {}) {
  const normalized = url.replace(/\/\.\//g, '/');
  const key = sha1(normalized);
  const metaPath = path.join(ZIP_CACHE, `${key}.json`);
  if (await exists(metaPath)) {
    try {
      const cached = JSON.parse(await fs.readFile(metaPath, 'utf8'));
      if (!deep || (cached.deep && cached.parserVersion === PARSER_VERSION)) return cached;
    } catch { /* refetch */ }
  }
  const zipPath = path.join(ZIP_CACHE, `${key}.zip`);
  let body = await fs.readFile(zipPath).catch(() => null);
  if (!body) {
    let res;
    try { res = await fetchImage(normalized); } catch { return null; }
    if (res.status !== 200 || !res.body?.length) return null;
    body = res.body;
    await fs.mkdir(ZIP_CACHE, { recursive: true });
    await fs.writeFile(zipPath, body);
  }
  const tmp = path.join(os.tmpdir(), `wijeti-zip-${key}.zip`);
  await fs.writeFile(tmp, body);
  try {
    const { stdout: listing } = await run('unzip', ['-Z1', tmp], { maxBuffer: 1 << 24 });
    const all = listing.split('\n').map(v => v.trim()).filter(Boolean);
    const scripts = all
      .filter(n => /\.(jsx|coffee|js)$/i.test(n))
      .filter(n => !/node_modules|\/lib\/|^__MACOSX/i.test(n));
    if (!scripts.length) return null;
    const score = n => (/\/index\.(jsx|js|coffee)$/i.test(n) ? 100 : 0)
      + (/\.jsx$/i.test(n) ? 12 : /\.coffee$/i.test(n) ? 8 : 0)
      + (n.split('/').length <= 3 ? 6 : 0) - n.length / 100;
    scripts.sort((a, b) => score(b) - score(a));
    const entry = scripts[0];
    const wanted = deep ? scripts.slice(0, 12) : [entry];
    const sources = [];
    for (const file of wanted) {
      const { stdout: raw } = await run('unzip', ['-p', tmp, file], { maxBuffer: 1 << 24 });
      sources.push({ file, text: String(raw).slice(0, MAX_TEXT_BYTES) });
    }
    const parsed = parseWidgetSources(sources);
    let license = null;
    if (deep) {
      const licenseFile = all.find(f => /(^|\/)LICEN[CS]E(\.(md|txt))?$/i.test(f));
      if (licenseFile) {
        const { stdout: raw } = await run('unzip', ['-p', tmp, licenseFile], { maxBuffer: 1 << 20 });
        license = licenseOf(String(raw));
      }
    }
    const result = {
      entry,
      entryType: entryTypeOf(entry),
      ...parsed,
      license,
      archived: true,
      deep,
      parserVersion: PARSER_VERSION,
    };
    await fs.mkdir(ZIP_CACHE, { recursive: true });
    await fs.writeFile(metaPath, JSON.stringify(result));
    return result;
  } catch (err) {
    globalThis.__zipErrors = (globalThis.__zipErrors || 0) + 1;
    if (globalThis.__zipErrors <= 10) console.error('zip error', normalized, err.message);
    return null;
  } finally {
    await fs.rm(tmp, { force: true });
  }
}

/** Read scripts from a widget tree that is checked out locally (official repo folders). */
async function localScripts(dir, depth = 2, acc = []) {
  let entries = [];
  try { entries = await fs.readdir(dir, { withFileTypes: true }); } catch { return acc; }
  for (const item of entries) {
    if (acc.length >= 12) break;
    if (item.name.startsWith('.') || item.name === 'node_modules') continue;
    const full = path.join(dir, item.name);
    if (item.isDirectory() && depth > 0) await localScripts(full, depth - 1, acc);
    else if (/\.(jsx|coffee|js)$/i.test(item.name)) acc.push(full);
  }
  return acc;
}

/** Deep-inspect a widget whose files live loose in its GitHub repo. */
async function inspectLoose(entry, entryText) {
  const sources = [];
  if (entryText) sources.push({ file: entry.path, text: entryText });
  if (entry.kind === 'tree' && entry.prefix) {
    const base = path.join(REPO_DIR, entry.prefix);
    for (const file of await localScripts(base)) {
      const text = await fs.readFile(file, 'utf8').catch(() => null);
      if (text) sources.push({ file: path.relative(base, file), text: text.slice(0, MAX_TEXT_BYTES) });
    }
  } else if (entry.user && entry.repo) {
    const listing = await repoRoot(entry.user, entry.repo);
    const score = f => (/\/index\.(jsx|js|coffee)$/i.test(f) ? 100 : 0)
      + (/\.jsx$/i.test(f) ? 10 : 0) + (f.split('/').length <= 3 ? 6 : 0) - f.length / 100;
    const scripts = listing.files
      .filter(f => /\.(jsx|coffee|js)$/i.test(f))
      .filter(f => !/node_modules|^__MACOSX|\/\.git\//i.test(f))
      .sort((a, b) => score(b) - score(a))
      .slice(0, 10);
    for (const file of scripts) {
      const url = `https://raw.githubusercontent.com/${entry.user}/${entry.repo}/${listing.ref || entry.ref || 'master'}/${encodeURIComponent(file)}`;
      const res = await cachedFetch(url);
      if (res.status === 200 && res.body) sources.push({ file, text: res.body.toString('utf8').slice(0, MAX_TEXT_BYTES) });
    }
  }
  return sources.length ? parseWidgetSources(sources) : null;
}

/** Deep inspection with every available source: the feed zip, a zip found in the
 * repo listing (feed download URLs often go stale), then loose repo files. */
async function deepInspect(entry, feed, codeText) {
  const zipUrl = feed.downloadUrl && /\.zip$/i.test(feed.downloadUrl) ? feed.downloadUrl : null;
  if (zipUrl) {
    const archived = await inspectArchive(zipUrl, { deep: true });
    if (archived) return archived;
  }
  if (entry.user && entry.repo) {
    const listing = await repoRoot(entry.user, entry.repo);
    const zip = listing.files.find(f => /\.zip$/i.test(f) && /widget/i.test(f))
      || listing.files.find(f => /\.zip$/i.test(f));
    if (zip && listing.ref) {
      const url = `https://raw.githubusercontent.com/${entry.user}/${entry.repo}/${listing.ref}/${zip.split('/').map(encodeURIComponent).join('/')}`;
      const archived = await inspectArchive(url, { deep: true });
      if (archived) return archived;
    }
  }
  return inspectLoose(entry, codeText);
}

/* ── repo root listing (last-resort filename discovery) ─────────────── */

const LISTING_CACHE = path.join(CACHE_DIR, 'listing');

async function repoRoot(user, repo) {
  const key = sha1(`${user}/${repo}`.toLowerCase());
  const file = path.join(LISTING_CACHE, `${key}.json`);
  if (await exists(file)) {
    try { return JSON.parse(await fs.readFile(file, 'utf8')); } catch { /* refetch */ }
  }
  const result = { files: [], ref: null, repoUrl: `https://github.com/${user}/${repo}` };
  try {
    const res = await cachedFetch(result.repoUrl, { maxBytes: 3 * 1024 * 1024 });
    if (res.status === 200 && res.body) {
      const html = res.body.toString('utf8');
      result.ref = html.match(/"defaultBranch":"([^"]+)"/)?.[1] || null;
      const re = /href="\/[^/"]+\/[^/"]+\/blob\/[^/"]+\/([^"\/]+)"/g;
      const files = new Set();
      for (const m of html.matchAll(re)) {
        const name = decodeURIComponent(m[1]);
        if (name) files.add(name);
      }
      result.files = [...files];
    }
  } catch { /* leave empty; cached as a miss */ }
  await fs.mkdir(LISTING_CACHE, { recursive: true });
  await fs.writeFile(file, JSON.stringify(result));
  return result;
}

const scriptScore = name => (/^index\.(jsx|js|coffee)$/i.test(name) ? 100 : 0)
  + (/\.jsx$/i.test(name) ? 12 : /\.coffee$/i.test(name) ? 8 : 0)
  - name.length / 100;

/** First-party widgets hosted in this repo, described by widgets/<collection>/<slug>/widget.json. */
async function loadHostedWidgets(failures) {
  const hosted = [];
  for (const collection of ['katikati', 'curated']) {
    const base = path.join(WIDGETS_DIR, collection);
    let entries = [];
    try { entries = await fs.readdir(base, { withFileTypes: true }); } catch { continue; }
    for (const item of entries) {
      if (!item.isDirectory() || item.name.startsWith('.')) continue;
      const dir = path.join(base, item.name);
      const manifestPath = path.join(dir, 'widget.json');
      let manifest;
      try {
        manifest = JSON.parse(await fs.readFile(manifestPath, 'utf8'));
      } catch (err) {
        failures.push({ id: `${collection}/${item.name}`, url: manifestPath, reason: `widget.json ${err.code === 'ENOENT' ? 'missing' : 'is not valid JSON'}` });
        continue;
      }
      const entry = manifest.entry || 'index.jsx';
      if (!(await exists(path.join(dir, entry)))) {
        failures.push({ id: `${collection}/${item.name}`, url: path.join(dir, entry), reason: `entry ${entry} is missing` });
        continue;
      }
      const id = manifest.id || `${collection}-${item.name}`;
      const screenshot = manifest.screenshot || `media/thumbs/${id}.jpg`;
      const rel = `widgets/${collection}/${item.name}`;
      hosted.push({
        id,
        name: manifest.name || titleCase(item.name),
        author: manifest.author || 'Emmanuel Baraka (Wakili Baraka)',
        description: manifest.description || null,
        repoUrl: manifest.repoUrl || `https://github.com/wakilibaraka/Wijeti/tree/main/${rel}`,
        downloadUrl: manifest.downloadUrl || `${RAW_BASE}/${rel}/${entry}`,
        screenshot: (await exists(path.join(ROOT, screenshot))) ? screenshot : null,
        screenshotSource: null,
        category: CATEGORY_ORDER.includes(manifest.category) ? manifest.category : 'Other',
        entry,
        entryType: manifest.entryType || (/\.[jt]sx?$/i.test(entry) ? 'jsx' : 'html'),
        refresh: manifest.refresh || null,
        command: manifest.command || null,
        commandKind: manifest.commandKind || (manifest.command ? 'shell' : 'none'),
        commandExpression: null,
        commandRisk: manifest.commandRisk || riskOf(manifest.command),
        anchor: null,
        anchorLabel: manifest.anchor || 'center',
        license: manifest.license || 'No license specified',
        commit: null,
        modifiedAt: null,
        featured: !!manifest.featured,
        inOfficialRepo: false,
        inOfficialTree: false,
        collection,
        verified: manifest.verified !== false,
        hosted: true,
        version: manifest.version || null,
        sourcePath: `widgets/${collection}/${item.name}`,
        user: 'wakilibaraka',
        repo: 'Wijeti',
      });
    }
  }
  return hosted;
}

/* ── thumbnails ─────────────────────────────────────────────────────── */

async function makeThumb(id, imageUrl) {
  const target = path.join(THUMB_DIR, `${id}.jpg`);
  if ((await exists(target)) && (await fs.stat(target)).size > 0) return 'cached';
  let res;
  try { res = await fetchImage(imageUrl); }
  catch (err) { return `fetch failed: ${err.message.split('\n')[0]}`; }
  if (res.status !== 200 || !res.body?.length) return res.tooLarge ? 'too large' : `http ${res.status}`;
  await fs.mkdir(THUMB_DIR, { recursive: true });
  const ext = path.extname(new URL(imageUrl).pathname) || '.img';
  const tmp = path.join(os.tmpdir(), `wijeti-thumb-${sha1(id)}${ext}`);
  await fs.writeFile(tmp, res.body);
  try {
    await run('sips', ['-Z', '640', '-s', 'format', 'jpeg', tmp, '--out', target], { maxBuffer: 1 << 24 });
    if (!(await fs.stat(target)).size) throw new Error('empty output');
    return 'ok';
  } catch (err) {
    await fs.rm(target, { force: true });
    return `sips failed: ${err.message.split('\n')[0]}`;
  } finally {
    await fs.rm(tmp, { force: true });
  }
}

/* ── merge feed + official submodules ───────────────────────────────── */

async function buildEntries(commit) {
  const feed = await loadFeed();
  const officialEntries = await enumerate(commit);
  const officialByKey = new Map();
  const officialTrees = new Map();
  for (const e of officialEntries) {
    if (e.kind === 'tree') officialTrees.set(e.path.toLowerCase(), e);
    else if (!officialByKey.has(e.repoKey)) officialByKey.set(e.repoKey, e);
  }
  const treePathOf = url => {
    const m = (url || '').match(/\/tree\/[^/]+\/(.+)$/i);
    return m ? decodeURIComponent(m[1]).replace(/\/$/, '') : null;
  };

  const entries = [];
  const seen = new Set();

  for (const w of feed) {
    if (!w || (!w.name && !w.repoUrl && !w.downloadUrl)) continue;
    const raw = githubRawParts(w.screenshotUrl) || githubRawParts(w.downloadUrl);
    const gh = githubUserRepo(w.repoUrl) || (raw ? { user: raw.user, repo: raw.repo } : null);
    const repoUrl = w.repoUrl ? normUrl(w.repoUrl) : gh ? `https://github.com/${gh.user}/${gh.repo}` : null;
    const key = `${w.id || w.name}|${repoUrl || ''}`;
    if (seen.has(key)) continue;
    seen.add(key);

    const treePath = treePathOf(w.repoUrl);
    const official = (treePath && officialTrees.get(treePath.toLowerCase()))
      || (gh ? officialByKey.get(normRepoKey(`${gh.user}/${gh.repo}`)) : null);
    const ref = official?.ref || raw?.ref || 'master';
    entries.push({
      feed: w,
      path: official?.path || w.id || w.name || gh?.repo || 'widget',
      kind: official ? official.kind : 'feed',
      ref,
      prefix: official?.prefix || '',
      user: official?.user || gh?.user || null,
      repo: official?.repo || gh?.repo || null,
      repoKey: gh ? normRepoKey(`${gh.user}/${gh.repo}`) : null,
      repoUrl: repoUrl || null,
      inOfficialRepo: Boolean(official && official.kind === 'submodule'),
      inOfficialTree: Boolean(official && official.kind === 'tree'),
      officialPath: official?.path || null,
    });
  }

  for (const e of officialEntries) {
    const already = entries.some(x => x.repoKey === e.repoKey);
    if (already) continue;
    entries.push({
      feed: null, path: e.path, kind: 'submodule', ref: e.ref, prefix: '',
      user: e.user, repo: e.repo, repoKey: e.repoKey, repoUrl: e.repoUrl,
      inOfficialRepo: true, inOfficialTree: false, officialPath: e.path,
    });
  }

  return entries;
}

/* ── main ───────────────────────────────────────────────────────────── */

async function sync() {
  const commit = await ensureSource();
  const entries = await buildEntries(commit);
  const feedCount = entries.filter(e => e.feed).length;
  const officialCount = entries.filter(e => e.inOfficialRepo).length;
  const officialTreeCount = entries.filter(e => e.inOfficialTree).length;
  console.log(`source commit ${commit.slice(0, 8)} · feed ${feedCount} · official submodules ${officialCount} · repo folders ${officialTreeCount} · merged ${entries.length}`);

  const failures = [];
  const usedIds = new Set();
  const auditById = new Map();
  const prepared = new Array(entries.length);

  await pool(entries, META_CONCURRENCY, async (entry, index) => {
    const feed = entry.feed || {};
    const meta = {
      name: (feed.name || '').trim(),
      author: (feed.author || feed.user || '').trim(),
      description: (feed.description || '').trim() || null,
      license: null,
      entryFile: null,
      entryType: 'unknown',
      command: null,
      commandKind: 'none',
      commandSource: null,
      commandExpression: null,
      audit: null,
      refresh: null,
      anchor: null,
      screenshotUrl: feed.screenshotUrl || null,
    };

    let codeHit = null;

    try {
      if (entry.user && entry.repo) {
        const manifestHit = await firstHit(entry, ['widget.json']);
        if (manifestHit) {
          try {
            const manifest = JSON.parse(manifestHit.res.body?.toString('utf8') || 'null');
            if (manifest) {
              meta.name = meta.name || (manifest.name || '').trim();
              meta.author = meta.author || (manifest.author || '').trim();
              meta.description = meta.description || (manifest.description || '').trim() || null;
            }
          } catch {
            failures.push({ id: entry.path, url: manifestHit.url, reason: 'widget.json is not valid JSON' });
          }
        }

        const repoName = entry.repo.replace(/\.widget$/i, '');
        const dirName = path.basename(entry.path).replace(/\.widget$/i, '');
        const feedId = entry.feed?.id ? String(entry.feed.id).replace(/\.widget$/i, '') : null;
        const bases = [...new Set([repoName, dirName, feedId].filter(Boolean))];
        codeHit = await firstHit(entry, [
          'index.jsx', 'index.js', 'index.coffee', 'index.tsx',
          ...bases.slice(0, 3).flatMap(base => [`${base}.jsx`, `${base}.coffee`, `${base}.js`]),
        ]);
        if (codeHit) {
          meta.entryFile = codeHit.name;
          meta.entryType = /\.jsx$/i.test(codeHit.name) ? 'jsx'
            : /\.coffee$/i.test(codeHit.name) ? 'coffee'
            : /\.tsx?$/i.test(codeHit.name) ? 'ts' : 'js';
          const parsed = parseWidget(codeHit.res.body?.toString('utf8') || '');
          meta.command = parsed.command;
          meta.commandKind = parsed.commandKind;
          meta.commandSource = parsed.commandSource;
          meta.commandExpression = parsed.commandExpression;
          meta.refresh = parsed.refresh;
          meta.anchor = parsed.anchor;
          meta.audit = { verdict: parsed.verdict, files: parsed.filesScanned.length, evidence: parsed.evidence };
        }

        const licenseHit = await firstHit(entry, ['LICENSE', 'LICENSE.md', 'LICENSE.txt', 'license']);
        if (licenseHit) meta.license = licenseOf(licenseHit.res.body?.toString('utf8'));

      }

      const zipUrl = feed.downloadUrl && /\.zip$/i.test(feed.downloadUrl) ? feed.downloadUrl : null;
      if (!meta.entryFile && zipUrl) {
        const archived = await inspectArchive(zipUrl);
        if (archived) {
          meta.entryFile = archived.entry;
          meta.entryType = archived.entryType;
          if (!meta.command && archived.command) {
            meta.command = archived.command;
            meta.commandKind = /[#$]\{/.test(archived.command) ? 'template' : 'shell';
            meta.commandSource = archived.entry;
            meta.audit = { verdict: 'shell', files: 1, evidence: [] };
          }
          meta.refresh = meta.refresh || archived.refresh;
          meta.anchor = meta.anchor || archived.anchor;
        }
      }

      // Every widget without a shell command gets a deep pass over all of its
      // scripts, so a command hidden behind a constant or another file is found.
      if (!meta.command) {
        const deep = await deepInspect(entry, feed, codeHit?.res.body?.toString('utf8') || null);
        if (deep) {
          meta.entryFile = meta.entryFile || deep.entry;
          if (!meta.entryType || meta.entryType === 'unknown') meta.entryType = deep.entryType;
          meta.command = deep.command || null;
          meta.commandKind = deep.commandKind || 'none';
          meta.commandSource = deep.commandSource || null;
          meta.commandExpression = deep.commandExpression || null;
          meta.refresh = meta.refresh || deep.refresh;
          meta.anchor = meta.anchor || deep.anchor;
          if ((!meta.license || meta.license === 'No license specified') && deep.license) meta.license = deep.license;
          meta.audit = {
            verdict: deep.verdict,
            files: deep.filesScanned?.length || 0,
            evidence: deep.evidence || [],
          };
        }
      }
    } catch (err) {
      failures.push({ id: entry.path, reason: err.message.split('\n')[0] });
    }

    if (!meta.license) meta.license = 'No license specified';
    if (!meta.name) meta.name = titleCase(path.basename(entry.officialPath || entry.path));
    if (!meta.author) meta.author = entry.user || 'Unknown author';

    const baseId = slugId(entry.feed?.id || entry.path);

    let modifiedAt = Number(feed.modifiedAt) || null;
    if (entry.kind === 'submodule' && entry.officialPath) {
      const { stdout } = await run('git', ['-C', REPO_DIR, 'log', '-1', '--format=%ct', 'HEAD', '--', entry.officialPath])
        .catch(() => ({ stdout: '' }));
      const officialDate = Number(stdout.trim()) * 1000;
      if (officialDate) modifiedAt = modifiedAt || officialDate;
    }

    const featuredKey = [entry.feed?.id, entry.officialPath, entry.path]
      .filter(Boolean)
      .map(x => String(x).toLowerCase());
    prepared[index] = {
      _baseId: baseId,
      _pendingAudit: !meta.command ? {
        verdict: meta.audit?.verdict || 'unreadable-source',
        files: meta.audit?.files || 0,
        evidence: meta.audit?.evidence || [],
      } : null,
      id: baseId,
      name: meta.name,
      author: meta.author,
      description: meta.description,
      repoUrl: entry.repoUrl,
      downloadUrl: feed.downloadUrl
        ? feed.downloadUrl.replace(/\/\.\//g, '/')
        : (entry.repoUrl ? `${entry.repoUrl}/archive/refs/heads/master.zip` : null),
      screenshot: null,
      screenshotSource: meta.screenshotUrl,
      category: classify(meta.name, meta.description, meta.command),
      entry: meta.entryFile,
      entryType: meta.entryType,
      refresh: meta.refresh,
      command: meta.command,
      commandKind: meta.commandKind || (meta.command ? 'shell' : 'none'),
      commandSource: meta.commandSource || null,
      commandExpression: meta.commandExpression || null,
      commandRisk: riskOf(meta.command),
      anchor: meta.anchor,
      anchorLabel: anchorLabel(meta.anchor),
      license: meta.license,
      commit: entry.kind === 'submodule' ? entry.ref : null,
      defaultRef: entry.ref,
      modifiedAt,
      inOfficialRepo: Boolean(entry.inOfficialRepo),
      inOfficialTree: Boolean(entry.inOfficialTree),
      featured: FEATURED.some(f => featuredKey.includes(f.toLowerCase())),
      sourcePath: entry.officialPath || entry.path,
      user: entry.user,
      repo: entry.repo,
    };
  });

  for (let i = 0; i < prepared.length; i++) {
    const item = prepared[i];
    if (!item) continue;
    const base = item._baseId;
    const pendingAudit = item._pendingAudit;
    delete item._baseId;
    delete item._pendingAudit;
    let id = base;
    let suffix = 2;
    while (usedIds.has(id)) id = `${base}-${suffix++}`;
    usedIds.add(id);
    item.id = id;
    if (pendingAudit) auditById.set(id, pendingAudit);
  }

  const widgets = prepared.filter(Boolean);
  widgets.push(...await loadHostedWidgets(failures));
  const live = widgets.filter(w => w.inOfficialRepo).length;
  console.log(`metadata: ${widgets.length} widgets · ${live} official · ${failures.length} failures`);

  // For repos whose filenames we could not guess, read the GitHub root listing.
  const unresolved = widgets.filter(w => w.user && w.repo && (!w.entry || !w.screenshot));
  console.log(`listing fallback: ${unresolved.length} widget${unresolved.length === 1 ? '' : 's'}`);
  await pool(unresolved, 5, async w => {
    const listing = await repoRoot(w.user, w.repo);
    if (!listing.files.length) return;
    const ref = listing.ref || w.defaultRef || 'master';
    if (!w.entry) {
      const scripts = listing.files.filter(f => /\.(jsx|coffee|js)$/i.test(f)).sort((a, b) => scriptScore(b) - scriptScore(a));
      const entryFile = scripts[0];
      if (entryFile) {
        const url = `https://raw.githubusercontent.com/${w.user}/${w.repo}/${ref}/${encodeURIComponent(entryFile)}`;
        const res = await cachedFetch(url);
        if (res.status === 200 && res.body) {
          const parsed = parseWidget(res.body.toString('utf8'));
          w.entry = entryFile;
          w.entryType = /\.jsx$/i.test(entryFile) ? 'jsx' : /\.coffee$/i.test(entryFile) ? 'coffee' : 'js';
          w.command = w.command || parsed.command;
          w.refresh = w.refresh || parsed.refresh;
          w.anchor = w.anchor || parsed.anchor;
          if (w.anchor) w.anchorLabel = anchorLabel(w.anchor);
          if (w.command) {
            w.commandKind = parsed.commandKind || w.commandKind || 'shell';
            w.commandRisk = riskOf(w.command);
          }
          w.category = classify(w.name, w.description, w.command);
        }
      }
    }
    if (!w.screenshot) {
      const images = listing.files.filter(f => /\.(png|jpe?g|gif|webp)$/i.test(f));
      const image = images.find(f => /screenshot/i.test(f))
        || images.find(f => /preview|thumb|cover|full/i.test(f))
        || (images.length === 1 ? images[0] : null);
      if (image) w.screenshotSource = `https://raw.githubusercontent.com/${w.user}/${w.repo}/${ref}/${encodeURIComponent(image)}`;
    }
  });

  // Thumbnails: feed screenshot first, then raw probes on the upstream repo.
  const thumbStats = {};
  await pool(widgets, THUMB_CONCURRENCY, async w => {
    if (w.hosted && w.screenshot) {
      try {
        if ((await fs.stat(path.join(ROOT, w.screenshot))).size > 0) {
          thumbStats.cached = (thumbStats.cached || 0) + 1;
          return;
        }
      } catch { /* fall through to fetch if local thumb is missing */ }
    }
    const attempts = [];
    if (w.screenshotSource) attempts.push(w.screenshotSource);
    if (w.user && w.repo) {
      const refs = w.commit ? [w.commit] : [...new Set([w.defaultRef, 'master', 'main'].filter(Boolean))];
      for (const ref of refs) {
        for (const name of ['screenshot.png', 'screenshot.jpg', 'screenshot.jpeg', 'screenshot.gif', 'Screenshot.png']) {
          attempts.push(`https://raw.githubusercontent.com/${w.user}/${w.repo}/${ref}/${name}`);
        }
      }
    }
    let result = 'no screenshot';
    for (const url of attempts) {
      result = await makeThumb(w.id, url);
      if (result === 'ok' || result === 'cached') {
        w.screenshot = `media/thumbs/${w.id}.jpg`;
        w.screenshotSource = url;
        thumbStats[result] = (thumbStats[result] || 0) + 1;
        return;
      }
    }
    w.screenshot = null;
    thumbStats[result] = (thumbStats[result] || 0) + 1;
    if (attempts.length) failures.push({ id: w.sourcePath, url: attempts[0], reason: `screenshot ${result}` });
  });
  console.log('thumbnail results:', thumbStats);
  for (const w of widgets) w.thumbnailUrl = w.screenshot || null;

  widgets.sort((a, b) => a.name.localeCompare(b.name));

  const noCommand = widgets.filter(w => !w.command);
  const auditEntries = noCommand.map(w => {
    const a = auditById.get(w.id) || { verdict: 'unreadable-source', files: 0, evidence: [] };
    return {
      id: w.id,
      name: w.name,
      entry: w.entry,
      entryType: w.entryType,
      commandKind: w.commandKind,
      verdict: a.verdict,
      filesScanned: a.files,
      evidence: a.evidence,
      refresh: w.refresh,
      anchor: w.anchorLabel,
      license: w.license,
      repoUrl: w.repoUrl,
      downloadUrl: w.downloadUrl,
    };
  });
  const verdicts = auditEntries.reduce((acc, e) => { acc[e.verdict] = (acc[e.verdict] || 0) + 1; return acc; }, {});
  const audit = {
    generatedAt: new Date().toISOString(),
    sourceCommit: commit,
    totalWidgets: widgets.length,
    noCommand: noCommand.length,
    verdicts,
    entries: auditEntries,
  };

  const generatedAt = new Date().toISOString();
  // Thumbnail workers finish in arbitrary order; sort failures so two runs of an
  // unchanged catalog are byte-identical.
  failures.sort((a, b) => String(a.id || '').localeCompare(String(b.id || ''))
    || String(a.reason || '').localeCompare(String(b.reason || '')));
  const categoryCounts = widgets.reduce((acc, w) => { acc[w.category] = (acc[w.category] || 0) + 1; return acc; }, {});
  const hostedCount = widgets.filter(w => w.hosted).length;
  const katikatiCount = widgets.filter(w => w.collection === 'katikati').length;
  const officialRepoCount = widgets.filter(w => w.inOfficialRepo).length;

  // Refuse to overwrite a healthy catalog with a smaller one. The validator runs
  // the same floors in CI; this keeps a bad upstream sync from destroying data.
  const guardsPath = path.join(OUT_DIR, 'guards.json');
  if (await exists(guardsPath)) {
    const guards = JSON.parse(await fs.readFile(guardsPath, 'utf8'));
    const problems = [];
    const check = (label, actual, minimum) => {
      if (Number.isFinite(minimum) && actual < minimum) problems.push(`${label} ${actual} < ${minimum}`);
    };
    check('widgets', widgets.length, guards.minWidgets);
    check('KatiKati', katikatiCount, guards.minKatikati);
    check('hosted', hostedCount, guards.minHosted);
    check('official', officialRepoCount, guards.minOfficial);
    check('thumbnails', widgets.filter(w => w.screenshot).length, guards.minThumbnails);
    for (const [category, minimum] of Object.entries(guards.categoryMinimums || {})) {
      check(category, categoryCounts[category] || 0, minimum);
    }
    if (problems.length) {
      console.error('catalog guards failed; keeping the existing catalog:');
      for (const problem of problems) console.error(`  · ${problem}`);
      process.exitCode = 1;
      return;
    }
  }

  const catalog = {
    version: 1,
    source: {
      feeds: [FEED_URL, SOURCE_REPO],
      repo: SOURCE_REPO,
      commit,
      generatedAt,
      totalCount: widgets.length,
      feedCount: widgets.filter(w => !w.hosted && !w.inOfficialRepo && !w.inOfficialTree).length,
      officialSubmoduleCount: officialRepoCount,
      officialRepoCount: widgets.filter(w => w.inOfficialRepo || w.inOfficialTree).length,
      katikatiCount,
      hostedCount,
      thumbsDownloaded: widgets.filter(w => w.screenshot).length,
      failures,
    },
    widgets,
  };

  const index = {
    version: 1,
    generatedAt,
    sourceCommit: commit,
    counts: {
      widgets: widgets.length,
      katikati: katikatiCount,
      official: officialRepoCount,
      hosted: hostedCount,
      thumbnails: widgets.filter(w => w.screenshot).length,
    },
    categories: CATEGORY_ORDER.map(name => ({ name, count: categoryCounts[name] || 0 })).filter(c => c.count),
    collections: [
      { id: 'katikati', name: 'KatiKati Originals', count: katikatiCount },
      { id: 'curated', name: 'Curated', count: widgets.filter(w => w.collection === 'curated').length },
    ],
    paths: {
      widgets: 'catalog/widgets.json',
      wallpapers: 'catalog/wallpapers.json',
      thumbs: 'media/thumbs/',
    },
    baseUrl: `${RAW_BASE}/`,
    source: { feed: FEED_URL, repo: SOURCE_REPO, commit },
  };

  await fs.mkdir(OUT_DIR, { recursive: true });
  await fs.writeFile(path.join(OUT_DIR, 'widgets.json'), JSON.stringify(catalog, null, 2));
  await fs.writeFile(path.join(OUT_DIR, 'index.json'), JSON.stringify(index, null, 2));
  await fs.writeFile(path.join(OUT_DIR, 'no-command-audit.json'), JSON.stringify(audit, null, 2));

  const wallpapersPath = path.join(OUT_DIR, 'wallpapers.json');
  if (!(await exists(wallpapersPath))) {
    await fs.writeFile(wallpapersPath, JSON.stringify({
      version: 1,
      generatedAt,
      note: 'Curated wallpaper packs. Large video files belong in GitHub Releases; this file stores metadata and URLs only.',
      packs: [],
    }, null, 2));
  }

  console.log(`wrote catalog/widgets.json · ${widgets.length} widgets (${katikatiCount} KatiKati, ${hostedCount} hosted)`);
  console.log(`audit: ${noCommand.length} widgets without a shell command · ${JSON.stringify(verdicts)}`);
  report(catalog);
}

/// Rebuilds index, audit, and source counters from the existing widgets.json without touching
/// the network or the widget list. Used after a deliberate local catalog edit.
async function reconcile() {
  const widgetsPath = path.join(OUT_DIR, 'widgets.json');
  if (!(await exists(widgetsPath))) {
    console.error('no catalog/widgets.json — run the sync first');
    process.exitCode = 1;
    return;
  }
  let catalog;
  try {
    catalog = JSON.parse(await fs.readFile(widgetsPath, 'utf8'));
  } catch (err) {
    console.error(`catalog/widgets.json: ${err.message}`);
    process.exitCode = 1;
    return;
  }
  const widgets = Array.isArray(catalog.widgets) ? catalog.widgets : [];
  const source = catalog.source || {};
  const categoryCounts = widgets.reduce((acc, w) => { acc[w.category] = (acc[w.category] || 0) + 1; return acc; }, {});
  const hostedCount = widgets.filter(w => w.hosted).length;
  const katikatiCount = widgets.filter(w => w.collection === 'katikati').length;
  const officialRepoCount = widgets.filter(w => w.inOfficialRepo).length;
  const thumbs = widgets.filter(w => w.screenshot).length;

  catalog.source = {
    ...source,
    totalCount: widgets.length,
    feedCount: widgets.filter(w => !w.hosted && !w.inOfficialRepo && !w.inOfficialTree).length,
    officialSubmoduleCount: officialRepoCount,
    officialRepoCount: widgets.filter(w => w.inOfficialRepo || w.inOfficialTree).length,
    hostedCount,
    thumbsDownloaded: thumbs,
  };

  const auditPath = path.join(OUT_DIR, 'no-command-audit.json');
  let existingAudit = null;
  if (await exists(auditPath)) {
    try { existingAudit = JSON.parse(await fs.readFile(auditPath, 'utf8')); } catch { existingAudit = null; }
  }
  const auditById = new Map((existingAudit?.entries || []).map(e => [e.id, e]));
  const noCommand = widgets.filter(w => !w.command);
  const auditEntries = noCommand.map(w => auditById.get(w.id) || {
    id: w.id,
    name: w.name,
    entry: w.entry,
    entryType: w.entryType,
    commandKind: w.commandKind,
    verdict: 'unreadable-source',
    filesScanned: 0,
    evidence: [],
    refresh: w.refresh,
    anchor: w.anchorLabel,
    license: w.license,
    repoUrl: w.repoUrl,
    downloadUrl: w.downloadUrl,
  });
  const verdicts = auditEntries.reduce((acc, e) => { acc[e.verdict] = (acc[e.verdict] || 0) + 1; return acc; }, {});
  const audit = {
    generatedAt: existingAudit?.generatedAt || source.generatedAt || new Date().toISOString(),
    sourceCommit: source.commit || existingAudit?.sourceCommit || null,
    totalWidgets: widgets.length,
    noCommand: noCommand.length,
    verdicts,
    entries: auditEntries,
  };

  const indexPath = path.join(OUT_DIR, 'index.json');
  let existingIndex = null;
  if (await exists(indexPath)) {
    try { existingIndex = JSON.parse(await fs.readFile(indexPath, 'utf8')); } catch { existingIndex = null; }
  }
  const index = {
    version: existingIndex?.version ?? 1,
    generatedAt: existingIndex?.generatedAt || source.generatedAt || new Date().toISOString(),
    sourceCommit: existingIndex?.sourceCommit || source.commit || null,
    counts: {
      widgets: widgets.length,
      katikati: katikatiCount,
      official: officialRepoCount,
      hosted: hostedCount,
      thumbnails: thumbs,
    },
    categories: CATEGORY_ORDER.map(name => ({ name, count: categoryCounts[name] || 0 })).filter(c => c.count),
    collections: Array.isArray(existingIndex?.collections)
      ? existingIndex.collections.map(c => ({ ...c, count: widgets.filter(w => w.collection === c.id).length }))
      : [],
    paths: existingIndex?.paths || {
      widgets: 'catalog/widgets.json',
      wallpapers: 'catalog/wallpapers.json',
      thumbs: 'media/thumbs/',
    },
    baseUrl: existingIndex?.baseUrl || `${RAW_BASE}/`,
    source: existingIndex?.source || { feed: FEED_URL, repo: SOURCE_REPO, commit: source.commit },
  };

  await fs.writeFile(widgetsPath, JSON.stringify(catalog, null, 2));
  await fs.writeFile(indexPath, JSON.stringify(index, null, 2));
  await fs.writeFile(auditPath, JSON.stringify(audit, null, 2));
  console.log(`reconciled catalog · ${widgets.length} widgets (${katikatiCount} KatiKati, ${hostedCount} hosted) · ${thumbs} thumbnails · ${noCommand.length} audit entries`);
}

async function check() {
  const file = path.join(OUT_DIR, 'widgets.json');
  if (!(await exists(file))) {
    console.error('no catalog/widgets.json — run the sync first');
    process.exitCode = 1;
    return;
  }
  const catalog = JSON.parse(await fs.readFile(file, 'utf8'));
  const widgets = catalog.widgets || [];
  console.log(`catalog: ${widgets.length} widgets · commit ${catalog.source.commit?.slice(0, 8)} · ${catalog.source.generatedAt}`);
  console.log(`official repo: ${widgets.filter(w => w.inOfficialRepo).length} · feed only: ${widgets.filter(w => !w.inOfficialRepo).length}`);

  const counts = {};
  for (const w of widgets) counts[w.category] = (counts[w.category] || 0) + 1;
  console.log('by category:');
  for (const [cat, n] of Object.entries(counts).sort((a, b) => b[1] - a[1])) console.log(`  ${cat.padEnd(18)} ${n}`);

  const thumbs = widgets.filter(w => w.screenshot);
  const missingFiles = [];
  for (const w of thumbs) {
    try { if (!(await fs.stat(path.join(ROOT, w.screenshot))).size) missingFiles.push(w.id); }
    catch { missingFiles.push(w.id); }
  }
  console.log(`thumbnail coverage: ${thumbs.length}/${widgets.length} (${((thumbs.length / Math.max(1, widgets.length)) * 100).toFixed(1)}%) · missing files: ${missingFiles.length}`);
  if (missingFiles.length) console.log(`  missing: ${missingFiles.slice(0, 20).join(', ')}`);
  console.log(`widgets without a screenshot: ${widgets.length - thumbs.length}`);
  console.log(`with shell command: ${widgets.filter(w => w.command).length} · without: ${widgets.filter(w => !w.command).length}`);
  const risks = widgets.reduce((a, w) => { a[w.commandRisk] = (a[w.commandRisk] || 0) + 1; return a; }, {});
  console.log('command risk:', risks);
  console.log(`featured: ${widgets.filter(w => w.featured).length}`);

  const auditPath = path.join(OUT_DIR, 'no-command-audit.json');
  if (await exists(auditPath)) {
    const audit = JSON.parse(await fs.readFile(auditPath, 'utf8'));
    const missing = widgets.filter(w => !w.command).length;
    console.log(`no-command audit: ${audit.noCommand} widgets · ${JSON.stringify(audit.verdicts)}`);
    const unaudited = audit.entries.filter(e => e.verdict === 'not-inspected');
    if (unaudited.length) {
      console.log(`unaudited widgets: ${unaudited.length} → ${unaudited.slice(0, 8).map(e => e.name).join(', ')}`);
      process.exitCode = 1;
    }
    if (audit.noCommand !== missing) {
      console.log(`audit count mismatch: audit ${audit.noCommand} vs catalog ${missing}`);
      process.exitCode = 1;
    }
  } else {
    console.log('no-command audit missing — run the sync');
    process.exitCode = 1;
  }

  const indexPath = path.join(OUT_DIR, 'index.json');
  if (!(await exists(indexPath))) {
    console.log('catalog/index.json missing — run the sync');
    process.exitCode = 1;
  } else {
    const index = JSON.parse(await fs.readFile(indexPath, 'utf8'));
    if (index.counts?.widgets !== widgets.length) {
      console.log(`index count mismatch: index ${index.counts?.widgets} vs catalog ${widgets.length}`);
      process.exitCode = 1;
    }
    console.log(`index: ${index.counts.widgets} widgets · ${index.counts.katikati} KatiKati · ${index.counts.hosted} hosted · ${index.categories.length} categories`);
  }

  const ids = new Set();
  const duplicates = [];
  for (const w of widgets) { if (ids.has(w.id)) duplicates.push(w.id); ids.add(w.id); }
  console.log(`duplicate ids: ${duplicates.length ? duplicates.join(', ') : 'none'}`);

  const failures = catalog.source.failures || [];
  console.log(`recorded failures: ${failures.length}`);
  for (const f of failures.slice(0, 12)) console.log(`  · ${f.id}: ${f.reason}`);
  if (failures.length > 12) console.log(`  … ${failures.length - 12} more in catalog.source.failures`);

  if (duplicates.length || missingFiles.length || !widgets.length) process.exitCode = 1;
}

function report(catalog) {
  const widgets = catalog.widgets;
  const counts = {};
  for (const w of widgets) counts[w.category] = (counts[w.category] || 0) + 1;
  console.log('by category:');
  for (const [cat, n] of Object.entries(counts).sort((a, b) => b[1] - a[1])) console.log(`  ${cat.padEnd(18)} ${n}`);
  console.log(`official: ${widgets.filter(w => w.inOfficialRepo).length} · thumbs: ${widgets.filter(w => w.screenshot).length}/${widgets.length} · commands: ${widgets.filter(w => w.command).length}`);
}

if (process.argv.includes('--check')) await check();
else if (process.argv.includes('--reconcile')) await reconcile();
else await sync();