# -*- encoding : utf-8 -*-
# Reseller global configuration.
class ResellersController < ApplicationController
  layout 'callc'
  before_action :check_post_method, only: [:settings_change]
  before_action :check_localization
  before_action :authorize
  before_action -> { accountant_access_denied('', %w(settings_change), 'manage_resellers') }

  @@settings = [
      [:boolean, 'Show_HGC_for_Resellers'],
      [:boolean, 'Resellers_Allow_Use_dahdi_Device'],
      [:boolean, 'Resellers_Allow_Use_Virtual_Device'],
      [:boolean, 'Resellers_can_add_their_own_DIDs'],
      [:boolean, 'Resellers_Allow_Assign_DID_To_Trunk'],
  ]

  def settings
    @page_title = _('Resellers_settings')
    @page_icon = 'cog.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Reseller_Settings'
    @settings = @@settings
    corected_user = accountant? ? User.find_by_id(0) : current_user
    @providers = corected_user.providers(conditions: ["hidden =?", 0], order: 'name ASC')
    if current_user.show_only_assigned_providers?
      provider_id = Confline.get_value('DID_default_provider_to_resellers').presence || -1
      @providers = @providers.where("providers.responsible_accountant_id = #{current_user.id} OR providers.id = #{provider_id} ")
    end
    @servers = Server.where(server_type: 'asterisk').order(:id).all
  end

  def settings_change
    @@settings.each { |type, name|
      case type
        when :boolean then
          Confline.set_value(name, params[name.downcase.to_sym].to_i, 0)
      end
    }

    resellers_server = params[:resellers_server]
    if resellers_server != Confline.get_value('Resellers_server_id') && !ccl_active?
      @resellers_and_their_users_devices = Device.select('devices.*').joins('JOIN users ON (devices.user_id = users.id)').joins('JOIN users AS resellers ON (users.owner_id = resellers.id)').where("(users.owner_id != 0 OR users.usertype = 'reseller') AND resellers.server_id < 1 AND users.hidden = 0").all
      @resellers_and_their_users_devices.each do |dev|
        sql = "UPDATE devices SET server_id = #{resellers_server} WHERE id = #{dev.id};"
        ActiveRecord::Base.connection.update(sql)
        dev.create_server_devices({resellers_server.to_s => '1'})
      end
      # Get all providers that belong to resellers who do not have specific server assigned to them (server_id -1, 0 or NULL)
      providers = Provider.joins('JOIN users ON (providers.user_id = users.id)').where("users.usertype = 'reseller' AND users.server_id < 1").all
      providers.each do |prov|
        prov.create_serverproviders({resellers_server.to_s => '1'})
      end
      Confline.set_value('Resellers_server_id', resellers_server.to_i)
    end

    Confline.set_value('DID_default_provider_to_resellers', params[:did_provider])
    Confline.set_value('Allow_resellers_change_device_PIN', params[:allow_resellers_change_device_pin].to_i)
    Confline.set_value('Allow_resellers_to_change_extensions_for_their_user_devices', params[:allow_resellers_to_change_extensions_for_their_user_devices].to_i)
    Confline.set_value('Hide_canreinvite_from_resellers', params[:hide_canreinvite_from_resellers].to_i)
    Confline.set_value('disallow_coppy_localization', params[:disallow_coppy_localization].to_i)

    Confline.set_value('Show_Calls_statistics_to_Reseller_for_last', Application.nice_unsigned_integer(params[:show_calls_stats_to_reseller_for_last]))

    flash[:status] = _('Resellers_settings_saved')
    (redirect_to action: 'settings') && (return false)
  end
end
