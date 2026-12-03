# Model of bl_dst_new_scoring
class BlDstNewScore < ActiveRecord::Base
  attr_protected
  self.table_name = 'bl_dst_new_score'

  attr_accessible :value, :score
  validates_uniqueness_of :value, message: _('Prefix_must_be_unique')

  validates_format_of :value, message: _('prefix_must_be_number'),
                              allow_blank: true, with: /[a-zA-Z0-9]/
  validates_numericality_of :score, message: _('Score_must_be_number'),
                                    allow_blank: true

  validates_presence_of :value, message: _('Prefix_cannot_be_blank')
  validates_presence_of :score, message: _('Score_cannot_be_blank')

  def update_prefix(params)
    value = params[:value].strip
    score = params[:score].strip
    update(value: value, score: score)
    save
  end

  def self.all_numbers(options)
    arr = search_conditions(options[:search])
    where(arr[:conditions])
  end

  def self.find_by_search(options, items_per_page, order_by)
    arr = search_conditions(options[:search])
    where(arr[:conditions]).order(order_by)
      .limit("#{options[:fpage]}, #{items_per_page.to_i}")
  end

  def self.search_conditions(params)
    cond = []
    var = []
    number_param = params[:number]
    score_param = params[:score]
    if number_param.present?
      cond << 'value LIKE ?'
      var << ["%#{number_param}%"]
    end
    if score_param.present?
      cond << 'score = ?'
      var << [score_param]
    end
    cond << "value != 'default'"
    arr = {}
    arr[:conditions] = search_query(cond, var)
    arr
  end

  def self.search_query(cond, var)
    [cond.join(' AND ')] + var if cond.size.to_i > 0
  end
end
