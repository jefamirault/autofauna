# One-click sign-in for local development: no email or password.
#
# Never reachable in production. The route is only drawn in development and test
# (config/routes.rb), and `ensure_local` refuses anything else, including requests
# that reach a dev server from another machine.
class DevSessionsController < ApplicationController
  skip_before_action :require_onboarding
  before_action :ensure_local

  def create
    user = dev_user
    return redirect_to(new_session_path, alert: dev_user_missing_message) if user.nil?

    login user
    auto_select_project(user)
    redirect_to plants_path
  end

  private

  def ensure_local
    head :not_found unless Rails.env.local? && request.local?
  end

  # DEV_LOGIN_EMAIL picks the account. Without it: the oldest admin, else the oldest
  # non-guest user.
  def dev_user
    users = User.where(guest: false)
    email = ENV["DEV_LOGIN_EMAIL"].presence
    return users.find_by(email: email) if email

    users.where(admin: true).order(:id).first || users.order(:id).first
  end

  def dev_user_missing_message
    if ENV["DEV_LOGIN_EMAIL"].present?
      "No user matches DEV_LOGIN_EMAIL."
    else
      "No users in this database yet. Sign up once first."
    end
  end
end
