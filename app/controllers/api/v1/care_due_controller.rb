# Plants that need water now or soon, as JSON, for an external dashboard.
#
#   GET /api/v1/care_due?project_id=1&days=2
#   Authorization: Bearer <project api key>
#
# Read-only. Authorizes with the project API key rather than a session, so it
# is the one place outside /transmit that skips the usual authenticate /
# ensure_project chain; every query below is still scoped through the project
# the key belongs to. See docs/api-sensors.md.
class Api::V1::CareDueController < ApplicationController
  include ApiKeyAuthentication

  skip_before_action :require_onboarding

  MAX_DAYS = 14

  def index
    project = project_for_api_key(params[:project_id], api_key_from_headers)
    return render(json: { error: 'Unauthorized' }, status: :unauthorized) unless project

    today = Time.zone.now.to_date
    days = params[:days].to_i.clamp(0, MAX_DAYS)
    plants = project.plants
                    .where(archived: [false, nil])
                    .where('snoozed_until IS NULL OR snoozed_until <= ?', Time.current)
                    .where('date_max_watering <= ?', today + days)
                    .includes(:location)
                    .order(:date_max_watering, :name)

    render json: {
      project_id: project.id,
      today: today,
      plants: plants.map { |plant| plant_json(plant, today) }
    }
  end

  private

  # due_on is the last day of the watering window (date_max_watering), the same
  # line Plant#watering_urgency draws between "scheduled" and "needs water".
  def plant_json(plant, today)
    days_until_due = (plant.date_max_watering - today).to_i
    {
      id: plant.id,
      name: plant.name,
      location: plant.location&.name,
      last_watered_on: plant.date_last_watering,
      due_on: plant.date_max_watering,
      days_until_due: days_until_due,
      status: days_until_due <= 0 ? 'needs_water' : 'scheduled',
      url: plant_url(plant)
    }
  end
end
