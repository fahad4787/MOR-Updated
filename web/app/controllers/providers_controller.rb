# -*- encoding : utf-8 -*-
# Providers managing.
class ProvidersController < ApplicationController
  layout 'callc'
  before_action :check_post_method, only: [:destroy, :create, :update, :delete, :copy_rules]

  before_action :check_localization
  before_action :authorize
  before_action :acc_manage_provider_no_permissions, only: [:quick_changes], if: -> { accountant? }

  @@acc_provider_view = [:list, :edit, :provider_rules, :contact_info]
  @@acc_provider_edit = [
      :new, :create, :update, :destroy, :hide, :provider_change_status, :provider_rule_add, :provider_rule_edit,
      :provider_rule_update, :provider_rule_destroy, :unassign, :contact_info_update
  ]
  before_action(only: @@acc_provider_view + @@acc_provider_edit) { |method|
    allow_read, allow_edit = method.check_read_write_permission(@@acc_provider_view, @@acc_provider_edit, {role: 'accountant', right: :acc_manage_provider})
    method.instance_variable_set :@allow_read, allow_read
    method.instance_variable_set :@allow_edit, allow_edit
    true
  }

  before_action :providers_enabled_for_reseller?, if: -> { !accountant? }
  before_action :find_provider, only: [
    :hide, :provider_servers, :add_server_to_provider, :show, :edit, :update, :destroy, :provider_rules,
    :providercodecs_sort, :provider_test, :provider_rule_change_status, :provider_rule_add, :provider_rule_destroy,
    :provider_rule_edit, :provider_rule_update, :unassign, :provider_change_status, :contact_info,
    :contact_info_update, :copy_rules
  ]
  before_action :find_providerrule, only: [:provider_rule_change_status, :provider_rule_destroy, :provider_rule_edit, :provider_rule_update]
  before_action :check_with_integrity, only: [:destroy, :create, :update, :delete, :list]
  before_action :strip_params, only: [:list]
  before_action :cli_taken?, only: [:unassign]
  before_action :check_responsible_accountant, only: %w[edit destroy contact_info provider_rules hide provider_rule_destroy provider_rule_edit provider_rule_update]

  def index
    (redirect_to action: :list) && (return false)
  end

  def list
    @page_title = _('Providers')
    @page_icon = 'provider.png'
    params[:s_hidden] = params[:s_hidden].to_i
    user = accountant? ? User.where(id: 0).first : current_user
    params[:real_current_user] = current_user
    @options, @total_pages, @providers, @provider_used_by_resellers, @servers, @search, @provtypes, @admin_providers, @n_class = Provider.list(params, session, user)
    # the user record cannot be stored in the session (whole session was not saved: "can't dump IO")
    params.delete(:real_current_user)

    session[:providers_list_options] = @options
    session[:back] = params.to_unsafe_h  # plain copy: Rails 7.2 params hold the request and cannot be saved

    @unhide_providers_test_icon = (Confline.get_value('unhide_providers_test_icon').to_i == 1)

    store_location
  end

  # in before filter : provider (find_provider)
  def hide
    if @provider.hide == 1
      flash[:status] = _('Provider_hidden')
    else
      flash[:status] = _('Provider_unhidden')
    end
    @provider.save
    redirect_to action: 'list', s_hidden: @provider.hidden.to_i
  end

  # in before filter : provider (find_provider)
  def provider_servers
    @page_title = _('Provider_servers')
    @page_icon = 'server.png'
    @servers = Server.all
  end

  # in before filter : provider (find_provider)
  def delete
    server = Server.find(params[:id])
    serverprovider = Serverprovider.where(['provider_id = ? and server_id = ?', @provider.id, server.id])
    for providers in serverprovider
      providers.destroy
    end
    flash[:status] = _('Server_deleted')
    redirect_to action: 'provider_servers', id: @provider.id
  end

  # in before filter : provider (find_provider)
  def add_server_to_provider
    @server = Server.find(params[:server_add])
    serv_prov = Serverprovider.where(["server_id = ? AND provider_id = ?", @server.id, @provider.id]).first

    if not serv_prov
      Provider.add_server_to_provider(@server, @provider)

      flash[:status] = _('Server_added')
      redirect_to action: 'provider_servers', id: @provider.id

    else
      flash[:notice] = _('Server_already_exists')
      redirect_to action: 'provider_servers', id: @provider.id
    end
  end

  def new
    @page_title = _('New_provider')
    @page_icon = 'add.png'

    if current_user.usertype == 'reseller' and Confline.get_value('Disallow_to_create_own_providers', current_user.id).to_i == 1
      dont_be_so_smart
      (redirect_to action: :list) && (return false)
    end

    @provider = Provider.new
    @provider.tech = 'SIP'
    @providertypes = Providertype.all
    @tariffs = Tariff.where(["purpose = 'provider' AND owner_id = ?", corrected_user_id])
    @locations = current_user.locations
    @servers = Server.where("server_type = 'asterisk'").order('id').all
    @serverproviders = []
    @provider.serverproviders.each { |providers| @serverproviders[providers.server_id] = 1 }

    unless @servers.size > 0
      flash[:notice] = _('No_servers_available')
      (redirect_to action: :list) && (return false)
    end

    @action = 'new'

    if @tariffs.size == 0
      flash[:notice] = _('No_tariffs_available')
      redirect_to action: 'list'
    end

    @new_provider = true
  end

  def create
    params[:provider][:name] = params[:provider][:name].strip

    if current_user.usertype == 'reseller' and Confline.get_value('Disallow_to_create_own_providers', current_user.id).to_i == 1
      dont_be_so_smart
      (redirect_to action: :list) and (return false)
    end

    add_servers_to_params if ccl_active? && params[:provider][:tech] == 'SIP'
    params[:provider][:responsible_accountant_id] = current_user.id if current_user.show_only_assigned_providers?
    @provider = Provider.create_by_params(params, corrected_user_id)

    params[:add_to_servers] = {current_user.reseller_server_id.to_s => '1'} if session[:usertype] == 'reseller' && (ccl_active? == false || params[:provider][:tech] != 'SIP')

    if !params[:add_to_servers] or params[:add_to_servers].size.to_i == 0
      flash[:notice] = _('Please_select_server')
      (redirect_to action: 'new') && (return false)
    end

    if @provider.save

      # ======= creating device for IAX2 and SIP provaiders ==========
      dev = Provider.create_device_for_providers_assigns(params, @provider)

      unless dev.save
        @provider.destroy
        flash_errors_for(_('Provider_was_not_created'), dev)
        (redirect_to action: 'new') && (return false)
      end

      Provider.create_device_for_providers_creation(params, dev, @provider)
      # end
      # ==============================================================
      flash[:status] = _('Provider_was_successfully_created')
      redirect_to action: 'edit', id: @provider.id
    else
      flash_errors_for(_('Provider_was_not_created'), @provider)
      (redirect_to action: 'new') and (return false)
    end
  end

  # in before filter : provider (find_provider)
  def edit
    @page_title = _('Provider_edit') + ': ' + @provider.name
    @page_icon = 'edit.png'

    @device, @is_common_use_used, @serverproviders, @locations,
        @tariffs, @video_codecs, @audio_codecs, @curr,
        @providertypes, @prules, @servers, @ivr_voices = Provider.edit_assigns(session, @provider, corrected_user_id)

    if @device
      @device, @cid_name, @cid_number, @number_pools,
        @device_caller_id_number, @qualify_time, @device_callerid_number_pool_type,
        @device_callerid_number_pool_deviation = Provider.edit_if_device_good(@device)
    else
      flash[:notice] = _('Providers_device_not_found')
      (redirect_to action: 'list') and (return false) # :id => @provider.id and return false
    end

    #------ permits --------

    @ip_first = ''
    @mask_first = ''
    @ip_second = ''
    @mask_second = ''
    @ip_third = ''
    @mask_third = ''
    @num_pools = NumberPool.where(owner_id: current_user_id).order(:name)

    if @provider.device
      data = @provider.device.permit.split(';')
      if data[0]
        permit = data[0].split('/')
        @ip_first = permit[0]
        @mask_first = permit[1]
      end
      if data[1]
        permit = data[1].split('/')
        @ip_second = permit[0]
        @mask_second = permit[1]
      end
      if data[2]
        permit = data[2].split('/')
        @ip_third = permit[0]
        @mask_third = permit[1]
      end
    end

    render :edit_h323 if @provider.tech == 'H323'
  end

  def update
    add_servers_to_params if ccl_active? && @provider.tech == 'SIP'
    params[:provider][:name] = params[:provider][:name].to_s.strip
    params[:provider][:timeout] = params[:provider][:timeout].to_s.strip
    params[:provider][:max_timeout] = params[:provider][:max_timeout].to_s.strip
    params[:provider][:balance_limit] = params[:provider][:balance_limit].to_s.strip.gsub("\,", '.').gsub(';', '.')

    # 5618#comment:13 if timeout value is invalid(its not positive integer) we discard that value
    params[:provider].delete(:timeout) if params[:provider][:timeout] !~ /^[0-9]+$/
    params[:provider].delete(:max_timeout) if params[:provider][:max_timeout] !~ /^[0-9]+$/

    params[:provider][:reg_extension] ||= ''
    params[:provider][:reg_line] ||= ''

    params[:provider][:call_limit] = 0 if (params[:provider][:call_limit] and params[:provider][:call_limit].to_i < 0) or params[:provider][:call_limit].blank?

    @provider.set_old

    # if higher than zero -> do not update provider
    provider_update_errors = 0

    unless @provider.is_dahdi?
      params[:provider][:login] = params[:provider][:login].to_s.strip if params[:provider][:login]
      params[:provider][:password] = params[:provider][:password].to_s.strip if params[:provider][:password]
      params[:provider][:server_ip] = params[:provider][:server_ip].to_s.strip if params[:provider][:server_ip]
      params[:provider][:port] = params[:provider][:port].to_s.strip if params[:provider][:port]
      params[:cid_number] = params[:cid_number].to_s.strip if params[:cid_number]
      params[:cid_name] = params[:cid_name].to_s.strip if params[:cid_name]
      params[:fromdomain]= params[:fromdomain].to_s.strip if params[:fromdomain]
      params[:fromuser] = params[:fromuser].to_s.strip if params[:fromuser]
      params[:custom_sip_header] = params[:custom_sip_header].to_s.strip if params[:custom_sip_header]
    else
      params[:provider][:channel] = params[:provider][:channel].strip if params[:provider][:channel]
    end

    params[:provider][:port] = 0 if params[:provider][:zero_port].to_i == 1

    params[:provider][:hidden] = (params[:provider][:hidden] == '1' ? 1 : 0)

    # Blacklisting/Whitelisting handler
    @num_pools = NumberPool.where(owner_id: current_user_id).order(:name)
    params[:provider][:prov_static_source_list_id] = provider_listing(params)
    params[:provider][:prov_static_destination_list_id] = provider_listing(params, 'destination')


    @provider.attributes = params[:provider]
    @provider.network(params[:hostname_ip].to_s, params[:provider][:server_ip].to_s.strip, params[:device][:ipaddr].to_s.strip, params[:provider][:port].to_i)

    provider_update_errors += 1 unless @provider.valid?

    if (params[:hostname_ip] == 'hostname' and params[:provider][:server_ip].blank?) or (params[:hostname_ip] == 'ip' and (params[:provider][:server_ip].blank?))
      @hostname_ip = 'ip'
      @provider.errors.add(:hostname_ip_error, _('Hostname/IP_is_blank'))
      provider_update_errors += 1
    end

    if params[:hostname_ip] == 'ip'
      params[:host] = params[:device][:ipaddr]
      params[:port] = params[:provider][:port]
      option_ip_authentication = params[:ip_authentication]
      params[:ip_authentication] = 1
      @provider, provider_update_errors = Device.validate_ip_address_format(params, @provider, provider_update_errors, prov = 1)
      params[:ip_authentication] = option_ip_authentication
    end

    params[:add_to_servers] = {current_user.reseller_server_id.to_s => '1'} if session[:usertype] == 'reseller' && (ccl_active? == false || params[:provider][:tech] != 'SIP')
    if !params[:add_to_servers] or params[:add_to_servers].size.to_i == 0
      @provider.errors.add(:add_to_servers_error, _('Please_select_server'))
      provider_update_errors += 1
    end

    if provider_billing_active? and (!is_numeric?(params[:provider][:balance_limit].to_s.gsub(';','.').gsub("\,", '.'))) and (!['H323', 'Skype', 'dahdi'].include?(@provider.tech.to_s))
      flash[:notice] = _('Balance_limit_must_be_numeric')
      (redirect_to action: 'edit', id: @provider.id) && (return false)
    end

    #========= codecs =======

    @provider.update_codecs_with_priority(params[:codec]) if params[:codec]
    @device = @provider.device
    @device.set_old_name
    @device.device_ip_authentication_record = params[:ip_authentication].to_i
    @device.trunk = params[:iax2_trunking] if params[:iax2_trunking]
    @device.update_cid(params[:cid_name], params[:cid_number])
    if admin? || reseller?
      @device.callerid_number_pool_id = params[:device_caller_id_number].to_i == 2 ? params[:callerid_number_pool_id].to_i : 0

      if params[:device_caller_id_number].to_i == 2
        @device.callerid_number_pool_type = (%w[random pseudorandom].include?(params[:callerid_number_pool_type].to_s) ? params[:callerid_number_pool_type].to_s : 'random')

        if params[:callerid_number_pool_type].to_s == 'pseudorandom'
          callerid_number_pool_deviation = params[:callerid_number_pool_deviation].to_i
          if callerid_number_pool_deviation.between?(0, 9999999)
            @device.callerid_number_pool_deviation = callerid_number_pool_deviation
          else
            @provider.errors.add(:pseudorandom_deviation_is_not_valid_error, _('Pseudorandom_Deviation_must_be_integer_value_between_0_and_9999999'))
            provider_update_errors += 1
          end
        end
      end
    end
    @device.attributes = params[:device]
    @device.server_id = current_user.reseller_server_id if reseller?

    if params[:mask_first]
      if !Device.validate_permits_ip([params[:ip_first], params[:ip_second], params[:ip_third], params[:mask_first], params[:mask_second], params[:mask_third]])
        @provider.errors.add(:mask_first_error, _('Allowed_IP_is_not_valid'))
        provider_update_errors += 1
      else
        @device.permit = Device.validate_perims(ip_first: params[:ip_first], ip_second: params[:ip_second], ip_third: params[:ip_third], mask_first: params[:mask_first], mask_second: params[:mask_second], mask_third: params[:mask_third])
      end
    end

    @device.permit = '0.0.0.0/0.0.0.0' if params[:ip_authentication].to_i == 1
    # my_debug permits
    # ----- advanced --------
    if params[:qualify] == 'yes'
      qualify = params[:qualify_time].strip
      if ccl_active? && @device.device_type.to_s == 'SIP'
        qualify = 2000
        params[:qualify] = 'no'
        params[:qualify_time] = qualify
      else
        if qualify.to_i < 500
          @provider.errors.add(:qualify, _('qualify_must_be_greater_than_500'))
          provider_update_errors += 1
        else
          @device.qualify = params[:qualify_time].strip
        end
      end
    else
      @device.qualify = 'no'
    end

    @device.canreinvite = @device.canreinvite.strip
    @device.transfer = @device.canreinvite.strip

    @device.fromuser = params[:fromuser]
    @device.fromuser = nil if not params[:fromuser] or params[:fromuser].length < 1

    @device.fromdomain = params[:fromdomain]
    @device.fromdomain = nil if not params[:fromdomain] or params[:fromdomain].length < 1

    @device.authuser = params[:authuser].blank? ? '' : params[:authuser]
    @device.custom_sip_header = params[:custom_sip_header].blank? ? '' : params[:custom_sip_header]
    @device.grace_time = params[:grace_time]

    # Keep default value NULL if parameter value is empty or 0
    @device['session-timers'] = nil if params[:device]['session-timers'].blank?
    @device['session-refresher'] = nil if params[:device]['session-refresher'].blank?
    @device['session-minse'] = nil if params[:device]['session-minse'].to_i == 0
    @device['session-expires'] = nil if params[:device]['session-expires'].to_i == 0

    @device.adjust_insecurities(ccl_active?, params)

    if ccl_active?
      if @device.device_type.to_s == 'SIP' and params[:zero_port].to_i == 1
        @device.proxy_port = 0
      else
        @device.proxy_port = @device.port
      end
    else
      @device.proxy_port = @device.port
    end

    if !params[:provider][:port] and @device.device_type.to_s == 'H323'
      @device.port = 0
    end

    if %w(anonymous unknown).include?(params[:provider][:login].to_s.downcase)
      @provider.errors.add(:provider_name_error, _('Device_username_not_allowed'))
      provider_update_errors += 1
    end

    @device.fullcontact = ''
    old_register = @provider.register
    @provider.register = params[:register] && (params[:hostname_ip].to_s != 'dynamic') ? 1 : 0

    if @provider.register == 1 && params[:provider][:password].present? && params[:provider][:password].index(/[@:\/]/)
      @provider.errors.add(:provider_password_error, _('Password_cant_contain_@/_symbols'))
      provider_update_errors += 1
    end

    if params[:ip_authentication].to_i == 1
      @provider.assign_attributes(
        login: '',
        password: ''
      )
      @device.assign_attributes(
        username: '',
        secret: ''
      )

      if !@device.name.include?('ipauth')
        name = @device.generate_rand_name('ipauth', 8)
        while Device.where(['name= ? and id != ?', name, @device.id]).first
          name = @device.generate_rand_name('ipauth', 8)
        end
        @device.name = name
      end
    else
#      #ticket 5055. ip auth or dynamic host must checked
#      if params[:hostname_ip].to_i != 'dynamic' and ['SIP', 'IAX2'].include?(@device.device_type)
#        flash[:notice] = _("Must_set_either_ip_auth_either_dynamic_host")
#        redirect_to :action => :edit, :id => @provider.id and return false
#      end
      @device.name = 'prov_' + @provider.id.to_s
      @device.username = @provider.login.strip
      @device.secret = (@provider.password).strip
    end
    #------- Network related -------
    @provider.network(params[:hostname_ip].to_s, params[:provider][:server_ip].to_s.strip, params[:device][:ipaddr].to_s.strip, params[:zero_port].to_i != 1 ? params[:provider][:port].to_s.strip : '')

    if not @provider.device.save
      provider_update_errors += 1
    end

    if provider_update_errors == 0 && @provider.save
      @provider.create_serverproviders(params[:add_to_servers])
      device_servers = []

      if ccl_active? && (@device.device_type.to_s == 'SIP') && (@device.user_id < 0)
        sip_proxy_server = Server.where("server_type = 'sip_proxy'").first.try(:id)
        device_servers << sip_proxy_server.to_i
      elsif ccl_active? && (@device.device_type.to_s == 'SIP') && (@device.user_id >= 0)
        device_servers = Server.where(server_type: :asterisk).pluck(:id)
      elsif @device.user_id != -1
        params[:add_to_servers].each { |servers| device_servers << servers[0] }
        device_servers = Server.where("id IN (#{device_servers.join(',')})").collect(&:id)
      end
      @provider.create_server_devices(device_servers, @device.id)

      session[:flash_not_redirect] = 0

      # update asterisk configuration
      if @provider.tech == 'SIP'
        exceptions = @device.prune_device_in_all_servers(nil, 1, 1, 0)
        MorLog.my_debug(exceptions[0]) if exceptions && exceptions.size > 0

        # reloading sip and keeping realtime peers intact
        if old_register != @provider.register || @provider.register.to_i == 1
          exceptions = @provider.sip_reload_keeprt
          MorLog.my_debug(exceptions[0]) if exceptions && exceptions.size > 0
        end
      end

      if @provider.tech == 'IAX2'
        exceptions = @device.prune_device_in_all_servers(nil, 1, 0, 1)
        MorLog.my_debug(exceptions[0]) if exceptions && exceptions.size > 0
      end

      if @provider.tech == 'H323'
        exceptions = @provider.h323_reload
        MorLog.my_debug(exceptions[0]) if exceptions && exceptions.size > 0
      end

      Action.add_action_hash(current_user, action: 'provider_edited', target_id: @provider.id, target_type: 'provider')
      flash[:status] = _('Provider_was_successfully_updated')
      redirect_to action: 'list', id: @provider, s_hidden: @provider.hidden.to_i and return false
    else
      if @provider.device.errors.blank?
        flash_errors_for(_('Providers_settings_bad'), @provider)
      else
        flash_errors_for(_('Providers_settings_bad'), @provider.device)
      end

      @servers = Server.where(server_type: 'asterisk').order(:id).all
      @prules = @provider.providerrules
      @ivr_voices = IvrSoundFile.joins(:ivr_voice)

      @providertypes = Providertype.all
      @curr = current_user.currency

      @audio_codecs = @provider.codecs_order('audio')
      @video_codecs = @provider.codecs_order('video')

      @tariffs = Tariff.where(purpose: 'provider', owner_id: corrected_user_id)

      @locations = User.where(id: corrected_user_id).first.locations

      @serverproviders = []
      @provider.serverproviders.each { |providers| @serverproviders[providers.server_id] = 1 }

      @is_common_use_used = false
      provider_used_by_resellers_terminator = Provider.where("id = ? AND common_use = 1 and terminator_id IN (select id from terminators where user_id != 0)", @provider.id).all
      provider_used_by_resellers_lcr = Lcrprovider.where("(provider_id = ? and lcr_id IN (select id from lcrs where user_id != 0))", @provider.id).all
      if provider_used_by_resellers_terminator.size > 0 or provider_used_by_resellers_lcr.size > 0
        @is_common_use_used = true
      end

      if admin? || reseller?
        @number_pools = NumberPool.where(owner_id: current_user_id).order('name ASC').all.collect{ |index| [index.name, index.id] }
      end
      @device = @provider.device
      if @device
        @cid_name = ''
        if @device.callerid
          @cid_name = nice_cid(@device.callerid)
          @cid_number = cid_number(@device.callerid)
        end

        if @device.qualify == 'yes' or @device.qualify == 'no'
          @qualify_time = 2000
        else
          @qualify_time = @device.qualify
        end
        @device_caller_id_number = params[:device_caller_id_number].to_i
        @device_callerid_number_pool_type = (%w[random pseudorandom].include?(params[:callerid_number_pool_type].to_s) ? params[:callerid_number_pool_type].to_s : 'random')
        @device_callerid_number_pool_deviation = params[:callerid_number_pool_deviation].to_s
      end

      #------ permits --------

      @ip_first = ''
      @mask_first = ''
      @ip_second = ''
      @mask_second = ''
      @ip_third = ''
      @mask_third = ''

      if @provider.device
        data = @provider.device.permit.split(';')
        if data[0]
          permit = data[0].split('/')
          @ip_first = permit[0]
          @mask_first = permit[1]
        end
        if data[1]
          permit = data[1].split('/')
          @ip_second = permit[0]
          @mask_second = permit[1]
        end
        if data[2]
          permit = data[2].split('/')
          @ip_third = permit[0]
          @mask_third = permit[1]
        end
      end

      if @provider.tech == 'H323'
        (redirect_to action: 'edit', id: @provider)
      else
        render :edit
      end
    end
  end

  # in before filter : provider (find_provider)
  def unassign
    # unassigns provider from user based on what provider id was passed as id
    # -
    # if everything went well
    # 1) if no return action and return contoller was passed
    # 1.1) return back to where session[:return_to] points
    # 1.2) go to callc main if session[:return_to] is not defined
    # 2) else go to controller and action
    @return_controller = params[:return_to_controller] if params[:return_to_controller]
    @return_action = params[:return_to_action] if params[:return_to_action]

    device = @provider.device
    if device
      device = Provider.device_unassign_user_id(device)
      device_id = device.id
      if device.save
        # if provider is not assigned to user, should not have any connections in "server_devices" table
        ServerDevice.delete_all(device_id: device_id)
        # Povider's device extlines should be deleted as well
        Extline.delete_all(device_id: device_id) if device_id > 0
        flash[:status] = _('Provider_unassigned')
      else
        flash[:notice] = _('Provider_not_updated')
      end

      if defined? @return_action and defined? @return_controller
        redirect_to controller: @return_controller, action: @return_action and return false
      else
        redirect_back_or_default
      end
    else
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end
  end

  # in before filter : provider (find_provider)
  def destroy
    device = @provider.device
    device_id = @provider.device_id
    Provider.destroy_exceptions(@provider, device) if device

    if @provider.destroy
      # Provider's device extlines should be deleted as well (if it has any)
      Extline.delete_all(device_id: device_id) if device_id > 0
      Action.add_action_hash(current_user, action: 'provider_deleted', target_id: @provider.id, target_type: 'provider')
      flash[:status] = _('Provider_deleted')
    else
      flash_errors_for(_('Provider_not_deleted'), @provider)
    end
    redirect_to action: 'list'
  end

  # ------------ Provider rules --------------
  # in before filter : provider (find_provider)
  def provider_rules
    @page_title = _('Provider_rules')
    @page_icon = 'page_white_gear.png'
    @rules = @provider.providerrules
    @rules_dst = Providerrule.where(provider_id: @provider.id, pr_type: 'dst').all
    @rules_src = Providerrule.where(provider_id: @provider.id, pr_type: 'src').all
    @tariffs = Tariff.select(:id, :name).where(purpose: 'provider', owner_id: corrected_user_id).all
    @providers_to = corrected_current_user.providers.where("id != #{@provider.id} #{Provider.assigned_providers_cond(corrected_current_user, ' AND')}")
  end

  # in before filter @provider (find_provider), @providerrule  (find_providerrule)
  def provider_rule_change_status

    if @providerrule.enabled == 0
      @providerrule.enabled = 1
    else
      @providerrule.enabled = 0
    end
    @providerrule.save
  end

  # provider active status
  def provider_change_status
    if @provider.active.to_i == 1
      value = 0
      flash[:status] = _('Provider_disabled')
    else
      value = 1
      flash[:status] = _('Provider_enabled')
    end

    sql = "UPDATE providers SET active = #{value} WHERE id = #{@provider.id}"
    res = ActiveRecord::Base.connection.update(sql)

    action = params['redirect_to_edit'] ? 'edit' : 'list'

    redirect_to action: action, id: @provider.id
  end

  # in before filter : provider (find_provider)
  def provider_rule_add
    if params[:name].blank? or (params[:cut].blank? and params[:add].blank?)
      flash[:notice] = _('Please_fill_all_fields')
      redirect_to action: 'provider_rules', id: params[:id] and return false
    end
    rule = Providerrule.create_by(params, @provider)
    if rule.save
      flash[:status] = _('Rule_added')
    else
      if rule.cut == rule.add
        flash[:notice] = _('Add_Failed') + ' : ' + _('Cut_Equals_Add')
      else
        flash[:notice] = _('Add_Failed')
      end
    end
    redirect_to action: 'provider_rules', id: @provider.id
  end

  # in before filter : provider (find_provider), @providerrule  (find_providerrule)
  def provider_rule_destroy
    @providerrule.destroy
    Action.add_action_hash(current_user, action: 'provider_rule_deleted', target_id: @providerrule.id,
                           target_type: 'provider_rule', data: @provider.name)
    flash[:status] = _('Rule_deleted')
    redirect_to action: 'provider_rules', id: @provider.id
  end

  # in before filter : provider (find_provider), @providerrule  (find_providerrule)
  def provider_rule_edit
    @page_title = _('Provider_rule_edit')
    @page_icon = 'edit.png'
    @tariffs = Tariff.where(purpose: 'provider', owner_id: corrected_user_id).all
  end

  # in before filter : provider (find_provider), @providerrule  (find_providerrule)
  def provider_rule_update
    if params[:name].try(:length) == 0 || (params[:cut].try(:length) == 0 && params[:add].try(:length) == 0)
      flash[:notice] = _('Please_fill_all_fields')
      redirect_to(action: 'provider_rule_edit', id: params[:id], providerrule_id: params[:providerrule_id]) && (return false)
    end
    @providerrule.update_by(params)
    if @providerrule.save
      Action.add_action_hash(current_user, action: 'provider_rule_edited', target_id: @providerrule.id,
                             target_type: 'provider_rule', data: @provider.name)
      flash[:status] = _('Rule_updated')
    else
      flash[:notice] = _('Update_Failed')
    end
    redirect_to(action: 'provider_rules', id: @provider.id)
  end

  #---------------------- new provider logic -----------------

  # this action is not used, because Provider is "created" by marking user as Provider
  def provider_new
    @page_title = _('New_provider')
    @page_icon = 'add.png'
    @provider, @tariffs, @servers = Provider.provider_new(session)

    unless @tariffs
      flash[:notice] = _('No_tariffs_available')
      redirect_to action: 'list'
    end
  end

  def provider_create
    if params[:provider][:name].to_s == ''
      flash[:notice] = _('Please_enter_name')
      (redirect_to action: 'list') and (return false)
    end

    Provider.provider_create(current_user, params, server)

    flash[:status] = _('Provider_created')
    redirect_to action: 'list'
  end

  # in before filter : provider (find_provider)
  def providercodecs_sort
    if params[:codec_id]
      if params[:val] == 'true'
        pc = Providercodec.new(codec_id: params[:codec_id], provider_id: @provider.id)
        pc.save if pc
      else
        pc = Providercodec.where(['provider_id=? AND codec_id=?', params[:id], params[:codec_id]]).first
        pc.destroy if pc
      end
    end

    params_ctype = params[:item]
    if params_ctype.present?
      params_ctype.each_with_index do |value, index|
        item = Providercodec.where(['provider_id=? AND codec_id=?', params[:id], value]).first
        if item
          item.priority = index.to_i
          item.save
        end
    end

    end
    @provider.update_device_codecs
    render layout: false
  end

  def billing
    unless provider_billing_active?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    @page_title, @page_icon = [_('Providers'), 'provider.png']
    @show_currency_selector = 1
    params[:s_hidden] = params[:s_hidden].to_i

    @curr, @options, @total_pages, @providers, @n_class = Provider.billing(current_user, params, session)

    session[:providers_list_options] = @options
    session[:back] = params.to_unsafe_h  # plain copy: Rails 7.2 params hold the request and cannot be saved

    store_location
  end

  # in before filter : provider (find_provider)
  def provider_test
    @success = 0
    if @provider
      if @provider.server_ip != 'dynamic'
        if @provider.tech == 'SIP'
          if test_sip_conectivity(@provider.server_ip.to_s, @provider.port.to_s)
            message = _('Connection_successful')
            @success = 1
          else
            message = _('Connection_failed')
          end
        else
          message = _('Can_only_test_SIP_providers')
        end
        @message = message
      else
        message = _('Cannot_test_dynamic_IP')
        @message = message
      end
    else
      @message = _('Provider_not_found')
    end
    render(layout: 'layouts/mor_min')
  end

  def quick_changes
    @page_title = _('Quick_Changes')
    @page_icon	= 'provider.png'
    flash.clear

    @options		= Hash.new
    @options[:page]	= (params[:page] ? params[:page] : 1)
    # Only real column names (the old code put the parameter straight into SQL).
    col = params[:order_by].to_s
    col = 'id' unless Provider.column_names.include?(col) || Device.column_names.include?(col)
    @options[:order_by] = col
    @order_column = Provider.column_names.include?(col) ? "providers.#{col}" : "devices.#{col}"
    @options[:order_desc]  = params[:order_desc]
    @options[:s_server_ip] = params[:s_server_ip].to_s.strip
    @options[:s_name]	   = params[:s_name].to_s.strip
    @options[:s_tech]	   = params[:s_tech].to_s.strip
    @options[:s_hidden]	   = params[:s_hidden]
    page_limit	= Confline.get_value('Items_Per_Page', 0).to_i
    page_offset	= page_limit * (@options[:page].to_i - 1)

    @err = Hash.new(nil)

    request = params[:providers]
    if request

      request.each do |key, val|
        provider	= Provider.where(id: key.to_i).first
        device		= provider.device
        device.time_limit_per_day = val['time_limit_per_day'] if val['time_limit_per_day']
        device.time_limit_per_month = val['time_limit_per_month'] if val['time_limit_per_month']
        device.time_limit_per_month_day_of_reset = val['time_limit_per_month_day_of_reset'] if val['time_limit_per_month_day_of_reset']
        provider.update_by(val)
        unless (device.save && provider.save && val['time_limit_per_day'] =~ /^\d+$/ && val['time_limit_per_month'] =~ /^\d+$/)
          @err["#{key}"] = 1
        end
      end
      error_size = @err.size
      if error_size == 1
        flash[:notice] = "#{@err.size}  " + _('quick_provider_not_updated')
      elsif error_size > 1
        flash[:notice] = "#{@err.size}  " + _('quick_providers_not_updated')
      else
        flash[:status] = _('Providers_were_successfully_updated')
      end
    end

    order = ['DESC','ASC'][@options[:order_desc].to_i]
    query = "providers.user_id = '#{corrected_user_id}' AND hidden = 0"
    query << " AND providers.server_ip like #{Provider.connection.quote(@options[:s_server_ip])}" unless @options[:s_server_ip].blank?
    query << " AND providers.name like #{Provider.connection.quote(@options[:s_name])}" unless @options[:s_name].blank?
    query << " AND providers.tech = #{Provider.connection.quote(@options[:s_tech])}" unless @options[:s_tech].blank?
    query << Provider.assigned_providers_cond(current_user, ' AND')
    @providers_all ||= Provider.joins(:device).where(query).order("#{@order_column} #{order}")
    @tariffs ||= Tariff.where(owner_id: corrected_user_id, purpose: 'provider')
    @providers = @providers_all[page_offset,page_limit]
    @total_pages = (@providers_all.size.to_d / page_limit).ceil

    @search	= @providers_all.size
    @search	= 0 if @options[:s_hidden].blank?
    @provtypes	= @providers_all.collect(&:tech).uniq

  end

  def check_with_integrity
    session[:integrity_check] = Device.integrity_recheck_devices if admin?
  end

  def contact_info
    @page_title = "#{_('Provider_Contact_Info')}: #{@provider.name}"
    @page_icon = 'vcard.png'

    @contact_infos = @provider.contact_infos
  end

  def contact_info_update
    @provider.contact_infos_update(params[:provider])
    flash[:status] = _('Provider_Contact_Info_successfully_updated')
    redirect_to(action: :contact_info, id: @provider) && (return false)
  end

  def copy_rules
    provider_to = Provider.where(id: params[:provider].to_i).first
    if Providerrule.copy_rules(@provider, provider_to)
      link = "<a href='#{Web_Dir}/providers/provider_rules/#{provider_to.id}'>"\
                "#{provider_to.name}</a>"
      flash[:status] = _('Rules_copied_to') << ': ' << link
    else
      flash[:notice] = _('Rules_was_not_copied')
    end
    redirect_to action: 'provider_rules', id: @provider.id
  end

  private

  def provider_listing(params, src_dst = 'source')
    return unless admin? || partner?

    static_list = "prov_enable_static_#{src_dst}_list"
    list_id_wl = "static_#{src_dst}_list_id_whitelist"
    list_id_bl = "static_#{src_dst}_list_id_blacklist"

    listing = params[:listing]
    case params[:provider][static_list.to_sym]
      when 'whitelist'
        listing[list_id_wl.to_sym]
      when 'blacklist'
        listing[list_id_bl.to_sym]
    end
  end

  def test_sip_conectivity(ip, port)
    begin
      `rm -f /tmp/.mor_provider_check`
      return false if ip.to_s.length == 0

      if port.to_s == ''
        `sipsak -s sip:101@#{ip} -v > /tmp/.mor_provider_check`
      else
        `sipsak -s sip:101@#{ip}:#{port} -v > /tmp/.mor_provider_check`
      end

      @server = `grep 'Server\\|User-Agent\\|User-agent' /tmp/.mor_provider_check`.to_s.gsub("User-Agent:", "").to_s.gsub("User-agent:", "").to_s.gsub("Server:", "").to_s.strip
      @sip_response = `cat /tmp/.mor_provider_check`
      return @sip_response.to_s.scan(/SIP.*200/).size > 0 ? true : false
    rescue
      return false
    end
  end

  def find_providerrule
    unless @provider
      flash[:notice] = _('Provider_not_found')
      redirect_to(controller: :providers, action: :list) && (return false)
    end

    @providerrule = @provider.providerrules.where(id: params[:providerrule_id]).first

    unless @providerrule
      flash[:notice] = _('Provider_rule_was_not_found')
      redirect_to(controller: :providers, action: :list) && (return false)
    end
  end

  def add_servers_to_params
    servers = Server.where("server_type = 'asterisk'").order('id').all
    params[:add_to_servers] = {}
    servers.each do |server|
      params[:add_to_servers][server.id.to_s] = '1'
    end
  end

  def acc_manage_provider_no_permissions
    if session[:acc_manage_provider].to_i == 0
      flash[:notice] = _('You_have_no_view_permission')
      redirect_to(:root) && (return false)
    end
  end

  def cli_taken?
    provider = @provider
    if Callerid.where(device_id: provider.device_id).present?
      user_id = Device.where(id: provider.device_id).first.user_id
      flash[:notice] = _('Provider_not_unassigned')
      flash[:notice] += "<br> * #{_('Provider_device_has_clis')}"
      redirect_to(controller: :devices, action: :show_devices, id: 2) && (return false)
    end
  end

  def check_responsible_accountant
    super(@provider)
  end
end
