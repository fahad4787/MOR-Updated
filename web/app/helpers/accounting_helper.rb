# -*- encoding : utf-8 -*-

# helper for accounting views
module AccountingHelper
  def options_for_invoice_type(default_state)
    options_for_select([[_('All'), ''], [_('Postpaid'), 'postpaid'], [_('Prepaid'), 'prepaid']], default_state)
  end
end
