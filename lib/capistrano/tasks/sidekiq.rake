# Restart Sidekiq on every deploy (and rollback) and fail loudly if it doesn't
# come back on the release that `current` points to.
#
# Sidekiq runs as the system unit `sidekiq-autofauna`, so the restart needs
# sudo. config/server/sudoers-autofauna-sidekiq grants `deploy` exactly
# `systemctl restart|status sidekiq-autofauna`; `sudo -n` makes a missing grant
# an immediate error instead of a hung password prompt.
#
# Settings (config/deploy.rb): :sidekiq_systemd_unit, :sidekiq_roles,
# :sidekiq_boot_timeout (seconds to wait for the new process to boot).

namespace :sidekiq do
  desc "Restart the Sidekiq systemd unit and check it runs the current release"
  task :restart do
    on roles(fetch(:sidekiq_roles, :app)) do
      unit = fetch(:sidekiq_systemd_unit)
      timeout = fetch(:sidekiq_boot_timeout, 120)
      release = capture(:readlink, "-f", current_path).strip

      execute :sudo, "-n", "/usr/bin/systemctl", "restart", unit

      # The unit is Type=simple, so systemd reports it active before Rails has
      # booted. Wait for the main process to be the booted Sidekiq (its process
      # title shows "[n of m busy]" once it's running) and for its working
      # directory, resolved when it started, to be the new release.
      deadline = Time.now + timeout
      pid = cwd = title = nil
      loop do
        pid = capture(:systemctl, "show", "-p", "MainPID", "--value", unit).strip
        if pid != "0"
          cwd = capture(:readlink, "/proc/#{pid}/cwd", raise_on_non_zero_exit: false).strip
          title = capture(:ps, "-o", "args=", "-p", pid, raise_on_non_zero_exit: false).strip
          if cwd == release && title.match?(/\[\d+ of \d+ busy\]/)
            info "Sidekiq (#{unit}, pid #{pid}) is running from #{release}"
            break
          end
        end

        if Time.now > deadline
          status = capture(:sudo, "-n", "/usr/bin/systemctl", "status", unit,
                           raise_on_non_zero_exit: false)
          log = capture(:tail, "-n", "40", shared_path.join("log", "sidekiq.log"),
                        raise_on_non_zero_exit: false)
          error status
          error log
          raise "Sidekiq did not come back on #{release} within #{timeout}s " \
                "(main pid #{pid}, cwd #{cwd.inspect}, process #{title.inspect}). " \
                "The new release IS live for web requests; fix Sidekiq, then run " \
                "`cap production sidekiq:restart`."
        end

        sleep 3
      end
    end
  end
end

after "deploy:publishing", "sidekiq:restart"
