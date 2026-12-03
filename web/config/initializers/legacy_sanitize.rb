# Rails 4.1 had `Model.sanitize(value)`, which quoted a value for SQL (`connection.quote`).
# Rails 5.1 removed it; the old code uses it in 69 places to build search conditions safely.
# Same behaviour as before: a quoted, escaped SQL literal (e.g. 'O\'Brien').
module LegacySanitize
  def sanitize(value)
    connection.quote(value)
  end
end

ActiveSupport.on_load(:active_record) { extend LegacySanitize }
