# -*- encoding : utf-8 -*-
# Quality Routing model
class QualityRouting < ActiveRecord::Base
  belongs_to :user

  validates   :formula, presence: {message: _('Quality_Index_Formula_must_be_provided')}
  validates   :name, presence: {message: _('Quality_Routing_name_must_be_provided')},
              uniqueness: {message: _('Quality_Routing_name_must_be_unique')}

  validate    :validate_eval
  validate    :validate_index_params

  before_validation :format_params

  before_destroy :check_usage

  def self.writable_attrs
    [
        :name, :formula, :asr_calls, :acd_calls,
        :total_calls, :total_answered_calls, :total_failed_calls, :total_billsec_calls
    ]
  end

  def self.list_with_used(user_id = 0)
    find_by_sql("
        SELECT quality_routings.*,
               (SELECT COUNT(*) FROM lcrs WHERE lcrs.quality_routing_id = quality_routings.id) AS used
        FROM quality_routings
        WHERE user_id = #{user_id}
        ORDER BY name;
      ")
  end

  def valid_attribute?(attribute_name)
    valid?
    errors[attribute_name].blank?
  end

  # Retrieves Quality Routing Stats
  def self.stats(server_id, lcr_id, qr_id, dst)
    ActiveRecord::Base.connection.execute(
        "DELETE FROM quality_routing_stats WHERE quality_routing_id = #{qr_id} AND lcr_id = #{lcr_id}"
    )

    Server.find_by(server_id).ami_cmd("mor show qr #{lcr_id} #{qr_id} \"#{dst}\"")

    wait_for_stats(lcr_id, qr_id) || []
  end

  # Private Singleton Class methods
  class << self
    private

    # Waits till Asterisk responds and formats data as json
    def wait_for_stats(lcr_id, qr_id)
      counter = 1

      loop do
        qr_stats = ActiveRecord::Base.connection.select_all("SELECT * FROM quality_routing_stats
          WHERE lcr_id = #{lcr_id} AND quality_routing_id = #{qr_id}").first['csv']
        return (qr_stats.try(:split, "\n").try(:map) { |csv| csv.split(',') } || []) if qr_stats.present? || counter > 3
        sleep(1)
        counter += 1
      end
    end
  end

  def formula_has_price?
    formula.include?('PRICE')
  end

  private

  # Checks if any Device uses the QR
  def check_usage
    if Lcr.where(quality_routing_id: id).present?
      errors.add(:assigned_to_lcr, _('This_Quality_Routing_Rule_is_assigned_to_LCR'))
      return false
    end
    ActiveRecord::Base.connection.execute("DELETE FROM quality_routing_stats WHERE quality_routing_id = #{id}")
  end

  # Formats the params before save
  def format_params
    self.formula = formula.strip.upcase
    name.strip! if name.present?
  end

  # Validates Quality Index params
  def validate_index_params
    params = [asr_calls, acd_calls, total_calls, total_answered_calls, total_failed_calls, total_billsec_calls]
    params.reject! { |param| (1..200).include? param }
    errors.add(:params, _('Quality_Index_Parameters_range')) && (return false) unless params.empty?
    true
  end

  # Encapsulates the formula evaluation scope to only allowed variables.
  # Creates a binding instance for eval
  class EvalScope
    def params
      asr = acd = total_calls = total_answered = total_failed = total_billsec = price = 1
      binding
    end
  end

  # Check if a formula is valid
  def validate_eval
    # Checks if there were no unallowed variables
    return false unless valid_params?
    # Finally evaluate for syntax errors
    eval(formula.downcase, EvalScope.new.params)
  rescue ZeroDivisionError
    return true
  rescue SyntaxError, NameError
    errors.add(:formula, _('Quality_Index_Formula_is_not_correct')) && (return false)
  end

  def valid_params?
    # List of allowed variables
    # DO NOT REFACTOR! Word array will not work in this case
    allowed_params = ['ASR', 'ACD', 'TOTAL_CALLS', 'TOTAL_ANSWERED', 'TOTAL_FAILED', 'TOTAL_BILLSEC', 'PRICE']
    # List of given variables
    given_params = formula.upcase.split(%r{[\.\*\-\+\/\(\)0-9+]}).reject(&:blank?).map(&:strip)
    unless (given_params - allowed_params).empty?
      errors.add(:formula, _('Quality_Index_Formula_is_not_correct'))
      return false
    end
    true
  end
end
