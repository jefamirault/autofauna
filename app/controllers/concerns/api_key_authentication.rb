# Reading a project API key off a request, for endpoints that machines call
# (sensor firmware, the home page dashboard) instead of a signed-in user.
#
# Keys travel in a header so they never reach nginx's access log. See
# docs/api-sensors.md.
module ApiKeyAuthentication
  extend ActiveSupport::Concern

  private

  # `Authorization: Bearer <key>` or `X-Api-Key: <key>`.
  def api_key_from_headers
    request.headers['Authorization'].to_s[/\ABearer (.+)\z/, 1] ||
      request.headers['X-Api-Key'].presence
  end

  # The project when `key` is its API key, else nil. A project with no key set
  # never matches, and the comparison is constant-time.
  def project_for_api_key(project_id, key)
    project = Project.find_by(id: project_id)
    return nil unless project&.api_key.present? && key.present?

    ActiveSupport::SecurityUtils.secure_compare(key.to_s, project.api_key) ? project : nil
  end
end
