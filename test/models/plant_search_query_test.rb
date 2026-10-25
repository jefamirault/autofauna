require "test_helper"

class PlantSearchQueryTest < ActiveSupport::TestCase
  setup do
    @project = projects(:one)
  end

  def query(params)
    PlantSearchQuery.from_params(ActionController::Parameters.new(params), @project)
  end

  test "search param is used as-is" do
    assert_equal "pothos loc=bedroom", query(search: "pothos loc=bedroom", display: "location")
  end

  test "legacy params become a query string" do
    q = query(q: { name_or_location_name_cont: "pothos" },
              locations: [locations(:two).id.to_s, "none"],
              recipes: [recipes(:grow).id.to_s],
              hide_scheduled: "true", show_snoozed: "true", display: "location")
    assert_equal 'pothos (loc=bedroom or loc:none) recipe="3-1-2 grow" is:due include:snoozed order:location', q
  end

  test "legacy facet ignores other projects' ids" do
    assert_equal "", query(locations: [locations(:location_p2).id.to_s])
  end

  test "watering display is the default and not emitted" do
    assert_equal "", query(display: "watering")
  end

  test "term quotes names with spaces" do
    assert_equal 'loc="living room"', PlantSearchQuery.term("loc", "Living Room")
    assert_equal "loc:none", PlantSearchQuery.term("loc", nil)
  end

  test "display mode comes from the last order term" do
    assert_equal "watering", PlantSearchQuery.display_mode("pothos")
    assert_equal "recipe", PlantSearchQuery.display_mode("order:location x sort:recipe")
    assert_equal "watering", PlantSearchQuery.display_mode("order:nonsense")
    assert_equal "watering", PlantSearchQuery.display_mode("reorder:location")
  end
end
