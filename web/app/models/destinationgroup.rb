# -*- encoding : utf-8 -*-
class Destinationgroup < ActiveRecord::Base

  attr_protected

  has_many :destinations, -> { order(:prefix) } #, :foreign_key => "prefix", :order => "prefix ASC"
  has_many :rates
  has_many :customrates
  has_many :recordings_quality_tests, foreign_key: 'destination_group_id'

  validates_presence_of :name

  before_destroy :check_for_rates, :check_for_alerts
  after_destroy :fix_destinations

  # destinations which haven't assigned to destination group by first letter
  def free_destinations_by_st(st)
    adests = Destination.find_by_sql ["SELECT destinations.* FROM destinations, directions WHERE destinations.destinationgroup_id = 0 AND directions.code = destinations.direction_code AND directions.name like ? ORDER BY directions.name ASC, destinations.prefix ASC", st.to_s+'%']
    dests = self.destinations
    fdests = []
    fdests = adests - dests
  end

  def rate(tariff_id)
    Rate.where("tariff_id = #{tariff_id} AND destinationgroup_id = #{self.id}").first
  end

  def custom_rate(user_id)
    Customrate.where("user_id = #{user_id} AND destinationgroup_id = #{self.id}").first
  end

  def Destinationgroup.destinationgroups_order_by(params, options)
    case options[:order_by].to_s.strip
      when "country"
        order_by = "directions.name"
      when "prefix"
        order_by = "prefix"
      when "destination"
        order_by = "name"
      else
        order_by = options[:order_by]
    end

    if order_by != ""
      order_by += (options[:order_desc].to_i == 0 ? " ASC" : " DESC")
    end

    order_by
  end

  def rates_size(user_id, tariff_id)
    rates_size = Aratedetail.joins("LEFT JOIN (rates) ON rates.id = aratedetails.rate_id").where(["rates.tariff_id = ? AND rates.destinationgroup_id = ?", tariff_id, self.id]).size
    if rates_size == 0
      rates_size = Acustratedetail.joins("LEFT JOIN customrates ON (customrates.id = acustratedetails.customrate_id) ").where(["customrates.user_id = ? AND customrates.destinationgroup_id = ?", user_id, self.id]).size
    end

    rates_size
  end

  def rates_price(user_id, tariff_id)
    rates = Aratedetail.where("rates.tariff_id = ? AND rates.destinationgroup_id = ?", tariff_id, self.id).
                              joins("LEFT JOIN (rates) ON rates.id = aratedetails.rate_id")
    if rates.blank?
      rates = Acustratedetail.where("customrates.user_id = ? AND rates.destinationgroup_id = ?", user_id, self.id).
                              joins("LEFT JOIN (customrates) ON customrates.id = acustratedetails.customrate_id")
    end

    rates.sum(:price)
  end

  def message
    ": #{name}"
  end

  def self.get_destination_groups
    groups = Destinationgroup.select('id, name').order('name ASC').map { |dg| [dg.id.to_s, dg.name.to_s] }
    return ([['none', _('Not_assigned')]] + groups)
  end

  private

  def check_for_rates
    if rates.size > 0 || customrates.size > 0
      if destinations.present?
        errors.add(:base, _('Cant_delete_destination_group_rates_exist') + message)
        false
      else
        rates.each { |rate| rate.destroy_everything }
      end
    end
  end

  def check_for_alerts
    if Alert.where(check_type: 'destination_group', check_data: id).first
      errors.add(:base, _('Cant_delete_destination_group_alerts_exist'))
      false
    end
  end

  def fix_destinations
    sql = "UPDATE destinations SET destinationgroup_id = 0 WHERE destinationgroup_id = '#{id}'"
    res = ActiveRecord::Base.connection.update(sql)
  end
end

