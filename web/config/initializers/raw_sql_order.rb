# Rails 6+ refuses raw SQL in order() / pluck() unless it is wrapped in Arel.sql(). The old MOR code
# (Rails 4) builds sort strings in about 65 places, mostly from a fixed list of columns
# ("users.first_name ASC", "CASE ... END", "LENGTH(prefix) DESC"). To keep those screens working,
# such strings are accepted again, except when they look like an injection attempt (a statement
# separator, a comment, or a sub-query / time-delay function). Each accepted string is logged once,
# so the call sites can be moved to Arel.sql() over time.
module RawSqlOrderCompat
  UNSAFE = /;|--|\/\*|#|\b(?:select|union|sleep|benchmark|load_file|outfile|dumpfile|information_schema|extractvalue|updatexml)\b/i
  SEEN = Concurrent::Set.new

  def disallow_raw_sql!(args, permit: adapter_class.column_name_matcher)
    super
  rescue ActiveRecord::UnknownAttributeReference
    raw = args.reject { |a| a.is_a?(Symbol) || Arel.arel_node?(a) || permit.match?(a.to_s.strip) }
    raise if raw.any? { |a| !a.is_a?(String) || a.match?(UNSAFE) }

    raw.each do |a|
      Rails.logger.info("[raw SQL order allowed] #{name}: #{a}") if SEEN.add?(a)
    end
  end
end

ActiveSupport.on_load(:active_record) { singleton_class.prepend(RawSqlOrderCompat) }
