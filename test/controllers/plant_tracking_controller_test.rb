require "test_helper"

class PlantTrackingControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @project = @user.projects.first
    @plant = plants(:one)
    sign_in @user
  end

  test "mark_all_up_to_date clears overdue plants in current project only" do
    overdue = Plant.create!(name: "Summer Overdue", project: @project, uid: 600, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: overdue, watered_at: 170.days.ago)

    foreign = plants(:plant_p2)
    foreign.update!(min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: foreign, watered_at: 170.days.ago)

    post mark_all_up_to_date_plants_path, params: { search: "loc:living" }
    assert_redirected_to plants_path(search: "loc:living")

    assert_equal Date.current, overdue.reload.caught_up_on
    assert_equal 0, overdue.late_days
    assert_nil foreign.reload.caught_up_on
  end

  test "single plant mark_up_to_date, start_tracking, and stop_tracking return turbo streams and scope to project" do
    @plant.update!(min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: @plant, watered_at: 60.days.ago)

    post mark_up_to_date_plant_path(@plant), as: :turbo_stream,
         headers: { "HTTP_REFERER" => plants_url(search: "loc:bedroom") }
    assert_response :success
    assert_equal Date.current, @plant.reload.caught_up_on
    assert_includes response.body, 'target="plants-tracking-bar"'
    assert_includes response.body, "search=loc%3Abedroom"

    post start_tracking_plant_path(@plant), as: :turbo_stream
    assert_response :success
    assert @plant.reload.tracking?
    assert_not_nil @plant.tracking_started_at
    assert_includes response.body, 'target="plants-tracking-bar"'

    post stop_tracking_plant_path(@plant), as: :turbo_stream
    assert_response :success
    assert @plant.reload.untracked?
    assert_nil @plant.tracking_started_at
    assert_includes response.body, 'target="plants-tracking-bar"'
  end

  test "cross-project member actions are rejected (IDOR protection)" do
    foreign = plants(:plant_p2)
    foreign.update!(min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: foreign, watered_at: 60.days.ago)

    post mark_up_to_date_plant_path(foreign)
    assert_nil foreign.reload.caught_up_on

    post start_tracking_plant_path(foreign)
    assert_not foreign.reload.tracking?

    foreign.start_tracking!
    post stop_tracking_plant_path(foreign)
    assert foreign.reload.tracking?
  end

  test "bulk tracking actions operate only on current project plants" do
    a = Plant.create!(name: "Bulk Track A", project: @project, uid: 610, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: a, watered_at: 40.days.ago)
    foreign = plants(:plant_p2)

    post bulk_mark_up_to_date_plants_path, params: { plant_ids: [a.id, foreign.id] }
    assert_redirected_to plants_path
    assert_equal Date.current, a.reload.caught_up_on
    assert_nil foreign.reload.caught_up_on

    post bulk_start_tracking_plants_path, params: { plant_ids: [a.id, foreign.id] }
    assert_redirected_to plants_path
    assert a.reload.tracking?
    assert_not foreign.reload.tracking?

    # Calling bulk_start_tracking again keeps existing session progress
    started_at = a.tracking_started_at
    Watering.create!(plant: a, watered_at: Time.current)
    assert_equal 1, a.session_waterings_count
    travel 1.hour do
      post bulk_start_tracking_plants_path, params: { plant_ids: [a.id] }
      assert_redirected_to plants_path
      assert_equal started_at, a.reload.tracking_started_at
      assert_equal 1, a.session_waterings_count
    end

    post bulk_stop_tracking_plants_path, params: { plant_ids: [a.id, foreign.id] }
    assert_redirected_to plants_path
    assert a.reload.untracked?
  end

  test "update_tracking_settings updates project tracking mode and calibration params" do
    patch update_tracking_settings_plants_path, params: {
      project: {
        tracking_mode: "baseline_rotation",
        tracking_batch_size: 4,
        baseline_waterings_required: 4,
        baseline_refresh_days: 60
      }
    }
    assert_redirected_to plants_path

    @project.reload
    assert_equal "baseline_rotation", @project.tracking_mode
    assert_equal 4, @project.tracking_batch_size
    assert_equal 4, @project.baseline_waterings_required
    assert_equal 60, @project.baseline_refresh_days
  end

  test "update_tracking_settings redirects back to settings when return_to=settings" do
    patch update_tracking_settings_plants_path(return_to: "settings"), params: {
      project: { tracking_mode: "instructions_only" }
    }
    assert_redirected_to settings_path
    assert_equal "instructions_only", @project.reload.tracking_mode
  end

  test "update_tracking_settings rejects invalid tracking_mode gracefully without 500" do
    patch update_tracking_settings_plants_path, params: {
      project: { tracking_mode: "not_a_real_mode" }
    }
    assert_redirected_to plants_path
    assert flash[:alert].present?
    assert_equal "track_all", @project.reload.tracking_mode
  end

  test "plants index renders view switcher, catch-up banner when overdue, and calibration prompt in baseline_rotation" do
    overdue = Plant.create!(name: "Late Fern", project: @project, uid: 620, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: overdue, watered_at: 170.days.ago)

    get plants_url
    assert_response :success
    assert_select "[data-card-layout-target=galleryBtn]"
    assert_select "[data-card-layout-target=cardsBtn]"
    assert_select "[data-card-layout-target=listBtn]"
    assert_select ".tracking-banner--catchup"
    assert_select ".plant-card-expand-btn"

    @project.update!(tracking_mode: :baseline_rotation, tracking_batch_size: 3)
    get plants_url
    assert_response :success
    assert_select ".tracking-banner--prompt"
    assert_select ".tracking-suggestion-chip"
    assert_select ".tracking-banner--catchup", count: 0

    # When a tracking plant is awaiting its first watering, the list summary does not
    # duplicate the 0/3 progress pill next to the "0/3 logged" status text.
    overdue.start_tracking!
    get plants_url
    assert_response :success
    assert_select "#plant_#{overdue.id} .plant-card-list-summary .plant-card-tracking-pill", count: 0
  end

  test "viewer collaborator cannot modify tracking settings or trigger catch-up" do
    viewer = users(:two)
    Collaboration.create!(user: viewer, project: @project, role: :viewer)
    sign_in viewer
    get plants_url(project_id: @project.id)
    assert_response :success

    patch update_tracking_settings_plants_path, params: { project: { tracking_mode: "instructions_only" } }
    assert_equal "track_all", @project.reload.tracking_mode

    @plant.update!(min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: @plant, watered_at: 40.days.ago)
    post mark_all_up_to_date_plants_path
    assert_nil @plant.reload.caught_up_on
  end

  test "standardized resource index pages render with shared toolbar and grid/list switcher" do
    [
      locations_url,
      plant_groups_url,
      tanks_url,
      recipes_url,
      recipe_sources_url,
      recipe_batches_url,
      sensors_url,
      sensor_types_url,
      zones_url,
      plants_archive_url
    ].each do |url|
      get url
      assert_response :success, "Expected 200 OK for #{url}"
      assert_select ".index-toolbar", 1, "Expected .index-toolbar on #{url}"
      assert_select ".index-toolbar-count", text: /\A\(\d+\)\z/,
        message: "Expected integer count (not a hash) on #{url}"
    end
  end
end
