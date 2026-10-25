# Server-side helpers for the plants index query language (issue #102). The query itself is
# parsed and evaluated client-side (app/javascript/plant_search.js); the server only needs the
# display mode for the first render and a way to turn pre-#102 URLs into a query string.
module PlantSearchQuery
  DISPLAY_MODES = %w[watering location recipe].freeze

  module_function

  # Display mode from the last `order:` / `sort:` / `display:` term (mirrors displayMode in JS).
  def display_mode(query)
    mode = query.to_s.scan(/(?:^|\s)(?:order|sort|display):(\w+)/i).flatten.last&.downcase
    DISPLAY_MODES.include?(mode) ? mode : "watering"
  end

  # The term that selects exactly `name` (mirrors termFor in JS): loc=bedroom, loc="living room".
  def term(key, name)
    value = name.to_s.downcase.delete('"')
    return "#{key}:none" if value.blank?
    value.match?(/[\s()]/) ? %(#{key}="#{value}") : "#{key}=#{value}"
  end

  # Query string for an index request: `search=` as-is, otherwise built from the legacy params
  # (q[name_or_location_name_cont], locations[], recipes[], display, hide_scheduled,
  # show_snoozed) so old bookmarks and redirects keep working.
  def from_params(params, project)
    return params[:search].to_s if params.key?(:search)

    terms = []
    text = params.dig(:q, :name_or_location_name_cont).to_s.strip
    terms << text if text.present?
    terms << facet(Array(params[:locations]), project.locations, "loc")
    terms << facet(Array(params[:recipes]), project.recipes, "recipe")
    terms << "is:due" if params[:hide_scheduled] == "true"
    terms << "include:snoozed" if params[:show_snoozed] == "true"
    terms << "order:#{params[:display]}" if DISPLAY_MODES.include?(params[:display]) && params[:display] != "watering"
    terms.compact_blank.join(" ")
  end

  def facet(ids, scope, key)
    names = scope.where(id: ids.reject { |id| id == "none" }).pluck(:name)
    names << nil if ids.include?("none")
    clause = names.map { |name| term(key, name) }
    clause.size > 1 ? "(#{clause.join(' or ')})" : clause.first
  end
end
