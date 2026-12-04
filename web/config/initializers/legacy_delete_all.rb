# Old code deletes with conditions: `Extline.delete_all(['exten = ?', x])`, `CronAction.delete_all(cron_setting_id: id)`
# (about 40 places). Rails 4 accepted the conditions; Rails 5.1+ raises "wrong number of arguments".
# Turn it into `where(conditions).delete_all`, which builds the same SQL. Same for destroy_all.
module LegacyDeleteAllConditions
  def delete_all(conditions = nil)
    conditions.nil? ? super() : where(conditions).delete_all
  end

  def destroy_all(conditions = nil)
    conditions.nil? ? super() : where(conditions).destroy_all
  end
end

ActiveSupport.on_load(:active_record) { ActiveRecord::Relation.prepend(LegacyDeleteAllConditions) }
