# Per-Space Detail Pages Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Generate one detail page per entry in `_data/makers.yaml` at `/spaces/<slug>/`, linked from the directory cards, with JSON-LD structured data.

**Architecture:** A custom Jekyll generator plugin (`_plugins/data_page_generator.rb`) creates a `PageWithoutAFile` per YAML entry using a new `space` layout. Slugs are `Jekyll::Utils.slugify(name)` on the Ruby side and `{{ name | slugify }}` in Liquid — the same implementation, so links and pages agree by construction. GitHub Pages must build with `bundle exec jekyll build` (the hosted `actions/jekyll-build-pages` builder ignores `_plugins/`), so the workflow switches to `ruby/setup-ruby`.

**Tech Stack:** Jekyll 4.4.1 (see `Gemfile.lock`, committed), Ruby 3.4.2 (`.ruby-version`), plain Liquid templates, vanilla CSS. No new gems, no JS changes.

**Spec:** `docs/superpowers/specs/2026-08-02-per-space-detail-pages-design.md`

## Global Constraints

- URL scheme is exactly `/spaces/<slug>/` where slug = `Jekyll::Utils.slugify(name)` (default mode).
- No new gems; no new YAML fields in `_data/makers.yaml`.
- All styling uses existing North Woods custom properties from `assets/css/main.css` (`--forest`, `--birch`, `--paper`, `--accent`, `--accent-ink`, `--line`, `--bark-soft`, `--radius*`, `--shadow*`, `--font-display`, `--font-body`). No new hex colors except values already present in the file.
- Every build/verify command runs from the repo root with `bundle exec`.
- Data facts the tests rely on (current as of writing): 60 makers total; "Twin Cities Maker (The Hack Factory)" → slug `twin-cities-maker-the-hack-factory` (full data); "Duluth Forging Community" → `duluth-forging-community` (no `website`); "NorthStar Forge" → `northstar-forge` (no `location`); "Maker Faire Rochester" → `maker-faire-rochester` (only entry in its category → no related section); "Northern Clay Center" → `northern-clay-center` (ceramics_studio has 14 entries → related section caps at 4).
- Commit after every task. Do NOT push — the user pushes when ready.

---

### Task 1: Switch the Pages workflow to a real Jekyll build

`actions/jekyll-build-pages@v1` runs in a container that ignores `_plugins/`, so nothing later in this plan would deploy. Switch to `ruby/setup-ruby` + `bundle exec` first so every subsequent commit stays deployable. `ruby/setup-ruby` reads `.ruby-version` automatically; `bundler-cache: true` runs `bundle install` and caches gems (requires `Gemfile.lock` committed — it is).

**Files:**
- Modify: `.github/workflows/jekyll.yml:20-31`

**Interfaces:**
- Produces: CI build step `bundle exec jekyll build` with `JEKYLL_ENV=production`; validate step `bundle exec ruby scripts/validate_data.rb` (Task 2 relies on the bundle context to `require "jekyll"`).

- [ ] **Step 1: Replace the build job steps**

In `.github/workflows/jekyll.yml`, replace this block:

```yaml
    steps:
      - name: Checkout
        uses: actions/checkout@v4
      - name: Validate data files
        run: ruby scripts/validate_data.rb
      - name: Setup Pages
        uses: actions/configure-pages@v5
      - name: Build with Jekyll
        uses: actions/jekyll-build-pages@v1
        with:
          source: ./
          destination: ./_site
      - name: Upload artifact
        uses: actions/upload-pages-artifact@v3
```

with:

```yaml
    steps:
      - name: Checkout
        uses: actions/checkout@v4
      - name: Setup Ruby
        uses: ruby/setup-ruby@v1
        with:
          bundler-cache: true
      - name: Validate data files
        run: bundle exec ruby scripts/validate_data.rb
      - name: Setup Pages
        uses: actions/configure-pages@v5
      - name: Build with Jekyll
        run: bundle exec jekyll build
        env:
          JEKYLL_ENV: production
      - name: Upload artifact
        uses: actions/upload-pages-artifact@v3
```

(`actions/upload-pages-artifact@v3` defaults to uploading `_site/`, which is where `jekyll build` writes — no `with:` needed.)

- [ ] **Step 2: Verify the workflow YAML parses and the local build still works**

Run: `ruby -ryaml -e 'YAML.load_file(".github/workflows/jekyll.yml"); puts "yaml ok"'`
Expected: `yaml ok`

Run: `bundle exec jekyll build`
Expected: ends with `done in X.XXX seconds.`, no errors.

- [ ] **Step 3: Commit**

```bash
git add .github/workflows/jekyll.yml
git commit -m "ci: build with bundle exec jekyll build so _plugins/ run on Pages"
```

---

### Task 2: Slug-collision check in validate_data.rb

Two names that slugify to the same string would generate the same `/spaces/<slug>/` page and the second would silently overwrite the first. Fail CI instead. Use `Jekyll::Utils.slugify` itself so the check can never drift from what the build does.

**Files:**
- Modify: `scripts/validate_data.rb`

**Interfaces:**
- Consumes: `bundle exec` context from Task 1 (the `jekyll` gem is in the bundle).
- Produces: build-time guarantee that `Jekyll::Utils.slugify(name)` is unique and non-empty across all makers — Tasks 3 and 6 rely on this.

- [ ] **Step 1: Write the failing test**

The test: a scratch copy of `_data` with two names that slugify identically must make the script exit nonzero. Run it now to prove the current script does NOT catch this:

```bash
TMP=$(mktemp -d) && cp -r _data "$TMP/_data" && cat >> "$TMP/_data/makers.yaml" <<'EOF'

- name: "Twin Cities Maker: The Hack Factory"
  category: "makerspace"
  city: "Minneapolis"
  description: "Slug collision test entry."
EOF
(cd "$TMP" && BUNDLE_GEMFILE="$OLDPWD/Gemfile" bundle exec ruby "$OLDPWD/scripts/validate_data.rb")
echo "exit: $?"
```

Expected (current behavior — this is the failure we're fixing): `OK: 61 makers, ...` and `exit: 0`. The colon-name and the paren-name are different strings (so the existing duplicate-name check passes) but both slugify to `twin-cities-maker-the-hack-factory`.

Keep `$TMP` around for Step 4.

- [ ] **Step 2: Implement the check**

In `scripts/validate_data.rb`, change the header comment and requires from:

```ruby
#!/usr/bin/env ruby
# Validates _data/*.yaml so bad entries fail CI instead of silently
# rendering broken cards. Run from the repo root: ruby scripts/validate_data.rb

require "yaml"
```

to:

```ruby
#!/usr/bin/env ruby
# Validates _data/*.yaml so bad entries fail CI instead of silently
# rendering broken cards or overwriting detail pages.
# Run from the repo root: bundle exec ruby scripts/validate_data.rb

require "yaml"
require "jekyll" # for Jekyll::Utils.slugify — must match what the build uses
```

Then insert this block immediately after the existing duplicate-name check (the `seen_names.select { ... }` block) and before the `if errors.empty?` line:

```ruby
# Each maker becomes a page at /spaces/<slug>/ (see _plugins/data_page_generator.rb).
# Colliding slugs would make one page silently overwrite the other.
seen_slugs = Hash.new { |h, k| h[k] = [] }
makers.each do |m|
  next unless m["name"]
  slug = Jekyll::Utils.slugify(m["name"])
  if slug.nil? || slug.empty?
    errors << "makers.yaml: '#{m["name"]}' produces an empty URL slug"
  else
    seen_slugs[slug] << m["name"]
  end
end
seen_slugs.select { |_, names| names.size > 1 }.each do |slug, names|
  errors << "makers.yaml: #{names.map { |n| "'#{n}'" }.join(" and ")} both slugify to '#{slug}' — rename one"
end
```

- [ ] **Step 3: Run against real data — must still pass**

Run: `bundle exec ruby scripts/validate_data.rb`
Expected: `OK: 60 makers, 18 categories, 8 groups — all valid.` exit 0.

- [ ] **Step 4: Re-run the collision test — must now fail**

```bash
(cd "$TMP" && BUNDLE_GEMFILE="$OLDPWD/Gemfile" bundle exec ruby "$OLDPWD/scripts/validate_data.rb")
echo "exit: $?"
rm -rf "$TMP"
```

Expected: `ERROR: makers.yaml: 'Twin Cities Maker (The Hack Factory)' and 'Twin Cities Maker: The Hack Factory' both slugify to 'twin-cities-maker-the-hack-factory' — rename one`, then `1 data validation error(s).` and `exit: 1`.

- [ ] **Step 5: Commit**

```bash
git add scripts/validate_data.rb
git commit -m "feat: validate slug uniqueness for upcoming detail pages"
```

---

### Task 3: Generator plugin and space layout

The plugin wires data to pages; ALL rendering lives in `_layouts/space.html`. The layout gets complete markup here (styling arrives in Task 4 — unstyled but semantic HTML is fine and testable).

**Files:**
- Create: `_plugins/data_page_generator.rb`
- Create: `_layouts/space.html`
- Modify: `_includes/head.html:5` (escape page descriptions — they now carry arbitrary YAML text)

**Interfaces:**
- Consumes: slug uniqueness guaranteed by Task 2; `_data/categories.yaml` lookups (`group`/`label`/`icon`) as used in `index.html:30-33`.
- Produces: pages at `/spaces/<slug>/` with `page.space` (the raw YAML entry hash), `page.slug` (string), `page.title` (name), `page.description` (≤160-char summary). Task 5's include reads `page.space` and `page.url`. Task 6 links to these URLs. CSS classes used (Task 4 styles them): `.space-hero`, `.space-badge`, `.space-city`, `.space-body`, `.space-description`, `.space-section`, `.space-features`, `.space-access`, `.space-location`, `.space-map-link`, `.space-links`, `.space-related`, `.space-related-list`, `.space-related-city`, `.space-back`, plus reused `.visit` and `.social-links`.

- [ ] **Step 1: Write the failing test**

```bash
bundle exec jekyll build && ls _site/spaces 2>/dev/null | wc -l
```

Expected: build succeeds and the count is `0` (or `ls` errors: `No such file or directory`) — no detail pages exist yet.

- [ ] **Step 2: Create the plugin**

Create `_plugins/data_page_generator.rb`:

```ruby
# Generates one page per entry in _data/makers.yaml at /spaces/<slug>/.
# Slugs come from Jekyll::Utils.slugify(name) — the same implementation
# behind Liquid's `slugify` filter, so links built in templates with
# {{ space.name | slugify }} always match these URLs.
#
# Requires a real `bundle exec jekyll build`; the hosted
# actions/jekyll-build-pages builder ignores _plugins/.

module MakeMinnesota
  class SpacePageGenerator < Jekyll::Generator
    safe true

    def generate(site)
      site.data["makers"].each do |space|
        slug = Jekyll::Utils.slugify(space["name"])
        page = Jekyll::PageWithoutAFile.new(site, site.source, "spaces/#{slug}", "index.html")
        page.data["layout"] = "space"
        page.data["title"] = space["name"]
        page.data["description"] = summarize(space["description"])
        page.data["space"] = space
        page.data["slug"] = slug
        site.pages << page
      end
    end

    private

    # Meta descriptions should fit ~160 chars, cut at a word boundary.
    def summarize(text)
      clean = text.to_s.gsub(/\s+/, " ").strip
      return clean if clean.length <= 160

      "#{clean[0, 160].sub(/\s+\S*\z/, "")}…"
    end
  end
end
```

- [ ] **Step 3: Create the layout**

Create `_layouts/space.html`:

```html
---
layout: base
---
{% assign space = page.space %}
{% assign cat = site.data.categories[space.category] %}
{% assign group = cat.group | default: "makerspaces" %}
{% assign label = cat.label | default: space.category %}
{% assign icon = cat.icon | default: "•" %}
<article data-group="{{ group }}">
    <header class="space-hero">
        <span class="space-badge"><span class="ico" aria-hidden="true">{{ icon }}</span>{{ label }}</span>
        <h1>{{ space.name }}</h1>
        {% if space.city %}<p class="space-city"><span aria-hidden="true">📍</span>{{ space.city }}</p>{% endif %}
    </header>
    <div class="space-body">
        <p class="space-description">{{ space.description | strip_newlines | strip }}</p>

        {% if space.features %}
        <section class="space-section">
            <h2>What you'll find</h2>
            <ul class="space-features">
                {% for feature in space.features %}
                <li>{{ feature }}</li>
                {% endfor %}
            </ul>
        </section>
        {% endif %}

        {% if space.access %}
        <section class="space-section">
            <h2>Access</h2>
            <p class="space-access">{{ space.access }}</p>
        </section>
        {% endif %}

        {% if space.location %}
        <section class="space-section">
            <h2>Location</h2>
            {% capture maps_query %}{{ space.location }}, {{ space.city }}, MN{% endcapture %}
            <p class="space-location">{{ space.location }}</p>
            <a class="space-map-link" href="https://www.google.com/maps/search/?api=1&query={{ maps_query | cgi_escape }}" target="_blank" rel="noopener">Open in Google Maps →</a>
        </section>
        {% endif %}

        {% if space.website or space.social %}
        <div class="space-links">
            {% if space.website %}
            <a class="visit" href="{{ space.website }}" target="_blank" rel="noopener">Visit website →</a>
            {% endif %}
            {% if space.social %}
            <span class="social-links">
                {% if space.social.facebook %}<a href="{{ space.social.facebook }}" target="_blank" rel="noopener" title="Facebook" aria-label="Facebook">FB</a>{% endif %}
                {% if space.social.instagram %}<a href="{{ space.social.instagram }}" target="_blank" rel="noopener" title="Instagram" aria-label="Instagram">IG</a>{% endif %}
                {% if space.social.youtube %}<a href="{{ space.social.youtube }}" target="_blank" rel="noopener" title="YouTube" aria-label="YouTube">YT</a>{% endif %}
                {% if space.social.twitter %}<a href="{{ space.social.twitter }}" target="_blank" rel="noopener" title="Twitter" aria-label="Twitter">TW</a>{% endif %}
                {% if space.social.linkedin %}<a href="{{ space.social.linkedin }}" target="_blank" rel="noopener" title="LinkedIn" aria-label="LinkedIn">LI</a>{% endif %}
            </span>
            {% endif %}
        </div>
        {% endif %}

        {% assign same_cat = site.data.makers | where: "category", space.category %}
        {% assign related = "" | split: "" %}
        {% for other in same_cat %}{% if other.name != space.name %}{% assign related = related | push: other %}{% endif %}{% endfor %}
        {% if related.size > 0 %}
        <section class="space-section space-related">
            <h2>More in {{ label }}</h2>
            <ul class="space-related-list">
                {% for other in related limit: 4 %}
                <li><a href="/spaces/{{ other.name | slugify }}/">{{ other.name }}</a>{% if other.city %}<span class="space-related-city">{{ other.city }}</span>{% endif %}</li>
                {% endfor %}
            </ul>
        </section>
        {% endif %}

        <p class="space-back"><a href="/">← Back to the directory</a></p>
    </div>
</article>
```

- [ ] **Step 4: Escape meta descriptions in head.html**

Detail-page descriptions come from free-form YAML and could contain `"`, which would break the `content="..."` attributes. In `_includes/head.html`, change:

```liquid
    {% assign page_description = page.description | default: site.description %}
```

to:

```liquid
    {% assign page_description = page.description | default: site.description | escape %}
```

- [ ] **Step 5: Build and verify pages generate correctly**

```bash
bundle exec jekyll build && ls _site/spaces | wc -l
```

Expected: `60`

```bash
grep -o "<title>[^<]*</title>" _site/spaces/twin-cities-maker-the-hack-factory/index.html
grep -c "Open in Google Maps" _site/spaces/twin-cities-maker-the-hack-factory/index.html
grep -q 'class="visit"' _site/spaces/duluth-forging-community/index.html && echo "FAIL: visit link present" || echo "ok: no visit link"
grep -q "Open in Google Maps" _site/spaces/northstar-forge/index.html && echo "FAIL: location present" || echo "ok: no location section"
grep -q "More in" _site/spaces/maker-faire-rochester/index.html && echo "FAIL: related present" || echo "ok: no related section"
grep -c "space-related-list" _site/spaces/northern-clay-center/index.html
grep -c '<a href="/spaces/' _site/spaces/northern-clay-center/index.html
```

Expected, in order:
- `<title>Twin Cities Maker (The Hack Factory) — Make Minnesota</title>`
- `1`
- `ok: no visit link`
- `ok: no location section`
- `ok: no related section`
- `1`
- `4` (related list capped at 4)

- [ ] **Step 6: Verify validate_data.rb still passes**

Run: `bundle exec ruby scripts/validate_data.rb`
Expected: `OK: 60 makers, 18 categories, 8 groups — all valid.`

- [ ] **Step 7: Commit**

```bash
git add _plugins/data_page_generator.rb _layouts/space.html _includes/head.html
git commit -m "feat: generate per-space detail pages at /spaces/<slug>/"
```

---

### Task 4: Detail page styling

Style the `.space-*` classes with the North Woods system. The header echoes the homepage hero (same gradient + values already in `main.css`); section headings are small-caps in the group's `--accent-ink`; the links row reuses the card's `.visit`/`.social-links` styles by extending their selectors.

**Files:**
- Modify: `assets/css/main.css` (extend `.card-links .visit` / `.social-links` selectors; append a new "Space detail pages" section before the `/* 404 page */` section)

**Interfaces:**
- Consumes: class names produced by Task 3 (see Task 3's Produces list); existing custom properties and the `[data-group]` → `--accent`/`--accent-ink` mechanism (`main.css:50-66`).
- Produces: nothing later tasks depend on.

- [ ] **Step 1: Extend the shared link styles to .space-links**

In `assets/css/main.css`, make these four selector changes (exact old → new):

`.card-links .visit {` → `.card-links .visit, .space-links .visit {`

`.card-links .visit:hover { text-decoration: none; opacity: 0.8; }` → `.card-links .visit:hover, .space-links .visit:hover { text-decoration: none; opacity: 0.8; }`

`.card-links .social-links {` → `.card-links .social-links, .space-links .social-links {`

`.card-links .social-links a {` → `.card-links .social-links a, .space-links .social-links a {`

`.card-links .social-links a:hover {` → `.card-links .social-links a:hover, .space-links .social-links a:hover {`

- [ ] **Step 2: Add the detail-page section**

Insert this block into `assets/css/main.css` immediately before the `/* =============================================================\n   404 page` comment block:

```css
/* =============================================================
   Space detail pages (/spaces/<slug>/)
   ============================================================= */
.space-hero {
    /* same dusk-glow treatment as the homepage hero, shorter */
    background:
        linear-gradient(180deg, rgba(221, 138, 58, 0) 60%, rgba(221, 138, 58, 0.10) 82%, rgba(221, 138, 58, 0.26) 100%),
        radial-gradient(120% 90% at 50% -20%, #2b543c 0%, var(--forest) 55%, var(--forest-deep) 100%);
    color: var(--birch);
    text-align: center;
    padding: 3rem 1.5rem 3.5rem;
}
.space-hero h1 {
    color: var(--birch);
    font-size: clamp(1.9rem, 5vw, 2.8rem);
    font-weight: 600;
    margin-bottom: 0.3rem;
}
.space-badge {
    display: inline-flex;
    align-items: center;
    gap: 0.4rem;
    background: rgba(255, 253, 246, 0.12);
    border: 1px solid rgba(255, 253, 246, 0.22);
    color: var(--birch);
    font-size: 0.72rem;
    font-weight: 800;
    text-transform: uppercase;
    letter-spacing: 0.06em;
    padding: 0.28rem 0.7rem;
    border-radius: 999px;
    margin-bottom: 1rem;
}
.space-badge .ico { font-size: 0.95rem; }
.space-city {
    display: inline-flex;
    align-items: center;
    gap: 0.3rem;
    font-weight: 700;
    color: rgba(246, 239, 225, 0.85);
}

.space-body {
    max-width: 44rem;
    margin: 0 auto;
    padding: 2.5rem 1.5rem 4rem;
}
.space-description {
    font-size: 1.05rem;
    line-height: 1.7;
}
.space-section { margin-top: 2rem; }
.space-section h2 {
    font-family: var(--font-body);
    font-size: 0.85rem;
    font-weight: 800;
    text-transform: uppercase;
    letter-spacing: 0.08em;
    color: var(--accent-ink);
    margin-bottom: 0.6rem;
}
.space-features {
    display: flex;
    flex-wrap: wrap;
    gap: 0.4rem;
    list-style: none;
}
.space-features li {
    background: var(--paper);
    color: var(--bark);
    padding: 0.25rem 0.75rem;
    border-radius: 999px;
    font-size: 0.85rem;
    font-weight: 600;
    border: 1px solid var(--line);
}
.space-access {
    background: color-mix(in srgb, var(--amber) 14%, var(--paper));
    border-radius: var(--radius-sm);
    padding: 0.7rem 0.9rem;
    color: var(--forest);
}
.space-location { margin-bottom: 0.4rem; }
.space-map-link {
    font-weight: 800;
    color: var(--accent-ink);
}
.space-map-link:hover { text-decoration: none; opacity: 0.8; }

.space-links {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    margin-top: 2rem;
    padding-top: 1.2rem;
    border-top: 1px solid var(--line);
}

.space-related-list {
    list-style: none;
    display: grid;
    gap: 0.5rem;
}
.space-related-list a { font-weight: 700; }
.space-related-city {
    color: var(--bark-soft);
    font-size: 0.85rem;
    margin-left: 0.5rem;
}
.space-back { margin-top: 2.5rem; }
.space-back a { font-weight: 800; }
```

- [ ] **Step 3: Build and eyeball**

```bash
bundle exec jekyll build
```

Expected: clean build. Then serve and check three pages in a browser (or with the Playwright tools if available):

```bash
bundle exec jekyll serve --detach
```

Visit `http://localhost:4000/spaces/twin-cities-maker-the-hack-factory/` (full data — hero band, lake-blue accents, feature pills, amber access box, maps link, website + socials, 4 related links), `http://localhost:4000/spaces/duluth-forging-community/` (no website — socials absent too, so no links row), `http://localhost:4000/spaces/northern-clay-center/` (terracotta ceramics accent on headings). Confirm nothing looks broken on a ~375px-wide viewport.

Then stop the server: `pkill -f "jekyll serve" || true`

- [ ] **Step 4: Commit**

```bash
git add assets/css/main.css
git commit -m "feat: style space detail pages with North Woods system"
```

---

### Task 5: JSON-LD structured data

`LocalBusiness` per detail page, `ItemList` on the homepage. All values pass through `jsonify` so quoting is always valid JSON.

**Files:**
- Create: `_includes/jsonld-space.html`
- Modify: `_layouts/space.html` (add include after `</article>`)
- Modify: `index.html` (add ItemList block after the closing `</script>` of the filter script)

**Interfaces:**
- Consumes: `page.space` and `page.url` from Task 3's generated pages; `site.url` from `_config.yml` (`https://www.makeminnesota.org`).
- Produces: nothing later tasks depend on.

- [ ] **Step 1: Write the failing test**

Save this check as it will be used again in Step 5 — it extracts every JSON-LD block and parses it:

```bash
bundle exec jekyll build && bundle exec ruby -rjson -e '
files = ["_site/index.html", "_site/spaces/twin-cities-maker-the-hack-factory/index.html", "_site/spaces/northstar-forge/index.html", "_site/spaces/duluth-forging-community/index.html"]
files.each do |f|
  blocks = File.read(f).scan(%r{<script type="application/ld\+json">(.*?)</script>}m)
  abort "#{f}: no JSON-LD found" if blocks.empty?
  blocks.each { |(b)| JSON.parse(b) }
  puts "#{f}: #{blocks.size} valid JSON-LD block(s)"
end
'
```

Expected: FAIL with `_site/index.html: no JSON-LD found`.

- [ ] **Step 2: Create the LocalBusiness include**

Create `_includes/jsonld-space.html`:

```html
{% assign space = page.space %}
{% assign same_as = "" | split: "" %}
{% if space.website %}{% assign same_as = same_as | push: space.website %}{% endif %}
{% if space.social %}{% for pair in space.social %}{% assign same_as = same_as | push: pair[1] %}{% endfor %}{% endif %}
<script type="application/ld+json">
{
  "@context": "https://schema.org",
  "@type": "LocalBusiness",
  "name": {{ space.name | jsonify }},
  "description": {{ space.description | strip_newlines | strip | jsonify }},
  "url": {{ page.url | absolute_url | jsonify }},
  "address": {
    "@type": "PostalAddress",
    {% if space.location %}"streetAddress": {{ space.location | jsonify }},{% endif %}
    "addressLocality": {{ space.city | jsonify }},
    "addressRegion": "MN"
  }{% if same_as.size > 0 %},
  "sameAs": {{ same_as | jsonify }}{% endif %}
}
</script>
```

- [ ] **Step 3: Include it from the space layout**

In `_layouts/space.html`, change:

```html
</article>
```

to:

```html
</article>
{% include jsonld-space.html %}
```

- [ ] **Step 4: Add the ItemList to the homepage**

In `index.html`, immediately after the final `</script>` line (the filter script), add:

```html
<script type="application/ld+json">
{
  "@context": "https://schema.org",
  "@type": "ItemList",
  "itemListElement": [
    {% for space in site.data.makers %}
    {
      "@type": "ListItem",
      "position": {{ forloop.index }},
      "name": {{ space.name | jsonify }},
      "url": {{ space.name | slugify | prepend: "/spaces/" | append: "/" | absolute_url | jsonify }}
    }{% unless forloop.last %},{% endunless %}
    {% endfor %}
  ]
}
</script>
```

- [ ] **Step 5: Run the test — must pass**

Re-run the Step 1 command.
Expected:

```
_site/index.html: 1 valid JSON-LD block(s)
_site/spaces/twin-cities-maker-the-hack-factory/index.html: 1 valid JSON-LD block(s)
_site/spaces/northstar-forge/index.html: 1 valid JSON-LD block(s)
_site/spaces/duluth-forging-community/index.html: 1 valid JSON-LD block(s)
```

(These four cover: ItemList; full data; no `location` → no `streetAddress`; no `website`/`social` → no `sameAs`.)

Also spot-check shapes:

```bash
grep -o '"@type": "LocalBusiness"' _site/spaces/twin-cities-maker-the-hack-factory/index.html
grep -o '"url": "https://www.makeminnesota.org/spaces/twin-cities-maker-the-hack-factory/"' _site/spaces/twin-cities-maker-the-hack-factory/index.html
grep -c '"@type": "ListItem"' _site/index.html
```

Expected: the LocalBusiness line, the url line, and `60`.

- [ ] **Step 6: Commit**

```bash
git add _includes/jsonld-space.html _layouts/space.html index.html
git commit -m "feat: add LocalBusiness and ItemList JSON-LD"
```

---

### Task 6: Link directory cards to detail pages

The card `h3` name becomes an internal link. Filter/search JS reads `data-*` attributes on `.card` and is untouched. New CSS keeps cards visually identical at rest (link inherits heading color; underline appears on hover/focus).

**Files:**
- Modify: `index.html:37`
- Modify: `assets/css/main.css` (after the `.card h3` rule)

**Interfaces:**
- Consumes: `/spaces/<slug>/` URLs from Task 3; slug uniqueness from Task 2.
- Produces: nothing later tasks depend on.

- [ ] **Step 1: Write the failing test**

```bash
bundle exec jekyll build && grep -c '<h3><a href="/spaces/' _site/index.html
```

Expected: `0` (grep exits 1 — no card links yet).

- [ ] **Step 2: Link the card names**

In `index.html`, change:

```html
        <h3>{{ space.name }}</h3>
```

to:

```html
        <h3><a href="/spaces/{{ space.name | slugify }}/">{{ space.name }}</a></h3>
```

- [ ] **Step 3: Style the link**

In `assets/css/main.css`, change:

```css
.card h3 {
    font-size: 1.25rem;
    font-weight: 600;
    margin-bottom: 0.2rem;
}
```

to:

```css
.card h3 {
    font-size: 1.25rem;
    font-weight: 600;
    margin-bottom: 0.2rem;
}
.card h3 a { color: inherit; }
.card h3 a:hover,
.card h3 a:focus-visible {
    text-decoration: underline;
    text-decoration-color: var(--accent-ink);
}
```

- [ ] **Step 4: Run the test — must pass**

```bash
bundle exec jekyll build && grep -c '<h3><a href="/spaces/' _site/index.html
```

Expected: `60`

- [ ] **Step 5: Commit**

```bash
git add index.html assets/css/main.css
git commit -m "feat: link directory card names to detail pages"
```

---

### Task 7: End-to-end verification

Prove every card link resolves to a real page, sitemap coverage, and per-page metadata — the spec's full verification list.

**Files:**
- None modified (verification only; fix-forward if anything fails).

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: Clean build**

```bash
rm -rf _site && bundle exec jekyll build && ls _site/spaces | wc -l
```

Expected: `60`

- [ ] **Step 2: Every maker has a page; every page is in the sitemap**

```bash
bundle exec ruby -ryaml -rjekyll -e '
makers = YAML.load_file("_data/makers.yaml")
missing = makers.map { |m| Jekyll::Utils.slugify(m["name"]) }.reject { |s| File.exist?("_site/spaces/#{s}/index.html") }
abort "missing pages: #{missing.join(", ")}" unless missing.empty?
puts "all #{makers.size} detail pages exist"
'
grep -c "/spaces/" _site/sitemap.xml
```

Expected: `all 60 detail pages exist`, then `60`.

- [ ] **Step 3: Metadata spot-check**

```bash
grep -o '<link rel="canonical" href="[^"]*"' _site/spaces/duluth-forging-community/index.html
grep -o '<meta name="description" content="[^"]*"' _site/spaces/duluth-forging-community/index.html
```

Expected: canonical `https://www.makeminnesota.org/spaces/duluth-forging-community/`; a non-empty description ending within ~160 characters.

- [ ] **Step 4: Validation still green**

```bash
bundle exec ruby scripts/validate_data.rb
```

Expected: `OK: 60 makers, 18 categories, 8 groups — all valid.`

- [ ] **Step 5: Browser pass**

```bash
bundle exec jekyll serve --detach
```

Click a card name on `http://localhost:4000/` → lands on the matching detail page; use the "← Back to the directory" link; check one related-space link navigates correctly. Then:

```bash
pkill -f "jekyll serve" || true
```

- [ ] **Step 6: Report**

No commit needed unless fixes were made. Summarize results; remind the user that nothing has been pushed and pushing `main` will deploy via the updated workflow.
