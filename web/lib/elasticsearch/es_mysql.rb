# Answers the old Elasticsearch call-statistics requests from MySQL.
#
# The old server copied every call into Elasticsearch 1.x (index mor/calls) and 17 statistics
# reports (lib/elasticsearch/modules) asked it for totals. This module takes the same request body
# (the Elasticsearch query language, built by ElasticsearchQueries) and runs it as SQL on `calls`,
# returning the same answer shape, so the reports did not have to be rewritten.
#
# Covered: filtered/bool/term/terms/range/exists/missing/prefix/wildcard/not/and/or/query/script
# filters; terms, date_histogram and filter buckets; sum/min/max/avg/cardinality/value_count/stats
# metrics; hits with fields/sort/size/from. Anything else raises EsMysql::Unsupported (logged, and
# the report shows "no data" exactly as it did when Elasticsearch failed).
#
# Elasticsearch 1.x behaviour kept on purpose:
# - date_histogram with time_zone: buckets are the user's local day/month, keyed as that local
#   midnight written as UTC; hour/minute buckets are keyed in real UTC (the reports add the hour
#   offset themselves, see es_calls_per_hour.rb).
# - terms buckets: default size 10 (0 = all), ordered by count desc then key asc; empty values skipped.
# - destinationgroup_id was stored per call: here it comes from destinations by the call's prefix.
# - user_perspective was stored per call: it is calls.callertype = 'Outside' (same as the MySQL reports).
module EsMysql
  class Unsupported < StandardError; end

  def self.search(body = {}, options = {})
    Search.new(body, options).run
  end

  class Search
    SPECIAL_FIELDS = {
      'destinationgroup_id' => 'es_dst.destinationgroup_id',
      'user_perspective' => "(calls.callertype = 'Outside')"
    }.freeze
    RANGE_OPS = { 'gte' => '>=', 'gt' => '>', 'lte' => '<=', 'lt' => '<', 'from' => '>=', 'to' => '<=' }.freeze
    METRICS = %w[sum min max avg cardinality value_count stats].freeze
    JODA = [%w[yyyy %Y], %w[MM %m], %w[dd %d], %w[HH %H], %w[H %-H], %w[mm %M], %w[ss %S]].freeze

    def initialize(body, options)
      @body = (body || {}).deep_stringify_keys
      @with_hits = options[:search_type] == false
      @conn = Call.connection
      @uses_dst = false
      @date_range = false
      @queries = {} # group key => { groups: [...], cols: { alias => sql } }
      @seq = 0
    end

    def run
      started = Time.now
      query = @body['query']
      @where = query ? compile(query, :query) : '1=1'
      aggs = @body['aggregations'] || @body['aggs'] || {}

      root = query_for([])
      root[:cols]['es_total'] = 'COUNT(*)'
      plan = plan_aggs(aggs, [], [])

      results = @queries.transform_values { |q| run_grouped(q) }
      root_row = results[[]][[]].first || {}

      response = {
        'took' => ((Time.now - started) * 1000).round,
        'timed_out' => false,
        'hits' => { 'total' => root_row['es_total'].to_i, 'max_score' => 0.0, 'hits' => hits }
      }
      response['aggregations'] = build(plan, root_row, [], results) if aggs.present?
      response
    end

    private

    # ---------- filters and queries ----------

    def compile(clause, ctx = :filter)
      raise Unsupported, "clause #{clause.inspect}" unless clause.is_a?(Hash)
      join_and(clause.map { |type, arg| compile_one(type, arg, ctx) })
    end

    def compile_one(type, arg, ctx)
      case type
      when 'filtered' then join_and([arg['query'] && compile(arg['query'], :query), arg['filter'] && compile(arg['filter'])])
      when 'bool' then compile_bool(arg, ctx)
      when 'term'
        field, value = single_pair(arg, type)
        value = value['value'] if value.is_a?(Hash)
        value.nil? ? '1=0' : "#{field_sql(field)} = #{quote(value)}"
      when 'terms'
        field, values = single_pair(arg.except('execution', '_cache', '_name'), type)
        values = Array(values).compact
        values.empty? ? '1=0' : "#{field_sql(field)} IN (#{values.map { |v| quote(v) }.join(', ')})"
      when 'range'
        field, opts = single_pair(arg.except('_cache', '_name'), type)
        conds = opts.map do |op, value|
          raise Unsupported, "range option #{op}" unless RANGE_OPS[op]
          @date_range = true if field == 'calldate'
          value.nil? ? nil : "#{field_sql(field)} #{RANGE_OPS[op]} #{quote(value)}"
        end
        join_and(conds)
      when 'exists' then "#{field_sql(arg['field'])} IS NOT NULL"
      when 'missing' then "#{field_sql(arg['field'])} IS NULL"
      when 'prefix'
        field, value = single_pair(arg, type)
        value = value['value'] if value.is_a?(Hash)
        "#{field_sql(field)} LIKE #{quote(like_escape(value.to_s) + '%')}"
      when 'wildcard'
        field, value = single_pair(arg, type)
        value = (value['value'] || value['wildcard']) if value.is_a?(Hash)
        "#{field_sql(field)} LIKE #{quote(wildcard_to_like(value.to_s))}"
      when 'query' then compile(arg, :query)
      when 'not' then negate(compile(arg.key?('filter') ? arg['filter'] : arg))
      when 'and', 'or'
        list = arg.is_a?(Hash) ? arg['filters'] : arg
        sqls = Array(list).map { |c| compile(c) }
        type == 'and' ? join_and(sqls) : join_or(sqls)
      when 'match_all' then '1=1'
      when 'script' then script_sql(arg['script'], arg['params'])
      when '_cache', '_name' then nil
      else raise Unsupported, "filter #{type}"
      end
    end

    def compile_bool(arg, ctx)
      list = ->(key) { Array.wrap(arg[key]).map { |c| compile(c) } }
      must = list.call('must') + list.call('filter')
      should = list.call('should')
      conds = must.dup
      if should.any? && (ctx == :filter || must.empty? || arg['minimum_should_match'].present?)
        conds << join_or(should)
      end
      conds += list.call('must_not').map { |c| negate(c) }
      join_and(conds)
    end

    def negate(sql)
      "NOT IFNULL((#{sql}), 0)"
    end

    def join_and(parts)
      parts = parts.compact
      return '1=1' if parts.empty?
      parts.size == 1 ? parts.first : parts.map { |p| "(#{p})" }.join(' AND ')
    end

    def join_or(parts)
      parts = parts.compact
      return '1=0' if parts.empty?
      parts.size == 1 ? parts.first : "(#{parts.map { |p| "(#{p})" }.join(' OR ')})"
    end

    def single_pair(hash, type)
      raise Unsupported, "#{type} needs one field: #{hash.inspect}" unless hash.is_a?(Hash) && hash.size == 1
      hash.first
    end

    def field_sql(name)
      name = name.to_s
      if (special = SPECIAL_FIELDS[name])
        @uses_dst = true if name == 'destinationgroup_id'
        return special
      end
      raise Unsupported, "field #{name}" unless Call.column_names.include?(name)
      "calls.`#{name}`"
    end

    def quote(value)
      @conn.quote(value.is_a?(Symbol) ? value.to_s : value)
    end

    def like_escape(text)
      text.gsub(/[\\%_]/) { |c| "\\#{c}" }
    end

    # Elasticsearch wildcard: * any, ? one character, \x the character x itself
    def wildcard_to_like(pattern)
      out = +''
      chars = pattern.chars
      until chars.empty?
        c = chars.shift
        out << case c
               when '\\' then like_escape(chars.shift.to_s)
               when '*' then '%'
               when '?' then '_'
               else like_escape(c)
               end
      end
      out
    end

    # The old reports send a few fixed Groovy scripts. They are turned into SQL; anything left over
    # that is not a known word, a calls column, a number or an operator is refused.
    def script_sql(script, params = nil)
      raise Unsupported, 'script missing' if script.blank?
      sql = script.to_s.strip
      if (m = sql.match(/\A\(?\s*(.+?)\s*\?\s*(.+?)\s*:\s*(.+?)\s*\)?(\s*==\s*(-?[\d.]+))?\z/))
        sql = "IF(#{m[1]}, #{m[2]}, #{m[3]})"
        sql += " = #{m[5]}" if m[5]
      end
      sql = sql.gsub(/doc(?:\.(\w+)|\[['"](\w+)['"]\])\.date\.dayOfWeek/) { "(WEEKDAY(#{field_sql($1 || $2)}) + 1)" }
               .gsub(/doc(?:\.(\w+)|\[['"](\w+)['"]\])\.date\.getSecondOfDay\(\)/) { "TIME_TO_SEC(#{field_sql($1 || $2)})" }
               .gsub(/doc(?:\.(\w+)|\[['"](\w+)['"]\])\.date\.getHourOfDay\(\)/) { "HOUR(#{field_sql($1 || $2)})" }
               .gsub(/doc(?:\.(\w+)|\[['"](\w+)['"]\])\.value/) { field_sql($1 || $2) }
               .gsub(/(?:Math\.)?ceil\(/, 'CEIL(')
               .gsub('&&', ' AND ').gsub('||', ' OR ').gsub('==', '=')
      (params || {}).each do |name, value|
        raise Unsupported, "script param #{name}" unless name.to_s.match?(/\A[a-z_]\w*\z/i)
        sql = sql.gsub(/(?<![\w.`])#{Regexp.escape(name.to_s)}(?![\w`])/) { quote(value) }
      end
      check = sql.gsub(/'(?:[^'\\]|\\.)*'/, '0').gsub(/calls\.`\w+`/, '0').gsub(/es_dst\.\w+/, '0')
      words = check.scan(/[A-Za-z_]\w*/) - %w[IF CEIL WEEKDAY TIME_TO_SEC HOUR AND OR NOT]
      unless words.empty? && check.match?(%r{\A[\w\s.()=<>!+\-*/,]*\z})
        raise Unsupported, "script #{script}"
      end
      sql
    end

    # ---------- aggregations ----------

    def query_for(groups)
      @queries[groups.map { |g| g[:id] }] ||= { groups: groups, cols: {} }
    end

    def add_col(groups, sql)
      @seq += 1
      name = "c#{@seq}"
      query_for(groups)[:cols][name] = sql
      name
    end

    def pred_sql(conds)
      conds.empty? ? nil : join_and(conds)
    end

    def count_col(groups, conds)
      pred = pred_sql(conds)
      add_col(groups, pred ? "SUM(CASE WHEN #{pred} THEN 1 ELSE 0 END)" : 'COUNT(*)')
    end

    def plan_aggs(aggs, groups, conds)
      aggs.to_h.each_with_object({}) do |(name, definition), plan|
        sub = definition['aggregations'] || definition['aggs'] || {}
        type = (definition.keys - %w[aggregations aggs meta]).first
        arg = definition[type]
        plan[name] =
          case type
          when 'filter'
            inner = conds + [compile(arg)]
            { type: 'filter', count: count_col(groups, inner), children: plan_aggs(sub, groups, inner) }
          when 'terms', 'date_histogram'
            group = group_spec(type, arg)
            inner_groups = groups + [group]
            { type: type, arg: arg, group: group, key: inner_groups.map { |g| g[:id] },
              count: count_col(inner_groups, conds), children: plan_aggs(sub, inner_groups, conds) }
          when *METRICS
            metric_plan(type, arg, groups, conds)
          else
            raise Unsupported, "aggregation #{type}"
          end
      end
    end

    def group_spec(type, arg)
      @seq += 1
      if type == 'terms'
        raise Unsupported, 'terms with script' if arg['script']
        { id: "g#{@seq}", type: type, sql: field_sql(arg['field']), field: arg['field'].to_s }
      else
        raise Unsupported, "histogram field #{arg['field']}" unless arg['field'].to_s == 'calldate'
        offset = zone_seconds(arg['time_zone'] || arg['pre_zone'])
        local = offset.zero? ? 'calls.calldate' : "(calls.calldate + INTERVAL #{offset} SECOND)"
        interval = arg['interval'].to_s
        sql = case interval
              when 'year' then "DATE_FORMAT(#{local}, '%Y-01-01')"
              when 'quarter' then "MAKEDATE(YEAR(#{local}), 1) + INTERVAL (QUARTER(#{local}) - 1) QUARTER"
              when 'month' then "DATE_FORMAT(#{local}, '%Y-%m-01')"
              when 'week' then "DATE(#{local}) - INTERVAL WEEKDAY(#{local}) DAY"
              when 'day', '1d' then "DATE(#{local})"
              when 'hour', '1h' then "DATE_FORMAT(#{local}, '%Y-%m-%d %H:00:00')"
              when 'minute', '1m' then "DATE_FORMAT(#{local}, '%Y-%m-%d %H:%i:00')"
              else raise Unsupported, "histogram interval #{interval}"
              end
        { id: "g#{@seq}", type: type, sql: sql, offset: offset,
          sub_day: %w[hour 1h minute 1m].include?(interval), format: arg['format'] }
      end
    end

    def zone_seconds(zone)
      return 0 if zone.blank?
      return (zone.to_f * 3600).round if zone.is_a?(Numeric)
      m = zone.to_s.match(/\A([+-])?(\d{1,2})(?::?(\d{2}))?\z/)
      raise Unsupported, "time_zone #{zone}" unless m
      (m[2].to_i * 3600 + m[3].to_i * 60) * (m[1] == '-' ? -1 : 1)
    end

    def metric_plan(type, arg, groups, conds)
      value = if arg['script'] then "(#{script_sql(arg['script'], arg['params'])})"
              elsif arg['field'] then field_sql(arg['field'])
              else raise Unsupported, "#{type} without field"
              end
      pred = pred_sql(conds)
      expr = pred ? "CASE WHEN #{pred} THEN #{value} END" : value
      cols = case type
             when 'sum' then { 'value' => "SUM(#{expr})" }
             when 'min' then { 'value' => "MIN(#{expr})" }
             when 'max' then { 'value' => "MAX(#{expr})" }
             when 'avg' then { 'value' => "AVG(#{expr})" }
             when 'cardinality' then { 'value' => "COUNT(DISTINCT #{expr})" }
             when 'value_count' then { 'value' => "COUNT(#{expr})" }
             when 'stats'
               { 'count' => "COUNT(#{expr})", 'min' => "MIN(#{expr})", 'max' => "MAX(#{expr})",
                 'avg' => "AVG(#{expr})", 'sum' => "SUM(#{expr})" }
             end
      { type: type, cols: cols.transform_values { |sql| add_col(groups, sql) } }
    end

    # One SQL query per grouping level. Result: { parent key values => [rows] }
    def run_grouped(query)
      groups = query[:groups]
      select = groups.each_with_index.map { |g, i| "#{g[:sql]} AS k#{i}" }
      select += query[:cols].map { |name, sql| "#{sql} AS #{name}" }
      where = [@where] + groups.select { |g| g[:type] == 'terms' }.map { |g| "#{g[:sql]} IS NOT NULL" }
      sql = +"SELECT #{select.join(', ')} #{from_sql}"
      sql << " WHERE #{join_and(where)}"
      sql << " GROUP BY #{groups.each_index.map { |i| "k#{i}" }.join(', ')}" if groups.any?
      rows = @conn.select_all(sql, 'EsMysql').to_a
      index = rows.group_by { |row| (0...groups.size - 1).map { |i| row["k#{i}"] } }
      index.default = []
      index
    end

    # ---------- response ----------

    def build(plan, row, key_values, results)
      plan.transform_values do |node|
        case node[:type]
        when 'filter'
          { 'doc_count' => row[node[:count]].to_i }.merge(build(node[:children], row, key_values, results))
        when 'terms', 'date_histogram'
          list, other = buckets(node, results[node[:key]][key_values], key_values, results)
          out = { 'buckets' => list }
          node[:type] == 'terms' ? out.merge('doc_count_error_upper_bound' => 0, 'sum_other_doc_count' => other) : out
        else
          metric_value(node, row)
        end
      end
    end

    def buckets(node, rows, key_values, results)
      level = node[:key].size - 1
      min_count = (node[:arg]['min_doc_count'] || 1).to_i
      rows = rows.select { |r| r[node[:count]].to_i >= min_count }
      list = rows.map do |r|
        raw = r["k#{level}"]
        bucket = node[:type] == 'terms' ? { 'key' => plain(raw) } : histogram_key(node[:group], raw)
        bucket['doc_count'] = r[node[:count]].to_i
        bucket.merge(build(node[:children], r, key_values + [raw], results))
      end
      other = 0
      if node[:type] == 'terms'
        list = order_terms(list, node[:arg]['order'])
        size = node[:arg].key?('size') ? node[:arg]['size'].to_i : 10
        if size.positive? && list.size > size
          other = list.drop(size).sum { |b| b['doc_count'] }
          list = list.first(size)
        end
      else
        list.sort_by! { |b| b['key'] }
      end
      [list, other]
    end

    def order_terms(list, order)
      key_sort = ->(a, b) { a['key'] <=> b['key'] || a['key'].to_s <=> b['key'].to_s }
      return list.sort { |a, b| [b['doc_count'] <=> a['doc_count'], key_sort.call(a, b)].find(&:nonzero?) || 0 } if order.blank?
      by, direction = Array(order.is_a?(Array) ? order.first : order).first
      sign = direction.to_s == 'desc' ? -1 : 1
      value = lambda do |b|
        case by
        when '_term', '_key' then b['key']
        when '_count' then b['doc_count']
        else
          name, part = by.split('.', 2)
          metric = b[name] || raise(Unsupported, "order by #{by}")
          metric.key?('doc_count') && part.nil? ? metric['doc_count'] : metric[part || 'value'].to_f
        end
      end
      list.sort do |a, b|
        cmp = (value.call(a) <=> value.call(b)) || value.call(a).to_s <=> value.call(b).to_s
        cmp = sign * cmp
        cmp.zero? ? key_sort.call(a, b) : cmp
      end
    end

    def histogram_key(group, raw)
      local = Time.find_zone('UTC').parse(raw.to_s)
      key_time = group[:sub_day] ? local - group[:offset] : local
      text = if group[:format].present?
               fmt = group[:format].dup
               JODA.each { |joda, ruby| fmt = fmt.gsub(/(?<![A-Za-z%])#{joda}(?![A-Za-z])/, ruby) }
               key_time.strftime(fmt)
             else
               key_time.strftime('%Y-%m-%dT%H:%M:%S.000Z')
             end
      { 'key_as_string' => text, 'key' => key_time.to_i * 1000 }
    end

    def metric_value(node, row)
      values = node[:cols].transform_values { |col| row[col] }
      case node[:type]
      when 'stats'
        { 'count' => values['count'].to_i, 'min' => float_or_nil(values['min']), 'max' => float_or_nil(values['max']),
          'avg' => float_or_nil(values['avg']), 'sum' => values['sum'].to_f }
      when 'cardinality', 'value_count' then { 'value' => values['value'].to_i }
      when 'sum' then { 'value' => values['value'].to_f }
      else { 'value' => float_or_nil(values['value']) }
      end
    end

    def float_or_nil(value)
      value.nil? ? nil : value.to_f
    end

    def plain(value)
      case value
      when BigDecimal, Float then value.to_f
      when Time, DateTime then value.strftime('%Y-%m-%dT%H:%M:%S')
      else value
      end
    end

    # Most indexes on calls have very few distinct values (hang-up cause, reseller, disposition,
    # user, device), so MySQL often merges two of them and reads half the table (4-5 s for 20 days).
    # With a date range, only let it choose from the indexes that really narrow the search.
    # Measured: admin quick stats, 20 days, 887k calls: 4.4 s -> 1.1 s, same totals.
    SELECTIVE_INDEXES = 'calldateindex, src, uniqueidindex, did_id'

    def from_sql
      sql = +'FROM calls'
      sql << " FORCE INDEX (#{SELECTIVE_INDEXES})" if @date_range
      sql << ' LEFT JOIN destinations es_dst ON es_dst.prefix = calls.prefix' if @uses_dst
      sql
    end

    # ---------- documents (only when a report asks for them) ----------

    def hits
      return [] unless @with_hits
      size = (@body['size'] || 10).to_i
      return [] unless size.positive?
      fields = Array(@body['fields']).map(&:to_s)
      columns = fields.empty? ? Call.column_names : (fields | ['id'])
      select = columns.map { |f| field_sql(f) + " AS `#{f}`" }
      sql = +"SELECT #{select.join(', ')} #{from_sql}"
      sql << " WHERE #{@where}"
      order = sort_sql
      sql << " ORDER BY #{order}" if order
      sql << " LIMIT #{size} OFFSET #{(@body['from'] || 0).to_i}"
      @conn.select_all(sql, 'EsMysql').to_a.map do |row|
        doc = row.transform_values { |v| plain(v) }
        hit = { '_index' => 'mor', '_type' => 'calls', '_id' => row['id'].to_s, '_score' => nil }
        if fields.empty?
          hit['_source'] = doc
        else
          hit['fields'] = fields.index_with { |f| [doc[f]] }
        end
        hit
      end
    end

    def sort_sql
      sort = @body['sort']
      return nil if sort.blank?
      Array.wrap(sort).flat_map { |item| item.is_a?(Hash) ? item.to_a : [[item, 'asc']] }.map do |field, direction|
        direction = direction['order'] if direction.is_a?(Hash)
        "#{field_sql(field)} #{direction.to_s.downcase == 'desc' ? 'DESC' : 'ASC'}"
      end.join(', ')
    end
  end
end
