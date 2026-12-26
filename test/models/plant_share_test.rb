require "test_helper"

class PlantShareTest < ActiveSupport::TestCase
  setup do
    @plant = plants(:one)
    @today = Date.new(2026, 12, 17)
  end

  # --- Sitting period ---

  test "turning the watering link on starts a new sitting period and clears the end date" do
    @plant.generate_share_token!
    first_start = @plant.share_started_at
    assert first_start
    @plant.update!(share_ends_on: @today + 10)

    @plant.revoke_share_token!
    travel 1.hour do
      @plant.generate_share_token!
      assert @plant.share_started_at > first_start
      assert_nil @plant.share_ends_on
    end
  end

  test "turning on a link that is already on keeps its period" do
    @plant.generate_share_token!
    started = @plant.share_started_at
    travel 1.hour do
      @plant.generate_share_token!
      assert_equal started, @plant.share_started_at
    end
  end

  test "regenerating starts a new period and clears the old end date" do
    @plant.generate_share_token!
    @plant.update!(share_ends_on: @today + 3)
    travel 1.hour do
      @plant.regenerate_share_token!
      assert_in_delta Time.current, @plant.share_started_at, 1.second
      assert_nil @plant.share_ends_on
    end
  end

  test "view link tracks its own period" do
    @plant.generate_view_share_token!
    assert @plant.view_share_started_at
    assert_nil @plant.share_started_at
  end

  # --- Sitter schedule ---

  test "fixed frequency lists due dates through the end date" do
    @plant.update_columns(min_watering_freq: 3, max_watering_freq: 3, date_last_watering: @today - 1, share_ends_on: @today + 8)
    dates = @plant.sitter_schedule(today: @today).map(&:first)
    assert_equal [@today + 2, @today + 5, @today + 8], dates
    assert @plant.sitter_schedule(today: @today).all? { |w| w.first == w.last }
  end

  test "overdue plant is due today" do
    @plant.update_columns(min_watering_freq: 3, max_watering_freq: 3, date_last_watering: @today - 10, share_ends_on: @today + 3)
    assert_equal [@today, @today + 3], @plant.sitter_schedule(today: @today).map(&:first)
  end

  test "never-watered plant is due today" do
    @plant.update_columns(min_watering_freq: 2, max_watering_freq: 2, date_last_watering: nil, share_ends_on: nil)
    assert_equal @today, @plant.sitter_schedule(today: @today).first.first
  end

  test "frequency range gives date windows" do
    @plant.update_columns(min_watering_freq: 3, max_watering_freq: 5, date_last_watering: @today, share_ends_on: @today + 6)
    assert_equal [(@today + 3)..(@today + 5), (@today + 6)..(@today + 8)], @plant.sitter_schedule(today: @today)
  end

  test "no end date shows a short preview" do
    @plant.update_columns(min_watering_freq: 1, max_watering_freq: 1, date_last_watering: @today, share_ends_on: nil)
    assert_equal Plant::SITTER_PREVIEW_COUNT, @plant.sitter_schedule(today: @today).size
  end

  test "no frequency means no schedule" do
    @plant.update_columns(min_watering_freq: nil, max_watering_freq: nil)
    assert_empty @plant.sitter_schedule(today: @today)
  end

  test "sitter_schedule respects caught_up_on so caught-up plants do not show as due today" do
    @plant.update_columns(min_watering_freq: 7, max_watering_freq: 7, date_last_watering: @today - 170, caught_up_on: @today, share_ends_on: @today + 21)
    dates = @plant.sitter_schedule(today: @today).map(&:first)
    assert_equal [@today + 7, @today + 14, @today + 21], dates
  end
end
