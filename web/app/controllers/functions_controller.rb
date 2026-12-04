# -*- encoding : utf-8 -*-
# MOR settings
class FunctionsController < ApplicationController
  include FunctionsHelper
  require 'yaml'
  layout 'callc'
  before_action :access_denied, only: [:sms_settings], if: -> { !admin? }
  before_action :check_post_method, only: [:callback_settings_update, :activate_callback, :pbx_function_add,
    :pbx_function_update, :pbx_function_destroy, :moh_save, :moh_update, :moh_destroy]
  before_action :check_localization
  before_action :pg_addon, only: [:settings_payments, :settings_payments_change], if: -> { !admin? }
  before_action :authorize
  before_action :admin_only, only: [:background_tasks, :task_delete, :task_restart,
    :calling_cards_settings, :calling_cards_settings_update]
  before_action :test_email_admin_only, only: [:send_test_email]
  before_action :find_location, only: [:location_rules, :location_devices, :location_destroy]
  before_action :find_location_rule, only: [:location_rule_edit, :location_rule_update, :location_rule_change_status,
    :location_rule_destroy]
  before_action :find_dialplan, only: [:pbx_function_edit, :pbx_function_update, :pbx_function_destroy]
  before_action :callback_active?, only: [:callback, :callback_settings, :callback_settings_update,
    :activate_callback]
  before_action :check_pbx_addon, only: [:pbx_functions, :pbx_function_edit, :settings_vm, :mohs,
    :moh_new, :moh_edit]
  before_action :disable_xss_protection, only: [:settings]
  before_action :find_user, only: %i[login_as_execute]
  skip_before_action :redirect_callshop_manager, except: [:login_as_execute]

  @@pg_view_res = []
  @@pg_edit_res = [:reseller_settings_payments, :reseller_settings_payments_change]
  before_action(only: @@pg_view_res + @@pg_edit_res) do |method|
    allow_read, allow_edit = method.check_read_write_permission(@@pg_view_res, @@pg_edit_res,
      role: 'reseller', right: :res_payment_gateways, ignore: true)
    method.instance_variable_set :@allow_read_res, allow_read
    method.instance_variable_set :@allow_edit_res, allow_edit
    true
  end

  @@acc_call_tracing_view = [:call_tracing, :call_tracing_user, :call_tracing_device, :retrieve_call_tracing_log]
  before_action(only: @@acc_call_tracing_view) do |method|
    allow_read, allow_edit = method.check_read_write_permission(@@acc_call_tracing_view, [],
      role: 'accountant', right: :acc_call_tracing_usage, ignore: true)
    method.instance_variable_set :@allow_read_acc, allow_read
    method.instance_variable_set :@allow_edit_acc, allow_edit
    true
  end

  before_action :acc_can_read_recordings?, if: :accountant?, only: [:recordings_settings]
  before_action :acc_can_write_recordings?, if: :accountant?, only: [:recordings_settings_update]
  before_action :acc_can_read_payments?, if: :accountant?, only: [:settings_payments]
  before_action :acc_can_write_payments?, if: :accountant?, only: [:settings_payments_change]
  before_action -> { accountant_access_check(%w[pbx_functions pbx_function_edit], %w[pbx_function_update pbx_function_add pbx_function_destroy], 'manage_ext_dids') }
  before_action -> { accountant_access_check(%w[settings_vm], %w[settings_vm_change], 'manage_voicemail') }
  before_action -> { accountant_access_check(%w[mohs moh_edit], %w[moh_new moh_update moh_destroy moh_save], 'manage_music_on_hold') }
  before_action :not_authorized, unless: :allow_manage_dids?, only: [:import_user_data_dids]
  $date_formats = ['%Y-%m-%d %H:%M:%S', '%Y/%m/%d %H:%M:%S', '%Y,%m,%d %H:%M:%S', '%Y.%m.%d %H:%M:%S',
                   '%d-%m-%Y %H:%M:%S', '%d/%m/%Y %H:%M:%S', '%d,%m,%Y %H:%M:%S', '%d.%m.%Y %H:%M:%S',
                   '%m-%d-%Y %H:%M:%S', '%m/%d/%Y %H:%M:%S', '%m,%d,%Y %H:%M:%S', '%m.%d.%Y %H:%M:%S']

  $decimal_formats = ['.', ',', ';']
  $time_formats = ['%H:%M:%S', '%M:%S']

  def index
    redirect_to(:root) && (return false)
  end

  # WHY mohs are not in their own controller???
  def mohs
    @page_title = _('Music_On_Hold')

    @mohs = Moh.select('mohs.id as id, moh_name, comment, ivr_voice_id, random, ivr_voices.voice as ivr_name').joins('LEFT JOIN ivr_voices on ivr_voices.id = mohs.ivr_voice_id').all
  end

  def moh_new
    @page_title = _('New_MOH')
    current_user.id = current_user.correct_id
    @ivrs = current_user.ivr_voices.where(user_id: 0)
    @mohs = Moh.new
  end

  def moh_save
    if params[:mohs][:moh_name].blank?
      flash[:notice] = _('Name_cannot_be_empty')
      redirect_to(action: :moh_new)
    else
      @moh = Moh.create(params[:mohs])

      @moh.asterisk_moh_reload

      flash[:status] = _('MOH_Created') if @moh
      redirect_to(action: :mohs)
    end
  end

  def moh_edit
    @page_title = _('Edit_MOH')
    current_user.id = current_user.correct_id
    @mohs = Moh.where(id: params[:id]).first
    @ivrs = current_user.ivr_voices.where(user_id: 0)
  end

  def moh_update
    id = params[:mohs][:id].to_i
    moh_name = params[:mohs][:moh_name].to_s
    ivr_voice_id = params[:mohs][:ivr_voice_id].to_i
    comment = params[:mohs][:comment].to_s
    random = params[:mohs][:random].to_s

    if moh_name.blank?
      flash[:notice] = _('Name_cannot_be_empty')
      redirect_to(action: :moh_edit, id: id)
    else

      @moh = Moh.where(id: id).first

      if @moh.update(moh_name: moh_name, ivr_voice_id: ivr_voice_id, comment: comment, random: random)

        @moh.asterisk_moh_reload

        flash[:status] = _('MOH_Updated')
        redirect_to(action: :mohs)
      end
    end
  end

  def moh_destroy
    id = params[:id]
    Moh.where(id: id).delete_all if id
    Moh.new.asterisk_moh_reload
    flash[:status] = _('MOH_Deleted')
    redirect_to(action: :mohs)
  end

  def skype
    @page_title = _('Skype')
    @page_icon = 'skype.png'

    @skype_providers = Provider.where("tech = 'Skype'").order('name ASC')

    @default_skype_provider = Confline.get_value('Skype_Default_Provider', 0).to_i
  end

  def skype_change_default_provider
    skype_provider = params[:skype_provider]
    update_confline('Skype_Default_Provider', skype_provider.to_s)

    provider = Provider.where(id: skype_provider.to_i).first

    if provider
      exceptions = provider.skype_reload
      raise exceptions[0] if exceptions.size > 0
      flash[:status] = _('Skype_Default_Provider_changed')
    else
      flash[:notice] = _('Provider_not_found')
    end

    redirect_to(action: 'skype')
  end

  # ============== CALLBACK ===============

  def spy_channel
    device_id = current_user.spy_device_id

    # this code selects correct calls for admin/reseller/user
    user_sql = " activecalls.id = #{params[:id].to_i}"
    user_id = (session[:usertype] == 'accountant') ? 0 : session[:user_id]
    if user_id != 0
      # reseller or user
      if session[:usertype] == 'reseller'
        # reseller
        user_sql += " AND (activecalls.user_id = #{user_id} OR dst.user_id = #{user_id} OR  activecalls.owner_id = #{user_id}) "
      else
        # user
        user_sql += " AND (activecalls.user_id = #{user_id} OR dst.user_id = #{user_id} )"
      end
    end

    acall = Activecall.where(user_sql).joins('LEFT JOIN devices AS dst ON (dst.id = activecalls.dst_device_id)').first
    unless acall
      @error = _('Dont_be_so_smart')
      dont_be_so_smart
      # (redirect_to :root) && (return false)
    else

      if device_id > 0
        @channel = params[:channel].to_s

        device = Device.find(device_id)
        src = device.extension

        # server = Confline.get_value("Web_Callback_Server").to_i
        server = device.server_id.to_i
        server = 1 if server == 0

        src_channel = "Local/#{src}@mor_cb_src/n"

        extension = @channel

        @spy_device = nice_device(device)

        pbx_pool_id = device.user.pbx_pool_id.to_i
        variables = ''
        variables += "MOR_PBX_POOL=pool_#{pbx_pool_id}_mor_local" if pbx_pool_id > 1

        st = originate_call(device_id, src, src_channel, 'mor_cb_spy', extension, _('Spy_Channel'), variables, server)

        @error = _('Cannot_connect_to_asterisk_server') if st.to_i != 0
      else
        @error = _('No_Spy_device_explanation')
      end
    end
    render(layout: false)
  end

  def callback_from_url
    @page_title = _('Callback')

    @cb_ok = 0

    @acc = ''
    @src = ''
    @dst = ''
    secret = ''

    @acc = params[:acc].to_i if params[:acc]
    @src = params[:src] if params[:src]
    @dst = params[:dst] if params[:dst]
    secret = params[:secret] if params[:secret]

    if !params[:acc].empty? && !@src.empty?

      device = Device.joins('LEFT JOIN users ON (users.id = devices.user_id)').where(["devices.id = ? AND secret = ? AND device_type != 'FAX' AND (users.owner_id = ? OR users.id = ?) AND name not like 'mor_server_%'", @acc, secret, corrected_user_id, corrected_user_id]).first

      unless device
        flash[:notice] = _('Device_not_found')
        redirect_to(:root) && (return false)
      end

      # LegA/LegB settings from callback settings
      legA, custom_legA = Confline.get_values('Callback_legA_CID')
      legB, custom_legB = Confline.get_values('Callback_legB_CID')

      if device #Device.count(@acc, :conditions => "secret = '#{secret}'") > 0

        device_callerid_number = device.callerid_number
        legA_cid = ((legA == 'device') ? device_callerid_number : ((legA == 'custom') ? custom_legA : @src))
        legB_cid = ((legB == 'device') ? device_callerid_number : ((legB == 'custom') ? custom_legB : @src))

        legA_cid = @src if legA_cid.blank?
        legB_cid = @src if legB_cid.blank?

        separator = ','

        server = Confline.get_value('Web_Callback_Server').to_i
        server = 1 if server == 0

        @cb_ok = 1

        channel = "Local/#{@src}@mor_cb_src/n"
        if @dst.to_s.strip.length > 0
          st = originate_call(@acc, @src, channel, 'mor_cb_dst', @dst, legB_cid, "MOR_CB_LEGA_DST=#{@src}#{separator}MOR_CB_LEGA_CID=#{legA_cid}#{separator}MOR_CB_LEGB_CID=#{legB_cid}", server)
        else
          st = originate_call(@acc, @src, channel, 'mor_cb_dst_ask', '123', legB_cid,"MOR_CB_LEGA_DST=#{@src}#{separator}MOR_CB_LEGA_CID=#{legA_cid}#{separator}MOR_CB_LEGB_CID=#{legB_cid}", server)
        end

        @error = _('Cannot_connect_to_asterisk_server') if st.to_i != 0
                #create_call_file(@acc, @src, @dst)
      end

    end

    # render(:layout => "layouts/realtime_stats")
    render(layout: false)
  end

  def callback
    @page_title = _('Callback')
    @page_icon = 'phone_sound.png'

    unless user?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    @user = current_user
    @devices = @user.devices.where(hide_from_user: 0)

    if @devices.empty?
      flash[:notice] = _('No_devices_callback_not_possible')
      redirect_to(:root) && (return false)
    end

    if session[:callback_active].to_i == 0
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def activate_callback
    @src = ''
    @dst = ''

    @acc = params[:acc].to_i
    @src = params[:src].gsub(/[^\d]/, '') if params[:src]
    @dst = params[:dst].gsub(/[^\d]/, '') if params[:dst]

    # LegA/LegB settings from callback settings
    legA, custom_legA = Confline.get_values('Callback_legA_CID')
    legB, custom_legB = Confline.get_values('Callback_legB_CID')

    device = current_user.devices.where(id: @acc).first

    unless device
      flash[:notice] = _('Device_not_found')
      redirect_to(:root) && (return false)
    end

    # new callback settings
    device_callerid_number = device.callerid_number
    legA_cid = ((legA == 'device') ? device_callerid_number : ((legA == 'custom') ? custom_legA : @src))
    legB_cid = ((legB == 'device') ? device_callerid_number : ((legB == 'custom') ? custom_legB : @src))

    legA_cid = @src if legA_cid.blank?
    legB_cid = @src if legB_cid.blank?

    separator = ','

    server = Confline.get_value('Web_Callback_Server').to_i
    server = 1 if server == 0

    # Unique callback id generated from system time in milliseconds and four random numbers
    callback_id = Time.now.strftime('%s%3N') + rand(1000..9999).to_s

    if !@src.empty?

      channel = "Local/#{@src}@mor_cb_src/n"
      if @dst.to_s.strip.length > 0
        st = originate_call(@acc, @src, channel, 'mor_cb_dst', @dst, legB_cid, "MOR_CB_LEGA_DST=#{@src}#{separator}MOR_CB_LEGA_CID=#{legA_cid}#{separator}MOR_CB_LEGB_CID=#{legB_cid}#{separator}MOR_CB_ID=#{callback_id}", server)
      else
        st = originate_call(@acc, @src, channel, 'mor_cb_dst_ask', '123', legB_cid,"MOR_CB_LEGA_DST=#{@src}#{separator}MOR_CB_LEGA_CID=#{legA_cid}#{separator}MOR_CB_LEGB_CID=#{legB_cid}#{separator}MOR_CB_ID=#{callback_id}", server)
      end

      if st.to_i != 0
        flash[:notice] = _('Cannot_connect_to_asterisk_server')
      else
        flash[:status] = _('Callback_activated')
      end

    else
      flash[:notice] = _('Source_should_be_entered_for_callback')
    end

    redirect_to(controller: 'functions', action: 'callback') && (return false)
  end

  # ================ PBX Functions  ===============
  def pbx_functions
    @page_title = _('External_DIDs')
    @page_icon = 'application_view_detail.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Function_External_DID'

    @options = session[:pbx_functions_order_by_options] ? session[:pbx_functions_order_by_options] : {}

    @options[:default_pool] = 1
    order_by = Pbxfunction.pbx_functions_order_by(params, @options)

    @pbxfunctions = Pbxfunction.get_pbx_functions
    @pbxfunctions = @pbxfunctions.where(allow_resellers: 1) if reseller?

    @pbx_pools = PbxPool.for_dropdown

    pbx_functions_page_params
    current_user.id = current_user.correct_id
    @dialplans = current_user.dialplans.select('dialplans.*, pbx_pools.name AS pbx_name')
                             .joins('LEFT JOIN pbx_pools ON dialplans.data6 = pbx_pools.id').where(dptype: 'pbxfunction')
                             .order(order_by).limit("#{@fpage}, #{session[:items_per_page].to_i}")

    session[:pbx_functions_order_by_options] = @options
  end

  # before filter
  # find_dialplan @dialplan
  def pbx_function_edit
    @page_title = _('External_DID_edit')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Function_External_DID'
    @pbxfunctions = Pbxfunction.get_pbx_functions(reseller?)
    @options = {}
    @options[:default_pool] = 1
    @pbx_pools = PbxPool.for_dropdown
    @currency = Currency.get_active
    @pbxfunction = @dialplan.pbxfunction
    @ivrs = Ivr.all
    @user = User.where(id: @dialplan.data5).first if @dialplan.data5 != 'all' and @dialplan.data5.present?
  end

  # before filter
  # find_dialplan @dialplan
  def pbx_function_update
    @page_title = _('External_DID_edit')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Function_External_DID'
    errors = 0
    current_user_id = current_user.correct_id
    if current_user_id != @dialplan.user_id.to_i
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    user = User.where(id: params[:s_user_id].to_i).first if params[:s_user_id].present? && params[:s_user_id] != 'user'

    if user && (user.owner_id.to_i != corrected_user_id) && (((user.id.to_i != corrected_user_id) && reseller?) || !reseller?)
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    if params[:dialplan]
      params_dialplan = params[:dialplan]
      pbxfunction_id = params_dialplan[:type_id]
      pbxfunction = Pbxfunction.where(id: pbxfunction_id).first

      if current_user.is_reseller? and pbxfunction.allow_resellers == 0
        dont_be_so_smart
        (redirect_to :root) && (return false)
      end
      #check if extension entered
      ext = params_dialplan[:ext]

      if !ext || (ext.empty?)
        flash[:notice] = _('External_DID_not_created') + "<br/>* " + _('Enter_extension')
        errors += 1
      end

      # Retrieve Old Extlines
      old_extlines = @dialplan.extlines_list

      if params_dialplan[:type_id].to_i == 8
        if user
          @dialplan.data5 = params[:s_user_id]
        else
          errors += 1
        end
      end

      if (errors == 0) && @dialplan.update(params_dialplan.merge({dptype: 'pbxfunction'}))
        old_extlines.delete_all
        pbx_function_configure_extline(@dialplan)
        flash[:status] = _('External_DID_update')
        redirect_to(action: 'pbx_functions')
      else
        @pbxfunctions = Pbxfunction.get_pbx_functions(reseller?)
        @dialplan.assign_attributes({
          name: params_dialplan[:name],
          data1: params_dialplan[:type_id],
          data2: params_dialplan[:ext],
          data3: params_dialplan[:currency],
          data4: params_dialplan[:language],
          data5: (params_dialplan[:type_id].to_i == 8) ? params[:s_user_id] : params_dialplan[:data5],
          sound_file_id: params_dialplan[:sound_file_id],
          data7: (params_dialplan[:type_id].to_i == 4) ? params_dialplan[:data7] : ''
        })
        @currency = Currency.get_active
        @pbxfunction = @dialplan.pbxfunction
        dialplan_data_five = current_user.is_accountant? ? 0 : @dialplan.data5
        @user = User.where(id: dialplan_data_five).first if dialplan_data_five != 'all' and !dialplan_data_five.blank?
        @options = {}
        @pbx_pools = PbxPool.for_dropdown
        @ivrs = Ivr.all
        flash_errors_for(_('External_DID_not_update'), @dialplan)
        render action: 'pbx_function_edit', id: params[:id]
      end
    end
  end

  def pbx_function_add
    @page_title = _('External_DIDs')
    @page_icon = 'application_view_detail.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Function_External_DID'

    pbxfunction = Pbxfunction.find(params[:type_id])
    pf_type = pbxfunction.pf_type
    current_user.id = current_user.correct_id
    if current_user.is_reseller? and pbxfunction.allow_resellers == 0
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    session[:pbx_functions] = {name: params[:name], pbxname: params[:type_id]}

    #check if extension entered
    ext = params[:ext]
    if !ext || ext.empty?
      flash[:notice] = _('External_DID_not_created') + '<br/>* ' + _('Enter_extension')
      redirect_to(action: 'pbx_functions') && (return false)
    end
    dialplan = Dialplan.create_dialplan_for_pbx(pbxfunction, params, current_user)

    if dialplan.valid? && dialplan.save
      session[:pbx_functions] = {}
      pbx_function_configure_extline(dialplan)

      flash[:status] = _('External_DID_create')
      redirect_to(action: 'pbx_functions')
    else
      flash_errors_for(_('External_DID_not_created'), dialplan)
      redirect_to(action: 'pbx_functions') && (return false)
    end
  end

  def pbx_function_destroy
    @page_title = _('External_DIDs')
    @page_icon = 'application_view_detail.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Function_External_DID'

    if Did.where('dialplan_id =  ?', params[:id].to_i).count == 0
      pbx_function_delete_extline(@dialplan)

      @dialplan.destroy

      flash[:status] = _('External_DID_deleted')
    else
      flash[:notice] = _('Pbx_is_assigned_to_DID')
    end
    redirect_to action: 'pbx_functions'
  end

  # ================= CALL TRACING ==================

  def call_tracing
    @page_title = _('Call_Tracing')
    @page_icon = 'lightning.png'
  end

  def call_tracing_ajax
    if admin?
      @user = User.where(id: params[:id]).first
      render layout: false
    else
      render(text: '') && (return false)
    end
  end

  def call_tracing_user
    @page_title = _('Call_Tracing')
    @page_icon = 'lightning.png'

    params[:user] = params[:s_user_id] if params[:s_user_id].present?
    params[:reseller_user] = params[:s_user_resellers_id] if params[:s_user_resellers_id].present?

    if %w[-2 0].include?(params[:user].to_s)
      flash[:notice] = _('User_not_found')
      redirect_to(action: :call_tracing, s_user: params[:s_user].to_s) && (return false)
    end

    notice_msg = if !(@user = call_tracing_user_find_user) || @user.try(:is_accountant?)
                   _('User_not_found')
                 elsif @user
                   if !(@devices = @user.devices)
                     _('Device_Was_Not_Found')
                   elsif !(@u_tariff = @user.tariff)
                     _('Tariff_not_found')
                   end
                 elsif admin? && @user && (@user.owner_id.to_i > 0)
                   @reseller = @user.owner
                   if @reseller.try(:is_reseller?)
                     _('Reseller_Tariff_not_found') unless (@r_tariff = @reseller.tariff)
                   else
                    _('Reseller_Was_Not_Found')
                   end
                 end
    @servers = Server.where(server_type: 'asterisk', active: 1)

    if notice_msg.present?
      flash[:notice] = notice_msg.to_s
      redirect_to(action: :call_tracing, s_user: params[:s_user].to_s) && (return false)
    end
  end

  def call_tracing_device
    change_date_from; current_user_session_time
    @page_title = _('Call_Tracing')
    @page_icon = 'lightning.png'

    @user = call_tracing_device_find_user
    if @user.blank? || !params[:user]
      flash[:notice] = _('User_not_found')
      redirect_to(action: :call_tracing) && (return false)
    end

    @device = Device.where(id: params[:device], user_id: @user.id).first
    error_notice = _('Device_not_found') if error_notice.blank? && @device.blank?

    error_notice = _('Bad_date') if error_notice.blank? && (Application.validate_date(session_from_date[0..3], session_from_date[5..6], session_from_date[8..9]) == 0)

    @server = Server.where(id: params[:server]).first
    error_notice = _('Active_server_not_found') if error_notice.blank? && @server.blank?

    @src = params[:source].to_s.strip
    @dst = params[:destination].to_s.strip
    error_notice = _('Please_enter_destination') if error_notice.blank? && @dst.empty?

    if error_notice.present?
      flash[:notice] = error_notice
      redirect_to(action: :call_tracing_user, user: @user.id,
                  device: params[:device], destination: params[:destination],
                  source: params[:source], server: params[:server],
                  date_from: params[:date_from]) && (return false)
    end

    day = session_from_date
    sql = "
    SELECT (SELECT IF((SELECT daytype FROM days WHERE date = '#{day}') IS NULL, (SELECT IF(WEEKDAY('#{day}') = 5 OR WEEKDAY('#{day}') = 6, 'FD', 'WD')), (SELECT daytype FROM days WHERE date = '#{day}'))) AS 'dt'
    FROM devices
    WHERE devices.id = #{@device.id}
    "
    res = ActiveRecord::Base.connection.select_one(sql)
    @daytype = res['dt']

    @call_tracing_uuid = Time.now.strftime('%s%3N') + rand(1000..9999).to_s

    begin
      originate_call(
          @device.id, '', "Local/#{@dst}@mor/n", 'mor_call_tracing', '123', @src.to_s,
          "MOR_CALL_TRACING_UUID=#{@call_tracing_uuid},MOR_CALL_TRACING_DATE=#{session[:year_from]}-#{good_date(session[:month_from])}-#{good_date(session[:day_from])} #{good_date(session[:hour_from])}:#{good_date(session[:minute_from])}:00",
          @server.id
      )
    rescue SystemExit
      flash[:notice] = _('Cannot_connect_to_asterisk_server') + "<a href='http://wiki.kolmisoft.com/index.php/GUI_Error_-_SystemExit' target='_blank'><img alt='Help' src='#{Web_Dir}/images/icons/help.png' title='#{_('Help')}' />&nbsp;#{_('Click_here_for_more_info')}</a>"
      redirect_to(action: :call_tracing_user, user: @user.id,
                  device: params[:device], destination: params[:destination],
                  source: params[:source], server: params[:server],
                  date_from: params[:date_from]) && (return false)
    end
  end

  def retrieve_call_tracing_log
    uniqueid = params[:uuid].to_s.strip

    counter = 1
    call_tracing_log = []

    loop do
      call_tracing_log = CallLog.find_log(uniqueid)
      if call_tracing_log.present? || counter > 10
        call_tracing_log.try(:destroy)
        break
      end
      sleep(1)
      counter += 1
    end

    render(json: call_tracing_log.try(:nice_call_tracing_log_text) || [])
  end

  # ================= LOGIN AS ==================

  def login_as
    @page_title = _('Login_as')
    @page_icon = 'key.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Login_as'

    @users = User.select("*, #{SqlExport.nice_user_sql}").where("hidden = 0 AND owner_id = 0 AND id != #{current_user.id}").order('nice_user ASC')
  end

  def login_as_execute
    owner_id = accountant? ? 0 : current_user.id
    resp_acc = current_user.show_only_assigned_users == 1 && @user.responsible_accountant_id != current_user_id
    if (!admin? && @user.owner_id.to_i != owner_id) || (accountant? && (@user.id.to_i.zero? || !accountant_can_write?('user_manage'))) || resp_acc
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
    @login_ok = true

    store_url

    renew_session(@user)
    # Session is synced with the last password change
    session[:session_token] = @user.password_changed_at if Confline.get_value('logout_on_password_change').to_i == 1

    change_date_to_present
    [:last_calls_stats, :aggregate_list_options, :summary_list_options].each { |key| session.delete(key) }

    flash[:first_login] = true

    if group = @user.usergroups.includes(:group).where("usergroups.gusertype = 'manager' and groups.grouptype = 'callshop'").references(:group).first
      session[:cs_group] = group
      session[:lang] = Translation.where(id: group.group.translation_id).first.short_name
      redirect_to(controller: 'callshop', action: 'show', id: group.group_id) && (return false)
    else
      redirect_to(:root) && (return false)
    end
  end

  def settings
    @page_title = _('Settings')
    @page_icon = 'cog.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Configuration_from_GUI'

    @countries = Direction.order('name ASC')

    current_user.create_xlsx_conflines_if_not_exists

    @tariffs = Tariff.where("owner_id = '#{session[:user_id]}' ").order('purpose ASC, name ASC')
    @lcrs = current_user.lcrs.order('name ASC')
    @currencies = Currency.get_active
    @servers = Server.order('id ASC')
    @all_ivrs = Ivr.all

    style(Confline.get_value('Usual_text_font_style').to_i)
    @style_one = @ar[2]
    @style_two = @ar[1]
    @style_three = @ar[0]
    style(Confline.get_value('Usual_text_highlighted_text_style').to_i)
    @style_four = @ar[2]
    @style_five = @ar[1]
    @style_six = @ar[0]
    style(Confline.get_value('Header_footer_font_style').to_i)
    @style_seven = @ar[2]
    @style_eight = @ar[1]
    @style_nine = @ar[0]

    @invoice_postpaid = Confline.get_value('Invoice_default').to_i
    @i_postpaid = []
    max = 128
    index = 6
    6.times do
      max = max / 2
      if @invoice_postpaid.to_i >= max.to_i
        @i_postpaid[i] = max
        @invoice_postpaid = @invoice_postpaid.to_i - max.to_i
      end
      index -= 1
    end

    @logo = Confline.get_value('Logo_Picture')
    @invoice_prepaid = Confline.get_value('Prepaid_Invoice_default').to_i
    @i_prepaid = []
    max = 128
    index = 6
    6.times do
      max = max / 2
      if @invoice_prepaid.to_i >= max.to_i
        @i_prepaid[i] = max
        @invoice_prepaid = @invoice_prepaid.to_i - max.to_i
      end
      index -= 1
    end

    @recaptcha_public_key  = Confline.get_value('ReCAPTCHA_public_key')
    @recaptcha_private_key = Confline.get_value('ReCAPTCHA_private_key')

    @agreement = Confline.get('Registration_Agreement', session[:user_id])

    archive_at   = Confline.get_value('Archive_at', 0)
    archive_till = Confline.get_value('Archive_till', 0)

    if archive_at.blank? or archive_at.to_i == -1
      @archive_at_hour = @archive_at_minute = nil
    else
      time_at = Time.parse(archive_at).in_time_zone(user_tz)
      @archive_at_hour = time_at.strftime('%H')
      @archive_at_minute = time_at.strftime('%M')
    end

    if archive_till.blank? or archive_till.to_i == -1
      @archive_till_hour = @archive_till_minute = nil
    else
      time_till = Time.parse(archive_till).in_time_zone(user_tz)
      @archive_till_hour, @archive_till_minute = [time_till.strftime('%H'), time_till.strftime('%M')]
    end
  end

  def send_test_email
    @emails = Email.where(["owner_id= ? AND (callcenter='0' OR callcenter IS NULL)", session[:user_id]])
    if @emails.size.to_i == 0 && session[:usertype] == 'reseller'
      user = User.find(session[:user_id])
      user.create_reseller_emails
    end
    @num = EmailsController.send_test(session[:user_id])
    if @num == "#{_('Email_sent')}"
      flash[:status] = @num
    else
      info_link = 'http://wiki.kolmisoft.com/index.php/Configuration_from_GUI#Emails'
      flash[:notice] = (session[:usertype] == 'admin') ? notice_with_info_help(@num + '.', info_link) : "#{@num}. #{_('Incorrect_Email_settings')}"
    end

    if session[:usertype] == 'admin'
      redirect_to action: 'settings'
    else
      redirect_to action: 'reseller_settings'
    end
  end

  def settings_change
    if invalid_api_params? params[:allow_api], params[:api_secret_key]
      flash[:notice] = _('invalid_api_secret_key')
      redirect_to(action: :settings) && (return false)
    end

    params[:email_from] = params[:email_from].to_s.strip

    if (params[:email_sending_enabled].to_i == 1 and params[:email_from].to_s.blank?)
      flash[:notice] = _('Invalid_email_format_in_emails_from')
      redirect_to(action: :settings) && (return false)
    end

    unless params[:asterisk_server_ip].to_s.present?
      flash[:notice] = _('asterisk_server_ip_not_valid')
      redirect_to(action: :settings) && (return false)
    end

    max_pages = Confline.get_value('Max_PDF_pages')
    max_pages = max_pages.blank? ? 100 : max_pages.to_i

    if params[:invoice_page_limit].to_i > max_pages or params[:prepaid_invoice_page_limit].to_i > max_pages
      flash[:notice] = _('invoice_page_limit_exceeded', max_pages )
      redirect_to(action: :settings) && (return false)
    end

    # ==== LOGO ====
    if params[:logo]
      @file = params[:logo]
      if @file.size > 0
        if @file.size < 102400
          @filename = sanitize_filename(@file.original_filename)
          @ext = @filename.split('.').last.downcase
          if %w[jpg jpeg png gif].include? @ext
            File.open(Actual_Dir + '/public/images/logo/' + @filename, 'wb') { |file| file.write(params[:logo].read) }
            update_confline('Logo_Picture', 'logo/' + @filename)
            user = User.find(session[:user_id])
            renew_session(user)
          else
            flash[:notice] = _('Not_a_picture')
            redirect_to(action: :settings) && (return false)
          end
        else
          flash[:notice] = _('Logo_to_big_max_size_100kb')
          redirect_to(action: :settings) && (return false)
        end
      else
        flash[:notice] = _('Zero_size_file')
        redirect_to(action: :settings) && (return false)
      end
    end

    # reset  /stats/subscriptions_stats  session
    session[:subscriptions_stats_options] = {}

    # Globals
    [:company, :company_email, :version, :copyright_title, :admin_browser_title].each do |setting|
      update_confline(setting.to_s, params[setting])
    end

    Confline.set_value2('Frontpage_Text', params[:frontpage_text].to_s, session[:user_id])
    Confline.set_value2('Login_page_Text', params[:login_page_text].to_s, session[:user_id])

    #Registration
    [:registration_enabled, :hide_registration_link, :tariff_for_registered_users, :lcr_for_registered_users,
     :default_country_id, :asterisk_server_ip, :default_cid_name, :default_cid_name, :default_cid_number,
     :send_email_to_user_after_registration, :send_email_to_admin_after_registration,
     :send_email_to_admin_after_gui_registration, :send_email_to_user_after_gui_registration].each do |setting|
      update_confline(setting.to_s, params[setting])
    end

    Confline.set_value('Default_Balance_for_new_user', params[:default_balance_for_new_user].to_d)
    if params[:enable_recaptcha].to_i == 0 or (params[:enable_recaptcha].to_i == 1 and !params[:recaptcha_public_key].to_s.blank? and !params[:recaptcha_private_key].to_s.blank?)
      Confline.set_value('reCAPTCHA_enabled', params[:enable_recaptcha].to_i)
      Confline.set_value('ReCAPTCHA_public_key', params[:recaptcha_public_key].to_s.strip)
      Confline.set_value('ReCAPTCHA_private_key', params[:recaptcha_private_key].to_s.strip)
      Recaptcha.configure do |config|
        config.public_key = Confline.get_value('reCAPTCHA_public_key')
        config.private_key = Confline.get_value('reCAPTCHA_private_key')
      end
    end
    Confline.set_value('Allow_registration_username_passwords_in_devices', params[:allow_registration_username_passwords_in_devices].to_i)
    Confline.set_value('Active_calls_show_did', params[:active_calls_show_did].to_i)
    Confline.set_value('Registration_Enable_VAT_checking', params[:enable_vat_checking].to_i)
    Confline.set_value('Registration_allow_vat_blank', params[:allow_vat_blank].to_i)
    Confline.set_value('Invoice_user_billsec_show', params[:invoice_user_billsec_show].to_i)

    # Invoices
    # postpaid
    update_confline('Invoice_Number_Start', params[:invoice_number_start])
    params[:invoice_number_length] = validate_range(params[:invoice_number_length], 1, 20, 5).to_i
    update_confline('Invoice_Number_Length', params[:invoice_number_length])
    update_confline('Invoice_Number_Type', params[:invoice_number_type])
    update_confline('Invoice_Period_Start_Day', params[:invoice_period_start_day])
    update_confline('Invoice_Show_Calls_In_Detailed', params[:invoice_show_calls_in_detailed])
    format = params[:invoice_address_format].to_i == 0 ? 1 : params[:invoice_address_format]
    update_confline('Invoice_Address_Format', format)
    update_confline('Invoice_Address1', params[:invoice_address1])
    update_confline('Invoice_Address2', params[:invoice_address2])
    update_confline('Invoice_Address3', params[:invoice_address3])
    update_confline('Invoice_Address4', params[:invoice_address4])
    update_confline('Invoice_Bank_Details_Line1', params[:invoice_bank_details_line1])
    update_confline('Invoice_Bank_Details_Line2', params[:invoice_bank_details_line2])
    update_confline('Invoice_Bank_Details_Line3', params[:invoice_bank_details_line3])
    update_confline('Invoice_Bank_Details_Line4', params[:invoice_bank_details_line4])
    update_confline('Invoice_Bank_Details_Line5', params[:invoice_bank_details_line5])
    update_confline('Invoice_Bank_Details_Line6', params[:invoice_bank_details_line6])
    update_confline('Invoice_Bank_Details_Line7', params[:invoice_bank_details_line7])
    update_confline('Invoice_Bank_Details_Line8', params[:invoice_bank_details_line8])
    update_confline('Invoice_Balance_Line', params[:invoice_balance_line], session[:user_id])
    update_confline('Invoice_To_Pay_Line', params[:invoice_to_pay_line], session[:user_id])
    update_confline('Invoice_End_Title', params[:invoice_end_title])
    update_balance_line_values = (Confline.get_value('invoice_show_balance_line').to_i == 1)
    Confline.set_value('Invoice_Show_Balance_Line', params[:invoice_show_balance_line]) if show_balance_line_setting?
    Confline.set_value('Invoice_Add_Average_rate', params[:invoice_add_average_rate].to_i)
    Confline.set_value('Invoice_Show_Time_in_Minutes', params[:invoice_show_time_in_minutes].to_i)
    @invoice = params[:i1].to_i + params[:i2].to_i + params[:i3].to_i + params[:i4].to_i + params[:i5].to_i + params[:i6].to_i
    update_confline('Invoice_default', @invoice)
    Confline.set_value('Round_finals_to_2_decimals', params[:invoice_number_digits].to_i)
    Confline.set_value('Invoice_Short_File_Name', params[:invoice_short_file_name].to_i)
    Confline.set_value('Group_Simple_Invoice_Subscriptions', params[:group_simple_invoice_subscriptions].to_i)
    Confline.set_value('Group_Invoice_Quantity_Show', params[:group_invoice_quantity_show].to_i)
    Confline.set_value('Show_DID_User_in_Last_Calls', params[:show_did_user_in_last_calls].to_i)
    Confline.set_value('NEW_Menu_Active', params[:nm_active].to_i)
    Confline.set_value('Show_Replication_Broken_warning_only_for_Admin', params[:show_replication_broken_warning_only_for_admin].to_i)
    Confline.set_value('GDPR_Activated', params[:gdpr_activated].to_i)
    Confline.set_value('Subcriptions_dropdown_list', params[:Subcriptions_dropdown_list].to_i)
    Confline.set_value('Show_localized_source_in_active_calls', params[:localized_source_in_active_calls].to_i)
    Confline.set_value('Show_Originator_Device_IP_in_Active_Calls', params[:show_originator_device_ip_in_active_calls].to_i)
    Confline.set_value('Show_ip_in_device_list', params[:show_ip_in_device_list].to_i)
    Confline.set_value('Limit_PDF_size_in_Last_Calls', params[:limit_pdf_size_in_last_calls].to_i)
    Confline.set_value('Allow_login_by_email', params[:allow_login_by_email].to_i)
    Confline.set_value('chanspy_disabled', params[:chanspy_disabled].to_i)
    Confline.set_value('admin_login_with_approved_ip_only', params[:admin_login_with_approved_ip_only].to_i)
    Confline.set_value('bad_login_ip_report_warning', params[:bad_login_ip_report_warning].to_i)
    Confline.set_value('Allow_User_to_change_FAX_email', params[:allow_user_to_change_fax_email].to_i)
    session[:nice_invoice_number_digits] = params[:invoice_number_digits].to_i
    Confline.set_value('Invoice_show_additional_details_on_separate_page', params[:show_additional_details_on_separate_page_check].to_i)
    Confline.set_value2('Invoice_show_additional_details_on_separate_page', params[:show_additional_details_on_separate_page_details].to_s)
    Confline.set_value('inv_call_rename', params[:inv_call_rename].to_s)
    Confline.set_value('inv_did_owner_cost_rename_postpaid', params[:inv_did_owner_cost_rename_postpaid].to_s)
    Confline.set_value('inv_did_owner_cost_rename_prepaid', params[:inv_did_owner_cost_rename_prepaid].to_s)
    Confline.set_value('inv_did_owner_cost_hide_postpaid', params[:inv_did_owner_cost_hide_postpaid].to_s)
    Confline.set_value('inv_did_owner_cost_hide_prepaid', params[:inv_did_owner_cost_hide_prepaid].to_s)
    Confline.set_value('Show_Destination_with_Prefix', params[:show_destination_with_prefix].to_s)
    Confline.set_value('Prepaid_Show_Destination_with_Prefix', params[:show_destination_with_prefix_prepaid].to_s)
    Confline.set_value('Show_detailed_quick_stats', params[:detailed_quick_stats_active].to_s)
    set_valid_page_limit('Invoice_page_limit', params[:invoice_page_limit].to_i, 0) #'magic number' 0 means administrator id
    update_confline('group_regular_calls_by_destination', params[:group_regular_calls_by_destination].to_i, session[:user_id])
    update_confline('convert_xlsx_to_pdf', params[:convert_xlsx_to_pdf].to_i, session[:user_id])
    notice = update_invoice_xlsx_conflines(update_balance_line_values)
    error = notice.present? ? 1 : 0

    create_invoice_templates_folder
    copy_file('public/invoice_templates', 'default.xlsx')

    if params[:new_xlsx_template_apply_for_old_invoices].to_i == 1
      delete_generated_invoice_xlsx_files(correct_owner_id)
    end

    # Prepaid **************************************
    params[:prepaid_invoice_number_length] = validate_range(params[:prepaid_invoice_number_length], 1, 20, 5).to_i

    [:Prepaid_Invoice_Number_Start, :Prepaid_Invoice_Number_Length, :Prepaid_Invoice_Number_Type,
     :Prepaid_Invoice_Period_Start_Day, :Prepaid_Invoice_Show_Calls_In_Detailed, :Prepaid_Invoice_Address_Format,
     :Prepaid_Invoice_Address_Format, :Prepaid_Invoice_Address1, :Prepaid_Invoice_Address2, :Prepaid_Invoice_Address3,
     :Prepaid_Invoice_Address4, :Prepaid_Invoice_Bank_Details_Line1, :Prepaid_Invoice_Bank_Details_Line2,
     :Prepaid_Invoice_Bank_Details_Line3, :Prepaid_Invoice_Bank_Details_Line4, :Prepaid_Invoice_Bank_Details_Line5,
     :Prepaid_Invoice_Bank_Details_Line6, :Prepaid_Invoice_Bank_Details_Line7, :Prepaid_Invoice_Bank_Details_line8,
     :Prepaid_Invoice_end_Title].each do |setting|
      setting = setting.to_s
      update_confline(setting, params[setting.downcase.to_sym])
    end

    Confline.set_value('Prepaid_Invoice_Balance_Line', params[:prepaid_invoice_balance_line], session[:user_id])
    Confline.set_value('Prepaid_Invoice_To_Pay_Line', params[:prepaid_invoice_to_pay_line], session[:user_id])
    Confline.set_value('Prepaid_Invoice_Add_Average_rate', params[:prepaid_invoice_add_average_rate].to_i)
    Confline.set_value('Prepaid_Invoice_Show_Time_in_Minutes', params[:prepaid_invoice_show_time_in_minutes].to_i)
    @invoice_prepaid = params[:i1_prepaid].to_i + params[:i2_prepaid].to_i + params[:i3_prepaid].to_i +
      params[:i4_prepaid].to_i + params[:i5_prepaid].to_i + params[:i6_prepaid].to_i
    Confline.set_value('Prepaid_Invoice_default', @invoice_prepaid)
    Confline.set_value('Prepaid_Round_finals_to_2_decimals', params[:prepaid_invoice_number_digits].to_i)
    Confline.set_value('Prepaid_Invoice_Short_File_Name', params[:prepaid_invoice_short_file_name].to_i)
    Confline.set_value('Prepaid_Group_Simple_Invoice_Subscriptions', params[:prepaid_group_simple_invoice_subscriptions].to_i)
    Confline.set_value('Prepaid_Group_Invoice_Quantity_Show', params[:prepaid_group_invoice_quantity_show].to_i)
    session[:nice_prepaid_invoice_number_digits] = params[:prepaid_invoice_number_digits].to_i
    Confline.set_value('Prepaid_Invoice_show_additional_details_on_separate_page', params[:prepaid_show_additional_details_on_separate_page_check].to_i)
    Confline.set_value2('Prepaid_Invoice_show_additional_details_on_separate_page', params[:prepaid_show_additional_details_on_separate_page_details].to_s)
    set_valid_page_limit('Prepaid_Invoice_page_limit', params[:prepaid_invoice_page_limit].to_i, 0) #'magic number' 0 means administrator id

    Confline.set_value('Invoice_allow_recalculate_after_send', params[:invoice_allow_recalculate_after_send].to_i, 0)
    Confline.set_value('Do_not_generate_Invoices_for_blocked_Users', params[:do_not_generate_invoices_for_blocked_users].to_i, 0)
    Confline.set_value('Duration_Format', params[:duration_format].to_s, 0)
    Confline.set_value('Duration_Format_Minute_Precision', params[:duration_format_minute_precision].to_s, 0)

    error = save_invoice_number(params[:start_value_for_invoice_numbers].to_i)

    # Emails **************************************
    [:email_sending_enabled, :add_recipient_info, :email_smtp_server, :email_batch_size, :email_from, :email_port].each do |setting|
      update_confline(setting.to_s, params[setting])
    end

    if callback_active?
      if Confline.get_value('Email_Callback_Login', 0).to_s != params[:email_login] or Confline.get_value('Email_Callback_Pop3_Server', 0).to_s != params[:email_pop3_server]
        update_confline('Email_Pop3_Server', params[:email_pop3_server])
        update_confline('Email_Login', params[:email_login])
        update_confline('Email_Password', params[:email_password])
      else
        error = 1
        flash[:notice] = _('Cannot_duplicate_email_callback_server')
      end
    else
      update_confline('Email_Login', params[:email_login])
      update_confline('Email_Password', params[:email_password])
    end

    # Realtime
    param_time = (params[:time].to_i < 15) ? '15' : params[:time]
    update_confline('Realtime_reload_time', param_time)

    @usual_text_font_style = params[:style_one].to_i + params[:style_two].to_i + params[:style_three].to_i
    @usual_text_highlighted_text_style = params[:style_four].to_i + params[:style_five].to_i + params[:style_six].to_i
    @h_f_font_style = params[:style_seven].to_i + params[:style_eight].to_i + params[:style_nine].to_i

    update_confline('Usual_text_font_color', params[:colorfield1])
    update_confline('Usual_text_highlighted_text_color', params[:colorfield2])
    update_confline('Usual_text_font_size', params[:usual_text_font_size])
    update_confline('Usual_text_font_style', @usual_text_font_style.to_s)
    update_confline('Usual_text_highlighted_text_style', @usual_text_highlighted_text_style.to_s)
    update_confline('Usual_text_highlighted_text_size', params[:usual_text_highlighted_text_size])
    update_confline('Header_footer_font_color', params[:colorfield3])
    update_confline('Header_footer_font_size', params[:h_f_font_size])
    update_confline('Header_footer_font_style', @h_f_font_style.to_s)
    update_confline('Background_color', params[:colorfield4])
    update_confline('Row1_color', params[:colorfield5])
    update_confline('Row2_color', params[:colorfield6])
    update_confline('3_first_rows_color', params[:colorfield7])

    # Various
    if params[:device_range_min].to_s.size != params[:device_range_max].to_s.size
      flash[:notice] = _('device_range_numbers_not_same')
      redirect_to(action: :settings) && (return false)
    end
    update_confline('do_not_block_users_when_balance_below_zero_on_subscription',
                   params[:do_not_block_users_when_balance_below_zero_on_subscription])
    if Confline.get_value('Show_forgot_password', 0).to_i == 0 && params[:Show_forgot_password].to_i != 1
      update_confline('allow_identical_email_addresses_to_different_users',
                      params[:allow_identical_email_addresses_to_different_users])

    end
    Confline.set_value('Allow_duplicate_IP_and_port', params[:Allow_duplicate_IP_and_port])

    server_free_space_limit = params[:server_free_space_limit]
    if is_number?(server_free_space_limit) && (0..100).include?(server_free_space_limit.to_i)
      update_confline('server_free_space_limit', server_free_space_limit)
    else
      update_confline('server_free_space_limit', 20)
    end
    Confline.set_value('use_extension_in_callerid', params[:use_extension_in_callerid], 0)
    Confline.set_value('send_manual_payment_email', params[:send_manual_payment_email], 0)
    Confline.set_value('send_balance_update_email', params[:send_balance_update_email], 0)
    Confline.set_value('send_manual_payment_email_to_user', params[:send_manual_payment_email_to_user], 0)
    Confline.set_value('send_recordings_space_warnings', params[:send_recordings_space_warnings], 0)
    # /Various

    # Tax
    params[:total_tax] = 'TAX' if params[:total_tax].blank?
    params[:tax1name] = params[:total_tax].to_s if params[:tax1name].blank?

    Confline.set_value('Tax_1', params[:tax1name])
    Confline.set_value('Tax_2', params[:tax2name])
    Confline.set_value('Tax_3', params[:tax3name])
    Confline.set_value('Tax_4', params[:tax4name])
    Confline.set_value('Tax_1_Value', params[:tax1value].to_d)
    Confline.set_value('Tax_2_Value', params[:tax2value].to_d)
    Confline.set_value('Tax_3_Value', params[:tax3value].to_d)
    Confline.set_value('Tax_4_Value', params[:tax4value].to_d)
    Confline.set_value('Total_tax_name', params[:total_tax])
    Confline.set_value('Tax_compound', params[:compound_tax].to_i, session[:user_id])

    Confline.set_value2('Tax_1', '1') # for consistency.
    Confline.set_value2('Tax_2', params[:tax2active].to_i)
    Confline.set_value2('Tax_3', params[:tax3active].to_i)
    Confline.set_value2('Tax_4', params[:tax4active].to_i)
    # /Tax
    if params[:days_for_did_close].to_i > 1000
      Confline.set_value('Days_for_did_close', 1000)
    else
      if params[:days_for_did_close].to_i < 0
        Confline.set_value('Days_for_did_close', 0)
      else
        Confline.set_value('Days_for_did_close', params[:days_for_did_close])
      end
    end
    Confline.set_value('Agreement_Number_Length', params[:agreement_number_length])
    Confline.set_value('Nice_Number_Digits', params[:nice_number_digits])
    if params[:items_per_page].to_i < 1
      flash[:notice] = _('Items_Per_Page_mus_be_greater_than_0')
      error = 1
    else
      Confline.set_value('Items_Per_Page', params[:items_per_page].to_i)
    end

    Confline.set_value('Date_format', params[:date_format])
    Confline.set_value('time_format', params[:time_format])
    Confline.set_value('Device_PIN_Length', params[:device_pin_length])

    Confline.set_value('Fax_Device_Enabled', params[:fax_device_enabled], current_user.id)
    Confline.set_value('Allow_User_to_change_FAX_email', params[:allow_user_to_change_fax_email], current_user.id)
    Confline.set_value('Email_Fax_From_Sender', params[:email_fax_from_sender], current_user.id)
    Confline.set_value('Fax2Email_Folder', params[:fax2email_folder], current_user.id) if params[:fax2email_folder].to_s.length > 0

    Confline.set_value('Change_dahdi', params[:change_dahdi])
    Confline.set_value('Change_dahdi_to', params[:change_dahdi_to])
    new_range_min = params[:device_range_min].to_i
    new_range_max = params[:device_range_max].to_i
    if new_range_min < new_range_max
      old_range_min, old_range_max = Confline.get_device_range_values
      # If the range has been changed
      if old_range_min.to_i != new_range_min || old_range_max.to_i != new_range_max
        Confline.set_value('Device_Range_MIN', new_range_min)
        Confline.set_value('Device_Range_MAX', new_range_max)
        # Update the free extensions
        DeviceFreeExtension.insert_free_extensions
      end
    else
      flash[:notice] = _('Device_Range_interval_is_not_valid')
      error = 1
    end
    Confline.set_value('Disalow_Duplicate_Device_Usernames', params[:disalow_duplicate_device_usernames])
    Confline.set_value('Use_strong_passwords_for_users', params[:use_strong_passwords_for_users].to_i)
    Confline.set_value('Archive_only_answered_calls', params[:archive_only_answered_calls])
    archive_calls_to_csv = params[:delete_calls_instead_of_archiving].to_i == 1 ? 0 : params[:archive_calls_to_csv]
    Confline.set_value('Archive_Calls_to_CSV', archive_calls_to_csv)
    Confline.set_value('Delete_Calls_instead_of_Archiving', params[:delete_calls_instead_of_archiving])
    update_confline('Disallow_prepaid_user_balance_drop_below_zero', params[:disallow_prepaid_user_balance_drop_below_zero].to_i)
    Confline.set_value('Hide_non_completed_payments_for_user', params[:hide_non_completed_payments_for_user].to_i)
    Confline.set_value('Disallow_Email_Editing', params[:disallow_email_editing], current_user.id)
    Confline.set_value('Disallow_Details_Editing', params[:disallow_details_editing], current_user.id)
    Confline.set_value('System_time_zone_daylight_savings', params[:system_time_zone_daylight_savings].to_i)
    Confline.set_value('Show_Usernames_On_Pdf_Csv_Export_Files_In_Last_Calls', params[:show_usernames_on_pdf_csv_export_files_in_last_calls].to_i)
    Confline.set_value('Google_Key', params[:gm_key].to_s.strip)
    Confline.set_value('AD_Sounds_Folder', params[:ad_sound_folder])
    Confline.set_value('Logout_link', params[:logout_link])

    archive_at = if [params[:archive_at_hour],params[:archive_at_minute]].member?('-1')
      '-1'
    else
      Time.zone.now.change(hour: params[:archive_at_hour], min: params[:archive_at_minute]).localtime.strftime('%H:%M')
    end

    archive_till = if [params[:archive_till_hour], params[:archive_till_minute]].member?('-1')
      '-1'
    else
      Time.zone.now.change(hour: params[:archive_till_hour], min: params[:archive_till_minute]).localtime.strftime('%H:%M')
    end

    Confline.set_value('Archive_at', archive_at)
    Confline.set_value('Archive_till', archive_till)

    if ('0'..'3650').member? params[:archive_when]
      Confline.set_value('Move_to_old_calls_older_than', params[:archive_when].to_i)
    else
      flash[:notice] = _('Archive_when_invalid')
      error = 1
    end

    if ('0'..'3650').member? params[:delete_archived_calls_older_than]
      Confline.set_value('Delete_Archived_Calls_older_than', params[:delete_archived_calls_older_than].to_i)
    else
      flash[:notice] = _('Archive_when_invalid')
      error = 1
    end

    if ('0'..'3650').member? params[:delete_not_archived_not_answered_calls_older_than]
      Confline.set_value('Delete_not_Archived_not_Answered_Calls_older_than', params[:delete_not_archived_not_answered_calls_older_than].to_i)
    else
      flash[:notice] = _('Archive_when_invalid')
      error = 1
    end
    # FUNCTIONALITY
    Confline.set_value('Allow_short_passwords_in_devices', params[:allow_short_passwords_in_devices].to_i)
    Confline.set_value('Show_zero_rates_in_LCR_tariff_export', params[:show_zero_rates_in_LCR_tariff_export].to_i)
    Confline.set_value('Random_device_extension', params[:random_device_extension].to_i)
    if params[:delete_not_actual_rates_after].to_d < 0
      flash[:notice] = _('delete_not_actual_rates_after_greater')
      error = 1
    elsif not is_number?(params[:delete_not_actual_rates_after].to_s)
      flash[:notice] = _('delete_not_actual_rates_after_integer')
      error = 1
    else
      Confline.set_value('delete_not_actual_rates_after', params[:delete_not_actual_rates_after].to_i)
    end

    Confline.set_value('SOA_Address1', params[:soa_address1].to_s.strip)
    Confline.set_value('SOA_Address2', params[:soa_address2].to_s.strip)
    Confline.set_value('SOA_Address3', params[:soa_address3].to_s.strip)
    Confline.set_value('SOA_Address4', params[:soa_address4].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_1', params[:soa_bank_details_line_1].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_2', params[:soa_bank_details_line_2].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_3', params[:soa_bank_details_line_3].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_4', params[:soa_bank_details_line_4].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_5', params[:soa_bank_details_line_5].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_6', params[:soa_bank_details_line_6].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_7', params[:soa_bank_details_line_7].to_s.strip)
    Confline.set_value('SOA_Bank_Details_line_8', params[:soa_bank_details_line_8].to_s.strip)

    # With this setting users are logged out when their passwords change
    pswd_change_old = Confline.get_value('logout_on_password_change').to_i
    pswd_change_new = params[:logout_on_password_change] || 0
    if pswd_change_new != pswd_change_old
      Confline.set_value('logout_on_password_change', pswd_change_new)
      ActiveRecord::Base.connection.execute('UPDATE users SET password_changed_at = NULL')
    end

    Confline.set_value(
      'logout_after_closing_browser',
      params[:logout_after_closing_browser].to_i.zero? ? '0' : '1'
    )
    Confline.set_value('do_not_logout_on_session_ip_change', params[:do_not_logout_on_session_ip_change].to_i)

    # FUNCTIONALITY
    Confline.set_value('Show_Rates_Without_Tax', params[:show_rates_without_tax], session[:user_id])
    ## Check if decimal separator and CSV separator are not equal.
    if params[:csv_separator] != params[:csv_decimal]
      Confline.set_value('CSV_Separator', params[:csv_separator])
      Confline.set_value('CSV_Decimal', params[:csv_decimal])
    end
    Confline.set_value('Show_Full_Src', params[:show_full_src]) unless params[:XML_API_Extension] == 1
    Confline.set_value('Use_Brackets_Cdr_Export', params[:use_brackets_cdr_export])

    Confline.set_value('Active_Calls_Maximum_Calls', params[:active_calls_max])
    Confline.set_value('Active_Calls_Refresh_Interval', (params[:active_calls_interval].to_i < 3 ? 3 : params[:active_calls_interval].to_i))
    Confline.set_value('Show_Active_Calls_for_Users', params[:show_active_calls_for_users])
    Confline.set_value('Active_Calls_Show_Server', params[:active_calls_show_server])

    Confline.set_value('Banned_CLIs_default_IVR_id', params[:banned_clis_default_ivr_id])
    Confline.set_value('call_forwarding_callerid', params[:call_forwarding_callerid])
    Confline.set_value('Default_Music_On_Hold', params[:default_music_on_hold].to_i)
    Moh.new.asterisk_moh_reload
    Confline.set_value('incoming_call_failover_did', params[:incoming_call_failover_did])
    Confline.set_value('Show_logo_on_register_page', (params[:show_logo_on_register_page] ? params[:show_logo_on_register_page] : 0))
    Confline.set_value('Show_rates_for_users', params[:show_rates_for_users].to_i, session[:user_id])
    Confline.set_value('Show_Advanced_Rates_For_Users', params[:show_advanced_rates_for_users].to_i, session[:user_id])

    Confline.set_value('Show_advanced_Provider_settings', params[:provider_settings].to_i, session[:user_id])
    if params[:provider_settings].to_i == 0
      Device.where(user_id: -1).update_all(permit: '0.0.0.0/0.0.0.0')
    end
    Confline.set_value('Show_advanced_Device_settings', params[:device_settings].to_i, session[:user_id])

    if params[:device_settings].to_i == 0
      Device.clear_permits(session[:user_id])
      Confline.set_value('Default_device_permits', '0.0.0.0/0.0.0.0', session[:user_id])
    end

    Confline.set_value('Hide_payment_options_for_postpaid_users', params[:hide_payment_options_for_postpaid_users].to_i, session[:user_id])
    Confline.set_value('Hide_quick_stats', params[:hide_quick_stats].to_i, session[:user_id])
    Confline.set_value('Hide_HELP_banner', params[:hide_help_banner].to_i, session[:user_id])
    Confline.set_value('Hide_Iwantto', params[:hide_iwantto].to_i)
    Confline.set_value('Hide_Manual_Link', params[:hide_manual_link].to_i)
    Confline.set_value('Hide_Device_Passwords_For_Users', params[:hide_device_passwords_for_users].to_i, 0)
    Confline.set_value('Hide_Device_Username_For_Users', params[:hide_device_username_for_users].to_i, 0)
    Confline.set_value('Show_only_main_page', params[:show_only_main_page].to_i, 0)
    if Confline.get_value('allow_identical_email_addresses_to_different_users', 0).to_i == 0 && params[:allow_identical_email_addresses_to_different_users].to_i != 1
      Confline.set_value('Show_forgot_password', params[:show_forgot_password].to_i, 0)
    end
    Confline.set_value('Hide_recordings_for_all_users', params[:hide_recordings_for_all_users].to_i, 0)
    Confline.set_value('Show_Calls_statistics_to_User_for_last', Application.nice_unsigned_integer(params[:show_calls_stats_to_user_for_last]), current_user.id)
    Confline.set_value('Show_device_and_cid_in_last_calls', params[:show_device_and_cid_in_last_calls], 0)
    CdrExportTemplate.update_setting_changes if params[:show_device_and_cid_in_last_calls].to_i == 0
    Confline.set_value('Allow_User_assign_DID_to_Device', params[:allow_user_assign_did_to_device], 0)
    Confline.set_value('Allow_User_assign_DID_to_Trunk', params[:allow_user_assign_did_to_trunk], 0)
    # GoogleMaps
    Confline.set_value('Google_Fullscreen', params[:gm_fullscreen])
    Confline.set_value('Google_ReloadTime', params[:gm_reload_time])
    Confline.set_value('Google_Width', params[:gm_width])
    Confline.set_value('Google_Height', params[:gm_height])

    # Backups Confline.set_value
    # Confline.set_value('Backup_Folder', params[:backup_storage_directory])
    if (params[:backup_number].to_i >= 3) && (params[:backup_number].to_i <= 50)
      Confline.set_value('Backup_number', params[:backup_number].to_i)
    else
      Confline.set_value('Backup_number', 3)
    end

    if (params[:backup_disk_space].to_i >= 10) && (params[:backup_disk_space].to_i <= 100)
      Confline.set_value('Backup_disk_space', params[:backup_disk_space].to_i)
    else
      Confline.set_value('Backup_disk_space', 10)
    end

    Confline.set_value('store_backups_on_ftp', params[:store_backups_on_ftp])
    if params[:archive_calls_to_csv] == '2'
      Confline.set_value('save_archived_calls_on_ftp', 1)
    else
      Confline.set_value('save_archived_calls_on_ftp', 0)
    end
    Confline.set_value('ftp_host', params[:ftp_host])
    Confline.set_value('ftp_port', params[:ftp_port])
    Confline.set_value('ftp_user', params[:ftp_user])
    Confline.set_value('ftp_pass', params[:ftp_pass])
    Confline.set_value('ftp_archived_calls_path', params[:ftp_archived_calls_path])
    Confline.set_value('ftp_backups_path', params[:ftp_backups_path])

    if params[:store_backups_on_ftp].to_i == 1
      unless Backup.ftp_test_connection(params[:ftp_backups_path])
        Confline.set_value('store_backups_on_ftp', 0)
        flash[:notice] = _('Wrong_FTP_Credentials')
      end
    end

    if Confline.get_value('save_archived_calls_on_ftp').to_i == 1
      unless Backup.ftp_test_connection(params[:ftp_backups_path])
        Confline.set_value('save_archived_calls_on_ftp', 0)
        Confline.set_value('archive_calls_to_csv', 0)
        flash[:notice] = _('Wrong_FTP_Credentials')
      end
    end

    Confline.set_value('Backup_Exclude_Calls_Old', params[:exclude_archived_calls_table])
    Confline.set_value('Backup_shedule', params[:shedule])
    Confline.set_value('Backup_month', params[:backup_month])
    if (((params[:backup_month].to_i % 2 == 1) and (params[:backup_month].to_i > 8)) or ((params[:backup_month].to_i % 2 == 0) and (params[:backup_month].to_i < 7))) and params[:backup_month_day].to_i >= 29
      params[:backup_month_day] = 30 if params[:backup_month_day].to_i >= 30
      if params[:backup_month].to_i == 2
        params[:backup_month_day] = 28
      end
    end
    Confline.set_value('Backup_month_day', params[:backup_month_day])
    Confline.set_value('Backup_week_day', params[:backup_week_day])
    Confline.set_value('Backup_hour', params[:hour])

    # API settings
    Confline.set_value('Allow_API', params[:allow_api].to_i)
    if !params[:allow_api].to_i.zero?
      Confline.set_value('Allow_GET_API', params[:allow_get_api].to_i)
      Confline.set_value('Allow_Resellers_to_use_Admin_Tariffs', params[:allow_resellers_to_use_admin_tariffs].to_i)
      Confline.set_value('API_Secret_Key', params[:api_secret_key].to_s.strip)
      Confline.set_value('XML_API_Extension', params[:xml_api_extension].to_i)
      Confline.set_value('API_Login_Redirect_to_Main', params[:api_login_redirect_to_main].to_i)
      Confline.set_value('API_Allow_registration_ower_API', params[:api_allow_registration].to_i)
      Confline.set_value('API_Allow_payments_ower_API', params[:api_allow_payments].to_i)
      Confline.set_value('API_payment_confirmation', params[:api_payment_confirmation].to_i)
      Confline.set_value('Devices_Check_Ballance', params[:devices_check_ballance])
      Confline.set_value('Devices_Check_Rate', params[:devices_check_rate])
      Confline.set_value('Allow_Resellers_to_use_Admin_Localization_Rules', params[:admin_location_rules_for_reseller].to_i)
      Confline.set_value('Allow_Resellers_to_use_Admin_Quick_Forward_Rules', params[:admin_quick_forward_rules_for_reseller].to_i)
      Confline.set_value('API_Disable_hash_checking', params[:api_disable_hash_checking].to_i)
      Confline.set_value('API_calls_group', params[:group_regular_calls_by_destination_in_invoices].to_i)
    end
    # /API settings

    Confline.set_value('CSV_File_size', params[:csv_file_size].to_i)
    Confline.set_value('Play_IVR_for_200_HGC', params[:play_ivr_for_200_hgc].to_i)
    Confline.set_value('IVR_for_200_HGC', params[:ivr_for_200_hgc].to_i)

    # terms and conditions
    cl = Confline.find_or_create_by(name: 'Registration_Agreement', owner_id: session[:user_id])
    if params[:use_terms_and_conditions]
      cl.update(value2: params[:terms_and_conditions], value: '1')
    else
      cl.update(value2: '', value: '0')
    end

    Confline.set_value('Change_ANSWER_to_FAILED_if_HGC_not_equal_to_16_for_Users', params[:change_if_hgc_not_equal_to_16_for_users].to_i)
    Confline.set_value('Inform_when_Devices_are_created_or_updated', params[:inform_when_devices_are_created_or_updated].to_i)
    Confline.set_value('Global_Number_Decimal', params[:global_number_decimal].to_s)

    tb = Confline.get_value('Tell_Balance').to_i
    tt = Confline.get_value('Tell_Time').to_i
    Confline.set_value('Tell_Balance', params[:tell_balance].to_i)
    Confline.set_value('Tell_Time', params[:tell_time].to_i)
    Dialplan.change_tell_balance_value(params[:tell_balance].to_i) if tb != params[:tell_balance].to_i
    Dialplan.change_tell_time_value(params[:tell_time].to_i) if tt != params[:tell_time].to_i

    sip_port = (params[:default_sip_device_port].to_i == 0) ? 5060 : params[:default_sip_device_port].to_i
    iax2_port = (params[:default_iax2_device_port].to_i == 0) ? 4569 : params[:default_iax2_device_port].to_i
    h323_port = (params[:default_h323_device_port].to_i == 0) ? 1720 : params[:default_h323_device_port].to_i
    Confline.set_value('Default_SIP_device_port', sip_port, current_user.get_corrected_owner_id)
    Confline.set_value('Default_IAX2_device_port', iax2_port, current_user.get_corrected_owner_id)
    Confline.set_value('Default_H323_device_port', h323_port, current_user.get_corrected_owner_id)
    Confline.set_value('LCR_priority_using_drag_and_drop', params[:lcr_priority_using_drag_and_drop])

    # Server Load

    params[:gui_hdd_utilisation] = 100 if params[:gui_hdd_utilisation].to_i > 100
    params[:gui_hdd_utilisation] = 0 if params[:gui_hdd_utilisation].to_i < 0
    Confline.set_value('GUI_HDD_utilisation', params[:gui_hdd_utilisation].to_i)

    params[:gui_hdd_general_load] = 1000 if params[:gui_hdd_general_load].to_i > 1000
    params[:gui_hdd_general_load] = 0 if params[:gui_hdd_general_load].to_i < 0
    Confline.set_value('GUI_CPU_General_load', params[:gui_hdd_general_load].to_i)

    params[:gui_hdd_loadstats] = 50.0 if params[:gui_hdd_loadstats].to_d > 50.0
    params[:gui_hdd_loadstats] = 0.0 if params[:gui_hdd_loadstats].to_d < 0.0
    Confline.set_value('GUI_CPU_Loadstats', params[:gui_hdd_loadstats].to_d.round(1))

    params[:gui_hdd_ruby_process] = 1000 if params[:gui_hdd_ruby_process].to_i > 1000
    params[:gui_hdd_ruby_process] = 0 if params[:gui_hdd_ruby_process].to_i < 0
    Confline.set_value('GUI_CPU_Ruby_process', params[:gui_hdd_ruby_process].to_i)

    params[:gui_hdd_asterisk_process] = 1000 if params[:gui_hdd_asterisk_process].to_i > 1000
    params[:gui_hdd_asterisk_process] = 0 if params[:gui_hdd_asterisk_process].to_i < 0
    Confline.set_value('GUI_CPU_asterisk_process', params[:gui_hdd_asterisk_process].to_i)

    params[:db_hdd_utilisation] = 100 if params[:db_hdd_utilisation].to_i > 100
    params[:db_hdd_utilisation] = 0 if params[:db_hdd_utilisation].to_i < 0
    Confline.set_value('DB_HDD_utilisation', params[:db_hdd_utilisation].to_i)

    params[:db_hdd_general_load] = 1000 if params[:db_hdd_general_load].to_i > 1000
    params[:db_hdd_general_load] = 0 if params[:db_hdd_general_load].to_i < 0
    Confline.set_value('DB_CPU_General_load', params[:db_hdd_general_load].to_i)

    params[:db_hdd_loadstats] = 50.0 if params[:db_hdd_loadstats].to_d > 50.0
    params[:db_hdd_loadstats] = 0.0 if params[:db_hdd_loadstats].to_d < 0.0
    Confline.set_value('DB_CPU_Loadstats', params[:db_hdd_loadstats].to_d.round(1))

    params[:db_hdd_mysql_process] = 1000 if params[:db_hdd_mysql_process].to_i > 1000
    params[:db_hdd_mysql_process] = 0 if params[:db_hdd_mysql_process].to_i < 0
    Confline.set_value('DB_CPU_MySQL_process', params[:db_hdd_mysql_process].to_i)

    params[:db_hdd_asterisk_process] = 1000 if params[:db_hdd_asterisk_process].to_i > 1000
    params[:db_hdd_asterisk_process] = 0 if params[:db_hdd_asterisk_process].to_i < 0
    Confline.set_value('DB_CPU_asterisk_process', params[:db_hdd_asterisk_process].to_i)

    params[:delete_server_load_stats] = 0 if params[:delete_server_load_stats].to_i < 0
    Confline.set_value('Delete_Server_Load_stats_older_than', params[:delete_server_load_stats].to_i)
    # /Server Load

    @servers = Server.where(server_type: 'asterisk').all
    @servers.each { |serv| serv.ami_cmd('mor reload') }

    # PRIVACY settings
    Confline.set_value('Hide_Destination_End', params[:hide_destination_ends_gui].to_i + params[:hide_destination_ends_csv].to_i + params[:hide_destination_ends_pdf].to_i)
    # /PRIVACY settings
    user = User.where(id: session[:user_id]).first
    unless user
      flash[:notice] = _('User_not_found')
      (redirect_to :root) && (return false)
    end
    renew_session(user)
    if params[:enable_recaptcha].to_i == 1 and (params[:recaptcha_public_key].to_s.blank? or params[:recaptcha_private_key].to_s.blank?)
      flash[:notice] = _('reCAPTCHA_keys_cannot_be_empty')
      redirect_to(action: :settings) && (return false)
    end
    if error.to_i == 0
      flash[:status] = _('Settings_saved')
    end
    redirect_to(action: :settings) && (return false)

  end

  # Sets default tax values for users or cardgroups
  #
  # *Params*
  #
  # <tt>u</tt> - 1 : set default taxes for users, 2 : set default taxes for cardgroups
  #
  # *Flash*
  #
  # <tt>notice</tt> - _('User_taxes_set_successfully') for users or _('Cardgroup_taxes_set_successfully') for cardgroups
  #
  # *Redirects*
  #
  # <tt>settings</tt> - after this action settings form is reopened.

  def tax_change
    owner = correct_owner_id
    tax = Confline.get_tax_values(owner)

    tax[:total_tax_name] = 'TAX' if tax[:total_tax_name].blank?
    tax[:tax1_name] = tax[:total_tax_name].to_s if tax[:tax1_name].blank?

    case params[:u].to_i
      when 1
        users = User.includes(:tax).where(['owner_id = ?', owner]).all
        users.each do |user|
          user.assign_default_tax(tax, {save: true})
        end
        Confline.set_default_object(Tax, owner, tax)
        flash[:status] = _('User_taxes_set_successfully')
      when 2
        Cardgroup.set_tax(tax, session[:user_id])
        flash[:status] = _('Cardgroup_taxes_set_successfully')
      when 3
        Voucher.set_tax(tax)
        flash[:status] = _('voucher_taxes_set_successfully')
      else
        dont_be_so_smart
    end

    if admin?
      redirect_to(action: :settings) && (return false)
    elsif reseller?
      redirect_to(action: :reseller_settings) && (return false)
    elsif partner?
      redirect_to(action: :partner_settings) && (return false)
    end
  end

  def settings_vm
    @page_title = _('VoiceMail_Settings')
    @page_icon = 'voicemail.png'

    @help_link = 'http://wiki.kolmisoft.com/index.php/Voicemail'

    selected_device = Confline.get_value('VM_Server_Device_ID').to_i
    @devices = Device.where("user_id >= 0 AND (hide_from_user = 0 OR id = ?) AND name not like 'mor_server_%'", selected_device).order('username ASC')
  end

  def style(stile)
    @ar = []
    @ar[0] = (stile >= 8) ? 8 : 0
    stile = stile - @ar[0]

    @ar[1] = (stile >= 6) ? 4 : 0
    stile = stile - @ar[1]

    @ar[2] = (stile >= 2) ? 2 : 0

    @ar
  end

  def settings_vm_change
    vm_server_ac = params[:vm_server_active]
    vm_server_retrieve_extension = params[:vm_server_retrieve_extension]
    vm_retrieve_extension = params[:vm_retrieve_extension]
    vm_extension = vm_server_ac ? vm_server_retrieve_extension : vm_retrieve_extension

    if vm_extension.length == 0
      flash[:notice] = _('Please_enter_extension')
      redirect_to(action: 'settings_vm') && (return false)
    end

    if vm_server_ac.to_i == 1 and params[:vm_server_device_id].length == 0
      flash[:notice] = _('Please_select_device')
      redirect_to(action: 'settings_vm') && (return false)
    end

    old_local_ext = Confline.get_value('VM_Retrieve_Extension', 0)
    new_local_ext = vm_retrieve_extension

    old_server_ext = Confline.get_value('VM_Server_Retrieve_Extension', 0)
    new_server_ext = vm_server_retrieve_extension

    if vm_server_ac
      ar = old_server_ext == new_server_ext ? false : true
    else
      ar = old_local_ext == new_local_ext ? false : true
    end

    if Extline.where(exten: vm_extension).first && ar
      flash[:notice] = _('Such_extension_is_already_taken')
      redirect_to(action: :settings_vm) && (return false)
    end

    device_id = params[:vm_server_device_id]

    vm_server_ac ? update_confline('VM_Server_Retrieve_Extension', new_server_ext) : update_confline('VM_Retrieve_Extension', new_local_ext)

    old_action = Confline.get_value('VM_Server_Active').to_i
    update_confline('VM_Server_Active', vm_server_ac)
    update_confline('VM_Server_Device_ID', device_id)

    reconfigure_voicemail(vm_server_ac.to_i, old_action, old_server_ext, new_server_ext, old_local_ext, new_local_ext, device_id)

    reload_dialplan_in_asterisk

    flash[:status] = _('Settings_saved')

    redirect_to(action: 'settings_vm') && (return false)
  end

  def reload_dialplan_in_asterisk
    servers_for_reload = Server.where(active: 1, server_type: 'asterisk').all.to_a
    servers_for_reload.each { |server| server.ami_cmd('dialplan reload') }
  end

  def settings_payments
    @page_title = _('Payment_Settings')
    @page_icon = 'cog.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Payments_configuration'

    @countries = Direction.order(:name)

    @tariffs = Tariff.where(owner_id: accountant? ? 0 : session[:user_id]).order(:purpose, :name)

    @lcrs = current_user.lcrs.order('name ASC')
    @currencies = Currency.get_active
    @ppcurr = Confline.get_value('Paypal_Default_Currency')
    @wppcurr = Confline.get_value('WebMoney_Default_Currency')
    @lppcurr = Confline.get_value('Linkpoint_Default_Currency')
    @cpcurr = Confline.get_value('Cyberplat_Default_Currency')
    @selected_mode = Confline.get_value('WebMoney_SIM_MODE').to_i
    @paysera_currency = Confline.get_value('Paysera_Default_Currency', accountant? ? 0 : session[:user_id])
  end

  def settings_payments_change
    @page_title = _('Payment_Settings')
    @page_icon = 'cog.png'

    pp_min = params[:paypal_min_amount].to_d
    pp_max = params[:paypal_max_amount].to_d
    pp_default = params[:paypal_default_amount].to_d
    if pp_default >= pp_min and pp_default <= pp_max and pp_max != 0
      default_amount = params[:paypal_default_amount]
    elsif pp_default > pp_max and pp_max != 0
      default_amount = params[:paypal_max_amount]
    elsif pp_default < pp_min
      default_amount = params[:paypal_min_amount]
    elsif pp_max == 0
      default_amount = params[:paypal_default_amount]
    else
      flash[:notice] = _('Paypal_default_amount_not_correct')
      redirect_to(action: :settings_payments) && (return false)
    end

    # Vouchers
    Confline.set_value('Vouchers_Enabled', params[:vouchers_enabled].to_i, accountant? ? 0 : session[:user_id])
    if params[:vouchers_enabled].to_i == 0
      ActiveRecord::Base.connection.update("UPDATE conflines SET value = 0 WHERE name = 'Vouchers_Enabled'")
    end
    Confline.set_value('Voucher_Number_Length', params[:voucher_number_length])
    Confline.set_value('Voucher_Disable_Time', params[:voucher_disable_time])
    Confline.set_value('Voucher_Attempts_to_Enter', params[:voucher_attempts_to_enter])
    Confline.set_value('Voucher_Card_Disable', params[:voucher_card_disable].to_i)
    # /Vouchers

    # PayPal
    if (!Email.address_validation(params[:paypal_email]) && (params[:paypal_enabled].to_i == 1 || params[:paypal_test].to_i ==1))
      flash[:notice] = _('Email_address_not_correct')
      redirect_to(action: :settings_payments) && (return false)
    end
    Confline.set_value('Paypal_Enabled', params[:paypal_enabled].to_i)
    Confline.set_value('Paypal_Disable_For_Reseller', params[:paypal_disable_for_reseller].to_i)
    Confline.set_value('PayPal_Email', params[:paypal_email])
    Confline.set_value('PayPal_Default_Currency', params[:paypal_default_currency])
    Confline.set_value('PayPal_User_Pays_Transfer_Fee', params[:paypal_user_pays_transfer_fee])
    Confline.set_value('PayPal_Default_Amount', default_amount)
    Confline.set_value('PayPal_Min_Amount', params[:paypal_min_amount])
    Confline.set_value('PayPal_Max_Amount', params[:paypal_max_amount])
    Confline.set_value('PayPal_Email_Notification', params[:paypal_email_notification_checkbox])
    Confline.set_value('PayPal_Test', params[:paypal_test])
    Confline.set_value('PayPal_Payment_Confirmation', params[:paypal_payment_confirmation])
    Confline.set_value('PayPal_Custom_redirect', params[:paypal_custom_redirect])
    Confline.set_value('Paypal_return_url', params[:paypal_return_url])
    Confline.set_value('Paypal_cancel_url', params[:paypal_cancel_url])
    Confline.set_value('PayPal_Use_session_domain_URL', params[:paypal_use_session_domain_url])
    # /PayPal

    # WebMoney
    Confline.set_value('WebMoney_Enabled ', params[:webmoney_enabled].to_i)
    Confline.set_value('WebMoney_Gateway ', params[:webmoney_gateway].to_i)
    Confline.set_value('WebMoney_Test', params[:webmoney_test])
    Confline.set_value('WebMoney_Default_Currency', params[:webmoney_default_currency])
    Confline.set_value('WebMoney_Min_Amount', params[:webmoney_min_amount])
    Confline.set_value('WebMoney_Default_Amount', params[:webmoney_default_amount])
    Confline.set_value('WebMoney_Purse', params[:webmoney_purse])
    Confline.set_value('WebMoney_SIM_MODE', params[:webmoney_sim_mode])
    Confline.set_value('WebMoney_Secret_key', params[:webmoney_secret_key])
    Confline.set_value('Webmoney_skip_prerequest', params[:webmoney_skip_prerequest])
    # /Webmoney

    # CyberPlat
    Confline.set_value('Cyberplat_Enabled', params[:cyberplat_enabled].to_i)
    Confline.set_value('Cyberplat_Test', params[:cyberplat_test])
    Confline.set_value('Cyberplat_Default_Currency', params[:cyberplat_default_currency])
    Confline.set_value('Cyberplat_Default_Amount', params[:cyberplat_default_amount])
    Confline.set_value('Cyberplat_Min_Amount', params[:cyberplat_min_amount])
    Confline.set_value('Cyberplat_ShopIP', params[:cyberplat_shopip])
    Confline.set_value('Cyberplat_Transaction_Fee', params[:cyberplat_transaction_fee])
    Confline.set_value2('Cyberplat_Crap', params[:cyberplat_crap])
    Confline.set_value2('Cyberplat_Disabled_Info', params[:cyberplat_disabled_info])
    # /Cyberplat

    # Linkpoint
    Confline.set_value('Linkpoint_Enabled ', params[:linkpoint_enabled].to_i)
    Confline.set_value('Linkpoint_Test', params[:linkpoint_test].to_i)
    Confline.set_value('Linkpoint_Allow_HTTP', params[:linkpoint_allow_http].to_i)
    Confline.set_value('Linkpoint_Default_Currency', params[:linkpoint_default_currency])
    Confline.set_value('Linkpoint_Min_Amount', params[:linkpoint_min_amount])
    Confline.set_value('Linkpoint_Default_Amount', params[:linkpoint_default_amount])
    Confline.set_value('Linkpoint_StoreID', params[:linkpoint_storeid])
    # /Linkpoint

    # Ouroboros
    Confline.set_value('Ouroboros_Enabled', params[:ouroboros_enabled].to_i, accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Min_Amount', params[:ouroboros_min_amount].to_i,accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Max_Amount', params[:ouroboros_max_amount].to_i, accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Default_Amount', params[:ouroboros_default_amount].to_i, accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Language', params[:ouroboros_language], accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Default_Currency', params[:ouroboros_default_currency], accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Secret_key', params[:ouroboros_secret_key].to_s.strip, accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Merchant_Code', params[:ouroboros_merchant_code], accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Completion', 0, accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Completion_Over', params[:ouroboros_max_amount].to_i, accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Retry_Count', 3, accountant? ? 0 : session[:user_id])
    Confline.set_value('Ouroboros_Link_name_and_url', params[:ouroboros_link_name], accountant? ? 0 : session[:user_id])
    Confline.set_value2('Ouroboros_Link_name_and_url', params[:ouroboros_link_url], accountant? ? 0 : session[:user_id])
    # /Ouroboros

    # Paysera
    Confline.set_value('Paysera_Enabled ', params[:paysera_enabled].to_i, accountant? ? 0 : session[:user_id])
    Confline.set_value('Paysera_Test', params[:paysera_test].to_i, accountant? ? 0 : session[:user_id])
    Confline.set_value('Paysera_Project_ID', params[:paysera_project_id].to_s.strip, accountant? ? 0 : session[:user_id])
    if params[:paysera_enabled].to_i == 1 && params[:paysera_project_id].to_s.strip.blank?
      Confline.set_value('Paysera_Enabled ', 0, accountant? ? 0 : session[:user_id])
      flash[:notice] = _('Paysera_must_have_specified_Project_ID')
    end
    Confline.set_value('Paysera_Sign', params[:paysera_sign].to_s.strip, accountant? ? 0 : session[:user_id])
    Confline.set_value('Paysera_Default_Currency', params[:paysera_default_currency])
    Confline.set_value('Paysera_Default_Amount', params[:paysera_default_amount].to_i, accountant? ? 0 : session[:user_id])
    Confline.set_value('Paysera_Min_Amount', params[:paysera_min_amount].to_i, accountant? ? 0 : session[:user_id])
    # /Paysera

    user = User.find(session[:user_id])
    renew_session(user)

    flash[:status] = _('Settings_saved')
    redirect_to(action: :settings_payments) && (return false)
  end

  # ===== Calling cards =====
  def calling_cards_settings
    @page_title = _('CC_settings')
    @page_icon = 'cog.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Calling_Cards_Settings'
  end

  # ===== Recordings =====
  def recordings_settings
    @page_title = _('Settings')
    @page_icon = 'cog.png'
  end

  # ===== SMS =====
  def sms_settings
    @page_title = _('Settings')
    @page_icon = 'cog.png'
  end

  # ===== Calling cards update =====
  def calling_cards_settings_update
    if params[:indirect].to_i == 1
      unless calling_cards_active?
        dont_be_so_smart
        (redirect_to :root) && (return false)
      end

      Confline.set_value('CCShop_show_values_without_VAT_for_user', params[:CCShop_show_values_without_VAT_for_user].to_i, session[:user_id])
      Confline.set_value('CCShop_hide_pins_for_distributors', params[:CCShop_hide_pins_for_distributors].to_i, session[:user_id])

      Server.where(server_type: 'asterisk').each { |server| server.ami_cmd('mor reload') }

      flash[:status]= _('CC_settings_saved')
      redirect_to(action: 'calling_cards_settings') && (return false)
    else
      redirect_to(action: :main) && (return false)
    end
  end

  # ===== Recordings update =====
  def recordings_settings_update
    if params[:indirect].to_i == 1
      errors = []

      unless recordings_addon_active?
        dont_be_so_smart
        redirect_to(:root) && (return false)
      end

      Recording.file_name_setting_names.each do |setting_name|
        Confline.set_value(setting_name, params[setting_name.to_sym], corrected_user_id)
      end

      Confline.set_value('Show_recordings_with_zero_billsec', params[:show_recordings_with_zero_billsec].to_i, corrected_user_id)

      if ('0'..'3650').member? params[:delete_recordings_older_than]
        Confline.set_value('Delete_recordings_older_than', params[:delete_recordings_older_than].to_i, corrected_user_id)
      else
        errors << _('Archive_when_invalid')
      end

      ra_use_external_server = params[:ra_use_external_server].to_i
      ra_ip = params[:ra_ip].to_s.strip
      ra_port = params[:ra_port].to_s.strip
      ra_login = params[:ra_login].to_s.strip

      if ra_use_external_server == 1 && (ra_ip + ra_port + ra_login).blank?
        flash[:notice]= _('Set_external_Server_options')
        redirect_to(action: :recordings_settings) && (return false)
      end
      Confline.set_value('Recordings_addon_Use_External_Server', ra_use_external_server, corrected_user_id)

      if Device.validate_ip(ra_ip)
        Confline.set_value('Recordings_addon_IP', ra_ip, corrected_user_id)
      else
        errors << _('Recordings_addon_IP_is_not_valid')
      end

      if ra_port.gsub(/[0-9]/, '').to_s.length == 0
        Confline.set_value('Recordings_addon_Port', ra_port, corrected_user_id)
      else
        errors << _('Recordings_addon_Port_is_not_valid')
      end

      Confline.set_value('Recordings_addon_Login', ra_login, corrected_user_id)

      renew_session(current_user)

      if errors.size > 0
        flash[:notice] = ' * ' + errors.join('<br> * ')
      else
        flash[:status] = _('Settings_saved')
      end

      redirect_to(action: :recordings_settings) && (return false)
    else
      redirect_to(action: :main) && (return false)
    end
  end

  # ===== SMS update =====
  def sms_settings_update
    if params[:indirect].to_i == 1
      unless sms_active?
        dont_be_so_smart
        (redirect_to :root) && (return false)
      end

      Confline.update_sms_settings(params, session[:user_id])

      renew_session(current_user)
      flash[:status] = _('Settings_saved')

      redirect_to(action: 'sms_settings') && (return false)
    else
      redirect_to(action: :main) && (return false)
    end
  end

  def update_confline(cline, value, id = 0)
    Confline.set_value(cline, value, id)
  end

  def update_confline2(cline, value, id = 0)
    Confline.set_value2(cline, value, id)
  end

  def translations
    @page_title = _('Translations')
    @page_icon = 'world.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Translations'
    @items = current_user.load_user_translations
  end

  def translations_sort
    params[:item].each_with_index do |param, index|
      item = UserTranslation.find(param)
      item.update(position: index)
    end
    @items = current_user.load_user_translations
    render layout: false, action: :translations
  end


  def translations_change_status
    UserTranslation.translations_change_status(params[:id])
    @items = current_user.load_user_translations
    render layout: false, action: :translations
  end

  def translations_refresh
    flags_to_session
    redirect_to(action: 'translations') && (return false)
  end

  # ============== Reseller options ===============================================

  def reseller_settings
    @page_title = _('Settings')
    @page_icon = 'cog.png'

    @countries = Direction.order('name ASC')
    @tariffs = Tariff.where("owner_id = '#{session[:user_id]}' ").order('purpose ASC, name ASC')
    @logo = Confline.get_value('Logo_Picture', session[:user_id])

    @currencies = Currency.get_active
    @user_id = session[:user_id]
    @user = current_user
    @owner = current_user.owner
    User.exists_resellers_confline_settings(session[:user_id])
    @user.create_xlsx_conflines_if_not_exists
    @agreement = Confline.get('Registration_Agreement', session[:user_id])
  end

  def reseller_settings_change
    if invalid_api_params? params[:allow_api].to_i == 1 , params[:api_secret_key]
      flash[:notice] = _('invalid_api_secret_key')
      redirect_to(action: :reseller_settings) && (return false)
    end

    # setting logo
    if params[:logo]
      flash[:notice] = set_logo(params[:logo], session[:user_id])
      redirect_to(action: :reseller_settings) && (return false) if flash[:notice].present?
    end

    #Confline.set_value(cline, value, id)
    Confline.set_value('Company', params[:reseller_company], session[:user_id])
    Confline.set_value('Company_Email', params[:reseller_company_email], session[:user_id])
    Confline.set_value('Version', params[:reseller_version], session[:user_id])
    Confline.set_value('Copyright_Title', params[:reseller_copyright_title], session[:user_id])
    Confline.set_value('Admin_Browser_Title', params[:reseller_admin_browser_title], session[:user_id])
    Confline.set_value2('Frontpage_Text', params[:frontpage_text].to_s, session[:user_id])
    Confline.set_value2('Login_page_Text', params[:login_page_text].to_s, session[:user_id])
    Confline.set_value('Show_advanced_Provider_settings', params[:provider_settings].to_i, session[:user_id])
    Confline.set_value('Show_advanced_Device_settings', params[:device_settings].to_i, session[:user_id])
    Confline.set_value('Invoice_user_billsec_show', params[:invoice_user_billsec_show].to_i, session[:user_id])

    Confline.set_value('Send_Email_To_User_After_Registration', params[:send_email_to_user_after_registration].to_i, session[:user_id])
    Confline.set_value('Send_Email_To_Reseller_After_Registration', params[:send_email_to_reseller_after_registration].to_i, session[:user_id])
    Confline.set_value('Send_Email_To_User_After_Gui_Registration', params[:send_email_to_user_after_gui_registration].to_i, session[:user_id])
    Confline.set_value('Send_Email_To_Reseller_After_Gui_Registration', params[:send_email_to_reseller_after_gui_registration].to_i, session[:user_id])

    #boolean values

    {'Registration_enabled' => :registration_enabled, 'Hide_registration_link' => :hide_registration_link, 'Show_logo_on_register_page' => :show_logo_on_register_page, 'Registration_Enable_VAT_checking' => :enable_vat_checking, 'Registration_allow_vat_blank' => :allow_vat_blank}.each { |key, value|
      Confline.set_value(key, params[value].to_i, session[:user_id])
    }

    # INVOICES

    Confline.set_value('Invoice_Number_Start', params[:invoice_number_start], session[:user_id])
    params[:invoice_number_length] = validate_range(params[:invoice_number_length], 1, 20, 5).to_i
    Confline.set_value('Invoice_Number_Length', params[:invoice_number_length], session[:user_id])
    Confline.set_value('Invoice_Number_Type', params[:invoice_number_type], session[:user_id])
    Confline.set_value('Invoice_Period_Start_Day', params[:invoice_period_start_day], session[:user_id])
    Confline.set_value('Invoice_Show_Calls_In_Detailed', params[:invoice_show_calls_in_detailed], session[:user_id])
    format = (params[:invoice_address_format].to_i == 0) ? Confline.get_value('Invoice_Address_Format', 0).to_i : params[:invoice_address_format]
    Confline.set_value('Invoice_Address_Format', format, session[:user_id])
    Confline.set_value('Invoice_Address1', params[:invoice_address1], session[:user_id])
    Confline.set_value('Invoice_Address2', params[:invoice_address2], session[:user_id])
    Confline.set_value('Invoice_Address3', params[:invoice_address3], session[:user_id])
    Confline.set_value('Invoice_Address4', params[:invoice_address4], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line1', params[:invoice_bank_details_line1], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line2', params[:invoice_bank_details_line2], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line3', params[:invoice_bank_details_line3], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line4', params[:invoice_bank_details_line4], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line5', params[:invoice_bank_details_line5], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line6', params[:invoice_bank_details_line6], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line7', params[:invoice_bank_details_line7], session[:user_id])
    Confline.set_value('Invoice_Bank_Details_Line8', params[:invoice_bank_details_line8], session[:user_id])
    Confline.set_value('Invoice_Balance_Line', params[:invoice_balance_line], session[:user_id])
    Confline.set_value('Invoice_End_Title', params[:invoice_end_title], session[:user_id])
    update_balance_line_values = (Confline.get_value('invoice_show_balance_line', session[:user_id]).to_i == 1)
    Confline.set_value('Invoice_Show_Balance_Line', params[:invoice_show_balance_line], session[:user_id]) if show_balance_line_setting?
    Confline.set_value('Invoice_Short_File_Name', params[:invoice_short_file_name].to_i, session[:user_id])
    Confline.set_value('Group_Simple_Invoice_Subscriptions', params[:group_simple_invoice_subscriptions].to_i, session[:user_id])
    Confline.set_value('Group_Invoice_Quantity_Show', params[:group_invoice_quantity_show].to_i, session[:user_id])
    Confline.set_value('Date_format', params[:date_format], session[:user_id])
    Confline.set_value('Invoice_show_additional_details_on_separate_page', params[:show_additional_details_on_separate_page_check].to_i, session[:user_id])
    Confline.set_value2('Invoice_show_additional_details_on_separate_page', params[:show_additional_details_on_separate_page_details].to_s, session[:user_id])
    set_valid_page_limit('Invoice_page_limit', params[:invoice_page_limit].to_i, session[:user_id])
    update_confline('group_regular_calls_by_destination', params[:group_regular_calls_by_destination].to_i, session[:user_id])
    update_confline('convert_xlsx_to_pdf', params[:convert_xlsx_to_pdf].to_i, session[:user_id])

    update_invoice_xlsx_conflines(update_balance_line_values)
    redirect_to(action: :reseller_settings) && (return false) if flash[:notice].present?
    create_invoice_templates_folder
    copy_file('public/invoice_templates', "default_#{session[:user_id]}.xlsx")

    if params[:new_xlsx_template_apply_for_old_invoices].to_i == 1
      delete_generated_invoice_xlsx_files(correct_owner_id)
    end

    error = save_invoice_number(params[:start_value_for_invoice_numbers].to_i)

    # PRIVACY settings
    unless current_user.reseller_allow_providers_tariff?
      Confline.set_value('Hide_Destination_End', params[:hide_destination_ends_gui].to_i +
        params[:hide_destination_ends_csv].to_i + params[:hide_destination_ends_pdf].to_i, session[:user_id])
    end

    if params[:csv_separator] != params[:csv_decimal]
      update_confline('CSV_Separator', params[:csv_separator], session[:user_id])
      update_confline('CSV_Decimal', params[:csv_decimal], session[:user_id])
    end

    Confline.set_value('Show_Rates_Without_Tax', params[:show_rates_without_tax], session[:user_id])
    Confline.set_value('Show_rates_for_users', params[:show_rates_for_users].to_i, session[:user_id])
    Confline.set_value('Show_Advanced_Rates_For_Users', params[:show_advanced_rates_for_users].to_i, session[:user_id])
    update_confline('Disallow_prepaid_user_balance_drop_below_zero', params[:disallow_prepaid_user_balance_drop_below_zero].to_i, session[:user_id])
    Confline.set_value('Logout_link', params[:logout_link], session[:user_id])
    Confline.set_value('Show_only_main_page', params[:show_only_main_page].to_i, session[:user_id])
    Confline.set_value('Show_forgot_password', params[:show_forgot_password].to_i, session[:user_id])
    Confline.set_value('Disallow_Details_Editing', params[:disallow_details_editing], session[:user_id])
    # Call statistics
    stats_to_reseller_for_last = Application.nice_unsigned_integer(
      Confline.get_value('Show_Calls_statistics_to_Reseller_for_last'))
    stats_to_user_for_last = Application.nice_unsigned_integer(
      params[:show_calls_stats_to_user_for_last])
    Confline.set_value('Show_Calls_statistics_to_User_for_last',
      Application.nice_unsigned_integer(stats_to_user_for_last, stats_to_reseller_for_last),
      current_user.id)
    Confline.set_value('Show_device_and_cid_in_last_calls', params[:show_device_and_cid_in_last_calls], current_user.id)
    CdrExportTemplate.update_setting_changes(current_user_id) if params[:show_device_and_cid_in_last_calls].to_i == 0
    Confline.set_value('Allow_User_assign_DID_to_Device', params[:allow_user_assign_did_to_device], current_user.id)
    Confline.set_value('Allow_User_assign_DID_to_Trunk', params[:allow_user_assign_did_to_trunk], current_user.id)
    Confline.set_value('Inform_when_Devices_are_created_or_updated', params[:inform_when_devices_are_created_or_updated], current_user.id)
    Confline.set_value('send_recordings_space_warnings', params[:send_recordings_space_warnings], current_user.id)

    # Tax
    params[:total_tax] = 'TAX' if params[:total_tax].blank?
    params[:tax1name] = params[:total_tax].to_s if params[:tax1name].blank?

    Confline.set_value('Tax_1', params[:tax1name], session[:user_id])
    Confline.set_value('Tax_2', params[:tax2name], session[:user_id])
    Confline.set_value('Tax_3', params[:tax3name], session[:user_id])
    Confline.set_value('Tax_4', params[:tax4name], session[:user_id])
    Confline.set_value('Tax_1_Value', params[:tax1value].to_d, session[:user_id])
    Confline.set_value('Tax_2_Value', params[:tax2value].to_d, session[:user_id])
    Confline.set_value('Tax_3_Value', params[:tax3value].to_d, session[:user_id])
    Confline.set_value('Tax_4_Value', params[:tax4value].to_d, session[:user_id])
    Confline.set_value('Total_tax_name', params[:total_tax], session[:user_id])

    Confline.set_value2('Tax_1', '1', session[:user_id]) # for consistency.
    Confline.set_value2('Tax_2', params[:tax2active].to_i, session[:user_id])
    Confline.set_value2('Tax_3', params[:tax3active].to_i, session[:user_id])
    Confline.set_value2('Tax_4', params[:tax4active].to_i, session[:user_id])
    Confline.set_value('Tax_compound', params[:compound_tax].to_i, session[:user_id])

    # EMAILS

    params[:email_from] = params[:email_from].to_s.strip
    if (params[:email_sending_enabled].to_i == 1) && (params[:email_from].to_s.blank?)
      flash[:notice] = _('Invalid_email_format_in_emails_from')
      redirect_to(action: 'reseller_settings') && (return false)
    end

    Confline.set_value('Email_Sending_Enabled', params[:email_sending_enabled], session[:user_id])
    Confline.set_value('add_recipient_info', params[:add_recipient_info], session[:user_id])
    Confline.set_value('Email_Smtp_Server', params[:email_smtp_server], session[:user_id])
    # set default param in model
    # Confline.set_value("Email_Domain", params[:email_domain], session[:user_id])
    Confline.set_value('Email_Batch_Size', params[:email_batch_size], session[:user_id])
    Confline.set_value('Email_from', params[:email_from], session[:user_id])
    Confline.set_value('Email_port', params[:email_port], session[:user_id])
    Confline.set_value('Email_Login', params[:email_login], session[:user_id])
    Confline.set_value('Email_Password', params[:email_password], session[:user_id])
    flag = 0
    if params[:email_login].blank?
      flag = 1
      Confline.set_value('Email_Login', Confline.get_value('Email_Login', 0), session[:user_id])
      Confline.set_value('Email_Password', Confline.get_value('Email_Password', 0), session[:user_id])
    end
    Confline.set_value2('Email_Login', flag, session[:user_id])
    Confline.set_value2('Email_Password', flag, session[:user_id])
    Confline.set_value('Hide_Device_Passwords_For_Users', params[:hide_device_passwords_for_users].to_i, session[:user_id])
    Confline.set_value('Hide_Device_Username_For_Users', params[:hide_device_username_for_users].to_i, session[:user_id])

    # terms and conditions

    cl = Confline.find_or_create_by(name: 'Registration_Agreement', owner_id: session[:user_id])
    if params[:use_terms_and_conditions]
      cl.update({value2: params[:terms_and_conditions], value: '1'})
    else
      cl.update({value2: '', value: '0'})
    end
    Confline.set_value('Disallow_Email_Editing', params[:disallow_email_editing], current_user.id)

    # API
    Confline.set_value('Allow_API', params[:allow_api], current_user.id)
    if !params[:allow_api].to_i.zero?
      Confline.set_value('API_Secret_Key', params[:api_secret_key].to_s.strip, current_user.id)
      Confline.set_value('API_Disable_hash_checking', params[:api_disable_hash_checking].to_i, current_user.id)
    end

    # DEVICE
    sip_port = (params[:default_sip_device_port].to_i == 0) ? 5060 : params[:default_sip_device_port].to_i
    iax2_port = (params[:default_iax2_device_port].to_i == 0) ? 4569 : params[:default_iax2_device_port].to_i
    h323_port = (params[:default_h323_device_port].to_i == 0) ? 1720 : params[:default_h323_device_port].to_i
    Confline.set_value('Default_SIP_device_port', sip_port, current_user.get_corrected_owner_id)
    Confline.set_value('Default_IAX2_device_port', iax2_port, current_user.get_corrected_owner_id)
    Confline.set_value('Default_H323_device_port', h323_port, current_user.get_corrected_owner_id)
    Confline.set_value('Fax_Device_Enabled', params[:fax_device_enabled], current_user.id)
    Confline.set_value('Allow_User_to_change_FAX_email', params[:allow_user_to_change_fax_email], current_user.id)
    Confline.set_value('Email_Fax_From_Sender', params[:email_fax_from_sender], current_user.id) if params[:email_fax_from_sender]

    Confline.set_value('SOA_Address1', params[:soa_address1].to_s.strip, current_user.id)
    Confline.set_value('SOA_Address2', params[:soa_address2].to_s.strip, current_user.id)
    Confline.set_value('SOA_Address3', params[:soa_address3].to_s.strip, current_user.id)
    Confline.set_value('SOA_Address4', params[:soa_address4].to_s.strip, current_user.id)

    renew_session(current_user)

    if (stats_to_user_for_last <= stats_to_reseller_for_last) || stats_to_reseller_for_last == 0
      flash[:status] = _('Settings_saved') if (error.to_i == 0)
    else
      flash[:notice] = "#{_('Call_statistics_cannot_be_shown_for_more_than')} "\
        "#{stats_to_reseller_for_last} #{_('days')}."
    end
    redirect_to(action: 'reseller_settings') && (return false)
  end

  def partner_settings
    @page_title = _('Settings')
    @page_icon = 'cog.png'
    @user_id = user_id = session[:user_id]

    @partner_setting = {}
    current_user.create_xlsx_conflines_if_not_exists

    %w[Company Company_Email Version Copyright_Title Admin_Browser_Title Logo_Picture Registration_enabled
      Total_tax_name Tax_compound Tax_1 Tax_1_Value Tax_2 Tax_2_Value Tax_3 Tax_3_Value Tax_4 Tax_4_Value].each do |name|
      setting_name = name.to_s.downcase.to_sym
      @partner_setting[setting_name] = Confline.get_value(name, user_id)
    end

    %w[Frontpage_Text Login_page_Text].each do |name|
      setting_name = name.to_s.downcase.to_sym
      @partner_setting[setting_name] = Confline.get_value2(name, user_id)
    end

    %w[Tax_2 Tax_3 Tax_4].each do |name|
      setting_name = name.to_s.downcase + '_active'
      @partner_setting[setting_name.to_sym] = Confline.get_value2(name, user_id)
    end

    @partner_setting[:tax_compound] = 1 unless @partner_setting[:tax_compound].present?

    [:tax_compound, :tax_2_active, :tax_3_active, :tax_4_active].each do |name|
      @partner_setting[name] = (@partner_setting[name].to_i == 1)
    end

    [:tax_1_value, :tax_2_value, :tax_3_value, :tax_4_value].each do |name|
      @partner_setting[name] = @partner_setting[name].to_f
    end
  end

  def partner_settings_change
    user_id = session[:user_id]

    # setting logo
    if params[:logo]
      flash[:notice] = set_logo(params[:logo], user_id)
      redirect_to(action: :partner_settings) && (return false) if flash[:notice].present?
    end

    # setting conflines
    %w[Company Company_Email Version Copyright_Title Admin_Browser_Title Registration_enabled Total_tax_name
      Tax_compound Tax_1 Tax_1_Value Tax_2 Tax_2_Value Tax_3 Tax_3_Value Tax_4 Tax_4_Value].each { |name|
        param = params[name.to_s.downcase.to_sym].to_s
        param = param.to_i if (%w[Registration_enabled Tax_compound].include?(name))
        param = param.to_d if (%w[Tax_1_Value Tax_2_Value Tax_3_Value Tax_4_Value].include?(name))
        Confline.set_value(name, param, user_id)
      }

    %w[Frontpage_Text Login_page_Text].each { |name|
        param = params[name.to_s.downcase.to_sym].to_s
        Confline.set_value2(name, param, user_id)
      }

    Confline.set_value2('Tax_1', '1', user_id)
    Confline.set_value2('Tax_2', params[:tax_2_active].to_i, session[:user_id])
    Confline.set_value2('Tax_3', params[:tax_3_active].to_i, session[:user_id])
    Confline.set_value2('Tax_4', params[:tax_4_active].to_i, session[:user_id])
    Confline.set_value('Hide_Destination_End', params[:hide_destination_ends_gui].to_i +
      params[:hide_destination_ends_csv].to_i + params[:hide_destination_ends_pdf].to_i, user_id)


    # Invoices
    params[:invoice_number_length] = validate_range(params[:invoice_number_length], 1, 20, 5).to_i
    update_balance_line_values = (Confline.get_value('invoice_show_balance_line', session[:user_id]).to_i == 1)
    Confline.update_invoices_tab(params, session[:user_id])
    set_valid_page_limit('Invoice_page_limit', params[:invoice_page_limit].to_i, session[:user_id])

    update_confline('convert_xlsx_to_pdf', params[:convert_xlsx_to_pdf].to_i, session[:user_id])
    update_invoice_xlsx_conflines(update_balance_line_values)
    redirect_to(action: :partner_settings) && (return false) if flash[:notice].present?
    create_invoice_templates_folder
    copy_file('public/invoice_templates', "default_#{session[:user_id]}.xlsx")

    if params[:new_xlsx_template_apply_for_old_invoices].to_i == 1
      delete_generated_invoice_xlsx_files(correct_owner_id)
    end

    error = save_invoice_number(params[:start_value_for_invoice_numbers].to_i)
    # End Invoices

    # Various settings
    Confline.update_various_settings(params, session[:user_id])

    renew_session(current_user)

    flash[:status] = _('Settings_saved') if error.to_i == 0
    redirect_to(action: :partner_settings) && (return false)
  end

  # -------------- RESELLER payment settings--------------------------------------
  def reseller_settings_payments

  # 2 eilutes resellerio setingu resetui
  #   #@user = User.find(session[:user_id])
  #   #@user.create_reseller_conflines
    @page_title = _('Payment_Settings')
    @page_icon = 'cog.png'
    @currencies = Currency.get_active
    @ppcurr = Confline.get_value('Paypal_Default_Currency', session[:user_id])
    @wppcurr = Confline.get_value('WebMoney_Default_Currency', session[:user_id])
    @selected_mode = Confline.get_value('WebMoney_SIM_MODE', session[:user_id]).to_i
  end

  def reseller_settings_payments_change

    if (!Email.address_validation(params[:reseller_paypal_email]) and (params[:reseller_paypal_enabled].to_i == 1 or params[:reseller_paypal_test].to_i ==1))
      flash[:notice] = _('Email_address_not_correct')
      redirect_to(action: 'reseller_settings_payments') && (return false)
    end

    Confline.update_reseller_settings_payments(params, session[:user_id])

    user = User.find(session[:user_id])
    renew_session(user)

    flash[:status] = _('Settings_saved')
    redirect_to(action: 'reseller_settings_payments') && (return false)
  end

  # ============= INTEGRITY CHECK ===============

  def integrity_check
    @page_title = _('Integrity_Check')
    @page_icon = 'lightning.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Integrity_Check'
    @default_user_warning = false

    @destinations_without_dg = Destination.where('destinationgroup_id = 0').order('direction_code ASC')
    @actions = Action.joins(' JOIN users ON (actions.user_id = users.id) ').where("action = 'error' AND processed = '0' ")
    @devices = Device.where("LENGTH(secret) < 8 AND LENGTH(username) > 0 AND device_type != 'H323' AND username NOT LIKE 'mor_server_%' AND user_id != -1")
    @users = User.where(["password = SHA1('') or password = SHA1(username)"])
    @default_users_erors = Confline.get_default_user_pospaid_errors
    if @default_users_erors and @default_users_erors.size.to_i > 0
      @default_user_warning = true
    end
    @users_postpaid_and_loss_calls = User.where('postpaid = 1 AND allow_loss_calls = 1')
    @insecure_devices = []
    unless ccl_active?
      @insecure_devices = Device.where("host = 'dynamic' AND (insecure = 'port,invite' OR insecure = 'port' OR insecure = 'invite') AND device_type = 'SIP'").all
    end
    @server_space_exceeded = Server.where("hdd_free_space < #{server_free_space_limit}").all

    if @actions.size.to_i > 0
      @action = Action.joins(' JOIN users ON (actions.user_id = users.id) ').where("action = 'error' AND processed = '0' ").order('date ASC').first
      date = @action.date.to_time - 1.day
      session[:year_from] = date.year
      session[:month_from] = date.month
      session[:day_from] = date.day
      change_date
    end
  end

  # called from anywhere to check if everything is still ok/not_ok
  def FunctionsController::integrity_recheck

    @destinations_without_dg = Destination.where(:destinationgroup_id => 0).order("direction_code ASC").all

    if @destinations_without_dg.size > 0
      return 1
    else
      Confline.set_value('Integrity_Check', 0)
      return 0
    end
  end

  def FunctionsController::integrity_recheck_user(user_id = 0)
    @default_user_warning = false

    @default_user_warning = true if Confline.get_value('Default_User_allow_loss_calls', user_id).to_i == 1 and Confline.get_value('Default_User_postpaid', user_id).to_i == 1

    @users_postpaid_and_loss_calls = User.where(postpaid: 1, allow_loss_calls: 1).all

    if @users_postpaid_and_loss_calls.size > 0 or @default_user_warning
      return 1
    else
      Confline.set_value('Integrity_Check', 0)
      return 0
    end
  end

  ######### PERMISSIONS ##########################################################
  def permissions
    @page_title = _('Permissions')
    @page_icon = 'cog.png'
    @roles = Role.order(:name).all

    @rights = Right.includes([:role_rights]).order('saved DESC ,controller ASC , action ASC').all
    # @permissions = RoleRight.get_auth_list
    @roles_count = @roles.size
  end

  def permissions_save
    @roles = Role.order(:name).all
    @rights = Right.includes([:role_rights]).order('saved DESC ,controller ASC , action ASC').all

    Right.update_right_permissions(@rights)

    flash[:status] = _('Settings_saved')
    redirect_to action: 'permissions'
  end

  def role_new
    @page_title = _('New_Role')
    @page_icon = 'add.png'
    @role = Role.new()
  end

  def role_create
    @role = Role.new(params[:role])
    if Role.where(name: @role.name).first
      flash[:notice] = _('Cannot_Create_Role_already_exists')
      redirect_to(action: 'permissions') && (return false)
    end

    if @role.save
      Right.update_role_rights(@role)
      flash[:status] = _('Role_Created')
      redirect_to action: 'role_new'
    else
      render :role_new
    end
  end

  def role_destroy
    @role = Role.find(params[:id])
    if User.where(usertype: @role.name).first
      flash[:notice] = _('Cannot_delete_role_users_exist')
      redirect_to(action: 'permissions') && (return false)
    end

    @role.destroy
    flash[:status] = _('Role_Destroyed')
    redirect_to(action: 'permissions') && (return false)
  end

  def right_new
    @page_title = _('New_Right')
    @page_icon = 'add.png'
    @right = Right.new()
  end

  def right_create
    temp = params[:right]
    RoleRight.new_right(temp['controller'], temp['action'], temp['description'])
    flash[:status] = _('Right_Created')
    redirect_to action: 'right_new'
  end

  def right_destroy
    @right = Right.find(params[:id])
    @right.destroy
    flash[:status] = _('Right_Destroyed')
    redirect_to(action: 'permissions') && (return false)
  end

  def action_finder
    @controllers = Dir.new("#{Rails.root}/app/controllers").entries
  end

  def action_syncronise
    @roles, @rights = [Role.order('name'), Right.order('controller, action')]
    @roles_count = @roles.count
    @permissions = RoleRight.get_auth_list
    @controllers = Dir.new("#{Rails.root}/app/controllers").entries

    @controllers.each do |controller|
      if controller =~ /_controller/
        cont = controller.camelize.gsub('.rb', '')
        cont_short = cont.gsub('Controller', '').downcase
        (eval("#{cont}.new.methods") -
            ApplicationController.methods -
            Object.methods -
            ApplicationController.new.methods).sort.each { |met|
              RoleRight.new_right(cont_short, met.to_s, cont_short.to_s.capitalize + '_' + met.to_s)
            }
      end
    end

    redirect_to action: 'permissions'
  end

  def dump_permissions
    h = { "development" => ActiveRecord::Base.connection_db_config.configuration_hash.stringify_keys } # database.yml now reads ENV
    `rm #{Actual_Dir.to_s}/doc/permissions.sql`
    `mysqldump --compact --add-drop-table -u #{h['development']['username']} -p#{h['development']['password']} mor roles rights role_rights >> #{Actual_Dir.to_s}/doc/permissions.sql`
    MorLog.my_debug('rm ' + Actual_Dir.to_s + '/doc/permissions.sql')
    MorLog.my_debug("mysqldump --compact --add-drop-table -u #{h['development']['username']} -p[hidden] mor roles rights role_rights >> " + Actual_Dir.to_s + '/doc/permissions.sql')
    redirect_to action: 'permissions'
  end

  ######### /PERMISSIONS #########################################################
  ######### Get Not translated words #############################################

  def get_not_translated
    language = 'en'
    language = params[:language] if params[:language]
    lang = []
    @files = {}
    @new_lang = []
    File.read("#{Rails.root}/lang/#{language}.rb").scan(/l.store\s?[\'\"][^\'\"]+[\'\"]/) do |sting|
      string.scan(/[\'\"][^\'\"]+[\'\"]/) do |string2|
        lang << string2.gsub(/[\'\"]/, '')
      end
    end

    @files_list = Dir.glob("#{Rails.root}/app/controllers/*.rb").collect
    @files_list += Dir.glob("#{Rails.root}/app/views/**/*.rhtml").collect
    @files_list += Dir.glob("#{Rails.root}/app/models/*.rb").collect
    @files_list += Dir.glob("#{Rails.root}/app/helpers/*.rb").collect
    @files_list += Dir.glob("#{Rails.root}/lib/**/*.rb").collect
    for file in @files_list
      File.read(file).scan(/[^\w\d]\_\([\'\"][^\'\"]+[\'\"]\)/) do |string|
        string = string.gsub(/.?\_\(/, '').gsub(/[\s\'\"\)\(]/, '')
        @new_lang << string
        @files[string] = file
      end
    end

    @new_lang -= lang
    @new_lang = @new_lang.uniq.flatten
  end

  ######### /Get Not translated words #############################################

  ######### IMPORT USER DATA FROM CSV ############################################

  def import_user_data
    @page_title = _('Import_user_data')
    @page_icon = 'excel.png'
    @users = User.where("temporary_id >= 0 AND owner_id = #{corrected_user_id}")
    @devices = Device.joins('LEFT JOIN users ON users.id = devices.user_id').where('devices.temporary_id >= 0 ' \
      "AND name not like 'mor_server_%' AND users.owner_id = #{corrected_user_id}")
  end

  def import_user_data_clis
    set_step_and_titles(_('import_user_data_clis'), _('Import_CLIs'))
    store_location
    set_include(:imp_cli_include)

    case @step
    when 2
      session[:imp_cli_include] = params[:include].to_i == 1 ? 1 : 0

      if params[:file] || session[:file]
        if params[:file]
          if params[:file] == ''
            flash[:notice] = _('Please_select_file')
            redirect_to(action: 'import_user_data_clis', step: '1') && (return false)
          else
            @file = params[:file]
            if get_file_ext(@file.original_filename, 'csv') == false
              redirect_to(action: 'import_user_data_clis', step: '1') && (return false)
            end
            session[:file] = @file.read
          end
        else
          @file = session[:file]
        end

        session[:file_size] = @file.size
        if session[:file_size].to_i == 0
          flash[:notice] = _('Please_select_file')
          redirect_to(action: 'import_user_data_clis', step: '1') && (return false)
        end

        @file = session[:file]
        check_csv_file_seperators(@file, 2)
        arr = @file.split("\n")
        @fl = arr[0].to_s.split(@sep)
        flash[:status] = _('File_uploaded')
      end
    when 3
      if session[:file]
        @file = session[:file]
        session[:imp_cli_device_id] = params[:device_id].to_i if params[:device_id]
        session[:imp_cli_cli] = params[:cli].to_i if params[:cli]
        session[:imp_cli_device_id_type] = params[:device_id_type].to_i if params[:device_id_type]

        flash[:status] = _('Columns_assigned')
      end
    when 4
      import_user_data_helper = ImportClis.new(options_for_data_import)

      import_user_data_helper.import(params[:cli])
      @error_array = import_user_data_helper.error_array
      @msg_array = import_user_data_helper.msg_array

      if @error_array.blank?
        flash[:status] = _('CLIs_were_successfully_imported')
        redirect_to action: :import_user_data
      else
        flash[:notice] = _('There_were_errors')
      end
    end
  end

  def import_user_data_users
    set_step_and_titles(_('Import_user_data_users'), _('Import_Users'))
    store_location
    set_include(:imp_user_include)

    case @step
    when 2
      session[:imp_user_include] = (params[:include].to_i == 1) ? 1 : 0

      if params[:file] || session[:file]
        if params[:file]
          if params[:file] == ''
            flash[:notice] = _('Please_select_file')
            redirect_to(action: 'import_user_data_users', step: '1') && (return false)
          else
            @file = params[:file]

            if get_file_ext(@file.original_filename, 'csv') == false
              redirect_to(action: 'import_user_data_users', step: '1') && (return false)
            end

            session[:file] = @file.read
          end
        else
          @file = session[:file]
        end

        session[:file_size] = @file.size

        if session[:file_size].to_i == 0
          flash[:notice] = _('Please_select_file')
          redirect_to(action: 'import_user_data_users', step: '1') && (return false)
        end

        @file = session[:file]
        check_csv_file_seperators(@file, 6)
        arr = @file.split("\n")
        @fl = arr[0].split(@sep) || []
        flash[:status] = _('File_uploaded')
      end
    when 3
      if session[:file]
        @file = session[:file]

        [:temp_id, :username, :password, :first_name, :last_name, :payment_type, :personal_id, :vat_reg_number,
          :balance, :credit, :credit_unlimited, :daily_credit_unlimited, :daily_credit_limit, :address, :postcode, :city, :country, :state, :phone, :mob_phone, :fax,
          :email, :lcr, :tariff].each do |name|
          if params[name]
            param = params[name]
            param = [:balance, :credit, :credit_unlimited, :daily_credit_limit, :daily_credit_unlimited].include?(name) ? param.to_d : param.to_i
            session_name = 'imp_user_' + name.to_s
            session[session_name.to_sym] = param
          end
        end

        flash[:status] = _('Columns_assigned')
      end
    when 4
      import_user_data_helper = ImportUsers.new(options_for_data_import)

      import_user_data_helper.import()
      @error_array = import_user_data_helper.error_array
      @msg_array = import_user_data_helper.msg_array
      @warn_array = import_user_data_helper.warn_array
      @warn_msg = import_user_data_helper.warn_msg

      if @error_array.blank?
        flash[:status] = _('Users_were_successfully_imported')
        redirect_to(action: 'import_user_data')
      else
        flash[:notice] = _('There_were_errors')
      end
    end
  end

  def import_user_data_devices
    set_step_and_titles(_('Import_user_data_devices'), _('Import_Devices'))
    store_location
    set_include(:imp_device_include)

    case @step
    when 2
      if params[:include].to_i == 1
        session[:imp_device_include] = 1
      else
        session[:imp_device_include] = 0
      end
      if params[:file] or session[:file]
        if params[:file]
          if params[:file] == ''
            flash[:notice] = _('Please_select_file')
            redirect_to(action: 'import_user_data_devices', step: '1') && (return false)
          else
            @file = params[:file]
            if get_file_ext(@file.original_filename, 'csv') == false
              redirect_to(action: 'import_user_data_devices', step: '1') && (return false)
            end
            session[:file] = @file.read
          end
        else
          @file = session[:file]
        end
        session[:file_size] = @file.size
        if session[:file_size].to_i == 0
          flash[:notice] = _('Please_select_file')
          redirect_to(action: 'import_user_data_devices', step: '1') && (return false)
        end

        @file = session[:file]
        check_csv_file_seperators(@file, 8)
        arr = @file.split("\n")
        @fl = arr[0].split(@sep)
        flash[:status] = _('File_uploaded')
      end
    when 3
      if session[:file]
        @file = session[:file]

        [:temp_device_id, :temp_user_id, :username, :password, :host, :cli_name, :cli_number, :extension, :pin,
          :location].each do |name|
          if params[name]
            session_name = 'imp_device_' + name.to_s
            session[session_name.to_sym] = params[name].to_i
          end
        end

        session[:imp_device_type] = params[:device_type].to_i if params[:device_type]

        flash[:status] = _('Columns_assigned')
      end
    when 4
      import_user_data_helper = ImportDevices.new(options_for_data_import)

      import_user_data_helper.import(params[:device], method(:configure_extensions))
      @error_array = import_user_data_helper.error_array
      @msg_array = import_user_data_helper.msg_array

      if @error_array.blank?
        flash[:status] = _('Devices_were_successfully_imported')
        redirect_to action: :import_user_data
      else
        flash[:notice] = _('There_were_errors')
      end
    end
  end

  def import_user_data_dids
    set_step_and_titles(_('Import_user_data_DIDs'), _('Import_DIDs'))
    store_location
    set_include(:imp_device_include)

    case @step
    when 2
      @providers = Provider.where(hidden: 0).all

      if params[:include].to_i == 1
        session[:imp_dids_include] = 1
      else
        session[:imp_dids_include] = 0
      end
      if params[:file] or session[:file]
        if params[:file]
          if params[:file] == ''
            flash[:notice] = _('Please_select_file')
            redirect_to(action: 'import_user_data_dids', step: '1') && (return false)
          else
            @file = params[:file]
            if get_file_ext(@file.original_filename, 'csv') == false
              redirect_to(action: 'import_user_data_dids', step: '1') && (return false)
            end
            session[:file] = @file.read
          end
        else
          @file = session[:file]
        end

        session[:file_size] = @file.size
        if session[:file_size].to_i == 0
          flash[:notice] = _('Please_select_file')
          redirect_to(action: 'import_user_data_dids', step: '1') && (return false)
        end

        @file = session[:file]
        check_csv_file_seperators(@file, 3)
        arr = @file.split("\n")
        @fl = arr[0].split(@sep)
        flash[:status] = _('File_uploaded')
      end
    when 3
      session[:imp_did_provider] = -1
      if session[:file]
        @file = session[:file]
        temp_user_id = params[:temp_user_id]
        temp_device_id = params[:temp_device_id]
        did_ses = params[:did]
        provider = params[:provider]
        session[:imp_did_temp_user_id] = temp_user_id.to_i if temp_user_id
        session[:imp_did_device_id] = temp_device_id.to_i if temp_device_id
        session[:imp_did_did] = did_ses.to_i if did_ses
        session[:imp_did_provider] = provider.to_i if provider
        flash[:status] = _('Columns_assigned')
      end
    when 4
      import_user_data_helper = ImportDids.new(options_for_data_import)

      import_user_data_helper.import
      @error_array = import_user_data_helper.error_array
      @msg_array = import_user_data_helper.msg_array
      if @error_array == []
        flash[:status] = _('DIDs_were_successfully_imported')
        redirect_to action: :import_user_data
      else
        flash[:notice] = _('There_were_errors')
      end
    end
  end

  def clean_value(value)
    value.to_s.gsub(/\A"|"\z/, '')
  end

  def import_user_data_clear
    database = ActiveRecord::Base.connection();

    sql = "UPDATE users SET temporary_id = NULL WHERE users.owner_id = #{corrected_user_id}"
    sql2 = 'UPDATE devices JOIN users ON users.id = devices.user_id SET ' \
      "devices.temporary_id = NULL WHERE users.owner_id = #{corrected_user_id}"
    database.execute(sql)
    database.execute(sql2)
    flash[:status] = _('Temporary_information_cleared')
    redirect_to(action: :import_user_data) && (return false)
  end

  def clean_value_all(value)
    value.to_s.gsub(/\A"+|"+\z/, '')
  end

  # =============== Click2Call from web ===========

  def call_to
    @number = params[:number]
    user_id = session[:user_id]
    user = User.find(user_id)

    @error = ''
    device = user.primary_device

    if device
      # originate callback
      src = device.extension
      dst = @number
      #var2 = "__MOR_CALLC_ACTION_ID=#{action.id.to_s}"

      server = Confline.get_value('Web_Callback_Server').to_i
      server = 1 if server == 0

      channel = "Local/#{src}@mor_cb_src/n"
      st = originate_call(device.id, src, channel, 'mor_cb_dst', dst, device.callerid_number, nil, server)
      @error = _('Cannot_connect_to_asterisk_server') if st.to_i != 0
    else
      @error = _('No_device')
    end

    render(layout: false)
  end

  def test_text
    @text = params[:text]
  end

  def test_file_upload
    @page_title = 'Test file upload'
    @page_icon = 'lightning.png'

    @step = 1
    @step = params[:step].to_i if params[:step]

    @sep, @dec = Application.nice_action_session_csv(params, session, correct_owner_id)
    store_location

    if @step == 2
      if params[:include].to_i == 1
        session[:imp_user_include] = 1
      else
        session[:imp_user_include] = 0
      end
      if params[:file] or session[:file]
        if params[:file]
          if params[:file] == ''
            flash[:notice] = _('Please_select_file')
            redirect_to(action: 'import_user_data_users', step: '1') && (return false)
          else
            @file = params[:file]
            if get_file_ext(@file.original_filename, 'csv') == false
              redirect_to(action: 'import_user_data_users', step: '1') && (return false)
            end
            session[:file] = @file.read
          end
        else
          @file = session[:file]
        end
        session[:file_size] = @file.size
        if session[:file_size].to_i == 0
          flash[:notice] = _('Please_select_file')
          redirect_to(action: 'import_user_data_users', step: '1') && (return false)
        end

        @file = session[:file]
        check_csv_file_seperators(@file)
        arr = @file.split("\n")
        @fl = arr[0].split(@sep)
        flash[:status] = _('File_uploaded')
      end
    end

    if @step == 3
      `rm -rf /tmp/mor/*`
      @step = 1
      flash[:status] = _('Files_deleted')
    end
  end

  def check_separator
    if session[:file].blank?
      flash[:notice] = _('Please_select_file')
      redirect_back_or_default('/callc/main') && (return false)
    else
      file = session[:file].force_encoding('UTF-8')
      sep = params[:custom].to_i > 0 ? (!params[:sepn].to_s.blank? ? params[:sepn].to_s : ';') : params[:sepn2].to_s
      arr = file.split("\n")
      @fl = []
      5.times { |num| @fl[num] = arr[num].to_s.split(sep) }
      if  @fl[0].size.to_i < params[:min_collum_size].to_i
        @notice = _('Not_enough_columns_check_csv_separators')
      end
      render layout: false
    end
  end

  def callback_settings
    unless current_user.usertype == 'admin'
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end

    @page_title = _('Callback_settings')
    @page_icon = 'cog.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Callback#Callback_Settings'
    @servers = Server.order('id ASC').all
    @ivrs = Ivr.order('name ASC').all
  end

  def callback_settings_update
    # WEB Callback

    Confline.set_value('CB_Active', params[:cb_active].to_i)
    #      update_confline("CB_Temp_Dir", params[:cb_temp_dir])
    #      update_confline("CB_Spool_Dir", params[:cb_spool_dir])

    max_retries = params[:cb_maxretries]
    if max_retries.to_i >= 0 && max_retries.is_i?
      Confline.set_value('CB_MaxRetries', max_retries)
    else
      error = 1
      flash[:notice] = _('Callback_max_retries')
      Confline.set_value('CB_MaxRetries', '0')
    end

    retry_time = params[:cb_retrytime]
    if retry_time.to_i >= 0 && retry_time.is_i?
      Confline.set_value('CB_RetryTime', retry_time)
    else
      error = 1
      flash[:notice] = _('Callback_retry_time')
      Confline.set_value('CB_RetryTime', '0')
    end

    wait_time = params[:cb_waittime]
    if wait_time.to_i >= 0 && wait_time.is_i?
      Confline.set_value('CB_WaitTime', wait_time)
    else
      error = 1
      flash[:notice] = _('Callback_wait_time')
      Confline.set_value('CB_WaitTime', '0')
    end

    Confline.set_value('Web_Callback_Server', params[:web_callback_server])
    Confline.set_value('Busy_IVR', params[:busy_ivr].to_i) if params[:busy_ivr]
    Confline.set_value('Failed_IVR', params[:failed_ivr].to_i) if params[:failed_ivr]
    Confline.set_value('Callback_legB_CID', params[:CID]['legB'], 0) if params[:CID] and params[:CID].key? 'legB'
    Confline.set_value('Callback_legA_CID', params[:CID]['legA'], 0) if params[:CID] and params[:CID].key? 'legA'
    Confline.set_value2('Callback_legB_CID', params[:legB_send_custom])
    Confline.set_value2('Callback_legA_CID', params[:legA_send_custom])

    if (params[:email_callback_pop3_server] || params[:email_callback_login])
      if params[:email_callback_pop3_server] != params[:email_pop3_server]
        Confline.set_value('Email_Callback_Pop3_Server', params[:email_callback_pop3_server])
        Confline.set_value('Email_Callback_Login', params[:email_callback_login])
        Confline.set_value('Email_Callback_Password', params[:email_callback_password])
      else
        if params[:email_callback_login] != params[:email_login]
          Confline.set_value('Email_Callback_Pop3_Server', params[:email_callback_pop3_server])
          Confline.set_value('Email_Callback_Login', params[:email_callback_login])
          Confline.set_value('Email_Callback_Password', params[:email_callback_password])
        else
          error = 1
          flash[:notice] = _('Cannot_duplicate_email_callback_server')
        end
      end
    end

    renew_session(current_user)
    if error.to_i == 0
      flash[:status] = _('Callback_settings_saved')
    end

    if params[:busy_ivr] || params[:failed_ivr]
      begin
        Server.where(server_type: 'asterisk').each { |server| server.ami_cmd('mor reload') }
        redirect_to(action: 'callback_settings') && (return false)
      rescue => exception
        flash[:notice] = exception.to_s
        redirect_to(action: 'callback_settings') && (return false)
      end
    end

    redirect_to(action: 'callback_settings') && (return false)
  end

  def generate_hash
    @page_title = _('Generate_hash')
    if admin?
      @api_link = params[:link].to_s
      if not @api_link.blank?
        @query_values = Hash.new
        begin
          CGI::parse(URI.parse(@api_link).query).each { |key, value| @query_values[key.to_sym] = value[0] }
          @query_values[:api_path] = URI.parse(@api_link).path
          flash[:notice] = nil
        rescue
          flash[:notice] = _('failed_to_parse_uri') + ' ' + @api_link
        end

        if @query_values[:api_path].to_s.include?('conflines_update')
          @query_values[:u] = User.where(id: 0).first.try(:username)
        end

        # find api method name from api path
        api_action = @query_values.present? ? @query_values[:api_path].to_s.split('/').last : ''
        dummy, ret, @hash_param_order = MorApi.hash_checking(@query_values, dummy, api_action)

        @user_not_found = ret[:no_user]

        if ret[:key].blank?
          flash[:notice] = _('api_must_have_secret_key')
        else
          @api_secret_key = ret[:key]
          @system_hash = ret[:system_hash]
        end
      end
    else
      dont_be_so_smart
      redirect_to :root
    end
  end

  def ccl_settings
    if !ccl_active?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    @page_title = _('CCL_Settings')
    @page_icon = 'cog.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/'

    unless admin?
      redirect_to(action: :main) && (return false)
    end

    @servers = Server.where(server_type: 'asterisk')

  end

  def ccl_settings_update
    if !ccl_active?
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
    if params[:indirect].to_i == 1
      if !params[:s_id].blank?
        Confline.set_value('Default_asterisk_server', params[:s_id], current_user.get_corrected_owner_id)
        flash[:status] = _('Settings_saved')
        redirect_to action: :ccl_settings
      else
        flash[:notice] = _('Update_failed')
        redirect_to(action: :ccl_settings) && (return false)
      end
    else
      redirect_to(action: :main) && (return false)
    end
  end

  def background_tasks
    @page_title = _('Background_tasks')
    @page_icon = 'cog.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Background_Tasks'

    clean_params = params.to_unsafe_h.symbolize_keys.reject { |key,_| [:controller, :action].member? key }
    @options = Hash.new.merge(clean_params)
    @options[:page] = 1 if @options[:page].blank?
    @options[:order_by] = 'created_at' if @options[:order_by].blank? # #9683 "CASE status when 'IN PROGRESS' then 1 END"
    @options[:order_desc] = 1 if @options[:order_desc].blank?

    # Only real column names (the old code put the parameter straight into SQL).
    @options[:order_by] = 'created_at' unless BackgroundTask.column_names.include?(@options[:order_by].to_s)
    order_by = @options[:order_by] + ' ' + ['ASC','DESC'][@options[:order_desc].to_i]
    @tasks_all = BackgroundTask.order(order_by).all

    page_limit = session[:items_per_page] || 50
    page_offset = page_limit.to_i * (@options[:page].to_i - 1)

    @tasks = @tasks_all[page_offset, page_limit].to_a
    @total_pages = (@tasks_all.size / page_limit.to_d).ceil

    # pagination fix if last element deleted on the last page or page in params is higher than total
    if not @total_pages.zero? and @total_pages < @options[:page].to_i
      @options[:page] = @total_pages
      redirect_to(action: 'background_tasks', params: @options) && (return false)
    end

    @show_delete = Proc.new { |task| %w[DONE WAITING].member? task.status }
    @show_restart = Proc.new { |task| %w[DONE FAILED].member? task.status }
    @nice_task = Proc.new do |task|
      case task.task_id
      when 1; _('Rerating')
      when 2; _('Archive_Old_Calls')
      when 3, 5; _('Generating_invoice')
      when 4, 6; _('Recalculating_invoice')
      when 7; _('CDR_Export')
      when 8 then _('CDR_Dispute')
      else _('Unknown')
      end
    end
  end

  def task_delete
    task = BackgroundTask.find(params[:id])
    task.destroy
    new_params = params.to_unsafe_h.symbolize_keys.reject { |key,_| [:id, :controller, :action].member? key }
    flash[:status] = _('task_deleted')
    redirect_to action: 'background_tasks', params: new_params
  end

  def task_restart
    task = BackgroundTask.find(params[:id])
    unless BackgroundTask.available?(task.task_id)
      flash[:notice] = BackgroundTask.not_available_message(task.task_id)
      new_params = params.to_unsafe_h.symbolize_keys.reject { |key, _| [:id, :controller, :action].member? key }
      redirect_to(action: 'background_tasks', params: new_params) && (return false)
    end
    update_status = task.update(status: 'WAITING', percent_completed: 0,
      expected_to_finish_at: nil, finished_at: nil)

    new_params = params.to_unsafe_h.symbolize_keys.reject { |key, _| [:id, :controller, :action].member? key }

    if update_status
      # Execute script when restarting invoices task
      case task.task_id.to_i
      when 5
        system('/usr/local/mor/mor_invoices elasticsearch &')
      when 6
        system('/usr/local/mor/mor_invoices recalculate elasticsearch &')
      else
      end
      flash[:status] = _('task_restarted')
    else
      flash[:notice] = _('task_not_restarted')
    end

    redirect_to action: 'background_tasks', params: new_params
  end

  # ================= PRIVATE ==================

  private

  def find_user
    @user = User.find_by(id: params[:user])
    return if @user.present?

    flash[:notice] = _('User_was_not_found')
    redirect_to(action: :index) && (return false)
  end

  # if user wants to enable api key MUST enter at least 6 symbol key. if he disables api
  # he may set valid api(at least 6 symbols) or not set at all
  #
  # *params*
  # <tt>allow</tt> - true or false depending on what user wants
  # <tt>key</tt> - secret api key
  # *return*
  # true if invalid or false if valid

  def invalid_api_params?(allow_api, key)
    if allow_api
      key.to_s.length < 6
    else
      (1...6).include?(key.to_s.length)
    end
  end

  def validate_range(value, min, max, min_def = nil, max_def = nil)
    min_def = min.to_d unless min_def
    max_def = max.to_d unless max_def
    value = min_def if value.to_d < min.to_d
    value = max_def if value.to_d > max.to_d

    return value
  end

  def direction_by_dst(dst)
    sql = 'SELECT directions.name AS direction_name, destinationgroups.name AS destinationgroup_name ' +
          'FROM directions JOIN destinations ON directions.code = destinations.direction_code ' +
          'LEFT JOIN destinationgroups ON destinations.destinationgroup_id = destinationgroups.id ' +
          "WHERE  destinations.prefix=SUBSTRING('#{dst}', 1, LENGTH(destinations.prefix)) " +
          'ORDER BY LENGTH(destinations.prefix) DESC LIMIT 1'
    res = ActiveRecord::Base.connection.select_all(sql)
    array = [_('Unknown'), _('Unknown')]

    if res && res[0]
      array[0] = res[0]['direction_name'] if res[0]['direction_name'].present?
      array[1] = res[0]['destinationgroup_name'] if res[0]['destinationgroup_name'].present?
    end

    return array
  end

  def check_callback_addon
    unless callback_active?
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def pbx_function_delete_extline(dialplan)
    Extline.where(['exten = ? AND context = ?', dialplan.data2, dialplan.generate_context]).delete_all
  end

  def pbx_function_configure_extline(dialplan)
    pbx_function = dialplan.pbxfunction
    context = dialplan.generate_context
    data_column = dialplan.data2
    pbx_pool_id = dialplan.pbx_pool_id.to_i
    ivr_id = dialplan.data7.to_i
    priority = 0

    Extline.mcreate(context, priority += 1, 'Set', "MOR_DP_ID=#{dialplan.id}", data_column, 0)
    if pbx_function.extension.to_s == 'dial_local'
      ivr_sound_file = IvrSoundFile.find_by(id: dialplan.sound_file_id.to_i)
      Extline.mcreate(context, priority += 1, 'Set', 'MOR_BILLING=', data_column, 0)
      if ivr_sound_file
        ivr_sound_file_path = "mor/ivr_voices/#{ivr_sound_file.ivr_voice.voice}/#{ivr_sound_file.path.to_s.sub(/\..*/, '')}"
        Extline.mcreate(context, priority += 1, 'Set', "_MOR_PBXFUNC_SOUND=#{ivr_sound_file_path}", data_column, 0)
      end
      if pbx_pool_id != 1
        Extline.mcreate(context, priority += 1, 'Set', "MOR_PBX_POOL_ID=#{pbx_pool_id}", data_column, 0)
      end
      Extline.mcreate(context, priority += 1, 'Set', "MOR_DIAL_LOCAL_IVR=ivr_block#{ivr_id}", data_column, 0) if ivr_id != 0
    end
    Extline.mcreate(context, priority += 1, 'Goto', pbx_function.context.to_s + '|' + pbx_function.extension.to_s + '|' + pbx_function.priority.to_s, data_column, 0)
  end

  def sanitize_filename(file_name)
    # get only the filename, not the whole path (from IE)
    just_filename = File.basename(file_name)
    # replace all none alphanumeric, underscore or perioids with underscore
    just_filename.gsub(/[^\w\.\_]/, '_')
  end

  def create_call_file(acc, src, dst)
    if Confline.get_value('CB_Active') == '0'
      flash[:notice] = _('Callback_is_disabled')
      (redirect_to :root) && (return false)
    end

    cb_max_retries = Confline.get_value('CB_MaxRetries')
    cb_retry_time = Confline.get_value('CB_RetryTime')
    cb_wait_time = Confline.get_value('CB_WaitTime')

    if dst.length > 0
      # call directly
      cf = "Channel: Local/#{src}@mor_cb_src/n\nMaxRetries: #{cb_max_retries}\nRetryTime: #{cb_retry_time}\nWaitTime: #{cb_wait_time}\nAccount: #{acc}\nContext: mor_cb_dst\nExtension: #{dst}\nPriority: 1\n"
    else
      # ask destination
      cf = "Channel: Local/#{src}@mor_cb_src/n\nMaxRetries: #{cb_max_retries}\nRetryTime: #{cb_retry_time}\nWaitTime: #{cb_wait_time}\nAccount: #{acc}\nContext: mor_cb_dst_ask\nExtension: 123\nPriority: 1\n"
    end

    file_name = 'mor_cf_' + acc.to_s + '-' + src.to_s + '-' + dst.to_s
    tmp_file = Confline.get_value('CB_Temp_Dir') + '/' + file_name
    spool_file = Confline.get_value('CB_Spool_Dir') + '/' + file_name

    # create file
    fout = File.open(tmp_file, 'w')
    fout.puts cf
    fout.close

    # activate filep
    File.rename(tmp_file, spool_file)

    # if rename fails on cross-filesystem link - we need to catch this and copy the file
  end

  def reconfigure_voicemail(action, old_action, old_server_ext, new_server_ext, old_local_ext, new_local_ext, device_id)
    device = Device.where(id: device_id).first if device_id

    # --------------------------- VM Put ------------------------------
    # extensions_mor.conf
    # [mor_voicemail]
    # switch => Realtime/mor_voicemail@realtime_ext

    action_eq = action == 1
    if old_action == 1
      if action_eq
        new_ext = new_server_ext
        old_ext = old_server_ext
      else
        new_ext = new_local_ext
        old_ext = old_server_ext
      end
    else
      if action_eq
        new_ext = new_server_ext
        old_ext = old_local_ext
      else
        new_ext = new_local_ext
        old_ext = old_local_ext
      end
    end

    # update pbx pool
    Extline.where('context LIKE ? AND context LIKE ? AND exten = ?', '%mor_local%', '%pool%', old_ext).update_all(exten: new_ext)

    # delete old configuration for mor_voicemail context
    Extline.delete_all(context: 'mor_voicemail')
    default_context = 'mor_voicemail'
    configure_voicemail_extlines(device, default_context, action, new_server_ext, '#${EXTEN}', '_X.', false, 'VoiceMail', '${EXTEN}|${MOR_VM}')

    # --------------------------- VM Retrieve ------------------------------
    # delete old configuration
    Extline.delete_all(["exten = '#{old_ext}' AND context = 'mor_local'"])
    configure_extlines(device, action_eq, new_server_ext, new_local_ext)
  end

  def configure_voicemail_extlines(device, default_context, action, new_server_ext, mor_ext, new_local_ext, agi, voicemail_string, ext_string)
    priority = agi ? 2 : 1
    Extline.mcreate(default_context, 1, 'AGI', 'mor_acc2user', new_local_ext, 0) if agi
    if action == 1
      # VM is on separate server
      Extline.mcreate(default_context, priority, 'Dial', "#{device.device_type}/#{device.name}/#{new_server_ext}" + mor_ext, new_local_ext, 0)
    else
      # VM is on local Asterisk server server
      Extline.mcreate(default_context, priority, voicemail_string, ext_string, new_local_ext, 0)
    end

    Extline.mcreate(default_context, priority + 1, 'Hangup', '', new_local_ext, 0)
  end

  def configure_extlines(device, action, new_server_ext, new_local_ext)
    new_ext = action ? new_server_ext : new_local_ext
    Extline.mcreate('mor_local', 1, 'AGI', 'mor_acc2user', new_ext, 0)
    if action
      # VM is on separate server
      Extline.mcreate('mor_local', 2, 'Dial', "#{device.device_type}/#{device.name}/#{new_ext}" + '#${MOR_EXT}', new_ext, 0)
    else
      # VM is on local Asterisk server server
      Extline.mcreate('mor_local', 2, 'VoiceMailMain', 's${MOR_EXT}', new_ext, 0)
    end
    Extline.mcreate('mor_local', 2 + 1, 'Hangup', '', new_ext, 0)
  end

  # Updates tax for all users. If cardgroups has no tax - new tax is created.
  # <tt>tax</tt> - hash containing tax values, names and enabled/disabled flag.
  # <tt>owner</tt> - users owner_id
  # Updates tax for all cardgroups. If cardgroups has no tax - new tax is created.
  # <tt>tax</tt> - hash containing tax values, names and enabled/disabled flag.

  def find_location_rule
    @rule = Locationrule.where(id: params[:id]).first

    unless @rule
      flash[:notice]=_('Location_rule_was_not_found')
      redirect_to(action: :localization) && (return false)
    end

    check_location_rule_owner
  end

  def find_dialplan
    @dialplan = Dialplan.where(id: params[:id]).first

    unless @dialplan
      flash[:notice] = _('Dialplan_was_not_found')
      redirect_to(action: :pbx_functions) && (return false)
    end
    current_user.id = current_user.correct_id
    unless @dialplan.user_id.to_i == current_user.id.to_i
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def find_location
    @location = Location.where(id: params[:id]).first
    unless @location
      flash[:notice] = _('Location_was_not_found')
      redirect_to(action: :localization) && (return false)
    end
    check_location_owner
  end

  def check_location_owner
    unless @location.user_id == correct_owner_id
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def check_location_rule_owner
    unless @rule.location && @rule.location.user_id == correct_owner_id
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def call_tracing_user_find_user
    return false unless params[:reseller_user].to_i > 0 || params[:user]
    current_user_id = current_user.id.to_i
    if admin? || accountant?
      if params[:reseller_user] && params[:reseller_user].to_i > 0
        User.includes([:tariff, :devices, :lcr]).where(id: params[:reseller_user].to_i).first
      else
        User.includes([:tariff, :devices, :lcr]).where(id: params[:user]).first
      end
    else
      if current_user_id == params[:user].to_i
        User.includes([:tariff, :devices, :lcr]).where(id: params[:user]).first
      else
        User.includes([:tariff, :devices, :lcr]).where(id: params[:user], owner_id: current_user_id).first
      end
    end
  end

  def call_tracing_device_find_user
    return false if params[:user].blank?
    current_user_id = current_user.id.to_i
    if admin? || accountant?
      User.includes([:tariff, :devices, :lcr]).where(id: params[:user]).first
    else
      if current_user_id == params[:user].to_i
        User.includes([:tariff, :devices, :lcr]).where(id: params[:user]).first
      else
        User.includes([:tariff, :devices, :lcr]).where(id: params[:user], owner_id: current_user_id).first
      end
    end
  end

  def set_valid_page_limit(field, limit, user)
    # required parameters:
    # field - expected values "Prepaid_Invoice_page_limit", "Invoice_page_limit".
    # limit - page limit. gots to be integer at least as smal as default page limit. if to small or smth else was passed set to default page limit
    # user - user id, gots to be integer. 0 for admin, 1 or more for others. theres no way to pretend that user id might be default in case it isn't valid
    default_page_limit = 1
    limit = limit.to_i < default_page_limit ? default_page_limit : limit.to_i
    Confline.set_value(field, limit, user)
  end

  def admin_only
    unless admin?
      flash[:notice] = _('Dont_be_so_smart')
      redirect_to(:root) && (return false)
    end
  end

  def test_email_admin_only
    unless admin? || reseller?
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      redirect_to(:root) && (return false)
    end
  end

  def pg_addon
    unless payment_gateway_active?
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def check_pbx_addon
    if !pbx_active?
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      redirect_to(:root) && (return false)
    end
  end

  def disable_xss_protection
    # Disabling this is probably not a good idea,
    # but the header causes Chrome to choke when being
    # redirected back after a submit and the page contains an iframe.
    response.headers['X-XSS-Protection'] = '0'
  end

  def pbx_functions_page_params
    current_user.id = current_user.correct_id
    @pbx_functions_size = current_user.pbx_functions_size
    @total_pages = (@pbx_functions_size.to_d / session[:items_per_page].to_d).ceil
    @options[:page] = params[:page].to_i if params[:page]
    options_page = @options[:page].to_i
    @options[:page] = if options_page <= 1
                        1
                      elsif options_page > @total_pages
                        @total_pages
                      end

    @fpage = ((@options[:page] - 1) * session[:items_per_page]).to_i
  end

  def copy_file(directory, name = params[:file].original_filename)
    if params[:file].present?
      path = File.join(directory, name)
      File.open(path, 'wb') { |file| file.write(params[:file].read) }
    end
  end

  def set_logo(params_logo, user_id)
    file, notice = [params_logo, '']

    if file.size > 0
      if file.size < 102400
        filename = sanitize_filename(file.original_filename)
        ext = filename.split('.').last.downcase

        if %w[jpg jpeg png gif].include?(ext)
          filename = 'logo_' + user_id.to_s + '.' + ext
          File.open(Actual_Dir + '/public/images/logo/' + filename, 'wb') do |file|
            file.write(params_logo.read)
          end

          update_confline('Logo_Picture', 'logo/' + filename.to_s, user_id)
          user = User.find(user_id)
          renew_session(user)
        else
          notice = _('Not_a_picture')
        end
      else
        notice = _('Logo_to_big_max_size_100kb')
      end
    else
      notice = _('Zero_size_file')
    end

    notice
  end

  def set_step_and_titles(title, last_step_name)
    @page_icon = 'excel.png'
    @step = params[:step] ? params[:step].to_i : 1

    @step_name =  case @step
                  when 1
                    _('File_upload')
                  when 2
                    _('Column_assignment')
                  when 3
                    _('Column_confirmation')
                  when 4
                    last_step_name
                  end
    @sep, @dec = Application.nice_action_session_csv(params, session, correct_owner_id)
    @page_title = title + '&nbsp;&nbsp;&nbsp;-&nbsp;&nbsp;&nbsp;' + _('Step') + ': ' + @step.to_s +
      '&nbsp;&nbsp;&nbsp;-&nbsp;&nbsp;&nbsp;' + @step_name
  end

  def set_include(session_name)
    @include = session[session_name] && (session[session_name] == 1) ? 1 : 0
  end

  def update_invoice_xlsx_conflines(update_balance_line_values)
    invoice_cells = invoice_xlsx_cells_names

    if update_balance_line_values
      invoice_cells.push('inv_debt', 'inv_debt_tax', 'inv_total_amount_due')
    end

    cell_values = []
    flash[:notice] = ''
    invoice_cells.each { |name_of_cell| cell_values << params[name_of_cell.to_sym].to_s.upcase.strip }
    array_without_empty_values = cell_values.reject(&:empty?)

    if array_without_empty_values.uniq.length != array_without_empty_values.length
      flash[:notice] = _('duplicate_value_in_cell_address_field')
    else
      invoice_cells.each do |cell_name|
        param_of_cell = params[cell_name.to_sym]
        full_cell_name = 'Cell_x6_' + cell_name
        session_user_id = session[:user_id]

        if !param_of_cell.present?
          update_confline(full_cell_name, '', session_user_id)
        elsif param_of_cell =~ /^([a-zA-Z]+\d+\s*)$/
          update_confline(full_cell_name, param_of_cell.to_s.upcase.strip, session_user_id)
        else
          flash[:notice] = _('value_does_not_match_cell_address_format')
        end
      end
    end

    flash[:notice]
  end

  def create_invoice_templates_folder
    if !File.directory?('public/invoice_templates')
      system('mkdir /home/mor/public/invoice_templates')
      system('chmod 777 -R /home/mor/public/invoice_templates')
    end
  end

  def delete_generated_invoice_xlsx_files(user_id)
    numbers = Invoice.invoice_numbers_by_owner_id(user_id).map { |number| "/tmp/mor/invoices/#{number}.{xlsx,pdf}" }
    numbers.in_groups_of(20, false) do |numbers_group|
      `rm -rf #{numbers_group.join(' ')}`
    end
  end

  def acc_can_read_recordings?
    return if accountant_can_read?('recordings_manage')
    not_authorized
  end

  def acc_can_write_recordings?
    return if accountant_can_write?('recordings_manage')
    not_authorized
  end

  def acc_can_read_payments?
    return if (accountant_can_read?('payments_manage') && accountant_can_write?('see_financial_data'))
    not_authorized
  end

  def acc_can_write_payments?
    return if (accountant_can_write?('payments_manage') && accountant_can_write?('see_financial_data'))
    not_authorized
  end

  def options_for_data_import
    {
      current_user: corrected_current_user,
      include: @include.to_i,
      file: session[:file],
      sep: @sep,
      session: session
    }
  end

  def save_invoice_number(start_value)
    error = 0
    # Invoice number must be a positive integer
    if start_value < 0
      flash[:notice] = _('Invoice_number_must_be_a_positive_integer')
      error = 1
    else
      start_value = '' if (start_value == 0)
      Confline.set_value('Start_value_for_Invoice_numbers', start_value, session[:user_id])
    end
    error
  end
end
