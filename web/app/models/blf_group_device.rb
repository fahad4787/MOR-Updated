# -*- encoding : utf-8 -*-
# BLF Group Devices
class BlfGroupDevice < ActiveRecord::Base
  attr_protected

  belongs_to :blf_group
  belongs_to :device

  validates :extension,
            uniqueness: {message: _('Extension_must_be_unique'), scope: :blf_group_id},
            format: {with: /\A[0-9a-zA-Z]*\z/, message: _('Extension_is_not_valid')},
            presence: {message: _('Extension_cannot_be_blank')}

  validates :device_id,
            uniqueness: {message: _('Device_must_be_unique'), scope: :blf_group_id},
            numericality: {greater_than: 0, message: _('device_must_be_selected')}

  validate :validate_device_owner

  after_save :configure_device
  after_commit :prune_device, :servers_dialplan_reload

  private

  def validate_device_owner
    return false if errors.present?

    real_owner = blf_group.user
    real_owner_id = real_owner.id
    real_owner_is_user = real_owner.is_user?
    device_owner = device.user

    if (real_owner_is_user && real_owner_id != device_owner.id) || (!real_owner_is_user && real_owner_id != device_owner.owner_id)
      errors.add(:device_not_found, _('Device_not_found'))
    end
  end

  def configure_device
    device.update_attribute(:callcounter, 'yes')
    device.update_attribute(:busylevel, 1)
  end

  def prune_device
    device.prune_device_in_all_servers
  end

  def servers_dialplan_reload
    Server.where(active: 1, server_type: 'asterisk').each { |server| server.ami_cmd('dialplan reload') }
  end
end
