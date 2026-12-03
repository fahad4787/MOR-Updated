# -*- encoding : utf-8 -*-
# Local calls
class CallsLocal < ActiveRecord::Base
  self.table_name = 'calls_local'
  attr_accessible :id, :calldate, :src_user_id, :src_device_id, :src_ip, :dst_user_id, :dst_device_id, :dst_ip, :src_channel, :clid

  def self.filter(options, session_from, session_till)
    ip, channel, clid = options[:s_ip], options[:s_channel], options[:s_clid]
    user_id = options[:s_originator_id].to_i
    device_id = options[:s_device].to_i
    provider_id = options[:s_provider_id].to_i
    current_user_id = options[:current_user_id].to_i

    where = []
    where << "(src_ip LIKE #{ActiveRecord::Base::sanitize(ip)} OR dst_ip LIKE #{ActiveRecord::Base::sanitize(ip)})" if ip.present?
    where << "src_channel LIKE #{ActiveRecord::Base::sanitize(channel)}" if channel.present?
    where << "clid LIKE #{ActiveRecord::Base::sanitize(clid)}" if clid.present?
    where << "calldate >= '#{session_from}'"
    where << "calldate <= '#{session_till}'"
    where << "(src_user_id = #{user_id} OR dst_user_id = #{user_id})" if user_id > 0
    where << "(src_device_id = #{device_id} OR dst_device_id = #{device_id})" if device_id > 0
    where << "(src_provider.id = #{provider_id})" if provider_id > 0
    where << "((src_users.responsible_accountant_id = #{current_user_id}) OR (dst_users.responsible_accountant_id = #{current_user_id}))" if options[:show_only_assigned_users].to_i == 1
    where << "(src_provider.responsible_accountant_id = #{current_user_id})"if options[:show_only_assigned_providers].to_i == 1
    where << "((src_users.owner_id = #{current_user_id}) OR (dst_users.owner_id = #{current_user_id}))" if options[:show_only_reseller_users]

    CallsLocal.select("
        calls_local.*,
        (IF(LENGTH(TRIM(CONCAT(src_users.first_name, ' ', src_users.last_name))) > 0, TRIM(CONCAT(src_users.first_name, ' ', src_users.last_name)), src_users.username)) AS nice_src_user,
        (IF(LENGTH(TRIM(CONCAT(dst_users.first_name, ' ', dst_users.last_name))) > 0, TRIM(CONCAT(dst_users.first_name, ' ', dst_users.last_name)), dst_users.username)) AS nice_dst_user,
        IF(calls_local.src_user_id = -1, src_provider.name, IF(LENGTH(src_devices.description), src_devices.description, src_devices.ipaddr)) AS nice_src_device,
        IF(LENGTH(dst_devices.description), dst_devices.description, dst_devices.ipaddr) AS nice_dst_device,
        src_users.owner_id AS src_user_owner_id,
        dst_users.owner_id AS dst_user_owner_id,
        src_provider.id AS src_provider_id,
        src_users.responsible_accountant_id AS src_resp_accountant,
        dst_users.responsible_accountant_id AS dst_resp_accountant
    ").
        joins('LEFT JOIN users AS src_users ON (src_users.id = calls_local.src_user_id)').
        joins('LEFT JOIN devices AS src_devices ON (src_devices.id = calls_local.src_device_id)').
        joins('LEFT JOIN users AS dst_users ON (dst_users.id = calls_local.dst_user_id)').
        joins('LEFT JOIN devices AS dst_devices ON (dst_devices.id = calls_local.dst_device_id)').
        joins('LEFT JOIN providers AS src_provider ON (src_provider.device_id = calls_local.src_device_id)').
        where(where.join(' AND '))
  end

  def self.order_by(options, fpage, items_per_page)
    order_by, order_desc = options[:order_by], options[:order_desc]
    order_string = ''

    if order_by.present? && order_desc.present?
      if CallsLocal.accessible_attributes.member?(order_by)
        case order_by.to_s
          when 'src_user_id'
            order_string << 'nice_src_user'
          when 'src_device_id'
            order_string << 'nice_src_device'
          when 'dst_user_id'
            order_string << 'nice_dst_user'
          when 'dst_device_id'
            order_string << 'nice_dst_device'
          else
            order_string << order_by.to_s
        end

        order_string << (order_desc.to_i.zero? ? ' ASC' : ' DESC') if order_string.present?
      end
    end

    CallsLocal.order(order_string).limit("#{fpage}, #{items_per_page}").all
  end

  def self.clid_column_exists?
    column_exists?(:clid)
  end

  private

  def self.column_exists?(column)
    ActiveRecord::Base.connection.column_exists?(:calls_local, column.to_sym)
  end
end
