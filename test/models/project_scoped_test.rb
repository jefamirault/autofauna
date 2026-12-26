require "test_helper"

# Model-level backstop for #140: whichever path assigns a raw *_id (form, JSON, a future
# API), a record can't point at another project's record.
class ProjectScopedTest < ActiveSupport::TestCase
  test "sensor zone and sensor type must be in the sensor's project" do
    sensor = Sensor.new(project: projects(:two), name: "S", zone: zones(:one), sensor_type: sensor_types(:one))
    assert_not sensor.valid?
    assert sensor.errors.added?(:zone, :different_project)
    assert sensor.errors.added?(:sensor_type, :different_project)

    sensor.zone = zones(:zone_p2)
    sensor.sensor_type = sensor_types(:sensor_type_p2)
    assert sensor.valid?
  end

  test "location, tank, recipe source, recipe batch and plant reject foreign associations" do
    assert_not Location.new(project: projects(:two), name: "L", zone: zones(:one)).valid?
    assert_not Tank.new(project: projects(:two), name: "T", location: locations(:one)).valid?
    assert_not RecipeSource.new(project: projects(:two), name: "R", tank: tanks(:one)).valid?
    assert_not RecipeBatch.new(project: projects(:two), recipe: recipes(:grow), tds: 100).valid?
    assert_not Plant.new(project: projects(:two), name: "P", uid: 99, location: locations(:one)).valid?
    assert_not Plant.new(project: projects(:two), name: "P", uid: 99, recipe: recipes(:grow)).valid?
  end

  test "recipe ingredient source must be in the recipe's project" do
    recipe = recipes(:recipe_p2)
    assert_not recipe.recipe_ingredients.build(recipe_source: recipe_sources(:ro_water)).valid?
    assert recipe.recipe_ingredients.build(recipe_source: recipe_sources(:source_p2)).valid?
  end

  test "the error message is translated" do
    sensor = Sensor.new(project: projects(:two), zone: zones(:one), sensor_type: sensor_types(:sensor_type_p2))
    sensor.valid?
    assert_includes sensor.errors.full_messages, "Zone must belong to this project"
    I18n.with_locale(:es) do
      sensor.valid?
      assert_includes sensor.errors[:zone], "debe pertenecer a este proyecto"
    end
  end
end
