require_relative 'boot'
# Only the parts the old app used (no Active Storage, Action Cable, Action Text, Action Mailbox)
require 'rails'
require 'active_model/railtie'
require 'active_job/railtie'
require 'active_record/railtie'
require 'action_controller/railtie'
require 'action_mailer/railtie'
require 'action_view/railtie'
require 'sprockets/railtie'
require 'rails/test_unit/railtie'

Bundler.require(*Rails.groups)

# Payment gateway engine (old bundled library in lib/active_processor). Loaded before the app so its
# ActiveProcessor module also holds app/controllers/active_processor/*. Used on every page (language,
# payments menu), even though all gateways are switched off on the old server.
$LOAD_PATH.unshift(File.expand_path('../lib/active_processor', __dir__))
require 'active_processor'

module Mor
  class Application < Rails::Application
    config.load_defaults 7.2

    # Old settings kept: server times are stored as local (UTC) time, no time zone conversion
    config.time_zone = 'Vilnius'
    config.active_record.default_timezone = :local
    config.active_record.time_zone_aware_attributes = false
    config.i18n.enforce_available_locales = false
    config.encoding = 'utf-8'
    config.middleware.insert 0, Rack::UTF8Sanitizer
    config.filter_parameters += [:password, :psw, :number, :authorize_net, :bogus, :paypal, :hsbc_secure_epayments]

    # Old app (classic autoloader) used every folder under lib/ as a top-level root. Zeitwerk needs
    # file names to match constants, so only these folders are roots; the rest of lib/ is namespaced
    # from lib/ itself (lib/forms/dids/bulk_form.rb -> Forms::Dids::BulkForm). See initializers/zeitwerk.rb.
    legacy_roots = %w[lib lib/exceptions lib/imports lib/imports/import_user_data lib/elasticsearch
                      lib/elasticsearch/modules lib/kazoo_api lib/templateXL].map { |d| Rails.root.join(d).to_s }
    config.autoload_paths += legacy_roots
    config.eager_load_paths += legacy_roots

    # The old app relied on the database schema, not on Rails' newer defaults
    config.active_record.belongs_to_required_by_default = false
    # Rails 4 left unset columns out of INSERT, so MySQL filled them in (many old NOT NULL columns,
    # e.g. payments.comments_for_user TEXT, have no default). Rails 7 sends NULL for them and
    # the insert fails. Keep the old way.
    config.active_record.partial_inserts = true
    config.action_controller.permit_all_parameters = true   # old app used attr_protected/attr_accessible instead
    config.action_view.default_enforce_utf8 = false
    config.active_support.cache_format_version = 7.1
    config.active_record.raise_on_assign_to_attr_readonly = false
    config.action_controller.raise_on_missing_callback_actions = false
    config.action_controller.action_on_unpermitted_parameters = false

    config.assets.version = '1.0'
    # Old views use image_tag for files in public/images; Rails 4 fell back to /images/... for those
    config.assets.unknown_asset_fallback = true

    config.session_store :mem_cache_store,
                         key: '_mor_session', expire_after: 1.day,
                         secure: ENV['MOR_HTTPS'] == '1', httponly: true, same_site: :lax,
                         memcache_server: ENV.fetch('MEMCACHE_SERVERS', 'localhost:11211')
    config.cache_store = :mem_cache_store, ENV.fetch('MEMCACHE_SERVERS', 'localhost:11211')

    # Payment gateway set-up (ActiveProcessor.configure) returns when lib/active_processor is ported.
  end
end
