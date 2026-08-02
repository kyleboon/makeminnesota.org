# Per-Space Detail Pages — Design

**Date:** 2026-08-02
**Status:** Approved design, pending implementation plan

## Goal

Give every entry in `_data/makers.yaml` its own page at a stable URL. This creates
shareable/linkable pages for each space, room to show the full data (cards truncate
features), and per-space SEO: real titles, meta descriptions, and schema.org
structured data.

## Decisions

| Question | Decision |
|---|---|
| Page generation | Custom Jekyll generator plugin (`_plugins/data_page_generator.rb`) |
| URL slugs | Auto-slugified from `name`; no new YAML field |
| Card linking | Card `h3` name links to the detail page; "Visit website →" stays external |
| Page content | All existing YAML data, fully rendered; no new fields |
| Structured data | Yes, now: `LocalBusiness` per page + `ItemList` on the homepage |

## URLs and slugs

- Pages live at `/spaces/<slug>/` (e.g. "Twin Cities Maker" → `/spaces/twin-cities-maker/`).
- The slug is `Jekyll::Utils.slugify(name)` (default mode). The Liquid `slugify`
  filter uses the same implementation, so card links built with
  `{{ space.name | slugify }}` match the generated URLs by construction — no slug
  is stored or passed between the two.
- Renaming a space changes its URL. Accepted trade-off; the site has no inbound
  deep links yet.
- `scripts/validate_data.rb` gains a collision check: if two names slugify to the
  same string, CI fails (otherwise one page would silently overwrite the other).
  The script will `require "jekyll"` and use `Jekyll::Utils.slugify` so the check
  can never drift from what the build does. The CI validate step becomes
  `bundle exec ruby scripts/validate_data.rb` so the gem is available.

## Generator plugin

`_plugins/data_page_generator.rb` — a `Jekyll::Generator` subclass, ~30 lines:

- Loops over `site.data["makers"]`.
- For each entry, creates a `Jekyll::PageWithoutAFile` at `spaces/<slug>/index.html`
  with page data:
  - `layout: "space"`
  - `title: <name>` (head.html renders "Name — Make Minnesota")
  - `description:` the entry's description, truncated to ~160 characters at a word
    boundary (head.html reads `page.description` for meta/OG tags)
  - `space:` the full YAML entry
  - `slug:` the computed slug
- All rendering lives in the layout; the plugin only wires data to pages.

## Page layout (`_layouts/space.html`)

Reuses the North Woods design system (`assets/css/main.css` custom properties).
The page root carries `data-group="<group>"` (looked up from
`site.data.categories[space.category].group`) so the existing per-group accent
variables apply.

Structure, top to bottom:

1. **Header** — dark forest band echoing the homepage hero: category badge
   (icon + label), the space name as `h1`, city line.
2. **Body** (paper background, single readable column):
   - Full description.
   - **Features** — complete list as pills; no "+N more" truncation. Omitted for
     the 2 entries without features.
   - **Access** — the `access` field, when present.
   - **Location** — the `location` field plus a Google Maps link:
     `https://www.google.com/maps/search/?api=1&query=<cgi_escape of "location, city, MN">`.
     Omitted when there is no `location`.
   - **Links row** — "Visit website →" (omitted for the 11 entries without one)
     and the existing social icons.
3. **More in this category** — up to 4 other spaces with the same `category`
   (data-file order, excluding the current page), rendered as compact cards
   linking to their detail pages. Section omitted when there are no others.
4. **← Back to the directory** link.

Meta tags, canonical URL, and OG/Twitter cards come free from the existing
`_includes/head.html` because the plugin sets `page.title` and `page.description`.
The shared `og-card.png` remains the social image for all pages.

## Structured data (JSON-LD)

- New include `_includes/jsonld-space.html`, rendered by `space.html`: a
  `schema.org/LocalBusiness` block with `name`, `description`, `url` (the page's
  canonical URL), `address` (`addressLocality` = city, `addressRegion` = "MN",
  `streetAddress` = location when present), `sameAs` (website + social URLs when
  present).
- `index.html` adds an `ItemList` JSON-LD block listing all detail-page URLs in
  order.
- All string values pass through Liquid's `jsonify` to guarantee valid JSON.
- `jekyll-sitemap` picks up the generated pages automatically.

## Card linking (`index.html`)

The card `h3` content becomes
`<a href="/spaces/{{ space.name | slugify }}/">{{ space.name }}</a>`.
Nothing else on the card changes — filter/search JS reads `data-*` attributes and
is untouched. New CSS gives the link the current heading color with an underline
on hover/focus, so cards look the same at rest.

## Deployment workflow change

`actions/jekyll-build-pages@v1` runs in a container that ignores `_plugins/`, so
the build job in `.github/workflows/jekyll.yml` changes to:

1. `actions/checkout@v4`
2. `ruby/setup-ruby@v1` with `bundler-cache: true` (Ruby version from `.ruby-version`)
3. `bundle exec ruby scripts/validate_data.rb`
4. `actions/configure-pages@v5`
5. `JEKYLL_ENV=production bundle exec jekyll build`
6. `actions/upload-pages-artifact@v3` (default path is `_site/`, unchanged)

The deploy job is unchanged. The `Gemfile` already declares `gem "jekyll"` and
`gem "jekyll-sitemap"`, so `bundler-cache` installs everything the build needs.

## Verification

- `bundle exec jekyll build` produces exactly 60 `spaces/*/index.html` files
  (count asserted manually during implementation).
- Spot-check in the browser: one full-data entry, one entry with no website, one
  entry with no features/location.
- Homepage card names navigate to the matching detail page.
- JSON-LD blocks parse as valid JSON and match the schema.org shapes.
- `validate_data.rb` still passes; a deliberate duplicate-slug test case fails it.

## Out of scope

- New YAML fields (photos, hours, pricing, long-form write-ups).
- Map view, shareable filter URLs, region filters (separate roadmap items).
- Redirects for future renames.
