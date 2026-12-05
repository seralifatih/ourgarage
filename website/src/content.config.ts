import { defineCollection } from 'astro:content';
import { glob } from 'astro/loaders';
import { z } from 'astro/zod';

const guides = defineCollection({
  loader: glob({ pattern: '*.md', base: './content/guides' }),
  schema: z.object({
    title: z.string().max(70),
    /** Optional <title> override, used as-is (no " | OurGarage" suffix). Keeps the SERP title short while the H1 stays descriptive. */
    meta_title: z.string().max(60).optional(),
    /** Optional 2–4 takeaways shown in an "In short" box above the answer. */
    tldr: z.array(z.string()).min(2).max(4).optional(),
    description: z.string().min(70).max(160),
    publish_date: z.coerce.date(),
    updated_date: z.coerce.date().optional(),
    keywords: z.array(z.string()).min(1),
    /** Slugs shown in the "Related guides" box; only published ones render. */
    related: z.array(z.string()).default([]),
    /** Short label for the CTA, e.g. "oil changes" → "Get reminders for oil changes". */
    cta_topic: z.string(),
    /**
     * Optional CTA sentence about this guide's topic, replacing the generic
     * one. "Free for one car." is always added after it. Only claim what the
     * app does; say "with Premium" for household sharing or more than one car.
     */
    cta_body: z.string().max(170).optional(),
    /** Set false to leave out "Free for one car." when cta_body is about a Premium feature. */
    cta_free: z.boolean().default(true),
    /**
     * Short code for this guide's App Store campaign links (`seo-<code>-m`,
     * `-e`, `-q`). Defaults to the slug without its "how-often-to-change-"
     * style prefix; set it when that is still longer than 24 characters.
     * Never change it once published, or App Analytics splits the history.
     */
    campaign: z.string().regex(/^[a-z0-9-]+$/).max(24).optional(),
    /** Optional share image (a path under public/) replacing the site-wide og.png for this guide. */
    og_image: z.object({ src: z.string().startsWith('/'), width: z.number().int(), height: z.number().int(), alt: z.string() }).optional(),
    faq: z.array(z.object({ q: z.string(), a: z.string() })).default([]),
  }),
});

export const collections = { guides };
