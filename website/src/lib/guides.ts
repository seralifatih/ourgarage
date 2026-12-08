import { getCollection, type CollectionEntry } from 'astro:content';
import { SHOW_SCHEDULED, appStoreUrl, isoDate, today } from '../site';

export type Guide = CollectionEntry<'guides'>;

export function isPublished(g: Guide): boolean {
  return isoDate(g.data.publish_date) <= today();
}

/** Guides that go into this build, newest first. Future-dated ones are left out entirely. */
export async function getGuides(): Promise<Guide[]> {
  const all = await getCollection('guides');
  return all
    .filter((g) => SHOW_SCHEDULED || isPublished(g))
    .sort((a, b) => b.data.publish_date.valueOf() - a.data.publish_date.valueOf());
}

export function guideUrl(slug: string): string {
  return `/guides/${slug}/`;
}

/** Slug prefixes left out of a guide's default campaign code. */
const CAMPAIGN_PREFIX = /^(how-often-to-(change-|replace-)?|how-long-do-|how-long-can-you-go-)/;

/**
 * Longest campaign code. `seo-` + code + `-m` then stays within 30
 * characters, the shorter of the two limits Apple's docs give for `ct`.
 */
const MAX_CAMPAIGN_CODE = 24;

/** Where a campaign link sits, as the suffix App Analytics reports it under. */
export type CtaPlacement = 'm' | 'e' | 'q';

/** The App Store link for one CTA placement on a guide. */
export function guideStoreUrl(code: string, placement: CtaPlacement): string {
  return appStoreUrl(`seo-${code}-${placement}`);
}

/**
 * Every guide's campaign code (scheduled ones included, so a clash shows up
 * before either guide is live). Throws if a code is too long or shared, since
 * either would make App Analytics report two guides as one, or drop the link.
 */
export async function campaignCodes(): Promise<Map<string, string>> {
  const codes = new Map<string, string>();
  const owners = new Map<string, string>();
  for (const g of await getCollection('guides')) {
    const code = g.data.campaign ?? g.id.replace(CAMPAIGN_PREFIX, '').replace(/-last$/, '');
    if (code.length > MAX_CAMPAIGN_CODE) {
      throw new Error(`Guide "${g.id}": campaign code "${code}" is over ${MAX_CAMPAIGN_CODE} characters. Set a shorter \`campaign\` in its frontmatter.`);
    }
    const other = owners.get(code);
    if (other) throw new Error(`Guides "${other}" and "${g.id}" share the campaign code "${code}". Set \`campaign\` on one of them.`);
    owners.set(code, g.id);
    codes.set(g.id, code);
  }
  return codes;
}

/** CTA sentence for guides without a `cta_body`. */
const DEFAULT_CTA_BODY = 'Set it once by date, mileage, or both, and log each service as you go.';

/** The CTA sentence for a guide: its `cta_body` or the default, plus the free-tier line unless `cta_free` is false. */
export function ctaBody(data: { cta_body?: string; cta_free: boolean }): string {
  const body = data.cta_body ?? DEFAULT_CTA_BODY;
  return data.cta_free ? `${body} Free for one car.` : body;
}

/**
 * The CTA box. `qrSvg` is a QR code for the `-q` link, shown only to desktop
 * visitors (see `.cta-qr` in global.css), who can't install from a computer.
 */
export function ctaHtml(code: string, topic: string, body: string, position: 'mid' | 'end', qrSvg: string): string {
  const href = guideStoreUrl(code, position === 'mid' ? 'm' : 'e');
  const qrHref = guideStoreUrl(code, 'q');
  return `<aside class="cta cta-${position}" aria-label="Get the app">
  <img src="/icon-96.png" width="48" height="48" alt="" loading="lazy">
  <div class="cta-text">
    <p class="cta-title">Get reminders for ${escapeHtml(topic)} in OurGarage</p>
    <p class="cta-body">${escapeHtml(body)}</p>
    <a class="cta-btn" href="${escapeHtml(href)}" rel="noopener">Download on the App Store</a>
  </div>
  <a class="cta-qr" href="${escapeHtml(qrHref)}" rel="noopener" aria-label="OurGarage on the App Store (QR code to scan with your iPhone)">
    <span class="cta-qr-code" aria-hidden="true">${qrSvg}</span>
    <span class="cta-qr-caption">Scan with your iPhone camera</span>
  </a>
</aside>`;
}

/**
 * Finishes a guide's rendered HTML:
 * - `[[cta]]` on its own line becomes the mid-article CTA box.
 * - Links to guides not in this build are unwrapped to plain text, so a guide
 *   can link ahead to one scheduled for later; the link appears once that
 *   guide is published and the daily rebuild runs.
 */
export function finishGuideHtml(html: string, code: string, topic: string, body: string, qrSvg: string, liveSlugs: Set<string>): string {
  let out = html.replace(/<p>\s*\[\[cta\]\]\s*<\/p>/g, () => ctaHtml(code, topic, body, 'mid', qrSvg));
  out = out.replace(
    /<a href="\/guides\/([a-z0-9-]+)\/?(#[^"]*)?"[^>]*>([\s\S]*?)<\/a>/g,
    (match, target: string, _hash, text: string) => (liveSlugs.has(target) ? match : text),
  );
  return out;
}

/**
 * A FAQ answer from frontmatter as HTML: escaped, with `[text](https://…)`
 * or `[text](/path)` turned into a link. Used both on the page and in the
 * FAQPage JSON-LD, so the visible answer and the structured one have the same
 * text. Site paths stay relative on the page; pass `origin` (the JSON-LD
 * does) to make them absolute. As in finishGuideHtml, a link to a guide not
 * in `liveSlugs` becomes plain text. Anything else, `//host` and `/\host`
 * included (browsers read both as another host), stays as literal text.
 */
export function faqAnswerHtml(answer: string, liveSlugs: Set<string>, origin = ''): string {
  return escapeHtml(answer).replace(
    /\[([^\]]+)\]\((https:\/\/[^\s)]+|\/(?![/\\])[^\s)]*)\)/g,
    (_m, text: string, href: string) => {
      if (!href.startsWith('/')) return `<a href="${href}" rel="noopener">${text}</a>`;
      const guide = href.match(/^\/guides\/([a-z0-9-]+)\/?(?:[?#]|$)/)?.[1];
      if (guide && !liveSlugs.has(guide)) return text;
      return `<a href="${origin}${href}">${text}</a>`;
    },
  );
}

export function escapeHtml(s: string): string {
  return s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);
}

/** Rough reading time at ~230 wpm, from the rendered HTML. */
export function readingMinutes(html: string): number {
  const words = html.replace(/<[^>]+>/g, ' ').split(/\s+/).filter(Boolean).length;
  return Math.max(1, Math.round(words / 230));
}
