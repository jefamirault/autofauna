class WateringsController < ApplicationController
  before_action :authenticate
  before_action :ensure_project
  before_action :require_track_waterings, except: [:create, :new]
  before_action :set_watering, only: %i[ show edit update destroy ]
  before_action :authorize_viewer, only: [:index, :show]
  before_action :authorize_editor, except: [:index, :show]

  # GET /waterings or /waterings.json
  def index
    @per_page = 50
    @total = current_project.waterings.count
    @total_pages = (@total.to_f / @per_page).ceil
    @page = [[params[:page].to_i, 1].max, @total_pages].min
    @page = 1 if @page < 1
    @waterings = current_project.waterings.includes(:plant)
                                .reorder(watered_at: :desc, updated_at: :desc)
                                .offset((@page - 1) * @per_page)
                                .limit(@per_page)
  end

  # GET /waterings/1 or /waterings/1.json
  def show
  end

  # GET /waterings/new
  def new
    # The prefilled plant must be one of this project's (404 otherwise), so the form never
    # renders another tenant's plant or its moisture readings.
    plant = current_project.plants.find(params[:plant_id]) if params[:plant_id].present?
    @watering = Watering.new plant: plant, watered_at: Time.zone.now, volume: params[:volume], units: params[:units], notes: params[:notes],
      recipe_batch_id: params[:recipe_batch_id], recipe_id: params[:recipe_id], recipe_source_id: params[:recipe_source_id], tds: params[:tds]

    # Check for recent standalone moisture reading (within last hour) to pre-fill
    if @watering.plant
      @recent_moisture_reading = @watering.plant.soil_moisture_readings
        .where(timing: :standalone)
        .where('measured_at >= ?', 1.hour.ago)
        .order(measured_at: :desc)
        .first
    end

    respond_to do |format|
      format.turbo_stream
      format.html
    end
  end

  # GET /waterings/1/edit
  def edit
    @recent_moisture_reading = nil
  end

  # POST /waterings or /waterings.json
  def create
    @watering = Watering.new(scoped_watering_params)

    respond_to do |format|
      if @watering.save
        # Logging a detailed watering reveals watering history going forward.
        current_user.enable_feature!(:track_waterings)
        enable_features_from_watering_params
        @watering.plant.reload
        format.turbo_stream do
          load_tracking_bar_state
        end
        format.html { redirect_to plant_path(@watering.plant), notice: t('waterings.messages.create_success') }
        format.json { render :show, status: :created, location: @watering }
      else
        # Quick-water carries valid data, so a save failure is exceptional;
        # respond with an empty stream (no DOM change, button re-enables).
        format.turbo_stream { render turbo_stream: [], status: :unprocessable_entity }
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @watering.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /waterings/1 or /waterings/1.json
  def update
    respond_to do |format|
      if @watering.update(scoped_watering_params)
        enable_features_from_watering_params
        format.html { redirect_to plant_url(@watering.plant), notice: t('waterings.messages.watering_updated') }
        format.json { render :show, status: :ok, location: @watering }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @watering.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /waterings/1 or /waterings/1.json
  def destroy
    @watering.destroy

    respond_to do |format|
      format.html { redirect_to plant_path(@watering.plant), notice: t("waterings.messages.delete_success") }
      format.json { head :no_content }
    end
  end

  def import

  end

  def process_file
    json = params['waterings'].read
    waterings = JSON.parse json
    waterings = [waterings] if waterings.class == Hash
    waterings.each {|w| w.delete 'url'}
    requested = waterings.count
    waterings = importable_waterings(waterings)
    created = waterings.any? ? Watering.upsert_all(waterings) : []
    if created.count > 0
      redirect_to waterings_path, notice: "Successully imported #{created.count} out of #{requested} watering#{requested > 1 ? 's' : ''}."
    else
      redirect_to waterings_path, alert: "No waterings imported."
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_watering
      @watering = current_project.waterings.find(params[:id])
    end

    # First-use feature reveal: turn on the relevant flag the first time the
    # user actually records precise amounts or soil moisture on a watering.
    def enable_features_from_watering_params
      wp = params[:watering] || {}
      if wp[:volume].present? || wp[:tds].present?
        current_user.enable_feature!(:precise_measurements)
      end
      if wp[:pre_moisture].present? || wp[:post_moisture].present?
        current_user.enable_feature!(:track_soil_moisture)
      end
    end

    # watering_params with plant_id resolved through current_project: a plant from another
    # project raises RecordNotFound (→ the standard not-found redirect), so a watering can't be
    # created on — or moved to — another tenant's plant. The recipe/source/batch ids are
    # checked against the plant's project by Watering#mix_belongs_to_plant_project.
    def scoped_watering_params
      attrs = watering_params
      attrs[:plant_id] = current_project.plants.find(attrs[:plant_id]).id if attrs[:plant_id].present?
      attrs
    end

    # Import rows go through upsert_all (no validations), so filter them here: every row must
    # be for one of this project's plants, may only reuse an id that is new or already one of
    # this project's waterings, and may only reference this project's recipes/sources/batches.
    def importable_waterings(rows)
      rows = rows.select { |w| w.is_a?(Hash) }
      plant_ids = current_project.plants.pluck(:id).to_set
      taken_ids = Watering.where(id: rows.filter_map { |w| w['id'] })
                          .where.not(plant_id: plant_ids.to_a).pluck(:id).to_set
      allowed = {
        'recipe_id' => current_project.recipes.pluck(:id).to_set,
        'recipe_source_id' => current_project.recipe_sources.pluck(:id).to_set,
        'recipe_batch_id' => current_project.recipe_batches.pluck(:id).to_set
      }
      rows.select do |w|
        plant_ids.include?(w['plant_id'].to_i) &&
          !taken_ids.include?(w['id'].to_i) &&
          allowed.all? { |key, ids| w[key].blank? || ids.include?(w[key].to_i) }
      end
    end

    # Only allow a list of trusted parameters through.
    def watering_params
      params.require(:watering).permit(:plant_id, :watered_at, :notes, :volume, :units, :tds, :recipe_batch_id, :recipe_id, :recipe_source_id, :pre_moisture, :post_moisture, :pre_moisture_reading_id)
    end
end
