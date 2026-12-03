# -*- encoding : utf-8 -*-

# Helper module for Provider Deviations
module ProviderDeviationsHelper
  class << self
    def cell_class(deviation, warn)
      return 'bad-cell' if warn
      return 'good-cell' if deviation > 0
      ''
    end
  end
end