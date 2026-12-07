require "test_helper"

class Api::V1::CareDueControllerTest < ActionDispatch::IntegrationTest
  KEY = "care-due-test-key"

  setup do
    @project = projects(:one)
    @project.update!(api_key: KEY)
    @today = Time.zone.now.to_date
    @overdue = plants(:one)
    @soon = plants(:two)
    @overdue.update_columns(date_last_watering: @today - 10, date_max_watering: @today - 3)
    @soon.update_columns(date_last_watering: @today - 5, date_max_watering: @today + 2)
  end

  def fetch(params: {}, key: KEY)
    get api_v1_care_due_url, params: { project_id: @project.id }.merge(params),
                             headers: key ? { "Authorization" => "Bearer #{key}" } : {}
  end

  def names = response.parsed_body["plants"].map { |p| p["name"] }

  test "lists plants due today or earlier, most overdue first" do
    fetch
    assert_response :success
    assert_equal [@overdue.name], names
    plant = response.parsed_body["plants"].first
    assert_equal(-3, plant["days_until_due"])
    assert_equal "needs_water", plant["status"]
    assert_equal (@today - 3).to_s, plant["due_on"]
    assert_equal plant_url(@overdue), plant["url"]
    assert_equal @overdue.location.name, plant["location"]
  end

  test "days widens the window to plants due soon" do
    fetch(params: { days: 2 })
    assert_equal [@overdue.name, @soon.name], names
    assert_equal "scheduled", response.parsed_body["plants"].last["status"]
  end

  test "archived, snoozed and never-watered plants are left out" do
    @overdue.update_columns(archived: true)
    @soon.update_columns(date_max_watering: @today, snoozed_until: 2.days.from_now)
    fetch
    assert_empty names

    @soon.update_columns(snoozed_until: 1.day.ago)
    fetch
    assert_equal [@soon.name], names, "an expired snooze no longer hides the plant"
  end

  test "X-Api-Key header also works" do
    get api_v1_care_due_url, params: { project_id: @project.id }, headers: { "X-Api-Key" => KEY }
    assert_response :success
  end

  test "wrong, missing and query-string keys are rejected" do
    fetch(key: "wrong")
    assert_response :unauthorized
    fetch(key: nil)
    assert_response :unauthorized
    fetch(key: nil, params: { API_KEY: KEY })
    assert_response :unauthorized
    assert_equal({ "error" => "Unauthorized" }, response.parsed_body)
  end

  test "a project without an api key can never be read" do
    @project.update!(api_key: nil)
    fetch(key: "")
    assert_response :unauthorized
  end

  test "one project's key does not open another project" do
    other = projects(:two)
    plants(:plant_p2).update_columns(date_max_watering: @today - 1)
    get api_v1_care_due_url, params: { project_id: other.id }, headers: { "Authorization" => "Bearer #{KEY}" }
    assert_response :unauthorized

    fetch
    refute_includes names, plants(:plant_p2).name
  end
end
