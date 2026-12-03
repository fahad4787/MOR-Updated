# Same settings as the old config/application.rb. Run after boot: configure reads
# ActiveRecord::Base.logger, and loading ActiveRecord during initializers breaks Rails 7.2 setup.
Rails.application.config.after_initialize do
  ActiveProcessor.configure do |config|
    config.host = -> { Web_URL }
    config.translate_func = ->(s) { _(s) }
    config.currency_exchange = ->(c1, c2) { Currency.count_exchange_rate(c1, c2) }
    config.calculate_tax = ->(u, a) { User.where(id: u).first.get_tax.apply_tax(a) }
    config.substract_tax = ->(u, a) { User.where(id: u).first.get_tax.count_amount_without_tax(a) }
  end
end
