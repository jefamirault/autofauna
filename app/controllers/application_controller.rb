class ApplicationController < ActionController::Base
  around_action :switch_locale
  before_action :require_onboarding

  rescue_from ActiveRecord::RecordNotFound do |exception|
    redirect_to plants_path, alert: t('errors.not_found', default: 'Record not found.')
  end

  private

  def rate_limit_exceeded
    render plain: t('errors.rate_limited'), status: :too_many_requests
  end

  def ensure_project
    if current_project.nil?
      auto_select_project(current_user)
      redirect_to new_session_path unless current_project
    end
  end

  def switch_locale(&action)
    requested = supported_locale(params[:locale])
    cookies[:locale] = { value: requested, expires: 6.months } if requested
    locale = requested || supported_locale(cookies[:locale]) || I18n.default_locale
    I18n.with_locale(locale, &action)
  end

  # nil for anything we have no translations for: I18n.with_locale raises on those,
  # and both the param and the cookie are whatever the client sends.
  def supported_locale(value)
    I18n.available_locales.map(&:to_s).find { |locale| locale == value }
  end

  def current_locale
    cookies[:locale]
  end
  helper_method :current_locale

  def authenticate
    redirect_to new_session_path unless user_signed_in?
  end

  def authorize_admin
    unless current_user&.admin?
      redirect_to request&.referer || root_path,
                  alert: "You must have admin permissions in order to do that."
    end
  end
  def authorize_viewer(project = current_project)
    auto_select_project(current_user) if current_user && project.nil?
    project = current_project  # Re-fetch after auto-select

    unless authorized?(current_user, :viewer, project)
      if project.nil?
        redirect_to new_session_path
      else
        redirect_to plants_path, alert: t('errors.missing_viewer_permission')
      end
    end
  end
  def authorize_editor(project = current_project)
    unless authorized?(current_user, :editor, project)
      redirect_to request&.referer || plants_path,
                  alert: "You do not have Editor permissions for this project."
    end
  end
  def authorized?(user, role, project = current_project)
    if !user_signed_in?
      return false
    elsif project&.owner == user || user&.admin?
      return true
    elsif !user_signed_in?
      return false
    end
    c = Collaboration.where(user: user, project: project).first
    return false if c.nil?
    permission_level = Collaboration.roles[c.role]
    required_level = Collaboration.roles[role]
    permission_level >= required_level
  end

  def set_current_project(project)
    cookies.encrypted[:project_id] = { value: project.id, expires: 1.year }
    Current.project = project
  end
  def current_project
    Current.project ||= get_project_from_session
  end
  helper_method :current_project

  def current_user
    Current.user ||= authenticate_user_from_session
  end
  helper_method :current_user

  def authenticate_user_from_session
    User.find_by(id: cookies.encrypted[:user_id])
  end
  def get_project_from_session
    Project.find_by id: cookies.encrypted[:project_id]
  end

  def user_signed_in?
    current_user.present?
  end

  def load_tracking_bar_state(plants = nil)
    return unless current_project
    if @search.nil? && request.referer.present?
      begin
        referer_query = Rack::Utils.parse_nested_query(URI.parse(request.referer).query.to_s)
        @search = referer_query["search"].presence
      rescue URI::InvalidURIError
        @search = nil
      end
    end
    plants ||= current_project.plants.where(archived: false).includes(:project)
    @session_watering_counts = preload_session_watering_counts(plants)
    @overdue_plants = plants.select do |p|
      p.overdue_for_catch_up?(session_count: @session_watering_counts[p.id] || 0)
    end
    @overdue_count = @overdue_plants.size
    @max_late_days = @overdue_plants.map(&:late_days).max || 0
    @active_tracking_plants = plants.select(&:tracking?)
    @tracking_slots_remaining = current_project.tracking_slots_remaining
    @suggested_tracking_plants = if @tracking_slots_remaining > 0
      current_project.suggested_plants_for_tracking(limit: @tracking_slots_remaining).includes(:location)
    else
      []
    end
    @photo_due_plants = plants.select(&:needs_photo?)
                              .sort_by { |p| [p.photo_due_reason == :milestone ? 0 : 1, p.photo_due_on, p.uid.to_i] }
    @tracking_bar_loaded = true
  end

  # Single query computing distinct session watering dates for all actively tracking plants.
  def preload_session_watering_counts(plants)
    tracking_plants = plants.select { |p| p.tracking? && p.tracking_started_at.present? }
    return {} if tracking_plants.empty?

    started_by_id = tracking_plants.to_h { |p| [p.id, p.tracking_started_at.beginning_of_minute] }
    min_start = started_by_id.values.min
    rows = current_project.waterings
                          .where(plant_id: started_by_id.keys)
                          .where("waterings.watered_at >= ?", min_start)
                          .reorder(nil)
                          .pluck(:plant_id, :watered_at)
    dates_by_id = Hash.new { |h, k| h[k] = Set.new }
    rows.each do |pid, watered_at|
      dates_by_id[pid] << watered_at.to_date if watered_at >= started_by_id[pid]
    end
    dates_by_id.transform_values(&:size)
  end
  helper_method :user_signed_in?

  # Dev login skips the password, so it is only for a browser on this machine. A tunnel
  # or proxy (ngrok) also connects from 127.0.0.1: refuse anything forwarded, and any
  # host that isn't localhost in case the proxy doesn't add a forwarding header.
  def dev_login_available?
    Rails.env.local? && request.local? && request.forwarded_for.nil? &&
      request.x_forwarded_host.blank? &&
      %w[localhost 127.0.0.1 [::1]].include?(request.host)
  end
  helper_method :dev_login_available?

  def show_project_ui?
    current_user&.advanced_mode?
  end
  helper_method :show_project_ui?

  def feature_enabled?(flag)
    current_user ? current_user.public_send("#{flag}?") : true
  end
  helper_method :feature_enabled?

  def can_edit?(project = current_project)
    authorized?(current_user, :editor, project)
  end
  helper_method :can_edit?

  def require_onboarding
    return unless user_signed_in?
    return if current_user.onboarding_completed?
    redirect_to onboarding_path
  end

  def require_track_waterings
    redirect_to plants_path unless feature_enabled?(:track_waterings)
  end

  def require_use_fertilizers
    redirect_to plants_path unless feature_enabled?(:use_fertilizers)
  end

  def require_track_soil_moisture
    redirect_to plants_path unless feature_enabled?(:track_soil_moisture)
  end

  def require_has_aquarium
    redirect_to plants_path unless feature_enabled?(:has_aquarium)
  end
  def login(user)
    Current.user = user
    reset_session
    cookies.encrypted[:user_id] = { value: user.id, expires: 6.months }
    discard_foreign_project_selection(user)

    # Ensure user has at least one project (for existing users)
    if user.projects.empty? && Collaboration.where(user: user).empty?
      user.projects.create(name: "My Plants")
    end
  end

  # The project cookie outlives the user cookie, so signing in as a *different*
  # user (shared browser, guest → account merge) can leave the previous user's
  # project selected — every later request then fails authorize_* and bounces to
  # /plants. Drop a selection the incoming user has no membership in; each
  # caller of `login` re-selects via auto_select_project / set_current_project.
  # A selection they can still reach is kept (e.g. an advanced-mode guest merge
  # hands their project to the target user, who should stay where they were).
  def discard_foreign_project_selection(user)
    project = get_project_from_session
    return if project && (project.owner_id == user.id ||
                          Collaboration.exists?(user_id: user.id, project_id: project.id))

    cookies.delete :project_id
    Current.project = nil
  end

  def auto_select_project(user)
    return if current_project.present?
    return if user.nil?

    project = user.projects.first || Collaboration.find_by(user: user)&.project
    set_current_project(project) if project
  end

  def logout
    Current.project = nil
    Current.user = nil
    reset_session
    cookies.delete :project_id
    cookies.delete :user_id
    redirect_to new_session_path, notice: t('account.log_out_success')
  end
end
