# The locationgroupRule class is responsible for locationgroup rules
class LocationgroupRule < ActiveRecord::Base
  attr_accessible *%i(name src_cut src_add src_minlen src_maxlen locationgroup_id)
  belongs_to :locationgroup

  before_save :before_save_validation
  validates_presence_of :name, message: _('Rule_must_have_name')

  def check_min_and_max
    LocationgroupRule.where(['NOT ((? < src_minlen AND ? < src_minlen)'\
      ' OR (? > src_maxlen and ? > src_maxlen ) ) AND locationgroup_id = ? AND'\
      ' src_add = ? and src_cut = ? AND id != ?',
      src_minlen, src_maxlen, src_minlen, src_maxlen, locationgroup_id, src_add, src_cut, id.to_i
      ]
      ).size.to_i > 0
  end

  def before_save_validation
    errors.add(:cut_add, _('Cut_and_Add_cannot_be_empty')) if src_cut.blank? && src_add.blank?
    errors.add(:rule_duplicate, _('Rule_Must_Be_Unique')) if check_min_and_max

    return false if !errors.empty?
  end

  def update_by(params)
    %w[name locationgroup_id cut add src_cut src_add].each do |key|
      send("#{key}=", params[key.to_sym]) if params[key.to_sym]
    end
    %w[src_maxlen src_minlen].each do |key|
      send("#{key}=", params[key.to_sym]) if params[key.to_sym].present?
    end
  end
end