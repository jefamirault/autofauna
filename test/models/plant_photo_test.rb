require "test_helper"

class PlantPhotoTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @plant = plants(:one)
    @today = Time.zone.today
  end

  def add_photo(on: @today, **attrs)
    @plant.plant_photos.create!(
      picture: { io: File.open(file_fixture_path), filename: "plant.png", content_type: "image/png" },
      taken_on: on, **attrs
    )
  end

  def file_fixture_path = Rails.root.join("test/fixtures/files/plant.png")

  test "a plant without photos is due for its first one" do
    assert @plant.needs_photo?
    assert_equal :first, @plant.photo_due_reason
  end

  test "regular photos are due every six months by default" do
    add_photo(on: @today << 5)
    assert_not @plant.needs_photo?

    @plant.plant_photos.destroy_all
    add_photo(on: @today << 6)
    assert @plant.needs_photo?
    assert_equal :regular, @plant.photo_due_reason

    @plant.project.update!(photo_interval_months: 12)
    assert_not @plant.needs_photo?
  end

  test "a newly planted seed is due weekly, and one photo clears missed checkpoints" do
    add_photo(on: @today - 20)
    @plant.update!(photo_milestone: "planted_seed", photo_milestone_on: @today - 20)
    assert @plant.needs_photo?
    assert_equal :milestone, @plant.photo_due_reason
    assert_equal @today - 13, @plant.photo_due_on

    add_photo
    assert_not @plant.needs_photo?
    assert_equal @today + 10, @plant.photo_due_on # day 21 is covered by the 3-day grace; day 30 is next
  end

  test "a photo before the transplant does not cover the day of the transplant" do
    add_photo(on: @today - 1)
    @plant.update!(photo_milestone: "transplanted")
    assert_equal @today, @plant.photo_milestone_on
    assert @plant.needs_photo?
  end

  test "after the milestone schedule ends the regular interval applies" do
    @plant.update!(photo_milestone: "repotted", photo_milestone_on: @today - 100)
    add_photo(on: @today - 5)
    assert_equal (@today - 5) >> 6, @plant.photo_due_on
  end

  test "a milestone photo restarts the schedule, but an older one does not" do
    add_photo(on: @today, milestone: "transplanted")
    assert_equal ["transplanted", @today], [@plant.photo_milestone, @plant.photo_milestone_on]
    assert_equal @today + 7, @plant.photo_due_on

    add_photo(on: @today - 40, milestone: "planted_seed")
    assert_equal "transplanted", @plant.reload.photo_milestone
    assert_equal @today, @plant.date_last_photo
  end

  test "no prompt when archived, snoozed, put off, or turned off for the project" do
    assert_not Plant.new(@plant.attributes.merge("archived" => true)).needs_photo?

    @plant.snooze!(3)
    assert_not @plant.needs_photo?
    @plant.unsnooze!

    @plant.snooze_photo_prompt!
    assert_not @plant.needs_photo?
    assert @plant.needs_photo?(today: @today + 7)

    @plant.update_columns(photo_snoozed_until: nil)
    @plant.project.update!(photo_prompts_enabled: false)
    assert_not @plant.needs_photo?
  end

  test "requires a picture, a known milestone and a date that is not in the future" do
    photo = @plant.plant_photos.new(taken_on: @today + 1, milestone: "exploded")
    assert_not photo.valid?
    assert_equal %i[milestone picture taken_on], photo.errors.attribute_names.sort
  end

  test "replacing the main image keeps the old file in the history" do
    @plant.custom_image.attach(io: File.open(file_fixture_path), filename: "old.png", content_type: "image/png")
    old_blob = @plant.custom_image.blob
    photo = add_photo
    perform_enqueued_jobs { @plant.use_photo_as_main!(photo) }

    assert_equal photo.picture.blob, @plant.reload.custom_image.blob
    assert_equal 2, @plant.plant_photos.count
    assert ActiveStorage::Blob.exists?(old_blob.id)
    assert old_blob.service.exist?(old_blob.key)
  end

  test "removing the displayed photo falls back to the newest one left, then to none" do
    older = add_photo(on: @today - 10)
    newer = add_photo
    @plant.use_photo_as_main!(newer)

    @plant.remove_photo!(newer)
    assert_equal older.picture.blob, @plant.reload.custom_image.blob
    assert_equal @today - 10, @plant.date_last_photo

    @plant.remove_photo!(@plant.plant_photos.first)
    assert_not @plant.reload.custom_image.attached?
    assert_nil @plant.date_last_photo
  end

  test "destroying a plant destroys its photos" do
    add_photo
    assert_difference("PlantPhoto.count", -1) { @plant.destroy! }
  end
end
