# A Terminator is a group of Providers
class Terminator < ActiveRecord::Base
  attr_protected :user_id

  has_many :providers
  belongs_to :user

  after_destroy :dissociate_providers

  def assignable_providers(user, options = {})
    user_id = user.id

    assigned_where, unassigned_where =
        if user.usertype == 'reseller'
          [
              ['terminator_id = ? AND (user_id = ? OR (common_use = 1 AND id IN (SELECT provider_id FROM common_use_providers WHERE reseller_id = ?)))', id, user_id, user_id],
              ['terminator_id = 0 AND user_id = ?', user_id]
          ]
        else
          [
              ['terminator_id = ? AND (user_id = ? OR common_use = 1)', id, user_id],
              ['terminator_id = 0 AND (user_id = ? OR common_use = 1)', user_id]
          ]
        end
    unassigned_where[0] << Provider.assigned_providers_cond(options[:real_user], ' AND') if options[:real_user].present?


    [Provider.where(assigned_where).order(:name), Provider.where(unassigned_where).order(:name)]
  end

  def contact_infos
    contacts = {}

    [
        :contact_info_id, :contact_info_partners_id, :contact_info_noc_id, :contact_info_rates_provisioning_id,
        :contact_info_billing_provisioning_id
    ].each do |column_key|
      address = self.contact_info_address(column_key)

      contacts[column_key] = address
    end

    contacts
  end

  def contact_infos_update(params = {})
    %w[
        contact_info_id contact_info_partners_id contact_info_noc_id contact_info_rates_provisioning_id
        contact_info_billing_provisioning_id
    ].each do |column_key|
      address = self.contact_info_address(column_key)

      params[column_key].each do |address_column_key, address_column_value|
        address.update_attribute(address_column_key, address_column_value.to_s.strip)
      end
    end

    self.update_attribute(:tech_details_info, params[:tech_details_info].to_s.strip)
  end

  def contact_info_address(address_column)
    address = Address.where(id: self.send(address_column)).first

    if address.blank?
      address = Address.create
      self.update_attribute(address_column, address.id)
    end

    address
  end

  private

  def dissociate_providers
    Provider.where(terminator_id: id).update_all(terminator_id: 0)
  end
end
