require "test_helper"

class PlantPhotosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @plant = plants(:one)
    @foreign = plants(:plant_p2)
    sign_in users(:one)
  end

  def upload = fixture_file_upload("plant.png", "image/png")

  def create_photo(plant = @plant, **attrs)
    plant.plant_photos.create!(
      picture: { io: File.open(Rails.root.join("test/fixtures/files/plant.png")), filename: "p.png", content_type: "image/png" },
      taken_on: Time.zone.today, **attrs
    )
  end

  test "index prompts for due plants and stops once a photo is added" do
    get plants_path
    assert_select "a[href=?]", new_plant_photo_path(@plant, return_to: "plants")

    post plant_photos_path(@plant), params: {
      plant_photo: { picture: upload, taken_on: Time.zone.today }, use_as_main: "1", return_to: "plants"
    }
    assert_redirected_to plants_path
    assert @plant.reload.custom_image.attached?

    get plants_path
    assert_select "a[href=?]", new_plant_photo_path(@plant, return_to: "plants"), count: 0
  end

  test "new and edit forms render, in both languages" do
    photo = create_photo(milestone: "transplanted", notes: "New pot")
    %w[en es].each do |locale|
      get new_plant_photo_path(@plant, locale: locale)
      assert_response :success
      get edit_plant_photo_path(@plant, photo, locale: locale)
      assert_response :success
      get plant_path(@plant, locale: locale)
      assert_select ".plant-photos li", 1
      get plants_path(locale: locale)
      assert_no_match(/translation missing: \w+\.plants\.photos/i, response.body)
    end
  end

  test "photo without a file is rejected" do
    assert_no_difference("PlantPhoto.count") do
      post plant_photos_path(@plant), params: { plant_photo: { taken_on: Time.zone.today } }
    end
    assert_response :unprocessable_entity
  end

  test "leaving the main image box unchecked keeps the current image" do
    post plant_photos_path(@plant), params: { plant_photo: { picture: upload, taken_on: Time.zone.today } }
    assert_redirected_to plant_path(@plant)
    assert_not @plant.reload.custom_image.attached?
  end

  test "update and destroy" do
    photo = create_photo
    patch plant_photo_path(@plant, photo), params: { plant_photo: { milestone: "flowering", notes: "First bloom" } }
    assert_equal ["flowering", "First bloom"], photo.reload.values_at(:milestone, :notes)

    assert_difference("PlantPhoto.count", -1) { delete plant_photo_path(@plant, photo) }
  end

  test "another project's plants and photos are out of reach" do
    foreign_photo = create_photo(@foreign)
    assert_no_difference("PlantPhoto.count") do
      post plant_photos_path(@foreign), params: { plant_photo: { picture: upload, taken_on: Time.zone.today } }
      delete plant_photo_path(@foreign, foreign_photo)
      delete plant_photo_path(@plant, foreign_photo)
    end
  end

  test "viewers cannot add photos and see no prompt" do
    delete session_path
    viewer = users(:two)
    projects(:one).add_viewer(viewer)
    sign_in viewer
    get plants_path(project_id: projects(:one).id)
    assert_select "a[href=?]", new_plant_photo_path(@plant, return_to: "plants"), count: 0
    assert_no_difference("PlantPhoto.count") do
      post plant_photos_path(@plant), params: { plant_photo: { picture: upload, taken_on: Time.zone.today } }
    end
  end

  test "not now hides due prompts in the current project only" do
    post snooze_photo_prompts_plants_path(search: "loc:x")
    assert_redirected_to plants_path(search: "loc:x")
    assert_not @plant.reload.needs_photo?
    assert @foreign.reload.needs_photo?
  end

  test "settings turn prompts off and change the interval" do
    patch update_tracking_settings_plants_path, params: { project: { photo_prompts_enabled: "0", photo_interval_months: 3 } }
    project = projects(:one).reload
    assert_not project.photo_prompts_enabled?
    assert_equal 3, project.photo_interval_months
  end

  test "an image uploaded on the plant form joins the history, and the milestone is saved" do
    patch plant_path(@plant), params: { plant: { custom_image: upload, photo_milestone: "repotted", photo_milestone_on: Time.zone.today } }
    assert_equal 1, @plant.plant_photos.count
    assert_equal "repotted", @plant.reload.photo_milestone
    patch plant_path(@plant), params: { plant: { name: "Renamed" } }
    assert_equal 1, @plant.plant_photos.count
  end
end
