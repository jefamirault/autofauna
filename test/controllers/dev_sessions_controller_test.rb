require "test_helper"

class DevSessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @original_email = ENV["DEV_LOGIN_EMAIL"]
    ENV.delete("DEV_LOGIN_EMAIL")
    host! "localhost"
    @by_id = User.order(:id).to_a
  end

  teardown { ENV["DEV_LOGIN_EMAIL"] = @original_email }

  test "login page offers the button" do
    get new_session_url
    assert_select "form[action=?]", dev_login_path
  end

  test "signs in the DEV_LOGIN_EMAIL user without credentials" do
    ENV["DEV_LOGIN_EMAIL"] = users(:two).email
    post dev_login_url
    assert_redirected_to plants_url
    assert_signed_in_as users(:two)
  end

  test "prefers an admin when no email is set" do
    @by_id.last.update_columns(admin: true)
    post dev_login_url
    assert_signed_in_as @by_id.last
  end

  test "falls back to the oldest user, skipping guests and disabled accounts" do
    @by_id.first.update_columns(guest: true)
    @by_id.second.update_columns(login_enabled: false)
    post dev_login_url
    assert_signed_in_as @by_id.third
  end

  test "skips a disabled admin" do
    @by_id.last.update_columns(admin: true, login_enabled: false)
    post dev_login_url
    assert_signed_in_as @by_id.first
  end

  test "a disabled DEV_LOGIN_EMAIL account signs nobody in" do
    users(:two).update_columns(login_enabled: false)
    ENV["DEV_LOGIN_EMAIL"] = users(:two).email
    post dev_login_url
    assert_redirected_to new_session_url
    assert_signed_in_as nil
  end

  test "an unknown DEV_LOGIN_EMAIL signs nobody in" do
    ENV["DEV_LOGIN_EMAIL"] = "nobody@example.com"
    post dev_login_url
    assert_redirected_to new_session_url
    assert_signed_in_as nil
  end

  test "refuses a direct request from another machine" do
    assert_refused env: { "REMOTE_ADDR" => "203.0.113.5" }
  end

  test "refuses a tunnelled request" do
    assert_refused env: { "HTTP_X_FORWARDED_FOR" => "203.0.113.5" }
  end

  test "refuses a forwarded request that claims to be local" do
    assert_refused env: { "HTTP_X_FORWARDED_FOR" => "127.0.0.1" }
  end

  test "refuses a non-localhost host even without a forwarding header" do
    host! "tunnel.example.com"
    assert_refused
  end

  test "refuses a forwarded host that claims to be localhost" do
    host! "tunnel.example.com"
    assert_refused env: { "HTTP_X_FORWARDED_HOST" => "localhost" }
  end

  private

  # The login page hides the button and a direct POST is a 404.
  def assert_refused(**options)
    get new_session_url, **options
    assert_response :success
    assert_select "form[action=?]", dev_login_path, count: 0

    post dev_login_url, **options
    assert_response :not_found
    assert_signed_in_as nil
  end

  def assert_signed_in_as(user)
    jar = ActionDispatch::Cookies::CookieJar.build(@request, cookies.to_hash)
    user_id = jar.encrypted[:user_id]
    user ? assert_equal(user.id, user_id) : assert_nil(user_id)
  end
end
