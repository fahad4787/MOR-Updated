Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true
  config.log_level = :info
  config.i18n.fallbacks = [:en]
  config.active_support.deprecation = :notify
  # Local speed tests only (scripts/smoke-pages.sh against a production-mode copy): compile assets on demand
  config.assets.compile = ENV['MOR_ASSETS_COMPILE'] == '1'
  config.public_file_server.enabled = ENV['RAILS_SERVE_STATIC_FILES'].present?
  config.action_mailer.default_url_options = { host: 'localhost' }
end
