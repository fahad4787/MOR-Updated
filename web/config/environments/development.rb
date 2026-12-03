Rails.application.configure do
  config.enable_reloading = true
  config.eager_load = false
  config.consider_all_requests_local = true
  config.server_timing = true
  config.action_controller.perform_caching = true   # old app used memcached caching; keep it on to match speed
  config.log_level = :debug
  config.i18n.fallbacks = [:en]
  config.active_support.deprecation = :log
  config.active_record.verbose_query_logs = true
  config.assets.debug = false
  config.assets.quiet = true
  config.hosts.clear
  config.action_mailer.default_url_options = { host: 'localhost', port: 3000 }
end
