# One-click sign-in for local development: no email or password.
#
# Never reachable in production. The route is only drawn in development and test
# (config/routes.rb), and `dev_login_available?` (ApplicationController) limits it to
# a browser on this machine using a localhost address.
class DevSessionsController < ApplicationController
  skip_before_action :require_onboarding
  before_action :ensure_dev_login_available

  def create
    user = dev_user
    return redirect_to(new_session_path, alert: dev_user_missing_message) if user.nil?

    login user
    auto_select_project(user)
    redirect_to plants_path
  end

  private

  def ensure_dev_login_available
    head :not_found unless dev_login_available?
  end

  # DEV_LOGIN_EMAIL picks the account. Without it: the oldest admin, else the oldest
  # non-guest user. Disabled accounts are refused, as in the normal login.
  def dev_user
    users = User.where(guest: false, login_enabled: true)
    email = ENV["DEV_LOGIN_EMAIL"].presence
    return users.find_by(email: email) if email

    users.where(admin: true).order(:id).first || users.order(:id).first
  end

  def dev_user_missing_message
    if ENV["DEV_LOGIN_EMAIL"].present?
      "No enabled user matches DEV_LOGIN_EMAIL."
    else
      "No enabled users in this database. Sign up first."
    end
  end
end
