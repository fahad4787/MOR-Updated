# Live server settings (compose.prod.yaml). The web app sits behind Caddy, which gives it HTTPS.
web_host = ENV['MOR_WEB_HOST'].to_s.strip   # e.g. billing.example.com; empty = any name allowed
https    = ENV['MOR_HTTPS'] == '1'          # set when Caddy serves the site over HTTPS

Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true
  config.log_level = ENV.fetch('RAILS_LOG_LEVEL', 'info').to_sym
  config.log_tags = [:request_id]
  if ENV['RAILS_LOG_TO_STDOUT'].present?
    # Docker keeps the log (docker compose logs web); log/production.log would grow without limit.
    config.logger = ActiveSupport::TaggedLogging.new(ActiveSupport::Logger.new($stdout))
  end
  config.i18n.fallbacks = [:en]
  config.active_support.deprecation = :notify
  config.active_support.report_deprecations = false
  # Local speed tests only (scripts/smoke-pages.sh against a production-mode copy): compile assets on demand
  config.assets.compile = ENV['MOR_ASSETS_COMPILE'] == '1'
  config.public_file_server.enabled = ENV['RAILS_SERVE_STATIC_FILES'].present?
  # Compiled page files never change under the same name: browsers may keep them for a year.
  config.public_file_server.headers = { 'cache-control' => 'public, max-age=31536000' }

  # HTTPS: Caddy turns http:// into https:// and passes the request on. Rails then marks the login
  # cookie "secure" (never sent over plain http) and builds https:// links.
  config.assume_ssl = https

  # Only answer to the server's own web name, plus the internal name the call engine uses
  # (http://web:3000 for the hourly/daily jobs) and the container's health check.
  if web_host.present?
    config.hosts = [web_host, 'web', 'localhost', '127.0.0.1']
  end

  config.action_mailer.default_url_options =
    { host: web_host.presence || 'localhost', protocol: https ? 'https' : 'http' }
end
