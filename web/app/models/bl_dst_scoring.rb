# Model of bl_dst_scoring
class BlDstScoring < ActiveRecord::Base
  attr_protected
  self.table_name = 'bl_dst_scoring'

  attr_accessible :value, :score
  validates_uniqueness_of :value, message: _('Number_must_be_unique')

  validates_format_of :value, message: _('number_must_be_number'),
                              allow_blank: true, with: /[a-zA-Z0-9]/
  validates_numericality_of :score, message: _('Score_must_be_number'),
                                    allow_blank: true

  validates_presence_of :value, message: _('Number_cannot_be_blank')
  validates_presence_of :score, message: _('Score_cannot_be_blank')

  def update_number(params)
    value = params[:value].strip
    score = params[:score].strip
    update(value: value, score: score)
    number_updated
  end

  def number_updated
    self.updated_at = Time.now
    save
  end

  def self.analize_number_import(name, options)
    CsvImportDb.log_swap('analize')
    MorLog.my_debug("CSV analize_file #{name}", 1)
    arr = {}
    arr[:numbers_in_db] = BlDstScoring.all.size.to_i
    score_option = options[:imp_score]

    # set error flag on not int number | code : 2
    ActiveRecord::Base.connection.execute("UPDATE #{name} SET f_error = 1,
      nice_error = 2 WHERE replace(col_#{score_option}, '\\r', '')
      IS NULL OR replace(col_#{score_option}, '\\r', '') = ' '")

    # set error flag on not int number | code : 3
    ActiveRecord::Base.connection.execute("UPDATE #{name} SET f_error = 1,
      nice_error = 3 WHERE replace(col_#{options[:imp_number]}, '\\r', '')
      REGEXP '[a-zA-Z0-9]' = 0")

    # set error flag on not int score | code : 4
    ActiveRecord::Base.connection.execute("UPDATE #{name} SET f_error = 1,
      nice_error = 4 WHERE
      replace(col_#{score_option}, '\\r', '') != ''
      AND replace(col_#{score_option}, '\\r', '')
      REGEXP '^[0-9]+$' = 0")

    # set error flag on numbers that already exist | code : 5
    ActiveRecord::Base.connection.execute("UPDATE #{name}
      LEFT JOIN bl_dst_scoring
      ON #{name}.col_#{options[:imp_number]} =
      bl_dst_scoring.value
      SET #{name}.not_found_in_db = 1
      WHERE bl_dst_scoring.id IS NULL AND #{name}.f_error = 0")

    # set error flag on no numbers | code : 7
    ActiveRecord::Base.connection.execute("UPDATE #{name} SET f_error = 1,
      nice_error = 7 WHERE replace(col_#{options[:imp_number]}, '\\r', '')
      IS NULL OR replace(col_#{options[:imp_number]}, '\\r', '') = ' '")

    arr[:errors] = ActiveRecord::Base.connection.select_value("SELECT COUNT(*)
      FROM #{name} WHERE f_error = 1").to_i

    arr[:numbers_to_create] = ActiveRecord::Base.connection.select_value(
      "SELECT COUNT(*) FROM #{name} WHERE f_error = 0
      AND not_found_in_db = 1").to_i
    arr[:existing_numbers_in_csv_file] =
      ActiveRecord::Base.connection.select_value("SELECT COUNT(*)
      FROM #{name} WHERE f_error = 0 AND not_found_in_db = 0").to_i
    arr[:numbers_in_csv_file] =
      ActiveRecord::Base.connection.select_value("SELECT COUNT(*)
      FROM #{name}").to_i
    arr[:bad_numbers] = arr[:errors] + arr[:existing_numbers_in_csv_file]
    arr
  end

  def self.create_from_csv(name, options)
    CsvImportDb.log_swap('create_cards_start')
    MorLog.my_debug("CSV import_cards #{name}", 1)
    count = 0
    options_limit = options[:limit]
    score_option = options[:imp_score]

    # if trial than numbers should be limited
    limit = " LIMIT #{options_limit}" if options_limit
    in_rd = "INSERT INTO bl_dst_scoring (value, score)
                SELECT col_#{options[:imp_number]}, col_#{score_option} FROM #{name}
                WHERE f_error = 0 AND not_found_in_db = 1 #{limit}"
    begin
      ActiveRecord::Base.connection.execute(in_rd)
      count += ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM
              #{name} WHERE f_error = 0 AND not_found_in_db = 1").to_i
    end

    MorLog.my_debug('Created numbers')
    CsvImportDb.log_swap('create_numbers_end')

    # if trial then count can't be greater than limit
    count = options_limit if options_limit && (options_limit < count)

    errors = ActiveRecord::Base.connection.select_all("SELECT * FROM #{name}
             where f_error = 1")
    return count, errors
  end

  def self.find_by_search(options, items_per_page, order_by)
    arr = search_conditions(options[:search])
    where(arr[:conditions]).order(order_by)
      .limit("#{options[:fpage]}, #{items_per_page.to_i}")
  end

  def self.all_numbers(options)
    arr = search_conditions(options[:search])
    where(arr[:conditions])
  end

  def self.search_conditions(params)
    var = []
    cond = []
    number_param = params[:number]
    score_param = params[:score]
    if number_param.present?
      cond << 'value LIKE ?'
      var << ['%' + number_param.to_s + '%']
    end
    if score_param.present?
      cond << 'score = ?'
      var << [score_param]
    end
    arr = {}
    arr[:conditions] = [cond.join(' AND ')] + var if cond.size.to_i > 0
    arr
  end

  def self.bad_numbers_search_conditions(params, columns)
    cond = []
    var = []
    number_param = params[:number]
    score_param = params[:score]
    if number_param.present?
      cond << "col_#{columns[:imp_number]} LIKE '%#{number_param}%' "
    end

    if score_param.present?
      cond << "col_#{columns[:imp_score]} = '#{score_param}' "
    end
    arr = {}
    cond << '(f_error = 1 OR not_found_in_db = 0)'
    arr[:conditions] = [cond.join(' AND ')] + var if cond.size.to_i > 0
    arr
  end

  def self.find_bad_numbers_by_search(options, fpage, items_per_page, order_by, temp_numbers, columns)
    arr = bad_numbers_search_conditions(options[:search], columns)
    ActiveRecord::Base.connection.select_all("SELECT * FROM #{temp_numbers}
      WHERE #{arr[:conditions][0]} ORDER BY #{order_by} limit #{fpage},
      #{items_per_page.to_i}")
  end
end
