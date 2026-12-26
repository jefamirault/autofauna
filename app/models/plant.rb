class Plant < ApplicationRecord
  include PlantGraphics
  include PhotoSchedule

  belongs_to :project
  belongs_to :location, optional: true
  belongs_to :recipe, optional: true  # primary recipe (cached for filtering/Ransack)

  include ProjectScoped
  validates_same_project :location, :recipe
  has_many :plant_recipes, -> { order(:position) }, dependent: :destroy
  has_many :recipes, through: :plant_recipes
  has_one :zone, through: :location
  has_many :waterings, -> { order 'waterings.watered_at' }, dependent: :destroy
  belongs_to :last_watering, class_name: 'Watering', optional: true
  has_many :log_entries, as: :loggable, dependent: :destroy
  has_many :soil_moisture_readings, dependent: :destroy
  has_many :plant_group_memberships, dependent: :destroy
  has_many :plant_groups, through: :plant_group_memberships

  enum :tracking_state, { untracked: 0, tracking: 1, baselined: 2 }

  before_validation :strip_whitespace
  before_validation :set_default_max_watering_freq, on: :create
  before_validation :clear_layout_on_location_change

  # Keep recipe_id in sync with the first plant_recipe entry
  def sync_primary_recipe!
    first_recipe = plant_recipes.order(:position).first&.recipe
    update_column(:recipe_id, first_recipe&.id)
  end

  validates_uniqueness_of :uid, scope: :project_id

  # Diagram position on the location canvas — normalized, so 0 is the left/top edge and 1
  # the right/bottom edge regardless of how wide the canvas renders.
  validates :layout_x, :layout_y,
            numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 1 },
            allow_nil: true

  after_save_commit :sync_watering_dates_if_schedule_changed

  # Placed on its location's diagram. Both coordinates are written together, but check
  # each — a half-written pair should read as unplaced rather than land at an edge.
  def layout_placed?
    layout_x.present? && layout_y.present?
  end

  def container
    self.pot
  end

  def container=(string)
    self.pot = string
  end

  def label
    "##{uid} #{name}"
  end

  def to_s
    label
  end

  # Turning a link on (or regenerating it) starts a new sitting period: the
  # shared page only shows history since share_started_at.
  def generate_share_token!
    return if shared?
    update!(share_token: share_token || SecureRandom.urlsafe_base64(16), share_enabled: true,
            share_started_at: Time.current, share_ends_on: nil)
  end

  def revoke_share_token!
    update!(share_enabled: false)
  end

  def regenerate_share_token!
    update!(share_token: SecureRandom.urlsafe_base64(16), share_enabled: true,
            share_started_at: Time.current, share_ends_on: nil)
  end

  SITTER_PREVIEW_COUNT = 3
  SITTER_MAX_ENTRIES = 60

  # Upcoming watering windows for whoever holds the watering link, from the next
  # due date through share_ends_on (or the next few when no end date is set).
  # Each entry is a Range of dates; a single-day range when min == max frequency.
  # Later windows assume the plant is watered at the start of the previous one.
  def sitter_schedule(today: Time.zone.today)
    return [] unless min_watering_freq.to_i.positive?
    min = min_watering_freq
    max = [max_watering_freq || min, min].max
    ref = effective_last_watering_date

    from = ref ? ref + min : today
    to   = ref ? ref + max : today
    from = today if from < today
    to   = today if to < today

    windows = []
    loop do
      break if share_ends_on ? from > share_ends_on : windows.size >= SITTER_PREVIEW_COUNT
      break if windows.size >= SITTER_MAX_ENTRIES
      windows << (from..to)
      from += min
      to = from + (max - min)
    end
    windows
  end

  def shared?
    share_token.present? && share_enabled?
  end

  # One-click watering: carry forward the last watering's details and create a new one.
  # Shared by PlantsController#quick_water and group/location bulk watering.
  def quick_water!(at: Time.current, overrides: {})
    attrs = { watered_at: at }
    if (last = last_watering)
      attrs.merge!(
        volume: last.volume,
        units: last.units,
        notes: last.notes,
        recipe_id: last.recipe_id,
        recipe_batch_id: last.recipe_batch_id,
        tds: last.tds
      )
    end
    attrs.merge!(overrides.compact_blank) # explicit values win; blanks keep carry-forward
    watering = waterings.create!(attrs)
    reload
    watering.plant.reload
    watering
  end

  def first_watering
    waterings.any? ? waterings.first.watered_at&.to_date : nil
  end

  def last_watering
    super || (waterings.any? ? waterings.last : nil)
  end

  def suggested_watering_unit
    waterings.any? ? waterings.sort_by {|w| [w.watered_at, w.updated_at]}.last.units : 'cups'
  end

  def calculate_watering_frequency
    if waterings.count < 2
      return nil
    end
    min = 999999 # this will only work until 2739, RemindMe! in 725 years
    max = 0
    last = waterings.first.watered_at.to_date
    watering_dates = waterings.map {|w| w.watered_at.to_date }
    # get all waterings except the first one
    watering_dates[1..-1].each do |date|
      interval = date - last
      if interval < min
        min = interval
      end
      if interval > max
        max = interval
      end
      last = date
    end
    self.min_watering_freq = min
    self.max_watering_freq = max
    save
  end
  def watering_frequency
    [min_watering_freq, max_watering_freq]
  end

  def watering_frequency_text
    return '' if min_watering_freq.nil? && max_watering_freq.nil?
    if min_watering_freq == max_watering_freq
      "Every #{min_watering_freq} day#{min_watering_freq == 1 ? '' : 's'}"
    else
      "#{min_watering_freq} - #{max_watering_freq} days"
    end
  end

  def has_watering_frequency?
    min_watering_freq.to_i.positive? || max_watering_freq.to_i.positive?
  end

  # Simple human-readable care instruction for baselined / reference plants:
  # e.g. "Water 1x/week", "Water every 10 days", "Water every 2-3 weeks".
  # For multi-week baselines (>= 12 days), near-week boundaries (within +/- 2 days)
  # round to weeks in the display text only; stored min/max days remain exact.
  def watering_instruction_text
    return nil unless has_watering_frequency?

    min = (min_watering_freq || max_watering_freq).to_i
    max = [(max_watering_freq || min).to_i, min].max

    if min == max
      if min == 1
        I18n.t("plants.instructions.daily")
      elsif min == 7
        I18n.t("plants.instructions.weekly")
      elsif (min % 7).zero?
        weeks = min / 7
        I18n.t("plants.instructions.every_n_weeks", count: weeks, weeks: weeks)
      else
        I18n.t("plants.instructions.every_n_days", count: min, days: min)
      end
    elsif (min % 7).zero? && (max % 7).zero?
      I18n.t("plants.instructions.every_week_range", min: min / 7, max: max / 7)
    elsif min >= 12
      min_w = (min / 7.0).round
      max_w = (max / 7.0).round
      if (min - min_w * 7).abs <= 2 && (max - max_w * 7).abs <= 2
        if min_w == max_w
          I18n.t("plants.instructions.every_n_weeks", count: min_w, weeks: min_w)
        else
          I18n.t("plants.instructions.every_week_range", min: min_w, max: max_w)
        end
      else
        I18n.t("plants.instructions.every_day_range", min: min, max: max)
      end
    else
      I18n.t("plants.instructions.every_day_range", min: min, max: max)
    end
  end

  # Whether this plant is currently being actively tracked for every watering.
  def actively_tracked?
    case project&.tracking_mode
    when "track_all", nil
      true
    when "instructions_only"
      false
    when "baseline_rotation", "manual_select"
      tracking?
    end
  end

  def baseline_refresh_days
    project&.baseline_refresh_days || 90
  end

  def baseline_waterings_required
    project&.baseline_waterings_required || 3
  end

  def baseline_stale?(as_of: Time.current)
    baseline_established_at.present? && baseline_established_at < baseline_refresh_days.days.ago(as_of)
  end

  def needs_baseline?(as_of: Time.current)
    !has_watering_frequency? || baseline_established_at.nil? || baseline_stale?(as_of: as_of)
  end

  def effective_last_watering_date
    [date_last_watering, caught_up_on].compact.max
  end

  def late_days(today: Time.zone.today)
    ref = effective_last_watering_date
    return 0 unless ref && max_watering_freq.to_i.positive?
    days = (today - (ref + max_watering_freq.days)).to_i
    days.positive? ? days : 0
  end

  def raw_overdue?(today: Time.zone.today)
    ref = effective_last_watering_date
    return false unless ref && max_watering_freq.to_i.positive?
    (ref + max_watering_freq.days) <= today
  end

  # Shared definition for the catch-up banner and Project#mark_all_plants_up_to_date!:
  # active, non-snoozed, actively tracked, and late by at least 1 day (plants due today
  # keep their real reminder).
  def overdue_for_catch_up?(today: Time.zone.today, session_count: nil)
    return false if archived? || snoozed? || !actively_tracked?
    return false if awaiting_first_session_watering?(today: today, session_count: session_count)
    late_days(today: today) > 0
  end

  # True while a tracking session has 0 logged waterings AND less than max_watering_freq
  # days have elapsed since tracking started. Once max_watering_freq has passed with
  # nothing logged, the plant wakes up as due so the rotation doesn't stall silently.
  def awaiting_first_session_watering?(today: Time.zone.today, session_count: nil)
    return false unless tracking? && tracking_started_at.present?
    return false if session_waterings_count(session_count) > 0
    return true unless max_watering_freq.to_i.positive?

    (tracking_started_at.to_date + max_watering_freq.days) > today
  end

  # Clear late status as of `as_of` without inventing a fake Watering record.
  # If the plant is mid-tracking, restart the tracking session so the unlogged gap
  # across catch-up cannot corrupt the baseline intervals.
  def mark_up_to_date!(as_of: Time.zone.today)
    self.caught_up_on = as_of
    if tracking?
      self.tracking_started_at = (as_of == Time.zone.today ? Time.current : as_of.in_time_zone.end_of_day)
    end
    recompute_schedule_dates!
    save!
  end

  # Idempotent: calling start_tracking! on an already-tracking plant keeps its session progress.
  def start_tracking!(at: Time.current)
    return false if tracking?

    self.tracking_state = :tracking
    self.tracking_started_at = at
    if effective_last_watering_date.nil? || raw_overdue?(today: at.to_date)
      self.caught_up_on = at.to_date
    end
    recompute_schedule_dates!
    save!
  end

  def stop_tracking!
    update!(
      tracking_state: baseline_established_at.present? ? :baselined : :untracked,
      tracking_started_at: nil
    )
  end

  # Distinct watering dates logged during the current tracking period.
  # Floored to beginning_of_minute so quick-water forms (minute precision) logged
  # immediately after starting tracking are counted.
  def session_watering_dates
    return [] unless tracking? && tracking_started_at.present?
    waterings.where("watered_at >= ?", tracking_started_at.beginning_of_minute)
             .reorder(:watered_at)
             .pluck(:watered_at)
             .map(&:to_date)
             .uniq
  end

  def session_waterings_count(preloaded_count = nil)
    return 0 unless tracking? && tracking_started_at.present?
    preloaded_count.nil? ? session_watering_dates.size : preloaded_count
  end

  # Completes a tracking period once enough distinct watering dates are logged,
  # updating the plant's min/max watering frequency from the session intervals.
  def evaluate_tracking_progress!
    return false unless tracking? && tracking_started_at.present?

    dates = session_watering_dates
    return false if dates.size < baseline_waterings_required

    intervals = dates.each_cons(2).map { |a, b| (b - a).to_i }.select(&:positive?)
    return false if intervals.empty?

    self.min_watering_freq = intervals.min
    self.max_watering_freq = intervals.max
    self.tracking_state = :baselined
    self.tracking_started_at = nil
    self.baseline_established_at = Time.current
    self.caught_up_on = nil
    recompute_schedule_dates!
    save!
    true
  end

  def suggested_watering
    if waterings.count <= 1
      nil
    else
      first_watering && last_watering ? (last_watering + watering_frequency).to_date : Time.zone.now.to_date
    end
  end

  def time_until_watering
    date_min_watering ? (date_min_watering - Time.zone.now.to_date).to_i : nil
  end

  def time_until_watering_text(session_count: nil, ignore_tracking_mode: false)
    unless ignore_tracking_mode || actively_tracked?
      return watering_instruction_text || I18n.t("plants.watering_status.unscheduled")
    end

    if !ignore_tracking_mode && tracking? && tracking_started_at.present?
      count = session_waterings_count(session_count)
      if count == 0 && awaiting_first_session_watering?(session_count: count)
        return I18n.t("plants.tracking.awaiting_first", count: 0, required: baseline_waterings_required)
      elsif min_watering_freq.nil? || max_watering_freq.nil?
        return I18n.t("plants.tracking.in_progress", count: count, required: baseline_waterings_required)
      end
    end

    ref = effective_last_watering_date
    if ref && min_watering_freq && max_watering_freq
      min_watering_days = ((ref + min_watering_freq.days) - Time.zone.now.to_date).to_i
      max_watering_days = ((ref + max_watering_freq.days) - Time.zone.now.to_date).to_i
      if max_watering_days < 0
        late_days_val = max_watering_days * -1
        I18n.t("plants.watering_status.late", count: late_days_val, days: late_days_val)
      elsif max_watering_days == 0
        I18n.t("plants.watering_status.today")
      elsif min_watering_days > 0
        if min_watering_freq == max_watering_freq
          I18n.t("plants.watering_status.in_days", count: min_watering_days, days: min_watering_days)
        else
          I18n.t("plants.watering_status.in_range", min: min_watering_days, max: max_watering_days)
        end
      else
        I18n.t("plants.watering_status.within", count: max_watering_days, days: max_watering_days)
      end
    else
      if ref.nil?
        I18n.t("plants.watering_status.never_watered", default: "Water this plant to begin tracking")
      else
        I18n.t("plants.watering_status.unscheduled")
      end
    end
  end

  def time_until_watering_short_text(session_count: nil, ignore_tracking_mode: false)
    unless ignore_tracking_mode || actively_tracked?
      return watering_instruction_text || "—"
    end

    if !ignore_tracking_mode && tracking? && tracking_started_at.present?
      count = session_waterings_count(session_count)
      if (count == 0 && awaiting_first_session_watering?(session_count: count)) || min_watering_freq.nil? || max_watering_freq.nil?
        return I18n.t("plants.tracking.short_progress", count: count, required: baseline_waterings_required)
      end
    end

    ref = effective_last_watering_date
    if ref && min_watering_freq && max_watering_freq
      max_watering_days = ((ref + max_watering_freq.days) - Time.zone.now.to_date).to_i
      if max_watering_days < 0
        late_days_val = max_watering_days * -1
        I18n.t("plants.watering_status.short_late", count: late_days_val, days: late_days_val)
      elsif max_watering_days == 0
        I18n.t("plants.watering_status.short_today")
      else
        min_watering_days = ((ref + min_watering_freq.days) - Time.zone.now.to_date).to_i
        if min_watering_days > 0
          if min_watering_freq == max_watering_freq
            I18n.t("plants.watering_status.short_in_days", count: min_watering_days, days: min_watering_days)
          else
            I18n.t("plants.watering_status.short_in_range", min: min_watering_days, max: max_watering_days)
          end
        else
          I18n.t("plants.watering_status.short_within", count: max_watering_days, days: max_watering_days)
        end
      end
    else
      "—"
    end
  end

  def snoozed?
    snoozed_until.present? && snoozed_until > Time.current
  end

  def snooze!(duration_days)
    update!(snoozed_until: duration_days.days.from_now)
  end

  def unsnooze!
    update!(snoozed_until: nil)
  end

  def watering_urgency(session_count: nil, ignore_tracking_mode: false)
    return :scheduled unless ignore_tracking_mode || actively_tracked?
    if !ignore_tracking_mode && awaiting_first_session_watering?(session_count: session_count)
      return :scheduled
    end
    ref = effective_last_watering_date
    return :scheduled unless ref && max_watering_freq
    max_watering_days = ((ref + max_watering_freq.days) - Time.zone.now.to_date).to_i
    max_watering_days <= 0 ? :needs_water : :scheduled
  end

  def last_fertilized
    if waterings.nil? || waterings.empty?
      nil
    else
      last_fertilization = waterings.order(:watered_at).reverse.find {|w| w.notes =~ /fertilizer/}
      last_fertilization ? last_fertilization.watered_at&.to_date : nil
    end
  end

  def set_default_max_watering_freq
    if min_watering_freq.present? && max_watering_freq.blank?
      self.max_watering_freq = min_watering_freq
    end
  end

  def generate_view_share_token!
    return if view_shared?
    update!(view_share_token: view_share_token || SecureRandom.urlsafe_base64(16), view_share_enabled: true,
            view_share_started_at: Time.current)
  end

  def revoke_view_share_token!
    update!(view_share_enabled: false)
  end

  def regenerate_view_share_token!
    update!(view_share_token: SecureRandom.urlsafe_base64(16), view_share_enabled: true, view_share_started_at: Time.current)
  end

  def view_shared?
    view_share_token.present? && view_share_enabled?
  end

  def strip_whitespace
    if changes['location']
      self.location = self.location.strip
    end
    if changes['name']
      self.name = self.name.strip
    end
    if changes['pot']
      self.pot = self.pot.strip
    end
  end

  # Coordinates are meaningful only against the diagram they were placed on, so moving a
  # plant to another location sends it back to that location's tray instead of dropping it
  # at whatever spot it happened to occupy before.
  # NOTE: `plants#bulk_set_location` reassigns with `update_all` and skips this callback —
  # it clears the columns itself.
  def clear_layout_on_location_change
    return unless will_save_change_to_location_id?

    self.layout_x = nil
    self.layout_y = nil
  end

  def self.create_from_json(json, project)
    p = Plant.new do |p|
      p.id = json['id']
      p.uid = json['uid']
      p.project = project
      p.name = json['name']
      p.location = json['location']
      p.container = json['container']
      p.min_watering_freq = json['min_watering_freq'] || json['watering_frequency']
      p.max_watering_freq = json['max_watering_freq'] || json['watering_frequency']
      p.date_last_watering = json['date_last_watering']
      p.archived = json['archived']
      p.created_at = json['created_at']
    end
    p.save
    p
  end

  def self.next_uid
    starting_id = 1
    max = Plant.pluck(:uid).max
    max ? max + 1 : starting_id
  end

  def self.ransackable_attributes(auth_object = nil)
    %w[uid name pot date_last_watering location_id recipe_id
        date_sort_watering min_watering_freq max_watering_freq date_min_watering date_max_watering
        archived created_at updated_at project_id date_last_watering graphic]
  end
  def self.ransackable_associations(auth_object = nil)
    %w[location recipe]
  end

  def location_with_zone
    if location.nil?
      nil
    elsif zone.nil?
      self.location
    else
      "#{self.location} - #{self.zone}"
    end
  end

  def last_watering_text
    self.last_watering&.watering_text
  end

  def latest_moisture_reading
    soil_moisture_readings.recent.first
  end

  def latest_moisture_value
    latest_moisture_reading&.display_value
  end

  # private

  def sync_watering_dates_if_schedule_changed
    if previous_changes[:min_watering_freq] || previous_changes[:max_watering_freq]
      update_watering_dates
    end
  end

  def update_watering_dates
    dates = waterings.reorder(:watered_at).pluck(:watered_at).compact.map(&:to_date)
    self.date_last_watering = dates.last
    if caught_up_on.present? && date_last_watering.present? && date_last_watering >= caught_up_on
      self.caught_up_on = nil
    end
    recompute_schedule_dates!
    save
  end

  def recompute_schedule_dates!
    ref = effective_last_watering_date
    if ref
      self.date_min_watering = min_watering_freq ? ref + min_watering_freq : nil
      self.date_max_watering = max_watering_freq ? ref + max_watering_freq : nil
      self.date_sort_watering = min_watering_freq && max_watering_freq ? ref + (max_watering_freq + min_watering_freq) / 2 : nil
    else
      self.date_min_watering = nil
      self.date_max_watering = nil
      self.date_sort_watering = nil
    end
  end
end
