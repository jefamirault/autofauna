require "test_helper"

class PlantTrackingTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: "Tracking Project", owner: users(:one))
  end

  # ─── watering_instruction_text ──────────────────────────────────────────────

  test "watering_instruction_text formats common frequencies naturally" do
    p_none   = Plant.create!(name: "None", project: @project, uid: 500)
    p_daily  = Plant.create!(name: "Daily", project: @project, uid: 501, min_watering_freq: 1, max_watering_freq: 1)
    p_weekly = Plant.create!(name: "Weekly", project: @project, uid: 502, min_watering_freq: 7, max_watering_freq: 7)
    p_10d    = Plant.create!(name: "Ten", project: @project, uid: 503, min_watering_freq: 10, max_watering_freq: 10)
    p_2w     = Plant.create!(name: "TwoW", project: @project, uid: 504, min_watering_freq: 14, max_watering_freq: 14)
    p_2_3w   = Plant.create!(name: "TwoThreeW", project: @project, uid: 505, min_watering_freq: 14, max_watering_freq: 21)
    p_range  = Plant.create!(name: "Range", project: @project, uid: 506, min_watering_freq: 5, max_watering_freq: 8)

    assert_nil p_none.watering_instruction_text
    assert_equal "Water daily", p_daily.watering_instruction_text
    assert_equal "Water 1x/week", p_weekly.watering_instruction_text
    assert_equal "Water every 10 days", p_10d.watering_instruction_text
    assert_equal "Water every 2 weeks", p_2w.watering_instruction_text
    assert_equal "Water every 2-3 weeks", p_2_3w.watering_instruction_text
    assert_equal "Water every 5-8 days", p_range.watering_instruction_text
  end

  test "watering_instruction_text supports Spanish locale" do
    p_weekly = Plant.create!(name: "Weekly ES", project: @project, uid: 507, min_watering_freq: 7, max_watering_freq: 7)
    p_2_3w   = Plant.create!(name: "Weeks ES", project: @project, uid: 508, min_watering_freq: 14, max_watering_freq: 21)

    I18n.with_locale(:es) do
      assert_equal "Regar 1x/semana", p_weekly.watering_instruction_text
      assert_equal "Regar cada 2-3 semanas", p_2_3w.watering_instruction_text
    end
  end

  # ─── mark_up_to_date! / catch-up ───────────────────────────────────────────

  test "mark_up_to_date! clears late status without creating a Watering record" do
    plant = Plant.create!(name: "Summer Plant", project: @project, uid: 510, min_watering_freq: 7, max_watering_freq: 10)
    Watering.create!(plant: plant, watered_at: 170.days.ago)
    plant.reload

    assert_equal :needs_water, plant.watering_urgency
    assert plant.late_days >= 159

    assert_no_difference("Watering.count") do
      plant.mark_up_to_date!
    end
    plant.reload

    assert_equal Date.current, plant.caught_up_on
    assert_equal 170.days.ago.to_date, plant.date_last_watering
    assert_equal 0, plant.late_days
    assert_equal :scheduled, plant.watering_urgency
    assert_equal Date.current + 7.days, plant.date_min_watering
    assert_equal Date.current + 10.days, plant.date_max_watering
    assert_includes plant.time_until_watering_text, "7 - 10"
  end

  test "a real watering logged after catch-up supersedes caught_up_on" do
    plant = Plant.create!(name: "Resumed Plant", project: @project, uid: 511, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: plant, watered_at: 100.days.ago)
    plant.reload
    plant.mark_up_to_date!(as_of: 5.days.ago.to_date)
    assert_equal 5.days.ago.to_date, plant.caught_up_on

    Watering.create!(plant: plant, watered_at: Time.current)
    plant.reload

    assert_nil plant.caught_up_on
    assert_equal Date.current, plant.date_last_watering
    assert_equal Date.current + 7.days, plant.date_max_watering
  end

  test "Project#mark_all_plants_up_to_date! clears only overdue active plants" do
    overdue = Plant.create!(name: "Overdue", project: @project, uid: 512, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: overdue, watered_at: 170.days.ago)
    fresh = Plant.create!(name: "Fresh", project: @project, uid: 513, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: fresh, watered_at: 2.days.ago)
    archived = Plant.create!(name: "Archived", project: @project, uid: 514, min_watering_freq: 7, max_watering_freq: 7, archived: true)
    Watering.create!(plant: archived, watered_at: 170.days.ago)

    count = @project.mark_all_plants_up_to_date!
    assert_equal 1, count
    assert_equal Date.current, overdue.reload.caught_up_on
    assert_nil fresh.reload.caught_up_on
    assert_nil archived.reload.caught_up_on
  end

  # ─── Tracking modes & actively_tracked? ────────────────────────────────────

  test "actively_tracked? respects all four project tracking modes" do
    plant = Plant.create!(name: "Mode Plant", project: @project, uid: 520, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: plant, watered_at: 170.days.ago)
    plant.reload

    @project.update!(tracking_mode: :track_all)
    assert plant.reload.actively_tracked?
    assert_equal :needs_water, plant.watering_urgency

    @project.update!(tracking_mode: :instructions_only)
    assert_not plant.reload.actively_tracked?
    assert_equal :scheduled, plant.watering_urgency
    assert_equal "Water 1x/week", plant.time_until_watering_text

    @project.update!(tracking_mode: :baseline_rotation)
    assert_not plant.reload.actively_tracked?
    assert_equal :scheduled, plant.watering_urgency
    assert_equal "Water 1x/week", plant.time_until_watering_text

    plant.start_tracking!
    assert plant.reload.actively_tracked?

    @project.update!(tracking_mode: :manual_select)
    assert plant.reload.actively_tracked?
    plant.stop_tracking!
    assert_not plant.reload.actively_tracked?
  end

  # ─── Baseline calibration lifecycle ────────────────────────────────────────

  test "tracking session establishes baseline after required distinct watering dates and ignores old history" do
    @project.update!(tracking_mode: :baseline_rotation, baseline_waterings_required: 3)
    plant = Plant.create!(name: "Calibrate Me", project: @project, uid: 530)

    # Pre-session watering 170 days ago must NOT pollute the new baseline
    Watering.create!(plant: plant, watered_at: 170.days.ago)
    plant.reload

    start_time = Time.zone.parse("2026-12-01 10:15:45")
    plant.start_tracking!(at: start_time)
    assert plant.tracking?
    assert_equal 0, plant.session_waterings_count
    assert_equal :scheduled, plant.watering_urgency

    # 1st watering logged at minute precision (seconds truncated) right after starting
    Watering.create!(plant: plant, watered_at: Time.zone.parse("2026-12-01 10:15:00"))
    plant.reload
    assert plant.tracking?
    assert_equal 1, plant.session_waterings_count

    # Same-day second watering should NOT double-count as 2nd watering or 0-day interval
    Watering.create!(plant: plant, watered_at: Time.zone.parse("2026-12-01 18:00:00"))
    plant.reload
    assert plant.tracking?
    assert_equal 1, plant.session_waterings_count

    # 2nd watering 7 days later
    Watering.create!(plant: plant, watered_at: Time.zone.parse("2026-12-08 09:00:00"))
    plant.reload
    assert plant.tracking?
    assert_equal 2, plant.session_waterings_count

    # 3rd watering 10 days later -> reaches required=3 -> automatically establishes baseline!
    Watering.create!(plant: plant, watered_at: Time.zone.parse("2026-12-18 09:00:00"))
    plant.reload
    assert plant.baselined?
    assert_nil plant.tracking_started_at
    assert_not_nil plant.baseline_established_at
    assert_equal 7, plant.min_watering_freq
    assert_equal 10, plant.max_watering_freq
    assert_equal "Water every 7-10 days", plant.watering_instruction_text
    assert_not plant.actively_tracked?
  end

  test "stop_tracking! returns to baselined if previously baselined, else untracked" do
    @project.update!(tracking_mode: :baseline_rotation)
    plant = Plant.create!(name: "Stop Test", project: @project, uid: 531)

    plant.start_tracking!
    assert plant.tracking?
    plant.stop_tracking!
    assert plant.untracked?
    assert_nil plant.tracking_started_at

    plant.update!(baseline_established_at: 10.days.ago, tracking_state: :baselined)
    plant.start_tracking!
    assert plant.tracking?
    plant.stop_tracking!
    assert plant.baselined?
  end

  # ─── Rotation suggestions ──────────────────────────────────────────────────

  test "suggested_plants_for_tracking prioritizes no schedule, then never baselined, then stale baselines" do
    @project.update!(tracking_mode: :baseline_rotation, tracking_batch_size: 3, baseline_refresh_days: 90)

    fresh_baselined = Plant.create!(name: "Fresh", project: @project, uid: 540, min_watering_freq: 7, max_watering_freq: 7, tracking_state: :baselined, baseline_established_at: 10.days.ago)
    stale_baselined = Plant.create!(name: "Stale", project: @project, uid: 541, min_watering_freq: 7, max_watering_freq: 7, tracking_state: :baselined, baseline_established_at: 120.days.ago)
    uncalibrated    = Plant.create!(name: "Uncalibrated", project: @project, uid: 542, min_watering_freq: 7, max_watering_freq: 7)
    no_schedule     = Plant.create!(name: "NoSchedule", project: @project, uid: 543)
    snoozed_plant   = Plant.create!(name: "Snoozed", project: @project, uid: 544, snoozed_until: 3.days.from_now)
    archived_plant  = Plant.create!(name: "Archived", project: @project, uid: 545, archived: true)

    suggested = @project.suggested_plants_for_tracking.to_a
    assert_equal [no_schedule, uncalibrated, stale_baselined], suggested
    assert_not_includes suggested, fresh_baselined
    assert_not_includes suggested, snoozed_plant
    assert_not_includes suggested, archived_plant

    # Once 2 plants are actively tracking, only 1 slot remains
    no_schedule.start_tracking!
    uncalibrated.start_tracking!
    assert_equal 1, @project.tracking_slots_remaining
    assert_equal [stale_baselined], @project.suggested_plants_for_tracking.to_a
  end

  # ─── Notifications (User#plants_needing_water) ─────────────────────────────

  test "plants_needing_water excludes untracked/baselined plants in rotation mode and all plants in instructions_only" do
    user = users(:one)
    @project.update!(tracking_mode: :baseline_rotation)

    untracked_due = Plant.create!(name: "Untracked Due", project: @project, uid: 550, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: untracked_due, watered_at: 20.days.ago)

    tracking_due  = Plant.create!(name: "Tracking Due", project: @project, uid: 551, min_watering_freq: 7, max_watering_freq: 7)
    tracking_due.start_tracking!(at: 10.days.ago)
    Watering.create!(plant: tracking_due, watered_at: 8.days.ago)

    tracking_new  = Plant.create!(name: "Tracking Fresh", project: @project, uid: 552, min_watering_freq: 7, max_watering_freq: 7)
    Watering.create!(plant: tracking_new, watered_at: 100.days.ago)
    tracking_new.start_tracking!(at: Time.current)

    due = user.plants_needing_water
    assert_not_includes due, untracked_due
    assert_includes due, tracking_due
    assert_not_includes due, tracking_new

    @project.update!(tracking_mode: :instructions_only)
    assert_not_includes user.plants_needing_water, tracking_due
  end
end
