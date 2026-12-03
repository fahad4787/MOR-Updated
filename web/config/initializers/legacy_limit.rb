# Old code pages lists with MySQL's `LIMIT offset, count` written as `.limit("#{fpage}, #{per_page}")`
# (about 30 places). Rails 4 passed the string straight into SQL; Rails 7 only accepts a number.
# Turn it into `.offset(fpage).limit(per_page)`, which builds the same SQL.
module LegacyLimitOffset
  def limit(value)
    if value.is_a?(String) && value.include?(',')
      offset_value, count = value.split(',', 2).map(&:to_i)
      return super(count).offset(offset_value)
    end
    super
  end
end

ActiveSupport.on_load(:active_record) { ActiveRecord::Relation.prepend(LegacyLimitOffset) }
