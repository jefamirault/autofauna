require "test_helper"

class LocaleSwitchingTest < ActionDispatch::IntegrationTest
  test "a supported locale is used and remembered" do
    get new_session_path(locale: "es")
    assert_select "html[lang=es]"

    get new_session_path
    assert_select "html[lang=es]"
  end

  test "an unknown locale falls back to the default and isn't remembered" do
    get new_session_path(locale: "es' OR 1=1--")
    assert_response :success
    assert_select "html[lang=en]"
    assert cookies[:locale].blank?
  end

  test "an unknown locale keeps the language already chosen" do
    get new_session_path(locale: "es")
    get new_session_path(locale: "xx")
    assert_response :success
    assert_select "html[lang=es]"
    assert_equal "es", cookies[:locale]
  end

  test "blank and nested locale params fall back to the default" do
    ["locale=", "locale[]=es", "locale[a]=es"].each do |query|
      get "#{new_session_path}?#{query}"
      assert_response :success, query
      assert_select "html[lang=en]"
    end
  end

  test "an unknown locale cookie falls back to the default" do
    cookies[:locale] = "xx"
    get new_session_path
    assert_response :success
    assert_select "html[lang=en]"
  end
end
