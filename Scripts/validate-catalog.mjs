#!/usr/bin/env bun
/**
 * Validate the hosted Wijeti catalog without touching the network.
 *
 * Checks JSON shape, duplicate ids, required fields, category membership,
 * thumbnail files, index/widget counts and the loss guards in
 * catalog/guards.json. Exit code 1 on any error so CI can block a regression.
 *
 *   bun Scripts/validate-catalog.mjs [--check]
 */
import fs from 'node:fs/promises';
import path from 'node:path';

const SCRIPT_DIR = path.dirname(new URL(import.meta.url).pathname);
const ROOT = path.resolve(SCRIPT_DIR, '..');
const errors = [];
const warnings = [];

const rel = p => path.relative(ROOT, p) || '.';
const exists = async p => { try { await fs.access(p); return true; } catch { return false; } };
const readJSON = async (p) => {
  const text = await fs.readFile(p, 'utf8');
  return JSON.parse(text);
};
const httpsUrl = value => typeof value === 'string' && /^https:\/\//.test(value);

const CATEGORY_ORDER = [
  'Clock & Calendar', 'System & Telemetry', 'Weather', 'Now Playing & Media',
  'Network & IP', 'Productivity & Tasks', 'Finance & Crypto', 'Developer & Git',
  'Minimal & Quotes', 'Other',
];
const REQUIRED = ['id', 'name', 'author', 'category', 'entry', 'license', 'commandRisk'];

async function main() {
  const widgetsPath = path.join(ROOT, 'catalog', 'widgets.json');
  const indexPath = path.join(ROOT, 'catalog', 'index.json');
  const wallpapersPath = path.join(ROOT, 'catalog', 'wallpapers.json');

  for (const file of [widgetsPath, indexPath, wallpapersPath]) {
    if (!(await exists(file))) errors.push(`missing ${rel(file)}`);
  }
  if (errors.length) return finish();

  let widgetsDoc, index, wallpapers;
  try { widgetsDoc = await readJSON(widgetsPath); } catch (err) { errors.push(`catalog/widgets.json: ${err.message}`); }
  try { index = await readJSON(indexPath); } catch (err) { errors.push(`catalog/index.json: ${err.message}`); }
  try { wallpapers = await readJSON(wallpapersPath); } catch (err) { errors.push(`catalog/wallpapers.json: ${err.message}`); }
  if (errors.length) return finish();

  const widgets = Array.isArray(widgetsDoc.widgets) ? widgetsDoc.widgets : null;
  if (!widgets) {
    errors.push('catalog/widgets.json: widgets must be an array');
    return finish();
  }

  const ids = new Set();
  const duplicates = new Set();
  const categoryCounts = Object.fromEntries(CATEGORY_ORDER.map(c => [c, 0]));
  let hosted = 0;
  let katikati = 0;
  let official = 0;
  let thumbnails = 0;
  let missingThumbs = 0;

  for (const [i, w] of widgets.entries()) {
    const where = `widget ${w?.id || `#${i}`}`;
    if (!w || typeof w !== 'object') { errors.push(`${where}: not an object`); continue; }
    for (const field of REQUIRED) {
      if (!(field in w)) errors.push(`${where}: missing ${field}`);
    }
    if (!w.id || typeof w.id !== 'string') errors.push(`${where}: id must be a non-empty string`);
    if (w.id) {
      if (ids.has(w.id)) duplicates.add(w.id);
      ids.add(w.id);
    }
    if (!w.name) errors.push(`${where}: name is empty`);
    if (!w.author) errors.push(`${where}: author is empty`);
    if (!CATEGORY_ORDER.includes(w.category)) errors.push(`${where}: unknown category ${JSON.stringify(w.category)}`);
    else categoryCounts[w.category] += 1;

    if (w.command && !['shell', 'template', 'function', 'expression', 'none'].includes(w.commandKind)) {
      errors.push(`${where}: command has kind ${JSON.stringify(w.commandKind)}`);
    }
    if (w.command && !['none', 'read-only', 'network', 'destructive', 'unclassified'].includes(w.commandRisk)) {
      errors.push(`${where}: unknown commandRisk ${JSON.stringify(w.commandRisk)}`);
    }
    if (w.repoUrl && !httpsUrl(w.repoUrl)) errors.push(`${where}: repoUrl must be https`);
    if (w.downloadUrl && !httpsUrl(w.downloadUrl)) errors.push(`${where}: downloadUrl must be https`);

    if (w.thumbnailUrl || w.screenshot) {
      const thumbRel = w.thumbnailUrl || w.screenshot;
      const thumbPath = path.join(ROOT, thumbRel);
      if (!(await exists(thumbPath))) {
        errors.push(`${where}: thumbnail missing at ${thumbRel}`);
        missingThumbs += 1;
      } else {
        const size = (await fs.stat(thumbPath)).size;
        if (!size) { errors.push(`${where}: thumbnail is empty at ${thumbRel}`); missingThumbs += 1; }
        else thumbnails += 1;
      }
    }

    if (w.hosted) {
      hosted += 1;
      if (w.collection === 'katikati') katikati += 1;
      const folder = path.join(ROOT, w.sourcePath || '');
      if (!w.sourcePath || !(await exists(folder))) {
        errors.push(`${where}: hosted folder missing (${w.sourcePath || 'no sourcePath'})`);
      } else {
        const manifestPath = path.join(folder, 'widget.json');
        if (!(await exists(manifestPath))) errors.push(`${where}: hosted widget.json missing`);
        else {
          try {
            const manifest = await readJSON(manifestPath);
            if (manifest.id !== w.id) errors.push(`${where}: manifest id ${manifest.id} does not match catalog id`);
            const entry = path.join(folder, manifest.entry || w.entry || 'index.jsx');
            if (!(await exists(entry))) errors.push(`${where}: manifest entry missing (${rel(entry)})`);
          } catch (err) {
            errors.push(`${where}: hosted widget.json is not valid JSON (${err.message})`);
          }
        }
      }
    }
    if (w.inOfficialRepo) official += 1;
  }

  const guardsPath = path.join(ROOT, 'catalog', 'guards.json');
  if (await exists(guardsPath)) {
    const guards = await readJSON(guardsPath);
    const checks = [
      ['widgets', widgets.length, guards.minWidgets],
      ['KatiKati widgets', katikati, guards.minKatikati],
      ['hosted widgets', hosted, guards.minHosted],
      ['official widgets', official, guards.minOfficial],
      ['thumbnails', thumbnails, guards.minThumbnails],
    ];
    for (const [label, actual, minimum] of checks) {
      if (Number.isFinite(minimum) && actual < minimum) {
        errors.push(`guard: ${label} dropped to ${actual} (minimum ${minimum})`);
      }
    }
    for (const [category, minimum] of Object.entries(guards.categoryMinimums || {})) {
      const actual = categoryCounts[category] ?? 0;
      if (actual < minimum) errors.push(`guard: ${category} dropped to ${actual} (minimum ${minimum})`);
    }
  } else {
    warnings.push('catalog/guards.json missing — no loss guard enforced');
  }

  if (index.counts?.widgets !== widgets.length) {
    errors.push(`index count ${index.counts?.widgets} does not match ${widgets.length} widgets`);
  }
  if (index.counts?.katikati !== katikati) errors.push(`index KatiKati count ${index.counts?.katikati} does not match ${katikati}`);
  if (index.counts?.hosted !== hosted) errors.push(`index hosted count ${index.counts?.hosted} does not match ${hosted}`);
  if (index.counts?.official !== official) errors.push(`index official count ${index.counts?.official} does not match ${official}`);
  if (index.counts?.thumbnails !== thumbnails) errors.push(`index thumbnail count ${index.counts?.thumbnails} does not match ${thumbnails}`);
  const indexed = Object.fromEntries((index.categories || []).map(c => [c.name, c.count]));
  for (const category of CATEGORY_ORDER) {
    if ((indexed[category] || 0) !== categoryCounts[category]) {
      errors.push(`index category ${category} is ${indexed[category] || 0}, catalog has ${categoryCounts[category]}`);
    }
  }

  if (!Array.isArray(wallpapers.packs)) {
    errors.push('catalog/wallpapers.json: packs must be an array');
  } else {
    const packIds = new Set();
    for (const pack of wallpapers.packs) {
      if (!pack.id || !pack.name) errors.push('wallpapers: every pack needs id and name');
      if (pack.id && packIds.has(pack.id)) errors.push(`wallpapers: duplicate pack id ${pack.id}`);
      if (pack.id) packIds.add(pack.id);
      if (pack.downloadUrl && !httpsUrl(pack.downloadUrl)) errors.push(`wallpapers: ${pack.id} downloadUrl must be https`);
    }
  }

  const auditPath = path.join(ROOT, 'catalog', 'no-command-audit.json');
  if (await exists(auditPath)) {
    const audit = await readJSON(auditPath);
    const expected = widgets.filter(w => !w.command).length;
    if (audit.noCommand !== expected) errors.push(`audit covers ${audit.noCommand}, catalog has ${expected} widgets without a command`);
    const unaudited = (audit.entries || []).filter(e => !e.verdict || e.verdict === 'not-inspected');
    if (unaudited.length) errors.push(`${unaudited.length} widgets are unaudited`);
  } else {
    errors.push('catalog/no-command-audit.json missing');
  }

  for (const id of duplicates) errors.push(`duplicate id ${id}`);
  for (const category of CATEGORY_ORDER) {
    if (!categoryCounts[category]) warnings.push(`category ${category} has no widgets`);
  }

  console.log(`catalog: ${widgets.length} widgets · ${katikati} KatiKati · ${hosted} hosted · ${official} official`);
  console.log(`thumbnails: ${thumbnails}/${widgets.length} (${missingThumbs} missing)`);
  console.log('categories:', categoryCounts);
  console.log(`guards: ${(await exists(guardsPath)) ? 'enforced' : 'not configured'}`);
  if (warnings.length) {
    console.log('warnings:');
    for (const warning of warnings) console.log(`  · ${warning}`);
  }
  finish();
}

function finish() {
  if (errors.length) {
    console.error(`\n${errors.length} catalog error${errors.length === 1 ? '' : 's'}:`);
    for (const error of errors) console.error(`  · ${error}`);
    process.exitCode = 1;
    return;
  }
  console.log('\ncatalog valid.');
}

await main();
