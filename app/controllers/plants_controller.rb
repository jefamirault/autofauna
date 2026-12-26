class PlantsController < ApplicationController
  before_action :authenticate
  before_action :set_project
  before_action :set_plant, only: %i[ show edit update destroy create_share revoke_share update_share regenerate_share create_view_share revoke_view_share regenerate_view_share snooze unsnooze mark_up_to_date start_tracking stop_tracking ]
  before_action :authorize_viewer, only: [:index, :show]
  before_action :authorize_editor, except: [:index, :show]

  def water
    @plant = current_project.plants.find(params[:plant_id])
    redirect_to new_watering_path(plant_id: @plant.id, volume: params[:volume], units: params[:units], notes: params[:notes],
      recipe_batch_id: params[:recipe_batch_id], recipe_id: params[:recipe_id], tds: params[:tds])
  end

  def quick_water
    @plant = current_project.plants.find(params[:plant_id])
    @watering = @plant.quick_water!

    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plants_path }
    end
  end

  # POST /plants/bulk_water — water every selected plant, optionally with shared details.
  def bulk_water
    @watered = current_project.plants.where(id: bulk_ids).map { |p| p.quick_water!(overrides: watering_overrides) }

    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plants_path, notice: t('plants.bulk.watered', count: @watered.size) }
    end
  end

  # POST /plants/bulk_archive
  def bulk_archive
    count = current_project.plants.where(id: bulk_ids).update_all(archived: true)
    redirect_to plants_path(forward_params), notice: t('plants.bulk.archived', count: count)
  end

  # POST /plants/bulk_set_location
  def bulk_set_location
    location = current_project.locations.find_by(id: params[:location_id])
    # `update_all` skips `Plant#clear_layout_on_location_change`, so drop the diagram
    # coordinates here too — they only mean something on the old location's canvas.
    count = current_project.plants.where(id: bulk_ids)
      .update_all(location_id: location&.id, layout_x: nil, layout_y: nil)
    redirect_to plants_path(forward_params),
      notice: t('plants.bulk.relocated', count: count, name: location&.name || t('plants.index.no_location'))
  end

  # POST /plants/mark_all_up_to_date
  def mark_all_up_to_date
    count = current_project.mark_all_plants_up_to_date!
    redirect_to plants_path(forward_params), notice: t('plants.tracking.marked_all_up_to_date', count: count)
  end

  # POST /plants/bulk_mark_up_to_date
  def bulk_mark_up_to_date
    plants = current_project.plants.where(id: bulk_ids)
    plants.find_each(&:mark_up_to_date!)
    redirect_to plants_path(forward_params), notice: t('plants.tracking.marked_up_to_date_bulk', count: plants.size)
  end

  # POST /plants/bulk_start_tracking
  def bulk_start_tracking
    plants = current_project.plants.where(id: bulk_ids)
    plants.find_each(&:start_tracking!)
    redirect_to plants_path(forward_params), notice: t('plants.tracking.started_bulk', count: plants.size)
  end

  # POST /plants/bulk_stop_tracking
  def bulk_stop_tracking
    plants = current_project.plants.where(id: bulk_ids)
    plants.find_each(&:stop_tracking!)
    redirect_to plants_path(forward_params), notice: t('plants.tracking.stopped_bulk', count: plants.size)
  end

  # PATCH /plants/update_tracking_settings
  def update_tracking_settings
    if current_project.update(tracking_settings_params)
      dest = params[:return_to] == "settings" ? settings_path : plants_path(forward_params)
      redirect_to dest, notice: t('plants.tracking.settings_saved')
    else
      dest = params[:return_to] == "settings" ? settings_path : plants_path(forward_params)
      redirect_to dest, alert: current_project.errors.full_messages.to_sentence
    end
  end

  # GET /plants or /plants.json
  # Renders every active plant; the `search` query string (issue #102) is evaluated client-side
  # by location_filter_controller, so filtering never round-trips to the server.
  def index
    @search = PlantSearchQuery.from_params(params, current_project)
    base_scope = current_project.plants.where(archived: false)
    ordered_scope = case current_project.tracking_mode
                    when "baseline_rotation", "manual_select"
                      base_scope.order(
                        Arel.sql("CASE WHEN plants.tracking_state = #{Plant.tracking_states[:tracking]} THEN 0 ELSE 1 END ASC"),
                        :date_max_watering, :date_min_watering, :uid
                      )
                    when "instructions_only"
                      base_scope.order(
                        Arel.sql("CASE WHEN plants.min_watering_freq IS NULL THEN 1 ELSE 0 END ASC"),
                        :min_watering_freq, :uid
                      )
                    else
                      base_scope.order(:date_max_watering, :date_min_watering)
                    end
    @plants = ordered_scope.includes(:project, :location, :recipe, :plant_recipes, :recipes, :plant_groups,
                                     last_watering: [:recipe_batch, :recipe_source])

    @session_watering_counts = preload_session_watering_counts(@plants)

    @overdue_plants = @plants.select do |p|
      !p.snoozed? && p.actively_tracked? && p.late_days > 0 &&
        !(p.tracking? && p.tracking_started_at.present? && (@session_watering_counts[p.id] || 0) == 0)
    end
    @overdue_count = @overdue_plants.size
    @max_late_days = @overdue_plants.map(&:late_days).max || 0
    @active_tracking_plants = @plants.select(&:tracking?)
    @tracking_slots_remaining = current_project.tracking_slots_remaining
    @suggested_tracking_plants = if @tracking_slots_remaining > 0
      current_project.suggested_plants_for_tracking(limit: @tracking_slots_remaining).includes(:location)
    else
      []
    end

    # Location filter buttons, by plant count (descending). Counts are recomputed client-side
    # against the current query; these are the unfiltered starting values.
    @location_filters = @plants.group_by(&:location).map { |loc, plants|
      { name: loc&.name, id: loc&.id, count: plants.size, color: loc&.hex_color || '#999999' }
    }.sort_by { |f| [f[:id] ? 0 : 1, -f[:count], f[:name].to_s.downcase] }

    # Recipe filter buttons cover every recipe a plant uses (recipe: matches any of them).
    if feature_enabled?(:use_fertilizers)
      recipe_counts = @plants.flat_map(&:recipes).tally
      @recipe_filters = recipe_counts.map { |recipe, count|
        { name: recipe.name, id: recipe.id, count: count, color: recipe.hex_color }
      }.sort_by { |f| [-f[:count], f[:name].to_s.downcase] }
      no_recipe_count = @plants.count { |p| p.recipes.empty? }
      @recipe_filters << { name: nil, id: nil, count: no_recipe_count, color: '#999999' } if no_recipe_count > 0
    else
      @recipe_filters = []
    end

    @snoozed_count = current_project.plants.where(archived: false)
                                    .where("snoozed_until > ?", Time.current).count

    @saved_searches = current_project.saved_searches.where(user_id: current_user.id).order(:name)

    # Bulk-action bar dropdowns (all project locations/groups, not just those in results)
    @all_locations = current_project.locations.order(Arel.sql("LOWER(name)"))
    @all_groups = current_project.plant_groups.order(Arel.sql("LOWER(name)"))

    @display_mode = PlantSearchQuery.display_mode(@search)
    @display_mode = "watering" if @display_mode == "recipe" && !feature_enabled?(:use_fertilizers)

    # Always build location groups (needed for client-side display mode switching)
    grouped = @plants.group_by { |p| [p.location&.name, p.location&.hex_color || '#999999'] }
    no_location = grouped.delete([nil, '#999999']) || []
    @plants_by_location = grouped.sort_by { |(name, _color), _plants| (name || '').downcase }.to_h
    @plants_by_location[[I18n.t('plants.index.no_location'), '#999999']] = no_location if no_location.any?

    # Always build recipe groups (needed for client-side display mode switching)
    if feature_enabled?(:use_fertilizers)
      grouped = @plants.group_by { |p| [p.recipe&.name, p.recipe&.hex_color || '#999999'] }
      no_recipe = grouped.delete([nil, '#999999']) || []
      @plants_by_recipe = grouped.sort_by { |(name, _color), _plants| (name || '').downcase }.to_h
      @plants_by_recipe[[I18n.t('plants.index.no_recipe'), '#999999']] = no_recipe if no_recipe.any?
    else
      @plants_by_recipe = {}
    end

    respond_to do |format|
      format.json { @plants = current_project.plants }
      format.html
    end
  end

  def archive
    default_search_params = {
      archived_eq: true,
      project_id_eq: current_project.id
    }
    force_search_params = {

    }
    if params['q'].nil?
      params['q'] = default_search_params
    else
      params['q'].merge! project_id_eq: current_project.id
      params['q'].merge! archived_eq: true
    end
    @q = current_project.plants.ransack(params['q'])

    @q.sorts = ['date_max_watering asc', 'date_min_watering asc'] if @q.sorts.empty?
    @plants = @q.result(distinct: true).includes(:project, :location, :recipe, :last_watering)

    respond_to do |format|
      format.json { @plants = current_project.plants }
      format.html
    end
  end

  # GET /plants/1 or /plants/1.json
  def show
    @log_entries = @plant.log_entries.reverse

    # Combine log entries, waterings, and standalone moisture readings into a single timeline
    log_items = @log_entries.map { |entry| { type: :log_entry, date: entry.timestamp, object: entry } }
    watering_items = feature_enabled?(:track_waterings) ? @plant.waterings.map { |watering| { type: :watering, date: watering.watered_at, object: watering } } : []
    moisture_items = feature_enabled?(:track_soil_moisture) ? @plant.soil_moisture_readings.where(timing: :standalone).map { |reading| { type: :moisture_reading, date: reading.measured_at, object: reading } } : []

    @timeline = (log_items + watering_items + moisture_items).sort_by { |item| item[:date] }.reverse
  end

  # GET /plants/new
  def new
    @plant = Plant.new project: current_project, uid: current_project.next_uid
  end

  # GET /plants/1/edit
  def edit
  end

  # POST /plants or /plants.json
  def create
    @plant = current_project.plants.new(plant_params)

    respond_to do |format|
      if @plant.save
        assign_plant_recipes(@plant)
        assign_plant_groups(@plant)
        format.html { redirect_to plant_url(@plant), notice: t('plants.messages.create_success') }
        format.json { render :show, status: :created, location: @plant }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @plant.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /plants/1 or /plants/1.json
  def update
    respond_to do |format|
      if @plant.update(plant_params)
        purge_custom_image_if_requested(@plant)
        assign_plant_recipes(@plant)
        assign_plant_groups(@plant)
        format.html { redirect_to plant_url(@plant), notice: t('plants.messages.update_success') }
        format.json { render :show, status: :ok, location: @plant }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @plant.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /plants/1 or /plants/1.json
  def destroy
    @plant.destroy

    respond_to do |format|
      format.html { redirect_to plants_url, notice: t("plants.messages.delete_success") }
      format.json { head :no_content }
    end
  end

  def suggest_graphic
    name = params[:name]
    matched_graphic = Plant.match_graphic_for_name(name)
    render json: { graphic: matched_graphic }
  end

  def import

  end
  def process_file
    json = params['plants'].read
    plants = JSON.parse json
    plants = [plants] if plants.class == Hash
    requested = plants.count
    created = plants.map {|j| Plant.create_from_json j, current_project }.map {|p| p.new_record? ? 0 : 1 }.reduce :+
    if created > 0
      redirect_to plants_path, notice: "Successully imported #{created} out of #{requested} plant#{requested > 1 ? 's' : ''}."
    else
      redirect_to plants_path, alert: "No plants imported."
    end
  end

  def create_share
    @plant.generate_share_token!
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plant_path(@plant), notice: t('plants.messages.share_created') }
    end
  end

  def revoke_share
    @plant.revoke_share_token!
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plant_path(@plant), notice: t('plants.messages.share_revoked') }
    end
  end

  # PATCH /plants/:id/share — set (or clear) the date the watering link's sitter is needed until.
  def update_share
    @plant.update!(share_ends_on: params[:share_ends_on].presence)
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plant_path(@plant), notice: t('plants.messages.share_updated', default: 'Watering link updated') }
    end
  end

  def regenerate_share
    @plant.regenerate_share_token!
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plant_path(@plant), notice: t('plants.messages.share_regenerated') }
    end
  end

  def create_view_share
    @plant.generate_view_share_token!
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plant_path(@plant), notice: t('plants.messages.view_share_created', default: 'Viewing link created') }
    end
  end

  def revoke_view_share
    @plant.revoke_view_share_token!
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plant_path(@plant), notice: t('plants.messages.view_share_revoked', default: 'Viewing link revoked') }
    end
  end

  def regenerate_view_share
    @plant.regenerate_view_share_token!
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plant_path(@plant), notice: t('plants.messages.view_share_regenerated', default: 'Viewing link regenerated') }
    end
  end

  def snooze
    days = params[:days].to_i
    days = 1 unless [1, 3, 7].include?(days)
    @plant.snooze!(days)
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plants_path, notice: t('plants.messages.snoozed', default: "#{@plant.name} snoozed for #{days} day(s)") }
    end
  end

  def unsnooze
    @plant.unsnooze!
    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to plants_path, notice: t('plants.messages.unsnoozed', default: "#{@plant.name} snooze cancelled") }
    end
  end

  def mark_up_to_date
    @plant.mark_up_to_date!
    respond_to do |format|
      format.turbo_stream { render "plants/plant_updated" }
      format.html { redirect_back fallback_location: plant_path(@plant), notice: t('plants.tracking.marked_up_to_date', name: @plant.name) }
    end
  end

  def start_tracking
    @plant.start_tracking!
    respond_to do |format|
      format.turbo_stream { render "plants/plant_updated" }
      format.html { redirect_back fallback_location: plant_path(@plant), notice: t('plants.tracking.started_one', name: @plant.name) }
    end
  end

  def stop_tracking
    @plant.stop_tracking!
    respond_to do |format|
      format.turbo_stream { render "plants/plant_updated" }
      format.html { redirect_back fallback_location: plant_path(@plant), notice: t('plants.tracking.stopped_one', name: @plant.name) }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_plant
      @plant = current_project.plants.find(params[:id])
    end

    def set_project
      if params[:project_id]
        # Switching projects (projects index links here) must not select a project the
        # user isn't a member of: that would persist a foreign project in their cookie.
        project = Project.find(params[:project_id])
        raise ActiveRecord::RecordNotFound unless authorized?(current_user, :viewer, project)
        set_current_project project
      elsif current_project.nil?
        auto_select_project(current_user)
        redirect_to new_session_path unless current_project
      end
    end

    # Only allow a list of trusted parameters through.
    def plant_params
      # NOTE: project_id is intentionally NOT permitted — the plant's project is set
      # from current_project (create) / fixed on the record (update). Permitting it
      # would let a client create or move a plant into another tenant's project.
      params.require(:plant).permit(:name, :uid, :zone_id, :location_id, :pot, :archived, :min_watering_freq, :max_watering_freq, :manual_watering_frequency, :graphic, :custom_image, :notifications_enabled, :recipe_id)
    end

    # Purge the uploaded image when the form asked to remove it and no replacement was uploaded.
    def purge_custom_image_if_requested(plant)
      return unless params.dig(:plant, :remove_custom_image) == "1"
      return if plant_params[:custom_image].present?

      plant.custom_image.purge
    end

    def assign_plant_recipes(plant)
      recipe_ids = params[:plant][:recipe_ids]
      return unless recipe_ids

      selected_ids = recipe_ids.reject(&:blank?).map(&:to_i)
      valid_ids = current_project.recipes.where(id: selected_ids).pluck(:id)

      plant.plant_recipes.where.not(recipe_id: valid_ids).destroy_all
      existing_ids = plant.plant_recipes.pluck(:recipe_id)
      (valid_ids - existing_ids).each_with_index do |rid, idx|
        plant.plant_recipes.create!(recipe_id: rid, position: existing_ids.size + idx)
      end
      plant.sync_primary_recipe!
    end

    # Sync group membership from the form, scoped to current_project (prevents IDOR).
    def assign_plant_groups(plant)
      group_ids = params[:plant][:plant_group_ids]
      return unless group_ids

      selected_ids = group_ids.reject(&:blank?).map(&:to_i)
      valid_ids = current_project.plant_groups.where(id: selected_ids).pluck(:id)
      plant.plant_group_ids = valid_ids
    end

    # Selected plant ids from a bulk-action form.
    def bulk_ids
      Array(params[:plant_ids]).reject(&:blank?).map(&:to_i)
    end

    # Optional watering details applied to every selected plant. Recipe/batch are scoped
    # to the current project to prevent IDOR; blanks are dropped so carry-forward applies.
    def watering_overrides
      o = params.fetch(:watering, {}).permit(:volume, :units, :notes, :recipe_id, :recipe_batch_id, :tds).to_h
      o.delete("recipe_id")       if o["recipe_id"].present?       && !current_project.recipes.exists?(o["recipe_id"])
      o.delete("recipe_batch_id") if o["recipe_batch_id"].present? && !current_project.recipe_batches.exists?(o["recipe_batch_id"])
      o
    end

    # Carry search/filter context through bulk redirects so the reloaded index keeps state.
    def forward_params
      params.permit(:search).to_h
    end

    def tracking_settings_params
      params.require(:project).permit(
        :tracking_mode,
        :tracking_batch_size,
        :baseline_waterings_required,
        :baseline_refresh_days
      )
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
end
