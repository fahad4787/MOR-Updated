# -*- encoding : utf-8 -*-
# Active Calls model
class Activecall < ActiveRecord::Base
  attr_accessible :id, :server_id, :uniqueid, :start_time, :answer_time, :transfer_time, :src,
    :dst, :src_device_id, :dst_device_id, :channel, :dstchannel, :prefix, :provider_id, :did_id,
    :user_id, :owner_id, :localized_dst, :card_id, :user_rate, :lega_codec, :legb_codec, :pdd, :destination_name,
    :direction_code

  belongs_to :provider
  belongs_to :user
  belongs_to :did
  belongs_to :server

  def src_device
    Device.where(id: self.src_device_id).first
  end

  def dst_device
    Device.where(id: dst_device_id).first
  end

  def destination
    Destination.where(prefix: self.prefix).first
  end

  def duration
    answer_time ? Time.now.getlocal - Time.parse(answer_time.to_s) : ''
  end

  def get_user_rate(user = nil, destination = nil)
#    user = self.user unless user
#    destination = self.destination unless destination
#
#    user_rate = nil
#    user_rate = self.user_rate
#    unless user_rate and destination
#      rate = Rate.find(:first, :include => [:ratedetails], :conditions => ["rates.tariff_id = ? AND rates.destination_id = ?", user.tariff_id, destination.id]).ratedetails[0]
#      user_rate = rate.rate.to_d
#    end
    user_rate = self.user_rate ? self.user_rate.to_d : 0.to_d
    return User.current.get_rate(user_rate)
  end

  def Activecall.count_for_user(user, show_answered = false)
    hide_active_calls_longer_than = Confline.get_value('Hide_active_calls_longer_than', 0).to_i
    hide_active_calls_longer_than = 24 if hide_active_calls_longer_than.zero?
    only_answered = 'AND (activecalls.answer_time IS NOT NULL)' if show_answered
    if user and user.id and user.usertype
      if user.usertype == "admin" or user.usertype == 'accountant'
        return Activecall.where("(DATE_ADD(activecalls.start_time, INTERVAL #{hide_active_calls_longer_than} HOUR) > NOW()) #{only_answered}").count
      else
        if user.usertype == "reseller"
          # reseller
          user_sql = " WHERE (activecalls.user_id = #{user.id} OR dst_usr.id = #{user.id} OR  activecalls.owner_id = #{user.id} OR dst_usr.owner_id =  #{user.id}) AND (DATE_ADD(activecalls.start_time, INTERVAL #{hide_active_calls_longer_than} HOUR) > NOW()) #{only_answered}"
        else
          # user
          user_sql = " WHERE (activecalls.user_id = #{user.id} OR dst_usr.id = #{user.id}) AND (DATE_ADD(activecalls.start_time, INTERVAL #{hide_active_calls_longer_than} HOUR) > NOW()) #{only_answered}"
        end
        sql = "
        SELECT COUNT(*)
        FROM activecalls
        LEFT JOIN devices AS dst ON (dst.id = activecalls.dst_device_id)
        LEFT JOIN users AS dst_usr ON (dst_usr.id = dst.user_id)
        #{user_sql}"
        return ActiveRecord::Base.connection.select_value(sql)
      end
    end
    return 0
  end

  def update_by_destination
    if prefix.present?
      destination = @@destinations_cache[prefix.try(:to_sym)]
      # logger.info "FOUND0: #{destination.try(:name)}  #{destination.try(:direction_code).to_s}"
      unless destination.present?
        destination = Application.find_closest_destinations(prefix)
        @@destinations_cache[prefix.to_sym] = destination
      end
      # logger.info "FOUND: #{destination.try(:name)}  #{destination.try(:direction_code).to_s}"
      self.destination_name = destination.try(:name).to_s
      self.direction_code = destination.try(:direction_code).to_s
    end
  end

  def self.update_calls_by_destinations(calls)
    @@destinations_cache = {}
    calls.each{ |active_call| active_call.update_by_destination }
    @@destinations_cache = {}
  end

  def self.active_calls_get(current_user, user_sql, search, api = 0)

    if current_user.id.to_s.blank?
      # Faking empty object
      active_calls = Activecall.where( id: nil )
    else
      active_calls = Activecall
      .select(
          "activecalls.id as ac_id, activecalls.channel as channel, activecalls.prefix, activecalls.server_id as server_id,
          activecalls.answer_time as answer_time, activecalls.src as src, activecalls.localized_src as localized_src, activecalls.src_device_id as src_device_id, activecalls.localized_dst as localized_dst, activecalls.uniqueid as uniqueid,
          activecalls.lega_codec as lega_codec,activecalls.legb_codec as legb_codec,activecalls.pdd as pdd, activecalls.privacy as privacy,
          #{SqlExport.replace_price('activecalls.user_rate', {reference: 'user_rate'})}, tariffs.currency as rate_currency,
          users.id as user_id, users.first_name as user_first_name, users.last_name as user_last_name, users.username as user_username, users.owner_id as user_owner_id,
          devices.id as 'device_id',devices.device_type as device_type, devices.name as device_name, devices.username as device_username, devices.extension as device_extension, devices.istrunk as device_istrunk, devices.ani as device_ani, devices.user_id as device_user_id, devices.ipaddr as device_ipaddr,
          dst.id as dst_device_id,  dst.device_type as dst_device_type, dst.name as dst_device_name, dst.username as dst_device_username, dst.extension as dst_device_extension, dst.istrunk as dst_device_istrunk, dst.ani as dst_device_ani, dst.user_id as dst_device_user_id,
          dst_usr.id as dst_user_id, dst_usr.first_name as dst_user_first_name, dst_usr.last_name as dst_user_last_name, dst_usr.username as dst_user_username, dst_usr.owner_id as dst_user_owner_id, dst_usr.responsible_accountant_id as dst_resp_acc,
          destinations.direction_code as direction_code, directions.name as direction_name, destinations.name as destination_name,
          providers.id as provider_id, providers.name as provider_name, providers.common_use, providers.user_id as 'providers_owner_id', activecalls.did_id as did_id, dids.did as did_num, NULL as did_direction_code,
          NOW() - activecalls.answer_time AS 'duration', users.responsible_accountant_id as src_resp_acc,
          IF(activecalls.answer_time IS NULL, 0, 1 ) as 'status',
          activecalls.card_id as cc_id, cards.number as cc_number, cards.owner_id as cc_owner_id
          #{', common_use_providers.provider_name as common_use_provider_name' if current_user.is_reseller?}"
      ).joins(
          "LEFT JOIN providers ON (providers.id =activecalls.provider_id)
          #{"LEFT JOIN common_use_providers ON (common_use_providers.provider_id = providers.id AND common_use_providers.reseller_id = #{current_user.id})" if current_user.is_reseller?}
          LEFT JOIN devices ON (devices.id = activecalls.src_device_id)
          LEFT JOIN devices AS dst ON (dst.id = activecalls.dst_device_id)
          LEFT JOIN users ON (users.id = devices.user_id)
          LEFT JOIN cards ON (cards.id = activecalls.card_id)
          LEFT JOIN users AS dst_usr ON (dst_usr.id = dst.user_id)
          LEFT JOIN users AS call_users ON (call_users.id = activecalls.user_id)
          LEFT JOIN tariffs ON (tariffs.id = users.tariff_id)
          LEFT JOIN destinations ON (destinations.prefix = activecalls.prefix)
          LEFT JOIN directions ON (directions.code = destinations.direction_code)
          LEFT JOIN dids ON (activecalls.did_id = dids.id)
          LEFT JOIN users AS did_user ON (did_user.id = dids.user_id)"
      ).where(user_sql)
      active_call_filters(search, active_calls, api)
    end
  end

  def self.search(user_id, params, options = {})
    if user_id.present?
      elements = [:s_user, :s_user_id, :s_status, :s_country, :s_provider, :s_source, :s_destination, :s_destination_group, :search_on, :s_did,
                  :s_dst_device, :s_dst_user, :s_dst_user_id]
      count = 0
      elements.each { |key| count += 1 if params[key].present? }
      count > 0 ? params : options
    end
  end

  def self.active_call_filters(search, active_calls, api)
    if (search[:s_user].present? || api == 1) && search[:s_user_id].present? && search[:s_user_id].to_i >= 0
      active_calls = active_calls.where(user_id: search[:s_user_id])
    end

    s_country = search[:s_country]
    if s_country.present?
      direction = Direction.where(name: s_country).first.code
      active_calls = active_calls.where('destinations.direction_code = ?', direction)
    end

    s_status = search[:s_status]
    if s_status.present?
      status = 'NOT' unless s_status.to_i == 0
      active_calls = active_calls.where("answer_time IS #{status} NULL")
    end

    s_provider = search[:s_provider]
    if s_provider.present?
      active_calls = active_calls.where('providers.id = ?', s_provider)
    end

    s_source = search[:s_source]
    if s_source.present?
      s_source.gsub!("'", '%') if api == 1
      source = Confline.get_value('Show_localized_source_in_active_calls').to_i == 1 ? 'localized_src' : 'src'
      active_calls = active_calls.where("activecalls.#{source} LIKE ?", s_source)
    end

    s_destination = search[:s_destination]
    if s_destination.present?
      s_destination.gsub!("'", '%') if api == 1
      active_calls = active_calls.where('activecalls.localized_dst LIKE ?', s_destination)
    end

    s_destination_group = search[:s_destination_group]
    if s_destination_group.present?
      active_calls = active_calls.where('destinations.destinationgroup_id = ?', s_destination_group)
    end

    s_device_id = search[:s_device]
    if s_device_id.present? && s_device_id.to_s != 'all'
      active_calls = active_calls.where('activecalls.src_device_id = ?', s_device_id)
    end

    s_server = search[:s_server]
    if s_server.present?
      active_calls = active_calls.where('activecalls.server_id = ?', s_server)
    end

    s_did = search[:s_did]
    active_calls = active_calls.where("dids.did LIKE '#{s_did}'") if s_did.present?

    if (search[:s_dst_user].present? || api == 1) && search[:s_dst_user_id].present? && search[:s_dst_user_id].to_i >= 0
      active_calls = active_calls.where('activecalls.dst_user_id = ?', search[:s_dst_user_id])
    end

    s_dst_device_id = search[:s_dst_device]
    if s_dst_device_id.present? && s_dst_device_id.to_s != 'all'
      active_calls = active_calls.where('activecalls.dst_device_id = ?', s_dst_device_id)
    end
    active_calls
  end
end
