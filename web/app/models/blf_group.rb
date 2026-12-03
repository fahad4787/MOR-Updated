# -*- encoding : utf-8 -*-
# BLF Groups
class BlfGroup < ActiveRecord::Base
  attr_protected

  belongs_to :user
  has_many :blf_group_subscriptions
  has_many :blf_group_devices

  before_validation :remove_whitespaces

  validates :name,
            uniqueness: {message: _('BLF_Group_name_must_be_unique'), scope: :user_id},
            presence: {message: _('BLF_Group_name_cannot_be_blank')}

  before_destroy :cleanup_devices

  def subscribe_device(device_id)
    blf_group_subscription = BlfGroupSubscription.new(blf_group_id: id, device_id: device_id)
    blf_group_subscription.save

    blf_group_subscription
  end

  def unsubscribe_device(device_id)
    BlfGroupSubscription.where(id: device_id).first.destroy
  end

  def assign_device(params)
    blf_group_device = BlfGroupDevice.new(
        blf_group_id: id, device_id: params[:device_id].to_i, extension: params[:extension].to_s.strip
    )
    blf_group_device.save

    blf_group_device
  end

  def unassign_device(device_id)
    BlfGroupDevice.where(id: device_id).first.destroy
  end

  private

  def remove_whitespaces
    [:name, :comment].each { |value| self[value].to_s.strip! }
  end

  def cleanup_devices
    blf_group_subscriptions.each { |device| device.destroy }
    blf_group_devices.each { |device| device.destroy }
  end
end
