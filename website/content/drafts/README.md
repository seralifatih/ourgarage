# Drafts

Finished, reviewed guides waiting for their slot. `scripts/publish.mjs` takes
`<slug>.md` from here when the topic comes up in `content/topic-queue.yml`,
checks it, and moves it to `content/guides/` dated the day it publishes.

A draft is written like any guide (same front matter, `[[cta]]` after the
short answer), except that `publish_date` is set by the publisher. Lane B
drafts link their printable or template from `/downloads/`, and the file must
already be in `public/downloads/`.

Before a draft can publish, two published guides need one contextual link to
`/guides/<slug>/`. Add those links ahead of time: links to a guide that isn't
live yet render as plain text until it is.

This folder isn't part of the site build.
