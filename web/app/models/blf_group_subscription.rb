# -*- encoding : utf-8 -*-
# BLF Group Subscriptions
class BlfGroupSubscription < ActiveRecord::Base
  attr_protected

  belongs_to :blf_group
  belongs_to :device

  validates :device_id,
            uniqueness: {message: _('Device_must_be_unique')},
            numericality: {greater_than: 0, message: _('device_must_be_selected')}

  validate :validate_device_owner

  after_save :set_subscribecontext_blf_id
  before_destroy :set_subscribecontext_nil
  after_commit :prune_device, :servers_dialplan_reload

  private

  def validate_device_owner
    return false if errors.present?

    real_owner = blf_group.user
    device_owner = device.user

    if (real_owner.is_user? && real_owner.id != device_owner.id) || (!real_owner.is_user? && real_owner.id != device_owner.owner_id)
      errors.add(:device_not_found, _('Device_not_found'))
    end
  end

  def set_subscribecontext_blf_id
    device.update_attribute(:subscribecontext, "mor_blf_group_#{blf_group_id}")
  end

  def set_subscribecontext_nil
    device.update_attribute(:subscribecontext, nil)
  end

  def prune_device
    device.prune_device_in_all_servers
  end

  def servers_dialplan_reload
    Server.where(active: 1, server_type: 'asterisk').each { |server| server.ami_cmd('dialplan reload') }
  end
end
