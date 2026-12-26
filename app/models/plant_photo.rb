# One dated photo in a plant's history. The plant's displayed image is still
# Plant#custom_image, which may share a blob with one of these.
class PlantPhoto < ApplicationRecord
  include HasPicture

  # The first four also start a denser prompt schedule (PhotoSchedule::MILESTONE_CHECKPOINTS).
  MILESTONES = %w[planted_seed cutting transplanted repotted sprouted flowering fruiting].freeze

  STRIP_VARIANT = { resize_to_fill: [320, 320] }.freeze

  belongs_to :plant

  normalizes :milestone, with: -> { _1.presence }

  validates :taken_on, presence: true
  validates :milestone, inclusion: { in: MILESTONES }, allow_nil: true
  validates :picture, presence: true
  validate :taken_on_not_in_future

  after_save :refresh_plant
  after_destroy :refresh_plant, unless: :destroyed_by_association

  scope :newest_first, -> { order(taken_on: :desc, id: :desc) }

  private

  def taken_on_not_in_future
    errors.add(:taken_on, :in_future) if taken_on && taken_on > Time.zone.today
  end

  def refresh_plant
    plant.refresh_photo_dates!(self)
  end
end
