# -*- encoding : utf-8 -*-
class NumberPool < ActiveRecord::Base
  include UniversalHelpers

  attr_protected

  has_many :numbers, dependent: :delete_all

  before_destroy :validate_delete

  def validate_delete
    device = Device.where(callerid_number_pool_id: id).first
    # Number pool is assigned to a provider
    provider = Provider.find_by(prov_static_source_list_id: id)

    # Static Destination
    user = User.where(static_list_id: id).first
    default_user_static =
      Confline.get_value('Default_User_enable_static_list', 0).to_s
    default_user_nb_id =
      Confline.get_value('Default_User_static_list_id', 0).to_i
    # Static Source
    user_source = User.where(static_source_list_id: id).first
    default_user_static_source =
      Confline.get_value('Default_User_enable_static_source_list', 0).to_s
    default_user_source_nb_id =
      Confline.get_value('Default_User_static_source_list_id', 0).to_i

    errors.add(:device, _('number_pool_used_in_device')) if device.present? || provider.present?

    if (user.present? && %w(blacklist whitelist).include?(user.enable_static_list.to_s)) ||
       (user_source.present? && %w(blacklist whitelist).include?(user_source.enable_static_source_list.to_s))
      errors.add(:user, _('number_pool_used_in_user'))
    end

    if (default_user_nb_id == id && %w(blacklist whitelist).include?(default_user_static)) ||
       (default_user_source_nb_id == id && %w(blacklist whitelist).include?(default_user_static_source))
      errors.add(:user, _('number_pool_used_in_default_user'))
    end

    return errors.size > 0 ? false : true
  end

  def bad_numbers
    dup_f = "duplicate_numbers_in_file_#{id}"
    exs_f = "existing_numbers_in_db_#{id}"
    files = if Confline.get_value('Load_CSV_From_Remote_Mysql').to_i == 1
              [
                load_file_through_database(dup_f, 'txt', '/tmp/mor/'),
                load_file_through_database(exs_f, 'txt', '/tmp/mor/')
              ].reject(&:nil?).count
            end

    return [] unless !files || files > 0

    dups = []
    system("cat /tmp/mor/#{dup_f}.txt /tmp/mor/#{exs_f}.txt | sort | uniq > /tmp/mor/dup_in_#{id}.txt")
    File.open("/tmp/mor/dup_in_#{id}.txt", 'r').each_line { |line| dups << line }
    dups
  end

  def self.number_pools_order_by(options)
    order_by = options[:order_by]
    case order_by.to_s.strip
    when 'id'
      order_by = 'id'
    when 'name'
      order_by = 'name'
    when 'numbers'
      order_by = 'num'
    else
      order_by = order_by
    end

    if order_by != ''
      order_by << (options[:order_desc].to_i == 0 ? ' ASC' : ' DESC')
    end
    order_by
  end
end
