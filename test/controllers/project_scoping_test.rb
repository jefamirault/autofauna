require "test_helper"
require "tempfile"

# Cross-tenant mass-assignment (issue #140). Signed in as users(:two), whose current
# project is projects(:two); every *_one / un-suffixed fixture belongs to projects(:one).
#
# A crafted form that names projects(:one) — as project_id, or through a foreign id
# like zone_id / recipe_id / plant_id — must never create or move a record into
# projects(:one), nor make a projects(:two) record point at one of its records. The
# request either lands in the user's own project or fails (422 / not-found redirect).
class ProjectScopingTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:two)
    @mine = projects(:two)
    @theirs = projects(:one)
  end

  # Sensors

  test "sensor create ignores another project's project_id" do
    assert_no_difference -> { @theirs.sensors.count } do
      assert_difference -> { @mine.sensors.count }, 1 do
        post sensors_url, params: { sensor: { name: "Injected", project_id: @theirs.id,
          zone_id: zones(:zone_p2).id, sensor_type_id: sensor_types(:sensor_type_p2).id } }
      end
    end
  end

  test "sensor create rejects another project's zone and sensor type" do
    assert_no_difference -> { Sensor.count } do
      post sensors_url, params: { sensor: { name: "Injected", zone_id: zones(:one).id,
        sensor_type_id: sensor_types(:one).id } }
    end
    assert_response :unprocessable_entity
  end

  test "sensor update cannot move it or point it at another project's records" do
    sensor = sensors(:sensor_p2)
    patch sensor_url(sensor), params: { sensor: { project_id: @theirs.id, zone_id: zones(:one).id,
      sensor_type_id: sensor_types(:one).id } }
    sensor.reload
    assert_equal @mine.id, sensor.project_id
    assert_nil sensor.zone_id
    assert_equal sensor_types(:sensor_type_p2).id, sensor.sensor_type_id
  end

  # Zones

  test "zone create ignores another project's project_id" do
    assert_no_difference -> { @theirs.zones.count } do
      assert_difference -> { @mine.zones.count }, 1 do
        post zones_url, params: { zone: { name: "Injected", project_id: @theirs.id } }
      end
    end
  end

  test "zone update cannot move it into another project" do
    patch zone_url(zones(:zone_p2)), params: { zone: { project_id: @theirs.id } }
    assert_equal @mine.id, zones(:zone_p2).reload.project_id
  end

  # Sensor types

  test "sensor type create ignores another project's project_id" do
    assert_no_difference -> { @theirs.sensor_types.count } do
      assert_difference -> { @mine.sensor_types.count }, 1 do
        post sensor_types_url, params: { sensor_type: { name: "Injected", project_id: @theirs.id } }
      end
    end
  end

  test "sensor type update cannot move it into another project" do
    patch sensor_type_url(sensor_types(:sensor_type_p2)), params: { sensor_type: { project_id: @theirs.id } }
    assert_equal @mine.id, sensor_types(:sensor_type_p2).reload.project_id
  end

  # Locations

  test "location create ignores another project's project_id" do
    assert_no_difference -> { @theirs.locations.count } do
      assert_difference -> { @mine.locations.count }, 1 do
        post locations_url, params: { location: { name: "Injected", project_id: @theirs.id } }
      end
    end
  end

  test "location create rejects another project's zone" do
    assert_no_difference -> { Location.count } do
      post locations_url, params: { location: { name: "Injected", zone_id: zones(:one).id } }
    end
    assert_response :unprocessable_entity
  end

  test "location update cannot move it or point it at another project's zone" do
    location = locations(:location_p2)
    patch location_url(location), params: { location: { project_id: @theirs.id, zone_id: zones(:one).id } }
    location.reload
    assert_equal @mine.id, location.project_id
    assert_nil location.zone_id
  end

  # Tanks

  test "tank create ignores another project's project_id" do
    assert_no_difference -> { @theirs.tanks.count } do
      assert_difference -> { @mine.tanks.count }, 1 do
        post tanks_url, params: { tank: { name: "Injected", project_id: @theirs.id } }
      end
    end
  end

  test "tank create rejects another project's location" do
    assert_no_difference -> { Tank.count } do
      post tanks_url, params: { tank: { name: "Injected", location_id: locations(:one).id } }
    end
    assert_response :unprocessable_entity
  end

  test "tank update cannot move it or point it at another project's location" do
    tank = tanks(:tank_p2)
    patch tank_url(tank), params: { tank: { project_id: @theirs.id, location_id: locations(:one).id } }
    tank.reload
    assert_equal @mine.id, tank.project_id
    assert_equal locations(:location_p2).id, tank.location_id
  end

  # Recipes

  test "recipe create ignores another project's project_id" do
    assert_no_difference -> { @theirs.recipes.count } do
      assert_difference -> { @mine.recipes.count }, 1 do
        post recipes_url, params: { recipe: { name: "Injected", project_id: @theirs.id } }
      end
    end
  end

  test "recipe create rejects another project's source as an ingredient" do
    assert_no_difference -> { Recipe.count } do
      post recipes_url, params: { recipe: { name: "Injected",
        recipe_ingredients_attributes: { "0" => { recipe_source_id: recipe_sources(:ro_water).id, amount: 1 } } } }
    end
    assert_response :unprocessable_entity
  end

  test "recipe update cannot move it or add another project's source" do
    recipe = recipes(:recipe_p2)
    patch recipe_url(recipe), params: { recipe: { project_id: @theirs.id,
      recipe_ingredients_attributes: { "0" => { recipe_source_id: recipe_sources(:ro_water).id, amount: 1 } } } }
    recipe.reload
    assert_equal @mine.id, recipe.project_id
    assert_empty recipe.recipe_ingredients
  end

  # Recipe batches

  test "recipe batch create ignores another project's project_id" do
    assert_no_difference -> { @theirs.recipe_batches.count } do
      assert_difference -> { @mine.recipe_batches.count }, 1 do
        post recipe_batches_url, params: { recipe_batch: { recipe_id: recipes(:recipe_p2).id, tds: 400,
          project_id: @theirs.id } }
      end
    end
  end

  test "recipe batch create rejects another project's recipe" do
    assert_no_difference -> { RecipeBatch.count } do
      post recipe_batches_url, params: { recipe_batch: { recipe_id: recipes(:grow).id, tds: 400 } }
    end
    assert_response :unprocessable_entity
  end

  test "recipe batch update cannot move it or point it at another project's recipe" do
    batch = recipe_batches(:batch_p2)
    patch recipe_batch_url(batch), params: { recipe_batch: { project_id: @theirs.id, recipe_id: recipes(:grow).id } }
    batch.reload
    assert_equal @mine.id, batch.project_id
    assert_equal recipes(:recipe_p2).id, batch.recipe_id
  end

  # Recipe sources

  test "recipe source create ignores another project's project_id" do
    assert_no_difference -> { @theirs.recipe_sources.count } do
      assert_difference -> { @mine.recipe_sources.count }, 1 do
        post recipe_sources_url, params: { recipe_source: { name: "Injected", project_id: @theirs.id } }
      end
    end
  end

  test "recipe source create rejects another project's tank" do
    assert_no_difference -> { RecipeSource.count } do
      post recipe_sources_url, params: { recipe_source: { name: "Injected", tank_id: tanks(:one).id } }
    end
    assert_response :unprocessable_entity
  end

  test "recipe source update cannot move it or point it at another project's tank" do
    source = recipe_sources(:source_p2)
    patch recipe_source_url(source), params: { recipe_source: { project_id: @theirs.id, tank_id: tanks(:one).id } }
    source.reload
    assert_equal @mine.id, source.project_id
    assert_nil source.tank_id
  end

  # Waterings

  test "watering create rejects another project's plant" do
    assert_no_difference -> { Watering.count } do
      post waterings_url, params: { watering: { plant_id: plants(:one).id, watered_at: Time.current } }
    end
    assert_redirected_to plants_path
  end

  test "watering create rejects another project's recipe, batch and source" do
    assert_no_difference -> { Watering.count } do
      post waterings_url, params: { watering: { plant_id: plants(:plant_p2).id, watered_at: Time.current,
        recipe_batch_id: recipe_batches(:grow_batch).id } }
    end
    assert_response :unprocessable_entity
  end

  test "watering update cannot move it to another project's plant" do
    watering = waterings(:watering_p2)
    patch watering_url(watering), params: { watering: { plant_id: plants(:one).id } }
    assert_redirected_to plants_path
    assert_equal plants(:plant_p2).id, watering.reload.plant_id
  end

  test "new watering form does not load another project's plant" do
    get new_watering_url(plant_id: plants(:one).id)
    assert_redirected_to plants_path
  end

  test "watering import skips rows for another project's plants or waterings" do
    victim = waterings(:one)
    rows = [
      { id: victim.id, plant_id: plants(:plant_p2).id, watered_at: "2026-01-01T12:00:00Z", notes: "Hijacked" },
      { id: victim.id + 100_000, plant_id: plants(:one).id, watered_at: "2026-01-01T12:00:00Z", notes: "Injected" }
    ]
    assert_no_difference -> { Watering.count } do
      upload_json("/waterings/import", :waterings, rows)
    end
    victim.reload
    assert_equal plants(:one).id, victim.plant_id
    assert_not_equal "Hijacked", victim.notes
  end

  test "watering import still upserts this project's own rows" do
    rows = [{ id: waterings(:watering_p2).id, plant_id: plants(:plant_p2).id,
              watered_at: "2026-01-01T12:00:00Z", notes: "Re-imported" }]
    upload_json("/waterings/import", :waterings, rows)
    assert_equal "Re-imported", waterings(:watering_p2).reload.notes
  end

  # Log entries

  test "log entry is created on the URL's plant by the signed-in user, whatever the params say" do
    plant = plants(:plant_p2)
    assert_no_difference -> { plants(:one).log_entries.count } do
      assert_difference -> { plant.log_entries.count }, 1 do
        post plant_log_entries_url(plant), params: { log_entry: { description: "Note",
          loggable_type: "Plant", loggable_id: plants(:one).id, user_id: users(:one).id } }
      end
    end
    assert_equal users(:two), plant.log_entries.last.user
  end

  test "log entry cannot be created under another project's plant" do
    assert_no_difference -> { LogEntry.count } do
      post plant_log_entries_url(plants(:one)), params: { log_entry: { description: "Injected" } }
    end
    assert_redirected_to plants_path
  end

  test "log entry update cannot move it to another project's plant" do
    plant = plants(:plant_p2)
    entry = plant.log_entries.create!(description: "Mine", user: users(:two))
    patch plant_log_entry_url(plant, entry), params: { log_entry: { loggable_type: "Plant",
      loggable_id: plants(:one).id, user_id: users(:one).id } }
    entry.reload
    assert_equal plant, entry.loggable
    assert_equal users(:two), entry.user
  end

  # Plants (foreign ids; project_id itself is covered in AuthorizationTest)

  test "plant create rejects another project's location and recipe" do
    assert_no_difference -> { Plant.count } do
      post plants_url, params: { plant: { name: "Injected", uid: 999,
        location_id: locations(:one).id, recipe_id: recipes(:grow).id } }
    end
    assert_response :unprocessable_entity
  end

  test "plant update cannot point it at another project's location" do
    plant = plants(:plant_p2)
    patch plant_url(plant), params: { plant: { location_id: locations(:one).id } }
    assert_equal locations(:location_p2).id, plant.reload.location_id
  end

  test "project switch link cannot select a project the user isn't a member of" do
    get plants_url(project_id: @theirs.id)
    assert_redirected_to plants_path

    # The session's project is still the user's own.
    post zones_url, params: { zone: { name: "After switch attempt" } }
    assert @mine.zones.exists?(name: "After switch attempt")
  end

  private

  def upload_json(path, field, rows)
    tmp = Tempfile.new(["import", ".json"])
    tmp.write(rows.to_json)
    tmp.rewind
    post path, params: { field => Rack::Test::UploadedFile.new(tmp.path, "application/json") }
  ensure
    tmp&.close
    tmp&.unlink
  end
end
