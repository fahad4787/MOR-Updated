# -*- encoding : utf-8 -*-
class Providerrule < ActiveRecord::Base
  attr_accessible :id, :name, :user_id, :rule_regexp, :created_at, :updated_at, :provider_id,
    :enabled, :pr_type, :tarrif_id

  belongs_to :provider
  belongs_to :tariff

  def before_transformation
    bt = "_" + self.start.to_s
    if self.length == 0
      bt += "X."
    else
      (self.length - self.start.to_s.length).times do
        bt += "X"
      end
    end
    bt
  end

  def update_by(params)
    params_tariff = params[:tariff]
    self.name = params[:name].to_s.strip
    self.cut = params[:cut].to_s.strip if params[:cut]
    self.add = params[:add].to_s.strip if params[:add]
    self.minlen = params[:minlen].to_s.strip if params[:minlen].to_s.length > 0
    self.maxlen = params[:maxlen].to_s.strip if params[:maxlen].to_s.length > 0
    self.tariff_id = params_tariff.to_s if params_tariff
    self.change_callerid_name = params[:change_callerid_name].to_i
    self.set_pai = params[:set_pai].to_i
  end

  def self.create_by(params, provider)
    params_tariff = params[:tariff_id]
    rule = self.new({
                                :provider_id => provider.id,
                                :name => params[:name].to_s.strip,
                                :enabled => 1,
                                :pr_type => params[:pr_type].to_s.strip
                            })
    rule.cut = params[:cut].to_s.strip if params[:cut]
    rule.add = params[:add].to_s.strip if params[:add]
    rule.minlen = params[:minlen].to_s.strip if params[:minlen].to_s.length > 0
    rule.maxlen = params[:maxlen].to_s.strip if params[:maxlen].to_s.length > 0
    rule.tariff_id = params_tariff.to_s if params_tariff
    rule.change_callerid_name = params[:change_callerid_name].to_i
    rule.set_pai = params[:set_pai].to_i
    return rule
  end

  def self.copy_rules(from_provider, to_provider)
    duplicated_rules = from_provider.providerrules
    provider_to_id = to_provider.try(:id).to_i
    new_rules = duplicated_rules.map do |rule|
      new_rule = rule.dup
      new_rule.provider_id = provider_to_id
      new_rule = new_rule.attributes.except('id')
      '(' << new_rule.map { |_, value| "'#{value}'" }.join(',') << ')'
    end
    new_rules = new_rules.join(',')
    columns = Providerrule.column_names
    columns.delete('id')
    columns = columns.map { |col| "`#{col}`" }.join(',')
    sql = "INSERT INTO `providerrules` (#{columns}) VALUES #{new_rules}"
    ActiveRecord::Base.connection.execute(sql)
    return true
  rescue => e
    MorLog.log_exception(e, Time.now.to_i, 'Providerrule', 'copy_rules')
    return false
  end
end
