# When a plant is due for a new photo: every Project#photo_interval_months, plus extra
# checkpoints after a milestone (new seeds change weekly, an established plant doesn't).
module PhotoSchedule
  extend ActiveSupport::Concern

  # Days after the milestone at which a photo is wanted.
  MILESTONE_CHECKPOINTS = {
    "planted_seed" => [0, 7, 14, 21, 30, 45, 60, 90, 120, 180],
    "cutting"      => [0, 14, 30, 45, 60, 90, 180],
    "transplanted" => [0, 7, 14, 30, 60, 90],
    "repotted"     => [0, 14, 30, 90]
  }.freeze

  # A photo taken up to this many days early still counts for a checkpoint.
  CHECKPOINT_GRACE_DAYS = 3
  SNOOZE_DAYS = 7

  included do
    has_many :plant_photos, dependent: :destroy

    normalizes :photo_milestone, with: -> { _1.presence }
    validates :photo_milestone, inclusion: { in: MILESTONE_CHECKPOINTS.keys }, allow_nil: true
    before_validation :sync_photo_milestone_date
  end

  # Date the next photo is wanted (may be in the past), ignoring "Not now".
  # A plant that has never been photographed is due right away.
  def photo_due_on
    return created_at&.to_date || Time.zone.today if date_last_photo.nil?

    [next_photo_checkpoint, date_last_photo >> project.photo_interval_months].compact.min
  end

  def needs_photo?(today: Time.zone.today)
    return false if archived? || snoozed? || !project&.photo_prompts_enabled?
    return false if photo_snoozed_until && photo_snoozed_until > today
    photo_due_on <= today
  end

  # Why the plant is due: :milestone, :first or :regular.
  def photo_due_reason(today: Time.zone.today)
    checkpoint = next_photo_checkpoint
    return :milestone if checkpoint && checkpoint <= today
    date_last_photo ? :regular : :first
  end

  def snooze_photo_prompt!
    update_columns(photo_snoozed_until: Time.zone.today + SNOOZE_DAYS)
  end

  # Recompute the cached last-photo date, and let a milestone photo restart the schedule.
  def refresh_photo_dates!(photo = nil)
    attrs = { date_last_photo: plant_photos.maximum(:taken_on), photo_snoozed_until: nil }
    if photo&.persisted? && MILESTONE_CHECKPOINTS.key?(photo.milestone) &&
       (photo_milestone_on.nil? || photo.taken_on >= photo_milestone_on)
      attrs.merge!(photo_milestone: photo.milestone, photo_milestone_on: photo.taken_on)
    end
    update_columns(attrs)
  end

  # Show this photo on cards and the plant page. The replaced image stays in the history.
  def use_photo_as_main!(photo)
    record_main_image_as_photo!
    custom_image.attach(photo.picture.blob)
  end

  # Put an image uploaded through the plant form into the history (no-op if already there).
  def record_main_image_as_photo!
    return unless custom_image_attached?
    blob = custom_image.blob
    return if photo_for_blob?(blob)
    plant_photos.create!(picture: blob, taken_on: custom_image.attachment.created_at.to_date)
  end

  # Delete a photo; if it was the displayed image, fall back to the newest one left.
  def remove_photo!(photo)
    was_main = custom_image_attached? && custom_image.blob.id == photo.picture.blob&.id
    photo.destroy!
    return unless was_main

    if (latest = plant_photos.newest_first.first)
      custom_image.attach(latest.picture.blob)
    else
      custom_image.purge
    end
  end

  private

  def next_photo_checkpoint
    return nil unless photo_milestone && photo_milestone_on

    MILESTONE_CHECKPOINTS.fetch(photo_milestone, []).each do |offset|
      date = photo_milestone_on + offset
      grace = offset.zero? ? 0 : CHECKPOINT_GRACE_DAYS
      return date if date_last_photo.nil? || date_last_photo < date - grace
    end
    nil
  end

  def photo_for_blob?(blob)
    ActiveStorage::Attachment.exists?(record_type: "PlantPhoto", record_id: plant_photos.select(:id), blob_id: blob.id)
  end

  def sync_photo_milestone_date
    if photo_milestone.nil?
      self.photo_milestone_on = nil
    else
      self.photo_milestone_on ||= Time.zone.today
    end
    self.photo_snoozed_until = nil if photo_milestone_changed? || photo_milestone_on_changed?
  end
end
