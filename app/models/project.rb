class Project < ApplicationRecord
  belongs_to :owner, foreign_key: 'owner_id', class_name: 'User'

  has_many :collaborations, dependent: :destroy
  has_many :collaborators, through: :collaborations, source: 'user'

  has_many :plants, dependent: :destroy
  has_many :waterings, through: :plants
  has_many :soil_moisture_readings, through: :plants

  has_many :zones, dependent: :destroy
  has_many :locations, dependent: :destroy
  has_many :plant_groups, dependent: :destroy
  has_many :sensors, dependent: :destroy
  has_many :hygro_sensor_readings, dependent: :destroy
  has_many :sensor_types, dependent: :destroy
  has_many :tanks, dependent: :destroy
  has_many :recipe_sources, dependent: :destroy
  has_many :recipes, dependent: :destroy
  has_many :recipe_batches, dependent: :destroy
  has_many :saved_searches, dependent: :destroy

  enum :moisture_measurement_type, { numeric: 0, categorical: 1 }
  enum :tracking_mode, {
    track_all: 0,
    baseline_rotation: 1,
    manual_select: 2,
    instructions_only: 3
  }, validate: true

  validates :tracking_batch_size,
            numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 25 }
  validates :baseline_waterings_required,
            numericality: { only_integer: true, greater_than_or_equal_to: 2, less_than_or_equal_to: 10 }
  validates :baseline_refresh_days,
            numericality: { only_integer: true, greater_than_or_equal_to: 14, less_than_or_equal_to: 365 }

  validates :photo_interval_months,
            numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 24 }

  def active_tracking_plants
    plants.where(archived: false, tracking_state: :tracking)
  end

  def tracking_slots_remaining
    return 0 unless baseline_rotation?
    [tracking_batch_size - active_tracking_plants.count, 0].max
  end

  # Prioritized suggestions for the next calibration batch:
  # 1. Plants with no watering frequency yet
  # 2. Plants that have never completed a baseline
  # 3. Plants whose baseline is older than baseline_refresh_days (oldest first)
  def suggested_plants_for_tracking(limit: nil)
    limit = tracking_slots_remaining if limit.nil?
    return Plant.none if limit <= 0

    cutoff = baseline_refresh_days.days.ago
    plants.where(archived: false)
          .where.not(tracking_state: :tracking)
          .where("snoozed_until IS NULL OR snoozed_until <= ?", Time.current)
          .where("min_watering_freq IS NULL OR baseline_established_at IS NULL OR baseline_established_at < ?", cutoff)
          .order(
            Arel.sql("CASE WHEN min_watering_freq IS NULL THEN 0 WHEN baseline_established_at IS NULL THEN 1 ELSE 2 END ASC"),
            Arel.sql("baseline_established_at ASC NULLS FIRST"),
            :uid
          )
          .limit(limit)
  end

  # Clears overdue status on all active, non-snoozed, late (>= 1 day) tracked plants
  # matching the catch-up banner definition, without creating fake Watering records.
  def mark_all_plants_up_to_date!(as_of: Time.zone.today)
    updated = 0
    plants.where(archived: false).includes(:project).find_each do |plant|
      next unless plant.overdue_for_catch_up?(today: as_of)
      plant.mark_up_to_date!(as_of: as_of)
      updated += 1
    end
    updated
  end

  def users
    [owner] + collaborators
  end

  def add_viewer(user)
    add_user_with_role user, :viewer
  end

  def add_editor(user)
    add_user_with_role user, :editor
  end

  def add_user_with_role(user, role)
    if collaborators.include? user
      return 'User is already a collaborator on this project.'
    end
    c = Collaboration.new user: user, project: self, role: role
    if c.save
      c
    else
      c.errors
    end
  end

  def remove_user(user)
    co = collaborations.find_by user_id: user.id
    co.destroy
  end

  def to_s
    self.name || "##{self.id}"
  end

  def next_uid
    starting_id = 1
    max = self.plants.pluck(:uid).reject(&:nil?).max
    max ? max + 1 : starting_id
  end

  def moisture_categories
    SoilMoistureReading.value_categoricals.keys
  end
end
