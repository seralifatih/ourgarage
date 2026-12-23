// Checks guides against the on-page rules in content/keywords.md.
//
//   npm run check            unpublished guides only (publish_date after today, UTC)
//   npm run check -- --all   every guide
//   npm run check -- --only <slug>   one guide, whatever its date (used by publish.mjs)
//
// Exits 1 if any guide fails. Rules that live guides predate (TL;DR, meta
// title, 4–8 links) are only enforced on unpublished guides unless --all.
import { existsSync, readdirSync, readFileSync } from 'node:fs';

const all = process.argv.includes('--all');
const onlyAt = process.argv.indexOf('--only');
const only = onlyAt > -1 ? process.argv[onlyAt + 1] : undefined;
const dir = new URL('../content/guides/', import.meta.url);
// Same override as site.ts, so `BUILD_DATE=… npm run check` matches that build.
const today = process.env.BUILD_DATE || new Date().toISOString().slice(0, 10);
const slugs = new Set(readdirSync(dir).filter((f) => f.endsWith('.md')).map((f) => f.slice(0, -3)));
// Drafts waiting in content/drafts/, and topics planned in the queue whose
// draft isn't written yet, are valid link targets: a link to one renders as
// plain text until it publishes (see finishGuideHtml).
const draftsDir = new URL('../content/drafts/', import.meta.url);
const drafts = new Set(existsSync(draftsDir) ? readdirSync(draftsDir).filter((f) => f.endsWith('.md') && f !== 'README.md').map((f) => f.slice(0, -3)) : []);
const queueFile = new URL('../content/topic-queue.yml', import.meta.url);
if (existsSync(queueFile)) {
  for (const block of readFileSync(queueFile, 'utf8').split(/^\s*-\s+slug:/m).slice(1)) {
    const slug = block.match(/^\s*(\S+)/)?.[1];
    if (slug && /^\s+status:\s*planned\s*$/m.test(block)) drafts.add(slug);
  }
}

const PILLARS = new Set(['car-maintenance-schedule-by-mileage']);

const BANNED = [
  /in today's fast-paced world/i, /let's dive in/i, /\bdive into\b/i, /\bunlock/i, /\bharness/i, /\bdelve/i,
  /\bseamless/i, /\brobust\b/i, /\bpowerful\b/i, /cutting-edge/i, /game-changer/i, /it's important to note/i,
  /whether you're a/i, /\bembark/i, /\belevate/i, /\bnavigate the\b/i, /\bin conclusion\b/i, /—/,
];

// A one-line scalar field; [ \t] so an empty value can't swallow the next line.
const field = (fm, name) => fm.match(new RegExp(`^${name}:[ \\t]*["']?(.*?)["']?[ \\t]*\\r?$`, 'm'))?.[1] || undefined;

let failed = 0;
for (const slug of [...slugs].sort()) {
  const text = readFileSync(new URL(`${slug}.md`, dir), 'utf8');
  const [, fm = '', body = ''] = text.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n([\s\S]*)$/) ?? [];
  const date = field(fm, 'publish_date');
  if (!date) {
    console.log(`FAIL ?           ${slug}\n       - no publish_date`);
    failed++;
    continue;
  }
  if (only ? slug !== only : !all && !(date > today)) continue;

  const problems = [];
  const title = field(fm, 'title') ?? '';
  const meta = field(fm, 'meta_title');
  const desc = field(fm, 'description') ?? '';
  if (!meta) problems.push('no meta_title');
  else if (meta.length > 60) problems.push(`meta_title is ${meta.length} chars (max 60)`);
  if (desc.length > 155) problems.push(`description is ${desc.length} chars (max 155)`);
  if (!/^tldr:/m.test(fm)) problems.push('no tldr');
  if (!/^faq:/m.test(fm)) problems.push('no faq');

  if (!/^<p class="answer">/m.test(body)) problems.push('no <p class="answer"> block');
  if (!/^\[\[cta\]\]\s*$/m.test(body)) problems.push('no [[cta]] line');

  // First keyword, inline ["a", …] or block "- a".
  const kw = (fm.match(/^keywords:[ \t]*(?:\[[ \t]*|\r?\n[ \t]+-[ \t]*)["']?([^"'\r\n,\]]+)/m)?.[1] ?? '').trim().toLowerCase();
  if (!kw) problems.push('no keywords');
  const first100 = body.replace(/<[^>]+>/g, ' ').split(/\s+/).filter(Boolean).slice(0, 100).join(' ').toLowerCase();
  // tldr as a block list or inline ["…", "…"].
  const tldr = (fm.match(/^tldr:[ \t]*(\[.*\]|\r?\n(?:[ \t]+-.*\r?\n?)+)/m)?.[1] ?? '').toLowerCase();
  // Every content word of the main keyword appears near the top (word order and hyphens may differ).
  const words100 = new Set(`${tldr} ${first100}`.split(/[^a-z0-9']+/));
  const STOP = new Set(['how', 'long', 'often', 'do', 'does', 'to', 'a', 'the', 'is', 'of', 'for', 'should', 'you', 'i', 'my']);
  const missing = kw.split(/[^a-z0-9']+/).filter((w) => w && !STOP.has(w) && !words100.has(w));
  if (missing.length) problems.push(`main keyword "${kw}" not in TL;DR or first 100 words (missing: ${missing.join(', ')})`);

  const links = [...body.matchAll(/\]\(\/guides\/([a-z0-9-]+)\/[^)]*\)/g)].map((m) => m[1]);
  const unique = new Set(links);
  if (unique.has(slug)) problems.push('links to itself');
  for (const l of unique) if (!slugs.has(l) && !drafts.has(l)) problems.push(`links to missing guide "${l}"`);
  // The schedule guide is the hub of the cluster and links to every interval guide.
  const maxLinks = PILLARS.has(slug) ? 30 : 8;
  if (unique.size < 4 || unique.size > maxLinks) problems.push(`${unique.size} distinct internal links (want 4–${maxLinks})`);

  const h2s = [...body.matchAll(/^## (.+)$/gm)].map((m) => m[1]);
  if (!h2s.some((h) => h.trim().endsWith('?'))) problems.push('no question-style H2');

  for (const img of body.match(/<img[^>]*>/g) ?? []) {
    for (const attr of ['alt="', 'width="', 'height="']) if (!img.includes(attr)) problems.push(`image without ${attr.slice(0, -2)}: ${img.slice(0, 60)}`);
  }

  for (const re of BANNED) if (re.test(text)) problems.push(`banned phrase ${re}`);

  const words = body.replace(/<[^>]+>/g, ' ').split(/\s+/).filter(Boolean).length;
  if (title.length > 70) problems.push(`title is ${title.length} chars`);

  const status = problems.length ? 'FAIL' : 'ok  ';
  console.log(`${status} ${date}  ${slug}  (${words} words, ${unique.size} links)`);
  for (const p of problems) console.log(`       - ${p}`);
  if (problems.length) failed++;
}
if (only && !slugs.has(only)) {
  console.error(`No guide "${only}" in content/guides.`);
  process.exit(1);
}
if (failed) {
  console.error(`\n${failed} guide(s) need fixes.`);
  process.exit(1);
}
