require "test_helper"

class DevSessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @original_email = ENV["DEV_LOGIN_EMAIL"]
    ENV.delete("DEV_LOGIN_EMAIL")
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
    users(:two).update_columns(admin: true)
    post dev_login_url
    assert_signed_in_as users(:two)
  end

  test "an unknown DEV_LOGIN_EMAIL signs nobody in" do
    ENV["DEV_LOGIN_EMAIL"] = "nobody@example.com"
    post dev_login_url
    assert_redirected_to new_session_url
    assert_signed_in_as nil
  end

  test "refuses requests from another machine" do
    post dev_login_url, env: { "REMOTE_ADDR" => "203.0.113.5" }
    assert_response :not_found
    assert_signed_in_as nil
  end

  private

  def assert_signed_in_as(user)
    jar = ActionDispatch::Cookies::CookieJar.build(@request, cookies.to_hash)
    user_id = jar.encrypted[:user_id]
    user ? assert_equal(user.id, user_id) : assert_nil(user_id)
  end
end
