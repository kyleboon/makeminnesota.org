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
