# reCAPTCHA keys are stored in the database settings (conflines), as in the old system.
Rails.application.config.after_initialize do
  Recaptcha.configure do |config|
    config.site_key   = Confline.get_value('reCAPTCHA_public_key')
    config.secret_key = Confline.get_value('reCAPTCHA_private_key')
  rescue ActiveRecord::ActiveRecordError, Mysql2::Error
    nil # database not reachable yet (for example during image builds)
  end
end
