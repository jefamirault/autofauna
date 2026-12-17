class SharedPlantsController < ApplicationController
  skip_before_action :require_onboarding
  before_action :set_plant

  def show
    last = @plant.last_watering
    # Prefill amount only: notes from before the link was shared are owner history.
    @watering = Watering.new(watered_at: Time.zone.now, volume: last&.volume, units: last&.units)
    build_timeline
    render layout: 'shared'
  end

  def create_watering
    if @view_only
      redirect_to shared_plant_path(token: params[:token]), alert: "View-only access" and return
    end
    @watering = @plant.waterings.new(params[:watering].present? ? shared_watering_params : quick_watering_attrs)

    if @watering.save
      redirect_to shared_plant_path(token: @plant.share_token), notice: t('shared_plants.watered_notice')
    else
      build_timeline
      render :show, layout: 'shared', status: :unprocessable_entity
    end
  end

  private

  def set_plant
    @plant = Plant.find_by(share_token: params[:token])
    if @plant&.share_enabled?
      @view_only = false
      return
    end

    @plant = Plant.find_by(view_share_token: params[:token])
    if @plant&.view_share_enabled?
      @view_only = true
      return
    end

    @plant = nil
    render 'not_found', layout: 'shared', status: :not_found and return
  end

  # Only history from the current sitting period: whoever holds the link sees
  # what happened since it was turned on, not the plant's full record.
  def build_timeline
    # Minute precision: the watering form's time field drops seconds, so a watering
    # logged in the same minute the link was turned on must still count.
    @shared_since = ((@view_only ? @plant.view_share_started_at : @plant.share_started_at) || Time.current).beginning_of_minute
    @log_entries = @plant.log_entries.where(timestamp: @shared_since..).reverse
    log_items = @log_entries.map { |entry| { type: :log_entry, date: entry.timestamp, object: entry } }
    watering_items = @plant.waterings.where(watered_at: @shared_since..).map { |watering| { type: :watering, date: watering.watered_at, object: watering } }
    @timeline = (log_items + watering_items).sort_by { |item| item[:date] }.reverse
    @shared_view = true
  end

  # One tap on "Water now": record the time, and carry forward only the amount.
  # Notes, fertilizer recipe and TDS are the owner's and would misdescribe this watering.
  def quick_watering_attrs
    last = @plant.last_watering
    { watered_at: Time.current, volume: last&.volume, units: last&.units }
  end

  def shared_watering_params
    params.require(:watering).permit(:watered_at, :volume, :units, :notes)
  end
end
