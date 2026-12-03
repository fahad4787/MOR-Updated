# Aggregates Helper
module AggregatesHelper
  def options_for_search_template(default_state)
    options_for_select([[_('None'), -1]] + AggregateTemplate.where(user_id: current_user.id).map { |temp| [temp.name, temp.id] }, default_state)
  end

  def can_write_stats?
    !accountant? || accountant_can_write?('statistics')
  end
end
