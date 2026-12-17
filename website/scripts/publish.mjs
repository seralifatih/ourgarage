// Weekly guide publisher. Picks the next topic for today's slot from
// content/topic-queue.yml, runs every pre-publish check against its draft in
// content/drafts/, and publishes it only if all of them pass and auto_publish
// is on.
//
//   node scripts/publish.mjs                     today's slot (Istanbul time)
//   node scripts/publish.mjs --date 2026-12-19   pretend it's that day
//   node scripts/publish.mjs --lane A            force a lane, any day
//   node scripts/publish.mjs --plan              keyword clash check for every queued topic
//   node scripts/publish.mjs --queue <file>      use another queue file (tests)
//
// auto_publish is true in the queue file, so a plain local run publishes for
// real; use AUTO_PUBLISH=false to only check.
//
// AUTO_PUBLISH=true|false overrides auto_publish in the queue file. With it
// off a run stages the draft, builds, checks, then puts everything back:
// nothing changes on disk except dist/. If publishing itself fails partway,
// the queue, the log, the draft and the guide are restored before exiting.
//
// Exit codes: 0 = published, checked OK, or nothing to do; 1 = a check
// failed or the run broke.
import { spawnSync } from 'node:child_process';
import { appendFileSync, existsSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const DRAFTS = join(ROOT, 'content', 'drafts');
const GUIDES = join(ROOT, 'content', 'guides');
const LOG = join(ROOT, 'content', 'publish-log.csv');
const DIST = join(ROOT, 'dist');
const SITE = 'https://ourgarage.app';
const PROVIDER_TOKEN = '129194934';

const args = process.argv.slice(2);
const arg = (name) => {
  const i = args.indexOf(name);
  return i > -1 ? args[i + 1] : undefined;
};
// --queue lets a test run use a copy of the queue file.
const QUEUE = arg('--queue') ?? join(ROOT, 'content', 'topic-queue.yml');

// ---------------------------------------------------------------- queue file
// A small reader/writer for the queue's fixed shape (settings map + a list of
// flat topic maps), so there's no YAML dependency. Comments are kept.
// A scalar ("quoted" or bare) or a flat [a, b] list.
function value(raw) {
  const v = raw.trim();
  if (v.startsWith('[') && v.endsWith(']')) return v.slice(1, -1).split(',').map((s) => s.trim()).filter(Boolean);
  if (v.startsWith('"') && v.endsWith('"')) return v.slice(1, -1).replace(/\\"/g, '"');
  return v;
}

function readQueue() {
  const text = readFileSync(QUEUE, 'utf8').replace(/\r\n/g, '\n');
  const settings = {};
  const topics = [];
  let section = null;
  let current = null;
  for (const raw of text.split('\n')) {
    // Only whole-line comments: a value may contain " #".
    const line = raw;
    if (!line.trim() || line.trim().startsWith('#')) continue;
    if (/^settings:\s*$/.test(line)) { section = 'settings'; continue; }
    if (/^topics:\s*$/.test(line)) { section = 'topics'; continue; }
    const item = line.match(/^\s*-\s+(\w+):\s*(.*)$/);
    const pair = line.match(/^\s+(\w+):\s*(.*)$/);
    if (section === 'topics' && item) {
      current = { [item[1]]: value(item[2]) };
      topics.push(current);
    } else if (section === 'topics' && pair && current) {
      current[pair[1]] = value(pair[2]);
    } else if (section === 'settings' && pair) {
      settings[pair[1]] = value(pair[2]);
    }
  }
  for (const t of topics) t.status ||= 'planned';
  return { settings, topics };
}

function markPublished(slug, date) {
  const text = readFileSync(QUEUE, 'utf8');
  const nl = text.includes('\r\n') ? '\r\n' : '\n';
  const lines = text.split(/\r?\n/);
  const start = lines.findIndex((l) => new RegExp(`^\\s*-\\s+slug:\\s*${slug}\\s*$`).test(l));
  if (start < 0) throw new Error(`topic ${slug} not found in queue`);
  for (let i = start + 1; i < lines.length && !/^\s*-\s+/.test(lines[i]) && !/^\S/.test(lines[i]); i++) {
    if (/^\s+published:/.test(lines[i])) lines.splice(i--, 1);
  }
  for (let i = start + 1; i < lines.length && !/^\s*-\s+/.test(lines[i]) && !/^\S/.test(lines[i]); i++) {
    const m = lines[i].match(/^(\s+)status:/);
    if (m) {
      lines.splice(i, 1, `${m[1]}status: published`, `${m[1]}published: ${date}`);
      writeFileSync(QUEUE, lines.join(nl));
      return;
    }
  }
  throw new Error(`topic ${slug} has no status line`);
}

// ------------------------------------------------------------------- guides
function frontmatter(text) {
  const m = text.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n([\s\S]*)$/);
  return { fm: m?.[1] ?? '', body: m?.[2] ?? '' };
}
const field = (fm, name) => fm.match(new RegExp(`^${name}:[ \\t]*["']?(.*?)["']?[ \\t]*\\r?$`, 'm'))?.[1] || undefined;
const listField = (fm, name) => {
  const inline = fm.match(new RegExp(`^${name}:[ \\t]*\\[(.*)\\]`, 'm'))?.[1];
  if (inline !== undefined) return [...inline.matchAll(/"([^"]*)"|'([^']*)'/g)].map((m) => m[1] ?? m[2]);
  const block = fm.match(new RegExp(`^${name}:[ \\t]*\\r?\\n((?:[ \\t]+-.*\\r?\\n?)+)`, 'm'))?.[1] ?? '';
  return [...block.matchAll(/^[ \t]+-[ \t]*["']?(.*?)["']?[ \t]*\r?$/gm)].map((m) => m[1]);
};

function existingGuides(exclude) {
  return readdirSync(GUIDES)
    .filter((f) => f.endsWith('.md') && f !== `${exclude}.md`)
    .map((f) => {
      const text = readFileSync(join(GUIDES, f), 'utf8');
      const { fm } = frontmatter(text);
      return { slug: f.slice(0, -3), text, date: field(fm, 'publish_date'), keywords: listField(fm, 'keywords') };
    });
}

// Keyword normalisation for the clash check: same words in any order, with
// format words (printable, pdf, free…) and plurals ignored, and a few
// synonyms folded together. "printable car maintenance schedule by mileage"
// and "car maintenance schedule by mileage" are the same search intent.
const FILLER = new Set(['a', 'an', 'the', 'by', 'for', 'of', 'to', 'your', 'my', 'how', 'do', 'does', 'you', 'i', 'in', 'on', 'and', 'or', 'with']);
const FORMAT = new Set(['printable', 'pdf', 'free', 'download', 'downloadable', 'template', 'templates', 'form', 'excel', 'google', 'sheets']);
const SYNONYM = { vehicle: 'car', auto: 'car', automobile: 'car', preventative: 'preventive', spreadsheet: 'sheet', log: 'record', logbook: 'record', history: 'record', checklist: 'list', chart: 'schedule' };
function normKeyword(kw) {
  const words = kw.toLowerCase().split(/[^a-z0-9]+/).filter((w) => w && !FILLER.has(w) && !FORMAT.has(w))
    .map((w) => (w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.slice(0, -1) : w))
    .map((w) => SYNONYM[w] ?? w);
  return [...new Set(words)].sort().join(' ');
}

function clashes(topic, guides) {
  const problems = [];
  if (guides.some((g) => g.slug === topic.slug)) problems.push(`slug "${topic.slug}" already exists in content/guides`);
  const target = normKeyword(topic.keyword);
  for (const g of guides) {
    const hit = g.keywords.find((k) => normKeyword(k) === target);
    if (hit) problems.push(`keyword "${topic.keyword}" is already targeted by ${g.slug} ("${hit}")`);
  }
  return problems;
}

// ----------------------------------------------------------- content checks
// Numbers and claims that need a source: percentages, money, and wording
// that cites research. Each one has to sit in a paragraph that links out
// (https). A heuristic, not proof: a person still reviews every draft.
const CLAIM = [/\d[\d,.]*\s?%|\bpercent\b/i, /\$\s?\d/, /\d[\d,.]*\s?(¢|cents?\b)/i, /\b(stud(y|ies)|survey(ed|s)?|research(ers)? (shows?|finds?|found)|statistics?|according to|data (from|shows?)|reports? (by|from))\b/i];
function unsourcedClaims(text) {
  const { fm, body } = frontmatter(text);
  // Body paragraphs, plus every front matter line (title, description, tldr, FAQ, CTA).
  const units = [...body.split(/\r?\n\s*\r?\n/), ...fm.split(/\r?\n/).filter((l) => !/^\s*(keywords|related|publish_date|updated_date|campaign|og_image|src|width|height):/.test(l))];
  const out = [];
  for (const unit of units) {
    if (/^\s*\|/.test(unit) && /^\s*\|.*\|\s*$/m.test(unit)) {
      // Tables: check each row on its own.
      for (const row of unit.split(/\r?\n/)) if (CLAIM.some((re) => re.test(row)) && !/\]\(https:\/\//.test(row)) out.push(row.trim());
      continue;
    }
    if (CLAIM.some((re) => re.test(unit)) && !/\]\(https:\/\//.test(unit) && !/href="https:\/\//.test(unit)) out.push(unit.trim().slice(0, 160));
  }
  return out;
}

// A draft as it goes into content/guides: dated, with HTML comments (review
// notes) removed so none can reach the page source.
function asGuide(raw, date) {
  const text = raw.replace(/\r?\n?<!--[\s\S]*?-->/g, '');
  return /^publish_date:.*$/m.test(text)
    ? text.replace(/^publish_date:.*$/m, `publish_date: ${date}`)
    : text.replace(/^---\r?\n/, (m) => `${m}publish_date: ${date}\n`);
}

function run(cmd, cmdArgs, env = {}) {
  // One command string: npm is a .cmd on Windows, so it needs a shell, and the
  // arguments here are fixed (no user input).
  const r = spawnSync([cmd, ...cmdArgs].join(' '), { cwd: ROOT, shell: true, encoding: 'utf8', env: { ...process.env, ...env } });
  return { ok: r.status === 0, out: `${r.stdout ?? ''}${r.stderr ?? ''}` };
}

const decode = (s) => s.replace(/&#39;/g, "'").replace(/&quot;/g, '"').replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>');

function checkDraft(topic, date) {
  const results = [];
  const pass = (name, problems) => results.push({ name, problems });
  const draftPath = join(DRAFTS, `${topic.slug}.md`);
  const guides = existingGuides(topic.slug);
  const live = new Set(guides.filter((g) => g.date && g.date <= date).map((g) => g.slug));

  // 1. Slug and keyword don't clash with an existing guide.
  pass('1. No keyword or slug clash', clashes(topic, guides));

  const raw = readFileSync(draftPath, 'utf8');
  const { fm, body } = frontmatter(raw);
  const p2 = [], p3 = [], p4 = [], p5 = [], p6 = [];
  const mainKeyword = listField(fm, 'keywords')[0] ?? '';
  const title = field(fm, 'title') ?? '';
  if (topic.title_includes && !title.toLowerCase().includes(topic.title_includes.toLowerCase())) p2.push(`title "${title}" doesn't include "${topic.title_includes}" (title_includes in the queue)`);
  if (normKeyword(mainKeyword) !== normKeyword(topic.keyword)) p2.push(`draft's first keyword "${mainKeyword}" isn't the queue's target "${topic.keyword}"`);

  // Stage the draft as a guide dated today, then build exactly like production.
  const staged = join(GUIDES, `${topic.slug}.md`);
  if (existsSync(staged)) {
    pass('2. Title, description, H1, canonical', ['content/guides already has this slug; not staging']);
    return results;
  }
  const stagedText = asGuide(raw, date);
  writeFileSync(staged, stagedText);
  let html = '';
  let sitemap = '';
  try {
    const check = run('node', ['scripts/check-guides.mjs', '--only', topic.slug]);
    if (!check.ok) {
      const found = check.out.split('\n').filter((l) => l.trim().startsWith('- ')).map((l) => `check-guides: ${l.trim().slice(2)}`);
      p2.push(...(found.length ? found : [`check-guides failed:\n${check.out.split('\n').slice(-10).join('\n')}`]));
    }

    // Locally the provider token falls back to the known value; in CI it must
    // come from the same repo variable the Website deploy uses, so a missing
    // variable fails check 4 instead of passing here and breaking production.
    const pt = process.env.PUBLIC_APPSTORE_PT || (process.env.CI ? '' : PROVIDER_TOKEN);
    const build = run('npm', ['run', 'build'], { BUILD_DATE: date, SHOW_SCHEDULED: '', PUBLIC_APPSTORE_PT: pt });
    if (!build.ok) p5.push(`build failed:\n${build.out.split('\n').slice(-15).join('\n')}`);
    const page = join(DIST, 'guides', topic.slug, 'index.html');
    if (build.ok && !existsSync(page)) p5.push(`build has no ${topic.slug}/index.html (is publish_date ${date} in the future?)`);
    if (existsSync(page)) html = readFileSync(page, 'utf8');
    const sm = join(DIST, 'sitemap-0.xml');
    if (existsSync(sm)) sitemap = readFileSync(sm, 'utf8');
  } finally {
    rmSync(staged, { force: true });
  }

  // 2. Title, meta description, one H1, canonical.
  if (html) {
    const title = decode(html.match(/<title>([^<]*)<\/title>/)?.[1] ?? '');
    const desc = decode(html.match(/<meta name="description" content="([^"]*)"/)?.[1] ?? '');
    const canonical = html.match(/<link rel="canonical" href="([^"]+)"/)?.[1];
    const h1s = (html.match(/<h1[\s>]/g) ?? []).length;
    if (!title || title.length > 60) p2.push(`<title> is ${title.length} chars (want 1–60)`);
    if (desc.length < 70 || desc.length > 155) p2.push(`meta description is ${desc.length} chars (want 70–155)`);
    if (h1s !== 1) p2.push(`${h1s} <h1> elements (want 1)`);
    if (canonical !== `${SITE}/guides/${topic.slug}/`) p2.push(`canonical is ${canonical} (want ${SITE}/guides/${topic.slug}/)`);
    if (/<meta name="robots"[^>]*noindex/.test(html)) p2.push('page is noindex');
  }

  // 3. Internal links: landing, hub, 2+ related guides, and 2+ guides linking in.
  const landing = topic.landing || '/';
  if (!new RegExp(`\\]\\(${landing.replace(/\//g, '\\/')}\\)`).test(body)) p3.push(`no contextual link to the landing ${landing}`);
  const out = new Set([...body.matchAll(/\]\(\/guides\/([a-z0-9-]+)\/[^)]*\)/g)].map((m) => m[1]));
  if (topic.hub && !out.has(topic.hub)) p3.push(`no link to its hub /guides/${topic.hub}/`);
  if (topic.hub && !live.has(topic.hub)) p3.push(`hub ${topic.hub} isn't a published guide`);
  for (const s of [].concat(topic.must_link ?? [])) if (!out.has(s)) p3.push(`no link to /guides/${s}/ (must_link in the queue)`);
  const liveOut = [...out].filter((s) => live.has(s));
  if (liveOut.length < 2) p3.push(`${liveOut.length} links to published guides (want 2+)`);
  const inbound = guides.filter((g) => live.has(g.slug) && g.text.includes(`](/guides/${topic.slug}/`)).map((g) => g.slug);
  if (inbound.length < 2) p3.push(`${inbound.length} published guides link to it (want 2+): add one contextual link in each of two related guides`);

  // 4. CTA: topic-specific text, both boxes, App Store links tagged.
  if (!field(fm, 'cta_topic')) p4.push('no cta_topic');
  if (!field(fm, 'cta_body')) p4.push('no cta_body (topic-specific CTA text)');
  if (html) {
    if (!html.includes('class="cta cta-mid"')) p4.push('no mid-article CTA ([[cta]] after the short answer)');
    if (!html.includes('class="cta cta-end"')) p4.push('no end CTA');
    const store = [...html.matchAll(/href="(https:\/\/apps\.apple\.com[^"]+)"/g)].map((m) => decode(m[1]));
    if (!store.length) p4.push('no App Store link');
    for (const url of store) {
      const q = new URL(url).searchParams;
      if (q.get('pt') !== PROVIDER_TOKEN) p4.push(`App Store link without pt=${PROVIDER_TOKEN}: ${url}`);
      if (!q.get('ct')) p4.push(`App Store link without a ct campaign: ${url}`);
    }
  }

  // 5. In the sitemap (build success is checked above).
  if (html && !sitemap.includes(`<loc>${SITE}/guides/${topic.slug}/</loc>`)) p5.push('not in sitemap-0.xml');

  // Lane B: the printable or template has to exist and be linked.
  if (topic.lane === 'B') {
    const files = [...body.matchAll(/["(]\/downloads\/([^")\s]+)/g)].map((m) => m[1]);
    if (!files.length) p5.push('lane B: no link to a file in /downloads/');
    for (const f of files) if (!existsSync(join(ROOT, 'public', 'downloads', f))) p5.push(`lane B: /downloads/${f} is missing from public/downloads`);
  }

  // 6. No unsourced numbers or research claims, and no open review notes.
  for (const m of raw.matchAll(/<!--\s*(VERIFY|TODO|FIXME|CHECK)\b[\s\S]*?-->/gi)) p6.push(`open review note: ${m[0].slice(0, 120)}`);
  for (const c of unsourcedClaims(raw)) p6.push(`needs a source link or removal: "${c}"`);

  pass('2. Title, description, H1, canonical', p2);
  pass('3. Internal links', p3);
  pass('4. CTA and App Store link', p4);
  pass('5. Build, sitemap, downloads', p5);
  pass('6. No unsourced statistics or open review notes', p6);
  return results;
}

// ---------------------------------------------------------------------- run
function istanbulDate(d = new Date()) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Istanbul', year: 'numeric', month: '2-digit', day: '2-digit' }).format(d);
}

function summary(lines) {
  const text = lines.join('\n');
  console.log(text);
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${text}\n`);
}

function main() {
  const { settings, topics } = readQueue();

  if (args.includes('--plan')) {
    const guides = existingGuides();
    let bad = 0;
    for (const t of topics) {
      const problems = t.status === 'published' ? [] : clashes(t, guides);
      for (const o of topics) {
        if (o !== t && (o.slug === t.slug || normKeyword(o.keyword) === normKeyword(t.keyword))) problems.push(`duplicates queued topic ${o.slug}`);
      }
      const draft = existsSync(join(DRAFTS, `${t.slug}.md`)) ? 'draft ready' : 'no draft';
      console.log(`${problems.length ? 'CLASH' : 'ok   '} ${t.lane}  ${t.status.padEnd(18)} ${t.slug}  (${draft})`);
      for (const p of problems) console.log(`        - ${p}`);
      if (problems.length) bad++;
    }
    process.exit(bad ? 1 : 0);
  }

  const today = istanbulDate();
  const date = arg('--date') ?? today;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || Number.isNaN(Date.parse(`${date}T00:00:00Z`))) {
    console.error(`--date must be YYYY-MM-DD, got "${date}"`);
    process.exit(1);
  }
  const weekday = new Date(`${date}T12:00:00Z`).toLocaleDateString('en-US', { weekday: 'long', timeZone: 'UTC' }).toLowerCase();
  const lane = arg('--lane') ?? settings[weekday];
  const envAuto = process.env.AUTO_PUBLISH;
  const auto = (envAuto !== undefined && envAuto !== '' ? envAuto : settings.auto_publish) === 'true';
  const mode = auto ? 'AUTO_PUBLISH=true: publishes if every check passes' : 'AUTO_PUBLISH=false: checks only, nothing is published';

  // Production builds with today's date, so a future-dated publish wouldn't appear.
  if (auto && date > today) {
    console.error(`Won't publish with a future --date (${date}); today in Istanbul is ${today}.`);
    process.exit(1);
  }

  if (!lane) return summary([`${date} (${weekday}): no publishing slot today.`]);
  if ((settings.skip_dates ?? []).includes(date) && !arg('--lane')) return summary([`${date}: skipped (listed in skip_dates).`]);

  // Only planned topics publish; candidates (pending-serp-check) wait.
  const topic = topics.find((t) => t.lane === lane && t.status === 'planned');
  if (!topic) return summary([`${date}: lane ${lane} has no planned topics. Add or approve some in content/topic-queue.yml.`]);
  if (!existsSync(join(DRAFTS, `${topic.slug}.md`))) {
    summary([`${date}: lane ${lane} is up next with "${topic.slug}", but content/drafts/${topic.slug}.md doesn't exist yet. Nothing published.`]);
    process.exit(1);
  }

  const results = checkDraft(topic, date);
  const failed = results.filter((r) => r.problems.length);
  const lines = [`## ${date} · lane ${lane} · ${topic.slug}`, '', `Mode: ${mode}`, `Keyword: ${topic.keyword}`, ''];
  for (const r of results) {
    lines.push(`- ${r.problems.length ? 'FAIL' : 'pass'} ${r.name}`);
    for (const p of r.problems) lines.push(`    - ${p}`);
  }

  if (failed.length) {
    lines.push('', `Not published: ${failed.length} check(s) failed. The draft stays in content/drafts/.`);
    summary(lines);
    process.exit(1);
  }
  const url = `${SITE}/guides/${topic.slug}/`;
  if (!auto) {
    lines.push('', `All checks passed. With AUTO_PUBLISH=true this would publish ${url}`);
    return summary(lines);
  }

  // Publish: move the draft into the collection, dated today. All or nothing:
  // if any step throws, every file goes back to how it was, so the draft stays
  // a draft, the topic stays planned and the log gets no row.
  const draftPath = join(DRAFTS, `${topic.slug}.md`);
  const guidePath = join(GUIDES, `${topic.slug}.md`);
  const raw = readFileSync(draftPath, 'utf8');
  const queueBefore = readFileSync(QUEUE);
  const logBefore = existsSync(LOG) ? readFileSync(LOG) : null;
  try {
    const dated = asGuide(raw, date);
    markPublished(topic.slug, date);
    writeFileSync(guidePath, dated);
    if (logBefore === null) writeFileSync(LOG, 'date,url,keyword,lane\n');
    appendFileSync(LOG, `${date},${url},"${topic.keyword.replace(/"/g, '""')}",${lane}\n`);
    rmSync(draftPath);
  } catch (err) {
    // Each restore runs even if another fails; the draft and guide go first.
    const restore = [
      ['draft', () => writeFileSync(draftPath, raw)],
      ['guide', () => rmSync(guidePath, { force: true })],
      ['queue', () => writeFileSync(QUEUE, queueBefore)],
      ['log', () => (logBefore === null ? rmSync(LOG, { force: true }) : writeFileSync(LOG, logBefore))],
    ];
    const notRestored = [];
    for (const [name, undo] of restore) {
      try {
        undo();
      } catch (e) {
        notRestored.push(`${name} (${e.message})`);
      }
    }
    lines.push('', `Not published: ${err.message}.`);
    lines.push(notRestored.length
      ? `Could not put back: ${notRestored.join('; ')}. Check these files before the next run.`
      : 'Everything was put back; the draft stays in content/drafts/.');
    summary(lines);
    process.exit(1);
  }
  lines.push('', `Published ${url}`, '', 'Request indexing in Google Search Console for:', url);
  summary(lines);
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `published=${url}\n`);
}

main();
