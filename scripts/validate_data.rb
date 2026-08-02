#!/usr/bin/env ruby
# Validates _data/*.yaml so bad entries fail CI instead of silently
# rendering broken cards or overwriting detail pages.
# Run from the repo root: bundle exec ruby scripts/validate_data.rb

require "yaml"
require "jekyll" # for Jekyll::Utils.slugify — must match what the build uses

errors = []

makers = YAML.load_file("_data/makers.yaml")
categories = YAML.load_file("_data/categories.yaml")
groups = YAML.load_file("_data/groups.yaml")

group_ids = groups.map { |g| g["id"] }

# Every category must point at a real filter group.
categories.each do |slug, cat|
  unless group_ids.include?(cat["group"])
    errors << "categories.yaml: '#{slug}' points at unknown group '#{cat["group"]}'"
  end
  %w[label icon].each do |field|
    errors << "categories.yaml: '#{slug}' is missing '#{field}'" unless cat[field]
  end
end

# Every maker needs the fields the cards render from, and a known category.
seen_names = Hash.new(0)
makers.each_with_index do |m, i|
  label = m["name"] || "entry ##{i + 1}"
  %w[name category city description].each do |field|
    errors << "makers.yaml: #{label} is missing '#{field}'" unless m[field]
  end
  if m["category"] && !categories.key?(m["category"])
    errors << "makers.yaml: #{label} has unknown category '#{m["category"]}' (add it to categories.yaml)"
  end
  if m["website"] && m["website"] !~ %r{\Ahttps?://}
    errors << "makers.yaml: #{label} has a malformed website '#{m["website"]}'"
  end
  seen_names[m["name"]] += 1 if m["name"]
end

seen_names.select { |_, count| count > 1 }.each do |name, count|
  errors << "makers.yaml: '#{name}' appears #{count} times — remove the duplicate"
end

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

if errors.empty?
  puts "OK: #{makers.size} makers, #{categories.size} categories, #{groups.size} groups — all valid."
else
  errors.each { |e| warn "ERROR: #{e}" }
  abort "#{errors.size} data validation error(s)."
end
