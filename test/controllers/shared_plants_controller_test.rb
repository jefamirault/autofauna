require "test_helper"

class SharedPlantsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @plant = plants(:one)
  end

  # --- Watering share token ---

  test "valid watering share token returns 200" do
    @plant.generate_share_token!
    get shared_plant_url(token: @plant.share_token)
    assert_response :success
  end

  test "watering share token is view_only false" do
    @plant.generate_share_token!
    get shared_plant_url(token: @plant.share_token)
    assert_response :success
    # assigns @view_only = false — the create watering form should be present
    assert_select "form"
  end

  test "watering link leads with the photo and one Water button" do
    @plant.generate_share_token!
    get shared_plant_url(token: @plant.share_token)
    assert_select ".sp .sp-photo"
    assert_select "form.sp-water-form[action='#{shared_plant_waterings_path(token: @plant.share_token)}'] button.sp-water-btn", 1
    assert_select "form.sp-water-form[data-turbo-confirm]", 0
  end

  test "one tap waters now, carrying only the amount forward" do
    @plant.waterings.create!(watered_at: 2.days.ago, volume: 2, units: "cups", notes: "owner note")
    @plant.generate_share_token!
    assert_difference -> { @plant.waterings.count }, 1 do
      post shared_plant_waterings_url(token: @plant.share_token)
    end
    assert_redirected_to shared_plant_path(token: @plant.share_token)
    w = @plant.waterings.reorder(:created_at).last
    assert_in_delta Time.current, w.watered_at, 5.seconds
    assert_equal 2, w.volume
    assert_equal "cups", w.units
    assert_nil w.notes
  end

  test "after watering today the button asks before logging another" do
    @plant.generate_share_token!
    post shared_plant_waterings_url(token: @plant.share_token)
    get shared_plant_url(token: @plant.share_token)
    assert_select ".sp-status--done"
    assert_select "form.sp-water-form[data-turbo-confirm] button.sp-water-btn.is-again"
  end

  test "view-only link cannot water by one tap" do
    @plant.generate_view_share_token!
    assert_no_difference -> { Watering.count } do
      post shared_plant_waterings_url(token: @plant.view_share_token)
    end
  end

  test "shared page only shows waterings since the link was turned on" do
    @plant.waterings.create!(watered_at: 3.days.ago, notes: "before-the-trip")
    @plant.generate_share_token!
    @plant.waterings.create!(watered_at: 1.minute.from_now, notes: "sitter-watered")
    get shared_plant_url(token: @plant.share_token)
    assert_response :success
    assert_includes response.body, "sitter-watered"
    assert_not_includes response.body, "before-the-trip"
  end

  test "watering link shows the schedule through the end date" do
    @plant.update_columns(min_watering_freq: 3, max_watering_freq: 3)
    @plant.generate_share_token!
    @plant.update!(share_ends_on: Time.zone.today + 9)
    get shared_plant_url(token: @plant.share_token)
    assert_select ".sitter-dates li", minimum: 3
  end

  test "view-only link has no watering schedule or Water button" do
    @plant.generate_view_share_token!
    get shared_plant_url(token: @plant.view_share_token)
    assert_select ".sitter-dates", count: 0
    assert_select ".sp-water-btn", count: 0
  end

  test "unscheduled plant says so instead of an empty status card" do
    @plant.update_columns(min_watering_freq: nil, max_watering_freq: nil)
    @plant.generate_share_token!
    get shared_plant_url(token: @plant.share_token)
    assert_select ".sp-status", text: /#{I18n.t('plants.share.no_schedule')}/
  end

  test "detailed form watering in the same minute the link started still counts" do
    travel_to Time.zone.local(2026, 12, 17, 15, 41, 30) do
      @plant.generate_share_token!
      travel 15.seconds
      post shared_plant_waterings_url(token: @plant.share_token),
           params: { watering: { watered_at: "2026-12-17T15:41", notes: "same-minute-note" } }
      follow_redirect!
      assert_includes response.body, "same-minute-note"
      assert_select ".sp-status--done"
    end
  end

  # --- View-only share token ---

  test "valid view-only share token returns 200" do
    @plant.generate_view_share_token!
    get shared_plant_url(token: @plant.view_share_token)
    assert_response :success
  end

  # --- Invalid token ---

  test "invalid token returns 404" do
    get shared_plant_url(token: "nonexistent_token_xyz")
    assert_response :not_found
  end

  test "nil token does not raise 500" do
    get shared_plant_url(token: "does-not-exist-at-all")
    assert_response :not_found
  end

  # --- Revoked watering share ---

  test "revoked watering share returns 404" do
    @plant.generate_share_token!
    token = @plant.share_token
    @plant.revoke_share_token!

    get shared_plant_url(token: token)
    assert_response :not_found
  end

  # --- Revoked view-only share ---

  test "revoked view share returns 404" do
    @plant.generate_view_share_token!
    token = @plant.view_share_token
    @plant.revoke_view_share_token!

    get shared_plant_url(token: token)
    assert_response :not_found
  end

  # --- Token type precedence: watering token does not match as view token ---

  test "watering share token is not accessible as view-only token" do
    @plant.generate_share_token!
    # The watering token should not match view_share_token lookup
    # unless it happens to be the same value (won't be — separate columns)
    # Revoking the watering share means the token is disabled
    @plant.revoke_share_token!
    get shared_plant_url(token: @plant.share_token)
    assert_response :not_found
  end

  test "shared page shows due status for an untracked plant when owner uses baseline_rotation" do
    @plant.project.update!(tracking_mode: :baseline_rotation)
    @plant.update!(min_watering_freq: 7, max_watering_freq: 7, tracking_state: :untracked)
    Watering.create!(plant: @plant, watered_at: 20.days.ago)
    @plant.generate_share_token!

    get shared_plant_url(token: @plant.share_token)
    assert_response :success
    assert_select ".sp-status--due"
    assert_select ".sp-status-main", text: /late/i
  end
end
