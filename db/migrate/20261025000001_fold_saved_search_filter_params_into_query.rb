# Issue #102: a saved search is now just its query string (filters and sort live in it as
# loc= / recipe= / is:due / order: terms). Rewrites each legacy filter_params URL query into
# query_term, then drops the column. Self-contained on purpose — mirrors
# PlantSearchQuery.from_params without depending on app code.
class FoldSavedSearchFilterParamsIntoQuery < ActiveRecord::Migration[8.0]
  class SavedSearch < ActiveRecord::Base
    self.table_name = "saved_searches"
  end

  DISPLAY_MODES = %w[location recipe].freeze

  def up
    SavedSearch.where.not(filter_params: [nil, ""]).find_each do |ss|
      params = Rack::Utils.parse_nested_query(ss.filter_params.sub(/\A\?/, ""))
      terms = []
      text = params.dig("q", "name_or_location_name_cont").to_s.strip
      text = ss.query_term.to_s.strip if text.empty?
      terms << text if text.present?
      terms << facet(Array(params["locations"]), "locations", ss.project_id, "loc")
      terms << facet(Array(params["recipes"]), "recipes", ss.project_id, "recipe")
      terms << "is:due" if params["hide_scheduled"] == "true"
      terms << "include:snoozed" if params["show_snoozed"] == "true"
      terms << "order:#{params['display']}" if DISPLAY_MODES.include?(params["display"])
      ss.update_columns(query_term: terms.compact_blank.join(" "))
    end
    remove_column :saved_searches, :filter_params
  end

  def down
    add_column :saved_searches, :filter_params, :text
  end

  private

  def facet(ids, table, project_id, key)
    real = ids.reject { |id| id == "none" }.map(&:to_i)
    names = real.any? ? select_values(<<~SQL.squish) : []
      SELECT name FROM #{table} WHERE project_id = #{project_id.to_i} AND id IN (#{real.join(',')})
    SQL
    names << nil if ids.include?("none")
    clause = names.map { |name| term(key, name) }
    clause.size > 1 ? "(#{clause.join(' or ')})" : clause.first
  end

  def term(key, name)
    value = name.to_s.downcase.delete('"')
    return "#{key}:none" if value.blank?
    value.match?(/[\s()]/) ? %(#{key}="#{value}") : "#{key}=#{value}"
  end
end
