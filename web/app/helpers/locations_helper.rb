# -*- encoding : utf-8 -*-

# Helper module for Locations
module LocationsHelper
  def rule_error_tooltip(rule)
    errors = rule.errors
    tooltip(_('ERRORs'), errors.messages.values.join('<br>')) if errors.any?
  end

  def rule_error_class(rule)
    'bad-cell' if rule.errors.any?
  end
end
