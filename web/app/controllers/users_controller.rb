# Users managing.
class UsersController < ApplicationController
  layout 'callc'

  include SqlExport

  before_action :check_post_method, only: [
      :destroy, :create, :update, :update_personal_details, :user_custom_rate_add_new, :disable_pbx, :enable_pbx,
      :carrier_create, :carrier_update
  ]

  before_action :authorize, except: [:daily_actions]
  before_action :check_localization, except: [:daily_actions, :gdpr_agreed_user_details]

  before_action do |method|
    view = [:list, :index, :reseller_users, :show, :edit, :custom_rates, :user_acustrates,
            :default_user, :gdpr_agreed_user_details]
    edit = [:new, :create, :update, :destroy, :hide, :user_acustrates_full, :user_custom_rate_add_new,
            :user_delete_custom_rate, :artg_destroy, :ard_manage, :user_ard_time_edit,
            :user_custom_rate_update, :user_custom_rate_update, :user_custom_rate_delete, :default_user_update,
            :disable_pbx, :enable_pbx]
    allow_read, allow_edit = method.check_read_write_permission(view, edit, {role: 'accountant',
      right: :acc_user_manage, ignore: true})
    method.instance_variable_set :@allow_read, allow_read
    method.instance_variable_set :@allow_edit, allow_edit
    true
  end

  before_action do |method|
    view = [:user_custom_rate_add, :custom_rates, :user_acustrates_full, :user_acustrates, :ard_manage,
            :user_ard_time_edit, :user_delete_custom_rate, :artg_destroy, :user_custom_rate_delete,
            :user_custom_rate_update]
    edit = [:user_custom_rate_add, :user_acustrates_full, :user_acustrates, :ard_manage, :user_ard_time_edit,
            :user_delete_custom_rate, :artg_destroy, :user_custom_rate_delete, :user_custom_rate_update]
    allow_read, allow_edit = method.check_read_write_permission(view, edit,
                                                    {role: 'accountant', right: :acc_user_create_opt_4, ignore: true})
    method.instance_variable_set :@allow_read_custrate, allow_read
    method.instance_variable_set :@allow_edit_custrate, allow_edit
  end

  before_action :authorize_admin, only: [:users_postpaid_and_allowed_loss_calls, :default_user_errors_list]
  before_action :redirect_to_personal_details, only: [:edit]
  before_action :find_user, only: [
      :update, :device_group_create, :device_groups, :device_group_new, :custom_rates, :user_custom_rate_add_new,
      :user_acustrates_full, :edit, :gdpr_agreed_user_details, :statement_of_account, :statement_of_account_download,
      :statement_of_account_send_email, :check_pbx_server, :carriers_list, :carrier_delete, :carrier_new,
      :carrier_create, :carrier_update, :carrier_edit
  ]
  before_action :find_user_from_session, only: [:update_personal_details, :personal_details]
  before_action :find_devicegroup, only: [:device_group_delete, :device_group_update, :device_group_edit]
  before_action :find_customrate, only: [:user_delete_custom_rate, :artg_destroy, :ard_manage, :user_ard_time_edit,
    :user_acustrates, :user_custom_rate_add]
  before_action :find_ard, only: [:user_custom_rate_delete, :user_custom_rate_update]
  before_action :find_ard_all, only: [:artg_destroy, :user_ard_time_edit, :user_acustrates]
  before_action :check_params, only: [:create, :update, :default_user_update]
  before_action :check_with_integrity, only: [:edit, :list, :new, :default_user,
    :users_postpaid_and_allowed_loss_calls, :default_user_errors_list]
  before_action :find_responsible_accountants, only: [:edit, :default_user, :new, :create, :update]
  before_action :check_rs_user_count, only: [:new, :create], if: ->{ reseller_users_restriction }
  before_action :check_selected_rs_user_count, only: [:update], if: ->{ not reseller_pro_active? }
  before_action :number_separator, only: [:edit, :update]
  before_action :default_blacklist_thresholds_and_lcrs, :strip_params, only: [
      :new, :edit, :create, :update, :default_user, :default_user_update
  ]
  before_action :check_blacklists, only: [:new, :create, :edit, :update, :default_user, :default_user_update]
  before_action :authorize_soa,
                only: [:statement_of_account, :statement_of_account_download, :statement_of_account_send_email]
  before_action :check_pbx_server, only: [:carriers_list, :carrier_new, :carrier_edit, :carrier_delete]
  before_action :acc_can_read?, if: :accountant?, only: %i[device_groups device_group_edit device_group_update device_group_delete device_group_new device_group_create]
  before_action :acc_can_write?, if: :accountant?, only: %i[device_group_update device_group_delete device_group_new device_group_create]

  def statement_of_account
    @page_title = "#{_('Statement_of_Account')}: #{@user.nice_name}"
    @page_icon = 'view_money.png'
    @show_currency_selector = 1
    @options = {searching: params[:search_pressed] || session[:soa_search_on]}
    @options.reverse_merge!(session[:soa_search]) if session[:soa_search].present?

    change_date
    @options[:searching] = false if flash[:notice] == _('Date_from_greater_thant_date_till')
    @user.soa_invoice_options(@options, params)

    if params[:clear]
      change_date_to_present
      @options.merge!(searching: false, invoice_sent: 1, invoice_paid: 0, invoice_hidden: 0, invoice_type: 1, hide_payment_type_subscription: 0)
      session[:soa_search_on] = false
    else
      session[:soa_search_on] = true
    end

    @options[:show_clear] = @options[:searching] || search_not_for_today
    session[:soa_search] = @options

    if @options[:searching]
      @soa_data = @user.statement_of_account_data(session_from_datetime_no_timezone, session_till_datetime_no_timezone, session[:show_currency], session[:soa_search])
    end
  end

  def statement_of_account_download
    unless session[:soa_search_on]
      flash[:notice] = _('Statement_of_Account_period_not_selected')
      redirect_to(action: :statement_of_account, id: @user.id) && (return false)
    end

    generated_soa_pdf, soa_pdf_filename = @user.statement_of_account_pdf(session_from_datetime_no_timezone, session_till_datetime_no_timezone, session[:show_currency], session[:soa_search])
    send_data(generated_soa_pdf.render, filename: soa_pdf_filename, type: 'application/pdf')
  end

  def statement_of_account_send_email
    unless session[:soa_search_on]
      flash[:notice] = _('Statement_of_Account_period_not_selected')
      redirect_to(action: :statement_of_account, id: @user.id) && (return false)
    end

    status = @user.statement_of_account_send_email(session_from_datetime_no_timezone, session_till_datetime_no_timezone, @user.currency.name.upcase, session[:soa_search])

    if status[:error].present?
      flash[:notice] = status[:error]
    else
      flash[:status] = _('Statement_of_Account_email_was_successfully_sent_to_User')
    end

    redirect_to(action: :statement_of_account, id: @user.id) && (return false)
  end

  def list
    @page_title = _('Users')
    @page_icon = 'vcard.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Users'
    @default_currency = Currency.first.try(:name)
    @roles = Role.where(["name !='guest' AND name !='admin'"])

    @options = default_user_options(session[:user_list_stats], true).merge(hidden_users: 0)
    acc_show_assigned_users = accountant? && current_user.show_only_assigned_users == 1 ? current_user_id : -1

    users, @search = User.users_for_users_list(@options, correct_owner_id, reseller_active?, reseller_pro_active?, acc_show_assigned_users)

    users_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM (#{users.to_sql}) AS subquery").first.first

    if reseller_users_restriction
      users_count = (users_count > 2) ? 2 : users_count
    end

    # page params
    fpage, @total_pages, @options = Application.pages_validator(session, @options, users_count)

    @users = users.order(@options[:order])

    items_per_page = session[:items_per_page].to_i
    if reseller_users_restriction
      @users = @users.limit(2)
      @users = @users[fpage...(items_per_page + fpage)].to_a
    else
      @users = @users.limit("#{fpage}, #{items_per_page}").to_a
      # Device count per user for the Devices(N) button, in one query instead of one per row
      @device_counts = Device.where(user_id: @users.map(&:id), hide_from_user: 0)
        .where("devices.accountcode != 0 and devices.name not like 'mor_server_%'").group(:user_id).count
    end

    # Mapping accountants with appointed users
    @responsible_accountants = User.responsible_acc_for_list

    session[:user_list_stats] = @options
  end

  def reseller_users
    @page_title = _('Reseller_users')
    @page_icon = 'vcard.png'

    @reseller = User.where(id: params[:id]).first if params[:id].to_i > 0
    unless @reseller
      flash[:notice] = _('Not_found')
      redirect_to(controller: 'stats', action: 'resellers') && (return false)
    end

    @users = @reseller.reseller_users(reseller_active?, reseller_pro_active?)
  end

  def hidden
    @page_title = _('Hidden_users')
    @page_icon = 'vcard.png'
    @default_currency = Currency.first.try(:name)
    @roles = Role.where(["name !='guest'"])
    acc_show_assigned_users = accountant? && current_user.show_only_assigned_users == 1 ? current_user_id : -1

    @options = default_user_options(session[:user_hiden_stats], true).merge(hidden_users: 1)

    users, @search = User.users_for_users_list(@options, correct_owner_id, reseller_active?, reseller_pro_active?, acc_show_assigned_users)
    users_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM (#{users.to_sql}) AS subquery").first.first

    if reseller_users_restriction
      users_count = (users_count > 2) ? 2 : users_count
    end

    # page params
    fpage, @total_pages, @options = Application.pages_validator(session, @options, users_count)

    @users = users.order(@options[:order])

    items_per_page = session[:items_per_page].to_i
    if reseller_users_restriction
      @users = @users.limit(2)
      @users = @users[fpage...(items_per_page + fpage)].to_a
    else
      @users = @users.limit("#{fpage}, #{items_per_page}").to_a
      # Device count per user for the Devices(N) button, in one query instead of one per row
      @device_counts = Device.where(user_id: @users.map(&:id), hide_from_user: 0)
        .where("devices.accountcode != 0 and devices.name not like 'mor_server_%'").group(:user_id).count
    end

    # Mapping accountants with appointed users
    @responsible_accountants = User.responsible_acc_for_list
    session[:user_hiden_stats] = @options
  end

  def hide
    user = User.where(id: params[:id]).first
    if user.blank? || user.id == 0
      flash[:notice] = _('User_was_not_found')
      redirect_to(action: 'list') && (return false)
    end

    if user.toggle_hidden == 1
      flash[:status] = _('User_hidden') + ': ' + nice_user(user)
      redirect_to(action: 'hidden')
    else
      flash[:status] = _('User_unhidden') + ': ' + nice_user(user)
      redirect_to action: 'list'
    end
  end

  def enable_pbx
    user = User.where(id: params[:id]).first
    response = ''
    if user.blank? || user.id == 0 || !user.is_pbx?
      flash[:notice] = _('User_was_not_found')
      redirect_to(action: 'list') && (return false)
    end

    server = Server.where(id: user.pbx_server_id).first
    command = '/usr/sbin/sup crossbar_maintenance enable_account ' + user.pbx_acc_id.to_s

    response = server.run_ssh_command command if server.present?

    if response.include?('ok')
      flash[:status] = _('User_enabled_on_pbx_server') + ': ' + nice_user(user)
      user.is_pbx_enabled = 1
      user.save
    else
      flash[:notice] = _('User_was_not_enabled_on_pbx_server') + ': ' + nice_user(user)
    end
    redirect_to action: :list
  end

  def disable_pbx
    user = User.where(id: params[:id]).first
    response = ''
    if user.blank? || user.id == 0 || !user.is_pbx?
      flash[:notice] = _('User_was_not_found')
      redirect_to(action: 'list') && (return false)
    end

    server = Server.where(id: user.pbx_server_id).first
    command = '/usr/sbin/sup crossbar_maintenance disable_account ' + user.pbx_acc_id.to_s

    response = server.run_ssh_command command if server.present?

    response = server.run_ssh_command command
    if response.include?('ok')
      flash[:status] = _('User_disable_on_pbx_server') + ': ' + nice_user(user)
      user.is_pbx_enabled = 0
      user.save
    else
      flash[:notice] = _('User_was_not_disabled_on_pbx_server') + ': ' + nice_user(user)
    end
    redirect_to action: :list
  end

  def show
    @user = User.where(id: params[:id]).first
  end

  def new
    @page_title = _('New_user')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/User_Details'

    check_for_accountant_create_user
    find_lcrs
    @groups = AccGroup.where(group_type: 'accountant')
    @groups_resellers = AccGroup.where(group_type: 'reseller')
    @groups_simple_user = SimpleUserGroup.where("id = 0 OR owner_id = #{corrected_user_id}")
    owner = (accountant? ? 0 : session[:user_id])

    cond = " AND (purpose = 'user' OR purpose = 'user_wholesale' OR purpose = 'user_by_provider') "

    @tariffs = Tariff.where("owner_id = '#{owner}' #{cond} ").order('purpose ASC, name ASC')

    @countries = Direction.order(:name)

    @user, @address, @tax, @default_country_id = Confline.new_user_defaults(owner)

    if @lcrs.empty? && allow_manage_providers? && !partner?
      flash[:notice] = _('No_lcrs_found_user_not_functional')
      redirect_to(action: 'list') && (return false)
    end

    if @tariffs.empty?
      flash[:notice] = _('No_tariffs_found_user_not_functional')
      redirect_to(action: 'list') && (return false)
    end

    @user.assign_attributes(agreement_date: Time.now.to_fs(:db),
                            owner_id: owner,
                            tax: @tax,
                            address: @address,
                            agreement_number: next_agreement_number,
                            recording_enabled: Confline.get_value('Default_User_recording_enabled').to_i)
    @user.change_warning_balance_currency
    @i = @user.get_invoices_status

    @bl_global_setting = Confline.get_value('blacklist_enabled', 0).to_i.equal?(1) ? 'Yes' : 'No'
    @pbx_pools = PbxPool.where(owner_id: current_user_id).order('name ASC').all.map { |pool| [pool.name, pool.id] }
    @show_rspro_button = (reseller_pro_active? || (User.where(owner_id: current_user_id, own_providers: 1).count == 0))
    @count_rs = User.where(usertype: 'reseller', own_providers: 0, owner_id: current_user_id).count
    @count_rspro = User.where(usertype: 'reseller', own_providers: 1, owner_id: current_user_id).count
    @servers = Server.where(server_type: 'asterisk').order(:id).all
  end

  def create
    @page_title = _('New_user')
    @page_icon = 'add.png'

    blacklist_whitelist_number_pool_params_fix
    check_for_accountant_create_user
    sanitize_user_params_by_accountant_permissions
    delete_some_params_if_partner if params[:user][:usertype] == 'partner'


    params[:user] = params[:user].each_value(&:strip!)
    params[:address] = params[:address].each_value(&:strip!) if params[:address]
    params[:user] = User.default_blacklist_params(params[:user])
    params[:user][:responsible_accountant_id] = current_user.id.to_s if accountant?

    reseller_creates_not_user = reseller? && (params[:user][:usertype] != 'user')
    accountant_creates_admin_or_acc = accountant? && [:admin, :accountant].include?(params[:user][:usertype].try(:to_sym))
    partner_is_created_when_reseller_addon_off = !reseller_active? && (params[:user][:usertype] == 'partner')
    partner_creates_not_reseller = partner? && (params[:user][:usertype] != 'reseller')

    if reseller_creates_not_user || accountant_creates_admin_or_acc || partner_is_created_when_reseller_addon_off ||
      partner_creates_not_reseller
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end

    if params[:user][:usertype] == 'partner'
      unless (reseller_active? && multi_level_reseller_active?)
        dont_be_so_smart
        redirect_to(:root) && (return false)
      end
    end

    if %w[accountant reseller].include?(params[:user][:usertype])
      if params[:accountant_type].to_i == 0
        dont_be_so_smart
        redirect_to(:root) && (return false)
      else
        params[:user][:acc_group_id] = params[:accountant_type].to_i
        params[:hide_non_answered_calls] = 0
      end
    else
      params[:user][:acc_group_id] = 0
    end

    @groups_simple_user = SimpleUserGroup.where("id = 0 OR owner_id = #{corrected_user_id}")

    if params[:user][:usertype] == 'user'
      if accountant? && @groups_simple_user.blank?
        dont_be_so_smart
        redirect_to(:root) && (return false)
      else
        params[:user][:simple_user_group_id] = params[:simple_user_group_id]
      end
    end

    if params[:privacy].present?
      if params[:privacy][:global].to_i == 1
        params[:user][:hide_destination_end] = -1
      else
        params[:user][:hide_destination_end] = params[:privacy].slice(:pdf, :csv, :gui).values.sum { |value| value.to_i }
      end
    end

    params[:user][:cyberplat_active] = params[:cyberplat_active].to_i == 1 ? 1 : 0
    params[:user][:generate_invoice] = params[:user][:generate_invoice].to_i == 1 ? 1 : 0
    params[:user][:hide_callerid] = params[:privacy][:hide_callerid].to_i == 1 ? 1 : 0

    owner_id = correct_owner_id
    @user = Confline.get_default_object(User, owner_id)
    @user.attributes = params[:user]
    @user.owner_id = owner_id
    @user.warning_email_active = params[:user][:warning_email_active].to_i

    params_password = params[:password][:password] if params[:password]
    bad_password = params_password.to_s.strip.length < @user.minimum_password
    # If passwrod is strong and long enough
    strong_password = User.strong_password? params_password

    @user.errors.add(:password, _('Password_must_be_longer', (@user.minimum_password - 1))) if bad_password
    @user.errors.add(:password, _('Password_must_be_strong')) unless strong_password || bad_password

    @user.password = Digest::SHA1.hexdigest(params[:password][:password].to_s.strip)
    @user.recording_hdd_quota = (params[:user][:recording_hdd_quota].to_d * 1048576).to_i

    delete_older_than = params[:user][:recordings_delete_older_than].to_s.strip
    @user.recordings_delete_older_than = if delete_older_than.present?
                                                     delete_older_than.to_i < 0 ? '0' : delete_older_than.to_i.to_s
                                                   else
                                                     '-1'
                                                   end

    @user.agreement_date = params[:agr_date][:year].to_s + '-' + params[:agr_date][:month].to_s + '-' + params[:agr_date][:day].to_s

    @invoice = invoice_params_for_user
    @user.send_invoice_types = @invoice
    @user.cyberplat_active = params[:cyberplat_active].to_i

    if params[:unlimited] == '1'
      @user.credit = -1
    else
      @user.credit = params[:credit].to_s.gsub(/[,;]/, '.').to_d
      @user.credit = 0 if @user.credit < 0
    end

    if params[:daily_unlimited] == '1'
      @user.daily_credit_limit = 0
    else
      @user.daily_credit_limit = params[:daily_credit_limit].to_s.gsub(/[,;]/, '.').to_d
      @user.daily_credit_limit = 0 if @user.daily_credit_limit < 0
    end

    if @user.daily_credit_limit == 0
      @user.warning_email_daily_credit_value = 0
      @user.warning_email_daily_credit_active = 0
    end
    @user.max_call_rate = params[:max_call_rate].to_s.gsub(/[,;]/, '.').to_d
    @user.max_call_rate = 0 if @user.max_call_rate < 0

    find_lcrs

    owner = (accountant? ? 0 : session[:user_id])
    cond = " AND (purpose = 'user' OR purpose = 'user_wholesale') "
    @tariffs = Tariff.where("owner_id = '#{owner}' #{cond} ").order('purpose ASC, name ASC')

    @countries = Direction.order(:name)

    @user.block_conditional_use = params[:block_conditional_use].to_i
    @user.allow_loss_calls = params[:allow_loss_calls].to_i
    @user.hide_non_answered_calls = params[:hide_non_answered_calls].to_i

    tax = Tax.create(tax_from_params)

    @user.tax_id = tax.id

    @user.warning_email_active = params[:warning_email_active].to_i
    @user.invoice_zero_calls = params[:show_zero_calls].to_i
    @user.generate_empty_invoices = params[:generate_empty_invoices].to_i
    @pbx_pools = PbxPool.where(owner_id: current_user.id).order('name ASC').all.map { |pool| [pool.name, pool.id] }

    @user.own_providers = params[:own_providers].to_i if @user.usertype == 'reseller'

    # reseller and partner support
    if @user.owner_id != 0
      reseller = User.where(id: @user.owner_id).first
      @user.lcr_id = reseller.lcr_id unless reseller.can_own_providers?
    end

    if rec_active?
      @user.recording_enabled = params[:recording_enabled].to_i
      @user.recording_forced_enabled = params[:recording_forced_enabled].to_i
    else
      @user.recording_enabled = 0
      @user.recording_forced_enabled = 0
    end

    @user.balance = params[:user][:balance].to_s.gsub(/[,;]/, '.').to_d

    if params[:warning_email_active].present? && params[:date].present?
      warning_email_hour = params[:user][:warning_email_hour].to_i
      @user.warning_email_hour = warning_email_hour != -1 ? params[:date][:warning_email_hour].to_i : warning_email_hour
    end

    @address = Address.new(params[:address])
    @address.email = nil if @address.email.to_s.blank?

    if @address.save
      @user.address_id = @address.id
    else
      @user.tax.destroy if @user.tax
      @user.address.destroy if @user.address
      @i = @user.get_invoices_status
      flash_errors_for(_('User_was_not_created'), @address)
      render(:new) && (return false)
    end

    if @user.postpaid? || @user.is_partner?
      @user.minimal_charge = params[:minimal_charge_value].to_i

      if params[:minimal_charge_value].to_i != 0 && params[:minimal_charge_date]
        year = params[:minimal_charge_date][:year].to_i
        month = params[:minimal_charge_date][:month].to_i
        day = 1
        @user.minimal_charge_start_at = Date.new(year, month, day)
      elsif params[:minimal_charge_value].to_i == 0
        @user.minimal_charge_start_at = nil
      end
    end

    if params[:user][:username].strip.length < @user.minimum_username
      @user.errors.add(:username, _('Username_must_be_longer', (@user.minimum_username - 1)))
    end

    @count_rs = User.where(usertype: 'reseller', own_providers: 0, owner_id: current_user.id).count
    @count_rspro = User.where(usertype: 'reseller', own_providers: 1, owner_id: current_user.id).count
    @servers = Server.where(server_type: 'asterisk').order(:id).all

    if (admin? || accountant?) && !reseller_active? && (params[:user][:usertype] == 'reseller')
      rs_limit = 1
      if params && (params[:own_providers].to_i == 0) && (@count_rs >= rs_limit)
        @user.errors.add(:username, _('resellers_restriction')) unless reseller_active?
      end
    end
    if (admin? || accountant?) && !reseller_pro_active? && (params[:user][:usertype] == 'reseller')
      rspro_limit = 1
      if params && (params[:own_providers].to_i == 1) && (@count_rspro >= rspro_limit)
        @user.errors.add(:username, _('resellers_pro_restriction')) unless reseller_pro_active?
      end
    end

    unless params[:warning_email_balance].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance].to_s == ''
      @user.errors.add(:warning_email_balance, _('user_warning_balance_numerical'))
    end

    if params[:warning_email_active].to_i == 1
      @user.warning_email_balance = params[:warning_email_balance].to_s.strip.sub(/[\,\.\;]/, '.').to_d
      @user.warning_balance_email = params[:warning_balance_email]
    end

    unless reseller?
      unless params[:warning_email_balance_admin].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance_admin].to_s == ''
        @user.errors.add(:warning_email_balance_admin, _('admin_warning_balance_numerical'))
      end

      unless params[:warning_email_balance_manager].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance_manager].to_s == ''
        @user.errors.add(:warning_email_balance_manager, _('manager_warning_balance_numerical'))
      end

      if params[:warning_email_active].to_i == 1
        @user.warning_email_balance_admin = params[:warning_email_balance_admin].to_s.strip.sub(/[\,\.\;]/, '.').to_d
        @user.warning_email_balance_manager = params[:warning_email_balance_manager].to_s.strip.sub(/[\,\.\;]/, '.').to_d
      end
    end

    if @user.errors.size.zero? && @user.valid?
      @user.attributes.delete(:id)
      @user.fix_values_with_currencies
      @user_create = User.create(@user.attributes)

      if @user_create.errors.size == 0
        create_pbx_user
        variables = {password: params_password, reg_ip: 'localhost', free_ext: ''}
        EmailsController.send_user_email_after_registration(@user_create, nil, variables, true)
        EmailsController.send_owner_email_after_registration(@user_create, nil, variables, true)
        flash[:status] = _('user_created')
        redirect_to(action: 'list') && (return false)
      else
        @user.tax.destroy if @user.tax
        @user.address.destroy if @user.address
        @user.fix_when_is_rendering
        @i = @user.get_invoices_status
        @groups = AccGroup.where(group_type: 'accountant')
        @groups_resellers = AccGroup.where(group_type: 'reseller')
        @bl_global_setting = Confline.get_value('blacklist_enabled', 0).to_i.equal?(1) ? 'Yes' : 'No'
        flash_errors_for(_('User_was_not_created'), @user_create)
        render(:new) && (return false)
      end
    else
      @user.tax.destroy if @user.tax
      @user.address.destroy if @user.address
      @user.fix_when_is_rendering
      @i = @user.get_invoices_status
      @user.fix_currencies
      @groups = AccGroup.where(group_type: 'accountant')
      @groups_resellers = AccGroup.where(group_type: 'reseller')
      @bl_global_setting = Confline.get_value('blacklist_enabled', 0).to_i.equal?(1) ? 'Yes' : 'No'
      flash_errors_for(_('User_was_not_created'), @user)
      render(:new) && (return false)
    end
  end

  def create_pbx_user
    return unless @user_create.usertype == 'pbx'
    pbx_user_service = PbxUserCreateService.new(user: @user_create, password: params[:password][:password], current_user: current_user)
    status = pbx_user_service.perform.status
    if status.is_error?
      flash_errors_for(_('PBX_User_was_not_created'), pbx_user_service.user)
    end

    pbx_user_params = {
        first_name: @user_create.first_name.to_s,
        last_name: @user_create.last_name.to_s,
        email: @user_create.address.email.to_s
    }
    update_pbx_user(@user_create, pbx_user_params)
    flash_status_warnings(_('PBX_User_Warnings'), status)
  end

  def gdpr_agreed_user_details
    Action.add_action_hash(current_user, {action: 'GDPR_Agreed_user_details', target_id: @user.id, target_type: 'user'})
    session["gdpr_agreed_user_details_#{@user.id}"] = true
    render layout: false, nothing: true
  end

  def edit
    @return_controller = params[:return_to_controller] || 'users'
    @return_action = params[:return_to_action] || 'list'

    check_owner_for_user(@user.id)

    @page_title = _('users_settings') + ': ' + nice_user(@user)
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/User_Details'
    @i = @user.get_invoices_status

    find_lcrs
    @bl_global_setting = Confline.get_value('blacklist_enabled', 0).to_i.equal?(1) ? 'Yes' : 'No'

    owner = accountant? ? 0 : session[:user_id]

    cond = " AND (purpose = 'user' OR purpose = 'user_wholesale' OR purpose = 'user_by_provider') "

    @tariffs = Tariff.where("(owner_id = '#{owner}' #{cond}) OR id = #{@user.tariff_id} ").order('purpose ASC, name ASC')
    @countries = Direction.order(:name)

    # for backwards compatibility - user had no address before, so let's give it to him
    unless @user.address
      address = Address.new
      address.email = nil if address.email.to_s.blank?
      address.save
      @user.address = address
      @user.save
    end

    @user.assign_default_tax if !@user.tax || @user.tax_id.to_i == 0

    @total_recordings_size = Recording.total_recordings_size(@user)
    @address = @user.address
    @groups = AccGroup.where(group_type: 'accountant')
    @groups_resellers = AccGroup.where(group_type: 'reseller')
    @groups_simple_user = SimpleUserGroup.where("id = 0 OR owner_id = #{corrected_user_id}")

    @pbx_pools = PbxPool.where(owner_id: current_user_id).order('name ASC').all.map { |pool| [pool.name, pool.id] }
    @create_own_providers = Confline.get_value('Disallow_to_create_own_providers', @user.id).to_i
    @chanspy_disabled = Confline.chanspy_disabled?
    @devices = @user.devices.where("device_type != 'FAX' AND hide_from_user = 0")
    @servers = Server.where(server_type: 'asterisk').order(:id).all

    current_user_users_number = User.where(owner_id: current_user_id, own_providers: 1).count
    @show_rspro_button = (reseller_pro_active? || (current_user_users_number == 0) || (@user.own_providers == 1))
    @selected_user_users_number = User.where(owner_id: @user.id).count
    @count_rs = User.where(usertype: 'reseller', own_providers: 0, owner_id: current_user_id).count
    @count_rspro = User.where(usertype: 'reseller', own_providers: 1, owner_id: current_user_id).count

    # Warning balance email send log
    @warning_balance_email_send_log = {}

    user_id = @user.id.to_i
    send_log_for_user =
      Action.select('date', 'target_type')
            .where("(action = 'warning_balance_send') AND (target_id = #{user_id}) AND (data = #{user_id})")
            .order('date')
            .last
    @warning_balance_email_send_log[:user] =
      "Last email sent: #{send_log_for_user.date.strftime('%F %T')} to #{send_log_for_user.target_type}" unless
        send_log_for_user.blank?

    send_log_for_admin =
      Action.select('date', 'target_type')
            .where("(action = 'warning_balance_send') AND (target_id = 0) AND (data = #{user_id})")
            .order('date')
            .last
    @warning_balance_email_send_log[:admin] =
      "Last email sent: #{send_log_for_admin.date.strftime('%F %T')} to #{send_log_for_admin.target_type}" unless
        send_log_for_admin.blank?

    send_log_for_reseller =
      Action.select('date', 'target_type')
            .where("(action = 'warning_balance_send') AND (target_id = #{current_user_id}) AND (data = #{user_id})")
            .order('date')
            .last
    @warning_balance_email_send_log[:reseller] =
      "Last email sent: #{send_log_for_reseller.date.strftime('%F %T')} to #{send_log_for_reseller.target_type}" unless
        send_log_for_reseller.blank?

    send_log_for_manager =
      Action.select('date', 'target_type')
            .where("(action = 'warning_balance_send') AND (target_id = #{@user.responsible_accountant_id.to_i}) AND (data = #{user_id})")
            .order('date')
            .last
    @warning_balance_email_send_log[:manager] =
      "Last email sent: #{send_log_for_manager.date.strftime('%F %T')} to #{send_log_for_manager.target_type}" unless
        send_log_for_manager.blank?

    flash[:notice] = _('No_lcrs_found_user_not_functional') if @lcrs.blank? && !partner?

    flash[:notice] = _('No_tariffs_found_user_not_functional') if @tariffs.blank?
  end

  # sets @user in before filter
  def update
    owner_valid = check_owner_for_user(@user.id)
    return false unless owner_valid

    params[:own_providers] = 1 if @user.own_providers == 1
    delete_some_params_if_partner if params[:user][:usertype] == 'partner'
    params[:user][:responsible_accountant_id] = @user.responsible_accountant_id.to_s if accountant?

    params_password = params[:password][:password] if params[:password]
    pswd_blank = params_password.blank?
    bad_username = true if params[:user][:username].present? && params[:user][:username].to_s.strip.length < @user.minimum_username
    bad_password = params_password.present? && params_password.to_s.strip.length < @user.minimum_password
    # If password is strong and long enough
    strong_password = pswd_blank || User.strong_password?(params_password)

    # if warning_email_daily_credit_value increase, the email could be sent one more time same day
    if params[:user][:warning_email_daily_credit_value].to_d > @user.warning_email_daily_credit_value
      @user.warning_email_daily_credit_time = '2001-01-01'
    end

    blacklist_whitelist_number_pool_params_fix

    notice, par = @user.validate_from_update(current_user, params, @allow_edit)

    if notice.present?
      flash[:notice] = notice
      redirect_to(:root) && (return false)
    end

    @count_rs = User.where(usertype: 'reseller', own_providers: 0, owner_id: current_user.id).count
    @count_rspro = User.where(usertype: 'reseller', own_providers: 1, owner_id: current_user.id).count

    if (admin? || accountant?) && !reseller_pro_active? && (@user.usertype == 'reseller')
      rspro_limit = 1
      if params && (params[:own_providers].to_i == 1) && (@count_rspro >= rspro_limit)
        @user.errors.add(:username, _('resellers_pro_restriction')) unless reseller_pro_active?
        flash_errors_for(_('User_was_not_updated'), @user)
        redirect_to(action: :edit, id: @user.id) && (return false)
      end
    end

    if par[:user].nil?
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end

    warning_balance_email_active_reset = {
      user: @user.warning_email_balance,
      admin: @user.warning_email_balance_admin,
      manager: @user.warning_email_balance_manager,
      hour: @user.warning_email_hour
    }

    unless @user.address
      @user.update_attribute(:address_id, Address.create.id)
    end

    user_old = @user.dup
    @user.update_from_edit(par, current_user, tax_from_params, rec_active?)
    @return_controller = 'users'
    @return_action = 'list'

    if user_old.recording_forced_enabled != @user.recording_forced_enabled || user_old.recording_enabled != @user.recording_enabled
      @user.devices.where(device_type: %w[sip iax2 h323 dahdi virtual]).each { |device| configure_extensions(device.id, {api: 1}) }
    end

    @user.warning_balance_email = params[:warning_balance_email]
    @user.address.email = nil if @user.address.email.to_s.blank?

    unless params[:warning_email_balance].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance].to_s == ''
      @user.errors.add(:warning_email_balance, _('user_warning_balance_numerical'))
    end

    unless params[:warning_email_balance_admin].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance_admin].to_s == ''
      @user.errors.add(:warning_email_balance_admin, _('admin_warning_balance_numerical'))
    end

    warning_email_balance_manager = params[:warning_email_balance_manager].to_s
    unless warning_email_balance_manager =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || warning_email_balance_manager == ''
      @user.errors.add(:warning_email_balance_manager, _('manager_warning_balance_numerical'))
    end

    if params[:warning_email_active].to_i == 1
      @user.warning_email_balance = params[:warning_email_balance].to_s.strip.sub(/[\,\.\;]/, '.').to_d
      @user.warning_email_balance_admin = params[:warning_email_balance_admin].to_s.strip.sub(/[\,\.\;]/, '.').to_d
      @user.warning_email_balance_manager = warning_email_balance_manager.strip.sub(/[\,\.\;]/, '.').to_d
    end
    warning_email_balance_errors = @user.errors.messages.keys.select do |key|
      key.to_s.[] 'warning_email_balance'
    end
    if warning_email_balance_errors.size > 0
      flash_errors_for(_('User_was_not_updated'), @user)
      redirect_to(action: 'edit', id: @user.id, warning_email_balance: params[:warning_email_balance],
                  warning_email_balance_admin: params[:warning_email_balance_admin],
                  warning_email_balance_manager: params[:warning_email_balance_manager]
      ) && (return false)
    end

    # Reset warning email send activeness if params changed
    if warning_balance_email_active_reset[:user] != @user.warning_email_balance
      @user.warning_email_sent = 0
    end

    if warning_balance_email_active_reset[:admin] != @user.warning_email_balance_admin
      @user.warning_email_sent_admin = 0
    end

    if warning_balance_email_active_reset[:manager] != @user.warning_email_balance_manager
      @user.warning_email_sent_manager = 0
    end

    if warning_balance_email_active_reset[:hour] != @user.warning_email_hour
      @user.warning_email_sent = 0
      @user.warning_email_sent_admin = 0
      @user.warning_email_sent_manager = 0
    end

    if @user.warning_email_active == 0
      @user.warning_email_sent = @user.warning_email_sent_admin = @user.warning_email_sent_manager = 0
    end

    if @user.daily_credit_limit == 0
      @user.warning_email_daily_credit_value = 0
      @user.warning_email_daily_credit_active = 0
    end

    # If time zone changes it is necessary to regenerate extension
    #   lines for all the user's devices which have periods enabled in
    #   their voice mail call flow settings
    if @user.time_zone != user_old.time_zone
      ActiveRecord::Base.connection.select_all("
        SELECT DISTINCT devices.id
        FROM devices JOIN callflows ON devices.id = callflows.device_id
        WHERE data4 = '1' AND action = 'voicemail' AND devices.user_id = #{@user.id}"
      ).each { |dev| configure_extensions(dev['id'], current_user: current_user) }
    end

    valid_user = !bad_username && !bad_password && strong_password && @user.address.valid?

    # Stores a timestamp of the most recent password change. Used for cleaning all user sessions
    @user.monitor_password if valid_user && !pswd_blank

    @user.set_soa(params)

    pbx_user_active = @user.is_pbx? && @user.is_pbx_enabled.to_i == 1
    @user.pbx_user_id = pbx_user_id(@user) if pbx_user_active && @user.pbx_user_id.blank?

    if valid_user && @user.save
      if @user.usertype == 'reseller'
        @user.check_default_user_conflines

        if params[:own_providers].to_i == 1 && params[:create_own_providers].to_i == 1
          Confline.set_value('Disallow_to_create_own_providers', 1, @user.id)
        elsif Confline.get_value('Disallow_to_create_own_providers', @user.id)
          Confline.set_value('Disallow_to_create_own_providers', 0, @user.id)
        end
      end

      # @user.address.update(params[:address])
      @user.address.email = nil if @user.address.email.to_s.blank?
      @user.address.save

      if pbx_user_active
        pbx_user_params = {
          first_name: @user.first_name.to_s,
          last_name: @user.last_name.to_s,
          email: @user.address.email.to_s
        }

        update_pbx_user(@user, pbx_user_params)
      end

      flash[:status] = _('user_details_changed') + ': ' + nice_user(@user)
      redirect_to(action: :edit, id: @user.id) && (return false)
    else
      check_owner_for_user(@user.id)
      @i = @user.get_invoices_status

      find_lcrs

      owner = accountant? ? User.where(id: session[:user_id].to_i).first.get_owner.id.to_i : session[:user_id]

      cond = " AND (purpose = 'user' OR purpose = 'user_wholesale') "
      @tariffs = Tariff.where("(owner_id = '#{owner}' #{cond}) OR id = #{@user.tariff_id} ").order('purpose ASC, name ASC')

      @countries = Direction.order(:name)

      # for backwards compatibility - user had no address before, so let's give it to him
      unless @user.address
	      address = Address.new
        address.email = nil if address.email.to_s.blank?
        address.save
        @user.address = address
        @user.save
      end

      @user.fix_when_is_rendering
      @user.assign_default_tax if !@user.tax || @user.tax_id.to_i == 0
      @total_recordings_size = Recording.total_recordings_size(@user)
      @address = @user.address
      @groups = AccGroup.where(group_type: 'accountant')
      @groups_resellers = AccGroup.where(group_type: 'reseller')
      @groups_simple_user = SimpleUserGroup.where("id = 0 OR owner_id = #{corrected_user_id}")
      @devices = @user.devices(conditions: "device_type != 'FAX'")
      @bl_global_setting = Confline.get_value('blacklist_enabled', 0).to_i.equal?(1) ? 'Yes' : 'No'
      @pbx_pools = PbxPool.where(owner_id: current_user.id).order('name ASC').all.map { |pool| [pool.name, pool.id] }

      @user.errors.add(:password, _('Password_must_be_longer', (@user.minimum_password - 1))) if bad_password
      @user.errors.add(:password, _('Password_must_be_strong')) unless strong_password || bad_password
      @user.errors.add(:username, _('Username_must_be_longer', (@user.minimum_username - 1))) if bad_username

      if !@user.address.valid?
        flash_errors_for(_('User_was_not_updated'), @user.address)
      else
        flash_errors_for(_('User_was_not_updated'), @user)
      end
      render :edit
    end
  end

  def destroy
    return_controller = params[:return_to_controller] || 'users'
    return_action = params[:return_to_action] || 'list'

    user = User.where(id: params[:id]).first
    user_id = user.id.to_i
    unless user
      flash[:notice] = _('User_was_not_found')
      redirect_to(action: 'list') && (return false)
    end
    unless check_owner_for_user(user)
      dont_be_so_smart && (return false)
    end

    devices = user.devices
    devices.each do |device|
      if device.has_forwarded_calls
        flash[:notice] = _('Cant_delete_user_has_forwarded_calls')
        redirect_to(controller: return_controller, action: return_action) && (return false)
      end
    end

    if user_id == session[:user_id]
      flash[:notice] = _('Cant_delete_self')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if user.callshops.present? && user.callshops.select { |callshop| callshop.manager_users.map(&:id).include? user_id }.present?
      flash[:notice] = _('Cant_delete_user_it_has_callshops')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if user.dids.size > 0
      flash[:notice] = _('Cant_delete_user_it_has_dids')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if user.calls_or_calls_in_aggregates_present
      flash[:notice] = _('Cant_delete_user_has_calls')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if user.payments.size > 0
      flash[:notice] = _('Cant_delete_user_it_has_payments')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if user.is_reseller?
      rusers = User.where(owner_id: user_id).count.to_i
      if rusers > 0
        flash[:notice] = _('Cant_delete_reseller_whit_users')
        redirect_to(controller: return_controller, action: return_action) && (return false)
      end
    end

    if user.is_accountant?
      accountant_users = User.where(responsible_accountant_id: user_id).count.to_i
      if accountant_users > 0
        flash[:notice] = _('Cant_delete_accountant_with_users')
        redirect_to(controller: return_controller, action: return_action) && (return false)
      end
      if Confline.get_value('Default_User_responsible_accountant_id').to_i == user_id
        flash[:notice] = _('Cant_delete_accountant_with_default_users')
        redirect_to(controller: return_controller, action: return_action) && (return false)
      end
    end
    dev_size = AstQueue.joins('LEFT JOIN devices ON (devices.id = queues.failover_data)').where("queues.failover_action = 'device' AND devices.user_id = #{user_id}").count
    if dev_size > 0
      flash[:notice] = _('User_Has_queues')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    agents_size = QueueAgent.joins('LEFT JOIN devices ON (devices.id = queue_agents.device_id)').where("devices.user_id = #{user_id}").count
    if agents_size > 0
      flash[:notice] = _('User_Has_queue_agents')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if Alert.where(check_type: 'user', check_data: user_id).first
      flash[:notice] = _('User_Has_alerts')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if user.invoices.count > 0
      flash[:notice] = _('Cant_delete_user_it_has_invoices')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    if user.vouchers.count > 0
      flash[:notice] = _('Cant_delete_user_it_has_vouchers')
      redirect_to(controller: return_controller, action: return_action) && (return false)
    end

    user_id = params[:id].to_i

    if user_id != 0
      username, nice_name = user.username, nice_user(user)
      user.destroy_everything
      action_hash = {action: 'user_deleted', target_id: user_id, data: username, target_type: 'user', data2: nice_name}
      Action.add_action_hash(current_user, action_hash)
      flash[:status] = _('User_deleted')
    else
      flash[:notice] = _('Cant_delete_sysadmin')
    end

    redirect_to(controller: return_controller, action: return_action)
  end

  ############# Device groups ###########
  # in before filter : user (:find_user)
  def device_groups
    @page_title = _('Device_groups')
    @page_icon = 'groups.png'

    unless @user.try(:is_user?) || @user.try(:is_pbx?)
      flash[:notice] = _('User_not_found')
      redirect_to(:root) && (return false)
    end

    @devicegroups = @user.devicegroups
    # for backwards compatibility - user had no device group before, so let's create one for him
    unless @user.primary_device_group
      devgroup = Devicegroup.new
      devgroup.init_primary(@user.id, 'primary', @user.address_id)
    end
  end

  # in before filter : devicegroup (:find_devicegroup)
  def device_group_edit
    @page_title = _('Device_group_edit')
    @page_icon = 'edit.png'

    @user = @devicegroup.user
    @countries = Direction.order(:name)
    @address = @devicegroup.address
  end

  # in before filter : devicegroup (:find_devicegroup)
  def device_group_update
    @devicegroup.update(params[:devicegroup])

    @address = @devicegroup.address
    if @address
      @address.update(params[:address])
      @address.email = nil if @address.email.blank?
    end
    if @address.try(:save)
      flash[:status] = _('Dev_groups_details_changed')
      redirect_to(action: 'device_groups', id: @devicegroup.user.id)
    else
      @user = @devicegroup.user
      @countries = Direction.order(:name)

      flash_errors_for(_('Dev_group_details_not_changed'), @address)
      render :device_group_edit
    end
  end

  # in before filter : user (:find_user)
  def device_group_new
    @page_title = _('Device_group_new')
    @page_icon = 'add.png'

    @devicegroup = Devicegroup.new
    @devicegroup.added = Time.now
    @devicegroup.name = _('Please_change')

    @countries = Direction.order(:name)
  end

  # in before filter : user (:find_user)
  def device_group_create
    @address = Address.new(params[:address])
    @address.email = nil if @address.email.to_s.blank?

    @devicegroup = Devicegroup.new(user_id: @user.id, name: params[:devicegroup][:name], added: Time.now.to_fs(:db))
    if @address.save

      @devicegroup.address = @address

      if @devicegroup.save
        flash[:status] = _('Dev_group_created')
        redirect_to(action: 'device_groups', id: @devicegroup.user.id) && (return false)
      else

        @countries = Direction.order(:name)
        flash_errors_for(_('Dev_group_not_created'), @devicegroup)
        render :device_group_new
      end
    else

      @countries = Direction.order(:name)
      flash_errors_for(_('Dev_group_not_created'), @address)
      render :device_group_new
    end
  end

  # in before filter : devicegroup (:find_devicegroup)
  def device_group_delete
    user_id = @devicegroup.user_id
    if @devicegroup.destroy_everything
      flash[:status] = _('Dev_group_deleted')
    else
      flash[:notice] = _('Dev_group_not_deleted')
    end
    redirect_to(action: 'device_groups', id: user_id)
  end

  # in before filter : user (find_user_from_session)
  def personal_details
    @page_title = _('Personal_details')
    @page_icon = 'edit.png'

    @address = @user.address
    @countries = Direction.order(:name)
    @total_recordings_size = Recording.total_recordings_size(@user)
    @i = @user.get_invoices_status

    @disallow_email_editing = Confline.get_value('Disallow_Email_Editing', current_user.owner.id) == '1'

    unless @address
      address = Address.new
      address.save
      @user.update(address: address)
    end

    @search_user = Device.where(id: @user.try(:spy_device_id)).first.try(:user)
    if user? || accountant?
      @devices = Device.find_all_for_select(current_user.id)
    else
      @devices = @search_user ? Device.where(user_id: @search_user.id) : []
    end
  end

  # in before filter : user (find_user_from_session)
  def update_personal_details
    current_user_id = current_user.id.to_i

    if params[:user].blank? || @user.id != current_user_id
      return false unless check_owner_for_user(@user.id)
    end

    unless current_user.check_for_own_providers
      @invoice = invoice_params_for_user
      @user.send_invoice_types = @invoice
    end
    warinng_balance_before = @user.warning_email_balance
    params_password = params[:password][:password] if params[:password]
    bad_username = true if !params[:user] && !params[:user][:username].blank? && params[:user][:username].to_s.strip.length < @user.minimum_username
    bad_password = params_password.present? && params_password.to_s.strip.length < @user.minimum_password
    # If passwrod is strong and long enough
    strong_password = params_password.blank? || User.strong_password?(params_password)

    @user.update(current_user.safe_attributtes(params[:user].each_value(&:strip!), @user.id, current_user))
    @user.spy_device_id = params[:s_device].to_i
    # A.S:  no more usertype switching #7908
    # @user.usertype = usertype
    @user.warning_email_active = params[:warning_email_active].to_i
    @user.warning_balance_email = params[:warning_balance_email].to_s

    if params[:password][:password].length > 0
      @user.password = Digest::SHA1.hexdigest(params[:password][:password])
      # Stores a timestamp of the most recent password change. Used for cleaning all user sessions
      @user.monitor_password
    end

    date_user_warning_email_hour = params[:date].present? ? params[:date][:user_warning_email_hour].to_i : 0
    @user.warning_email_hour = params[:user][:warning_email_hour].to_i != -1 ? date_user_warning_email_hour : params[:user][:warning_email_hour].to_i
    if warinng_balance_before != @user.warning_email_balance
      @user.warning_email_sent = 0
    end

    if !@user.address
      address = Address.create(params[:address].each_value(&:strip!)) if params[:address]
      @user.address = address
    else
      @user.address.update(params[:address].each_value(&:strip!)) if params[:address]
    end

    @user.address.email = nil if @user.address.email.to_s.blank?

    if !bad_username && !bad_password && strong_password && @user.address.valid? && @user.save
      # renew_session(@user)
      session[:first_name] = @user.first_name
      session[:last_name] = @user.last_name
      @user.address.save
      session[:show_currency] = @user.currency.try(:name)
      flash[:status] = _('Personal_details_changed')
      redirect_to :root
    else
      @devices =  if user? || accountant?
                    current_user.devices(conditions: "device_type != 'FAX'")
                  else
                    Device.find_all_for_select(corrected_user_id)
                  end

      @countries = Direction.order(:name)
      @total_recordings_size = Recording.total_recordings_size(@user)
      @i = @user.get_invoices_status
      @address = @user.address

      @user.errors.add(:password, _('Password_must_be_longer', (@user.minimum_password - 1))) if bad_password
      @user.errors.add(:password, _('Password_must_be_strong')) unless strong_password || bad_password
      @user.errors.add(:username, _('Username_must_be_longer', (@user.minimum_username - 1))) if bad_username

      flash_errors_for(_('User_was_not_updated'), (@user.address.valid? ? @user : @user.address))
      redirect_to(action: 'personal_details')
    end
  end

  # ============== CUSTOM RATES ===============

  # in before filter : user (:find_user)
  def custom_rates
    @page_title = _('Custom_rates')
    @page_icon = 'coins.png'

    unless @user.try(:is_user?) || @user.try(:is_reseller?) || @user.try(:is_pbx?)
      flash[:notice] = _('User_not_found')
      redirect_to(:root) && (return false)
    end
    @tariff = @user.tariff
    @crates = @user.customrates
    udestgroups = Destinationgroup.select('destinationgroups.id')
                                  .joins('LEFT JOIN customrates ON customrates.destinationgroup_id = destinationgroups.id
                                          LEFT JOIN users ON customrates.user_id = users.id')
                                  .where("user_id = #{@user.id}").order('destinationgroups.name')

    udg = []
    udestgroups.each { |udestgroup| udg << udestgroup['id'].to_i }

    @destgroups = []
    Destinationgroup.order(:name).each do |dg|
      @destgroups << dg unless udg.include?(dg.id)
    end

    @acc_finances	= (accountant? ? session[:acc_see_financial_data].to_i	: 2)
    @acc_manage_tariff	= (accountant? ? session[:acc_tariff_manage].to_i	: 2)
    @acc_tariff		= (accountant? ? session[:acc_user_create_opt_4].to_i	: 2)
  end

  # in before filter : user (:find_user)
  def user_custom_rate_add_new
    user_id = @user.id
    if accountant? && (session[:acc_user_create_opt_4].to_i != 2 || session[:acc_see_financial_data].to_i != 2)
      flash[:notice] = _('You_have_no_view_permission')
      redirect_to(:root) && (return false)
    else
      rate = Customrate.new(user_id: user_id,
                            destinationgroup_id: params[:dg_new])
      rate.save
      detail = Acustratedetail.new(from: 1,
                                   duration: -1,
                                   artype: 'minute',
                                   round: 1,
                                   price: 0,
                                   customrate: rate)
      detail.save

      flash[:status] = _('Custom_rate_added')
      redirect_to(action: 'custom_rates', id: user_id)
    end
  end

  # in before filter : customrate (:find_customrate)
  def user_delete_custom_rate
    user_id = @customrate.user_id
    @customrate.destroy_all
    flash[:status] = _('Custom_rate_deleted')
    redirect_to(action: 'custom_rates', id: user_id)
  end

  # in before filter : customrate (:find_customrate) ; ards (:find_ard_all)
  def artg_destroy
    dt = params[:dt] ? params[:dt] : ''

    pet = nice_time2(@ards[0].start_time - 1.second)

    @ards.each { |ard| ard.destroy }

    pards = Acustratedetail.where(customrate_id: @customrate.id, end_time: pet, daytype: dt)

    unless pards || (pards && pards.size.to_i == 0)
      flash[:notice] = _('Acustratedetails_not_found')
      redirect_to(:root) && (return false)
    end

    pards.each do |pard|
      pard.end_time = '23:59:59'
      pard.save
    end

    flash[:status] = _('Rate_details_updated')
    redirect_to(action: 'user_acustrates_full', id: @customrate.user_id, dg: @customrate.destinationgroup_id)
  end

  # in before filter : customrate (:find_customrate)
  def ard_manage
    status = @customrate.manage_details(params[:rdaction])
    status.each { |message| flash[:status] = message } if status.present?

    redirect_to(action: 'user_acustrates_full', id: @customrate.user_id, dg: @customrate.destinationgroup_id)
  end

  # in before filter : user (:find_user)
  def user_acustrates_full
    if accountant? && (session[:acc_user_create_opt_4].to_i != 2 || session[:acc_see_financial_data].to_i != 2)
      flash[:notice] = _('You_have_no_view_permission')
      redirect_to(:root) && (return false)
    end

    @page_title = _('Custom_rate_details')
    @page_icon = 'coins.png'

    if (@user.owner_id != current_user.id && !accountant?) || (accountant? && @user.owner_id != 0) || params[:dg].blank?
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end

    @dgroup = Destinationgroup.where(id: params[:dg]).first
    @custrate = @dgroup.custom_rate(@user.id)
    unless @custrate
      flash[:notice] = _('Acustratedetail_not_found')
      redirect_to(:root) && (return false)
    end
    @rate = @custrate
    @ards = @custrate.acustratedetails

    @wdfd, @st_arr, @et_arr, @wst_arr, @wet_arr, @fst_arr, @fet_arr = @custrate.manage_details_times
  end

# in before filter : customrate (:find_customrate); ards (:find_ard_all)
  def user_ard_time_edit
    if accountant? && session[:acc_user_create_opt_4].to_i != 2
      flash[:notice] = _('You_have_no_view_permission')
      redirect_to(:root) && (return false)
    end

    date = params[:date]
    hour = date[:hour]
    minute = date[:minute]
    second = date[:second]

    redirect_path = {action: 'user_acustrates_full', id: @customrate.user_id, dg: @customrate.destinationgroup_id}

    dt = params[:daytype] || ''
    et = [hour, minute, second].join(':')
    st = params[:st]

    if st.to_s > et.to_s
      flash[:notice] = _('Bad_time')
      redirect_to(redirect_path) && (return false)
    end

    rdetails = @customrate.acustratedetails_by_daytype(params[:daytype])
    aratedetail = Acustratedetail.where(customrate_id: @customrate.id, start_time: st, daytype: dt).first

    unless aratedetail
      flash[:notice] = _('Acustratedetail_not_found')
      redirect_to(:root) && (return false)
    end

    # we need to create new rd to cover all day
    if (et != '23:59:59') && ((rdetails[(rdetails.size - 1)].start_time == aratedetail.start_time))
      @ards.each do |ard|
        nst = Time.mktime('2000', '01', '01', hour, minute, second) + 1.second
        new_detail = Acustratedetail.new(from: ard.from,
                                         duration: ard.duration,
                                         artype: ard.artype,
                                         round: ard.round,
                                         price: ard.price,
                                         customrate: ard.customrate,
                                         start_time: nst,
                                         end_time: '23:59:59',
                                         daytype: ard.daytype)
        new_detail.save
        ard.end_time = et
        ard.save
        ard.action_on_change(@current_user)
      end
    end

    flash[:status] = _('Rate_details_updated')
    redirect_to(redirect_path)
  end

# in before filter : customrate (:find_customrate); ards (:find_ard_all)
  def user_acustrates
    acc_see_financial_data = session[:acc_see_financial_data].to_i
    if accountant? && (session[:acc_user_create_opt_4].to_i != 2 || acc_see_financial_data != 2)
      flash[:notice] = _('You_have_no_view_permission')
      redirect_to(:root) && (return false)
    end

    @user = @customrate.user
    @page_title = _('Custom_rate_details')
    @page_icon = 'coins.png'
    @dgroup = @customrate.destinationgroup

    if (!accountant? && @user.owner_id != current_user.id) || (accountant? && @user.owner_id != 0)
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end

    @st = params[:st]
    @dt = params[:dt] ? params[:dt] : ''
    @et = nice_time2(@ards[0].end_time)

    @can_add = false
    lard = @ards[@ards.size - 1]
    event = lard.artype == 'event'
    minute = lard.artype == 'minute'

    if (lard.duration != -1 && minute) || event
      @can_add = true
      @from = lard.from + lard.duration if minute
      @from = lard.from if event
    end

    @acc_finances	= accountant? ? acc_see_financial_data	: 2
    @acc_manage_tariff	= accountant? ? session[:acc_tariff_manage].to_i	: 2
    @acc_tariff	= accountant? ? session[:acc_user_create_opt_4].to_i	: 2
  end

# in before filter : ard (:find_ard)
  def user_custom_rate_update
    rate = @ard.customrate
    @dgroup = rate.destinationgroup
    @user = rate.user

    artype = params[:artype]

    duration = params[:duration].to_i
    infinity = params[:infinity]
    duration = -1 if infinity == '1' && artype == 'minute'
    duration = 0 if artype == 'event'

    round = params[:round].to_i
    price = params[:price].to_d
    round = 1 if round < 1

    @ard.update(from: params[:from],
                           artype: artype,
                           duration: duration,
                           round: round,
                           price: price)

    rate_id = @ard.customrate_id
    st = nice_time2 @ard.start_time
    dt = @ard.daytype

    @ard.action_on_change(@current_user)
    flash[:status] = _('Custom_rate_updated')
    redirect_to(action: 'user_acustrates', id: rate_id, st: st, dt: dt)
  end

# in before filter : customrate (:find_customrate)
  def user_custom_rate_add
    if accountant? && (session[:acc_user_create_opt_4].to_i != 2 || session[:acc_see_financial_data].to_i != 2)
      flash[:notice] = _('You_have_no_view_permission')
      redirect_to(:root) && (return false)
    else
      artype = params[:artype]

      duration = params[:duration].to_i
      infinity = params[:infinity]
      duration = -1 if infinity == '1' && artype == 'minute'
      duration = 0 if artype == 'event'

      round = params[:round].to_i
      price = params[:price].to_d
      round = 1 if round < 1

      rate_id = @customrate.id
      st = params[:st]
      et = params[:et]
      dt = params[:dt] || ''

      @ard = Acustratedetail.new(from: params[:from],
                                 artype: artype,
                                 duration: duration,
                                 round: round,
                                 price: price,
                                 customrate: @customrate,
                                 daytype: dt,
                                 start_time: st,
                                 end_time: et)
      @ard.save

      flash[:status] = _('Custom_rate_updated')
      redirect_to(action: 'user_acustrates', id: rate_id, st: st, dt: dt)
    end
  end

# in before filter : ard (:find_ard)
  def user_custom_rate_delete
    rate_id = @ard.customrate_id
    st = nice_time2 @ard.start_time
    dt = @ard.daytype
    @ard.destroy
    flash[:status] = _('Custom_rate_updated')
    redirect_to(action: 'user_acustrates', id: rate_id, st: st, dt: dt)
  end

  def default_user
    @page_title = _('Default_user')
    @page_icon = 'edit.png'
    owner = correct_owner_id
    if Confline.where(["name LIKE 'Default_Tax_%' AND owner_id = ?", owner]).count > 0
      @tax = Confline.get_default_object(Tax, owner)
    else
      @tax = Tax.new
      if reseller?
        reseller = User.where(id: owner).first
        @tax = reseller.get_tax.dup
      else
        @tax.assign_default_tax({}, {save: false})
      end
    end
    @user = Confline.get_default_object(User, owner)

    @user.owner_id = owner # owner_id nera default data. taigi reikia ji papildomai nustatyt
    @address = Confline.get_default_object(Address, owner)
    @user.tax = @tax
    @user.address = @address
    @groups = AccGroup.where(group_type: 'accountant')
    @groups_resellers = AccGroup.where(group_type: 'reseller')
    @groups_simple_user = SimpleUserGroup.where("id = 0 OR owner_id = #{corrected_user_id}")

    @lcrs = current_user.load_lcrs({order: 'name ASC'})

    cond = " AND (purpose = 'user' OR purpose = 'user_wholesale') "

    @tariffs = Tariff.where("(owner_id = '#{owner}' #{cond}) OR id = #{@user.tariff_id}").order('purpose ASC, name ASC')
    @countries = Direction.order(:name)

    @password_length = Confline.get_value('Default_User_password_length', owner).to_i
    @username_length = Confline.get_value('Default_User_username_length', owner).to_i

    @password_length = 8 if @password_length.equal? 0
    @password_length = 6 unless User.use_strong_password?
    @username_length = 1 if @username_length.equal? 0

    @warning_email = {}
    @warning_email[:balance] = Confline.get_value('Default_User_warning_email_balance', owner)
    @warning_email[:balance_admin] = Confline.get_value('Default_User_warning_email_balance_admin', owner)
    @warning_email[:balance_manager] = Confline.get_value('Default_User_warning_email_balance_manager', owner)

    if User.current.try(:currency)
      currency = User.current.currency.exchange_rate.to_d
      @warning_email[:balance] = (@warning_email[:balance].to_d * currency).to_d
      @warning_email[:balance_admin] = (@warning_email[:balance_admin].to_d * currency).to_d
      @warning_email[:balance_manager] = (@warning_email[:balance_manager].to_d * currency).to_d
    end

    if @lcrs.empty? && allow_manage_providers? && !partner?
      flash[:notice] = _('No_lcrs_found_user_not_functional')
      redirect_to(action: 'list') && (return false)
    end

    if @tariffs.empty?
      flash[:notice] = _('No_tariffs_found_user_not_functional')
      redirect_to(action: 'list') && (return false)
    end

    @i = @user.get_invoices_status

    @bl_global_setting = Confline.get_value('blacklist_enabled', 0).to_i.equal?(1) ? 'Yes' : 'No'
    @pbx_pools = PbxPool.where(owner_id: current_user.id).order('name ASC').all.map { |pool| [pool.name, pool.id] }
  end

  def default_user_update
    owner = correct_owner_id

    @invoice = invoice_params_for_user

    blacklist_whitelist_number_pool_params_fix
    params[:user][:send_invoice_types] = @invoice
    params[:user][:generate_invoice] = params[:user][:generate_invoice].to_i
    params[:user][:recording_enabled] = params[:recording_enabled]
    params[:user][:recording_forced_enabled] = params[:recording_forced_enabled]
    params[:user][:allow_loss_calls] = params[:allow_loss_calls].to_i
    params[:user][:hide_non_answered_calls] = params[:hide_non_answered_calls].to_i
    params[:user][:block_conditional_use] = params[:block_conditional_use].to_i
    params[:user][:block_at] = params[:block_at_date][:year].to_s + '-' + params[:block_at_date][:month].to_s + '-' + params[:block_at_date][:day].to_s
    params[:user][:warning_email_active] = params[:warning_email_active].to_i
    params[:user][:invoice_zero_calls] = params[:show_zero_calls].to_i
    params[:user][:generate_empty_invoices] = params[:generate_empty_invoices].to_i
    params[:user][:acc_group_id] = params[:accountant_type]
    params[:user][:cyberplat_active] = params[:cyberplat_active].to_i
    params[:user][:balance] = current_user.convert_curr(params[:user][:balance].to_d)
    params[:user][:recording_hdd_quota] = (params[:user][:recording_hdd_quota].to_d * 1048576).to_i

    delete_older_than = params[:user][:recordings_delete_older_than].to_s.strip
    params[:user][:recordings_delete_older_than] = if delete_older_than.present?
                                          delete_older_than.to_i < 0 ? '0' : delete_older_than.to_i.to_s
                                        else
                                          '-1'
                                        end
    params[:user] = User.default_blacklist_params(params[:user])
    params[:user][:simple_user_group_id] = params[:simple_user_group_id].to_i
    params[:user][:hide_callerid] = params[:privacy][:hide_callerid].to_i

    warning_balance_email = params[:warning_balance_email].to_s
    if warning_balance_email.to_s.length > 0 && !Email.address_validation(warning_balance_email)
      flash[:notice] = _('Please_enter_correct_warning_balance_email')
      redirect_to(action: :default_user) && (return false)
    end

    params[:user][:warning_balance_email] = warning_balance_email

    # for validating threshold values
    # routing_thresholds = {}
    # routing_thresholds[:routing_threshold] = params[:user][:routing_threshold].to_s.strip
    # routing_thresholds[:routing_threshold_2] = params[:user][:routing_threshold_2].to_s.strip
    # routing_thresholds[:routing_threshold_3] = params[:user][:routing_threshold_3].to_s.strip
    # blacklist_lcrs = {}
    # blacklist_lcrs[:blacklist_lcr] = params[:user][:blacklist_lcr]
    # blacklist_lcrs[:blacklist_lcr_2] = params[:user][:blacklist_lcr_2]
    # blacklist_lcrs[:blacklist_lcr_3] = params[:user][:blacklist_lcr_3]
    # validate_with_letters = false

    # flash[:notice], err = Application.validate_routing_threshold_values(routing_thresholds, blacklist_lcrs, validate_with_letters)

    # if err == 1
    #   redirect_to :action => :default_user and return false
    # end

    params[:user][:minimal_charge] = params[:minimal_charge_value].to_i
    minimal_charge_date = params[:minimal_charge_date]
    if params[:minimal_charge_value].to_i != 0 && minimal_charge_date
      year = minimal_charge_date[:year].to_i
      month = minimal_charge_date[:month].to_i
      params[:user][:minimal_charge_start_at] = Time.gm(year, month, 1, 0, 0, 0)
    elsif params[:minimal_charge_value].to_i == 0
      params[:user][:minimal_charge_start_at] = nil
    end

    if params[:unlimited].to_i == 1
      params[:user][:credit] = -1
    else
      params[:user][:credit] = params[:credit].to_s.gsub(/[,;]/, '.').to_d
      params[:user][:credit] = 0 if params[:user][:credit] < 0
    end

    if params[:daily_unlimited].to_i == 1
      params[:user][:daily_credit_limit] = 0
    else
      params[:user][:daily_credit_limit] = params[:daily_credit_limit].to_s.gsub(/[,;]/, '.').to_d
      params[:user][:daily_credit_limit] = 0 if params[:user][:daily_credit_limit] < 0
    end

    params[:user][:max_call_rate] = params[:max_call_rate].to_s.gsub(/[,;]/, '.').to_d
    params[:user][:max_call_rate] = 0 if params[:user][:max_call_rate] < 0

    # privacy
    if params[:privacy].present?
      if params[:privacy][:global].to_i == 1
        params[:user][:hide_destination_end] = -1
      else
        params[:user][:hide_destination_end] = params[:privacy].slice(:csv, :gui, :pdf).values.sum { |value| value.to_i }
      end
    end

    if params[:username_length].strip.to_i < 1
      flash[:notice] = _('Username_must_be_longer', 0)
      redirect_to(action: :default_user) && (return false)
    end

    password_length = params[:password_length].strip.to_i

    if User.use_strong_password?
      if password_length < 8
        flash[:notice] = _('Password_must_be_longer', 7)
        redirect_to(action: :default_user) && (return false)
      end
    else
      if password_length < 6
        flash[:notice] = _('Password_must_be_longer', 5)
        redirect_to(action: :default_user) && (return false)
      end
    end

    if password_length > 30
      flash[:notice] = _('Password_cannot_be_longer_than')
      redirect_to(action: :default_user) && (return false)
    end

    if !Email.address_validation(params[:address][:email]) && params[:address][:email].to_s.length.to_i > 0
      flash[:notice] = _('Email_address_not_correct')
      redirect_to(action: :default_user) && (return false)
    end

    unless params[:warning_email_balance].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance].to_s == ''
      flash[:notice] = _('user_warning_balance_numerical')
      redirect_to(action: :default_user, warning_email_balance: params[:warning_email_balance]) && (return false)
    end

    unless params[:warning_email_balance_admin].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance_admin].to_s == ''
      flash[:notice] = _('admin_warning_balance_numerical')
      redirect_to(action: 'default_user', warning_email_balance_admin: params[:warning_email_balance_admin]) && (return false)
    end

    unless params[:warning_email_balance_manager].to_s =~ /^-?[\d]+([\,\.\;][\d]+){0,1}$/ || params[:warning_email_balance_manager].to_s == ''
      flash[:notice] = _('manager_warning_balance_numerical')
      redirect_to(action: 'default_user', warning_email_balance_manager: params[:warning_email_balance_manager]) && (return false)
    end

    params[:warning_email_balance] = params[:warning_email_balance].to_s.strip.sub(/[\,\.\;]/, '.').to_d
    params[:warning_email_balance_admin] = params[:warning_email_balance_admin].to_s.strip.sub(/[\,\.\;]/, '.').to_d
    params[:warning_email_balance_manager] = params[:warning_email_balance_manager].to_s.strip.sub(/[\,\.\;]/, '.').to_d

    if params[:warning_email_active]
      warning_email_hour = params[:user][:warning_email_hour].to_i
      params[:user][:warning_email_hour] = warning_email_hour != -1 ? params[:date][:user_warning_email_hour].to_i : warning_email_hour
    end

    Confline.set_default_object(User, owner, params[:user])
    Confline.set_default_object(Address, owner, params[:address])
    tax = tax_from_params
    @bl_global_setting = Confline.get_value('blacklist_enabled', 0).to_i.equal?(1) ? 'Yes' : 'No'
    tax[:total_tax_name] = 'TAX' if tax[:total_tax_name].blank?
    tax[:tax1_name] = params[:total_tax_name].to_s if params[:tax1_name].blank?
    Confline.set_default_object(Tax, owner, tax)

    params[:password_length] = 8 if params[:password_length].to_i < 1
    Confline.set_value('Default_User_password_length', params[:password_length].to_i, owner)
    Confline.set_value('Default_User_username_length', params[:username_length].to_i, owner)

    if User.current.try(:currency)
      user_exchange_rate = User.current.currency.exchange_rate.to_d
      params[:warning_email_balance] = (params[:warning_email_balance].to_d / user_exchange_rate).to_d
      params[:warning_email_balance_admin] = (params[:warning_email_balance_admin].to_d / user_exchange_rate).to_d
      params[:warning_email_balance_manager] = (params[:warning_email_balance_manager].to_d / user_exchange_rate).to_d
    end

    Confline.set_value('Default_User_allow_login_receive_email', params[:allow_login_receive_email], owner)
    Confline.set_value('Default_User_allow_change_callerid', params[:allow_change_callerid], owner)
    Confline.set_value('Default_User_warning_email_balance', params[:warning_email_balance], owner)
    Confline.set_value('Default_User_warning_email_balance_admin', params[:warning_email_balance_admin], owner)
    Confline.set_value('Default_User_warning_email_balance_manager', params[:warning_email_balance_manager], owner)

    flash[:status] = _('Default_User_Saved')
    redirect_to(action: :default_user)
  end

  # lets hope thats temporary hack so that we wouldnt duplicate code
  # when dinamicaly generating queries. may be someday we wouldnt be
  # generating them this way.
  def users_sql
    joins = []
    joins << 'LEFT JOIN tariffs ON users.tariff_id = tariffs.id'
    joins << 'LEFT JOIN addresses ON users.address_id = addresses.id'
    joins << 'LEFT JOIN lcrs ON users.lcr_id = lcrs.id'
    select = []
    select << 'users.*'
    select << 'addresses.city, addresses.county'
    select << 'lcrs.name AS lcr_name'
    select << 'tariffs.name AS tariff_name'
    [select.join(','), joins.join(' ')]
  end

  def users_weak_passwords
    if current_user.is_admin?
      select, join = users_sql
      @users = User.select(select).joins(join).where(["password = SHA1('') or password = SHA1(username)"])
    end
  end

  def users_postpaid_and_allowed_loss_calls
    @page_title = _('User_is_set_to_postpaid_and_allowed_loss_calls')
    @page_icon = 'vcard.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Loss_Making_Calls'
    @users_postpaid_and_loss_calls = User.where(postpaid: 1, allow_loss_calls: 1).to_a

    # order
    @options = params.reject { |key, _| %w(controller action).member? key.to_s }

    @options[:order_desc] = params[:order_desc].to_i
    @options[:order_by] = params[:order_by]

    @users_postpaid_and_loss_calls.sort_by! do |user|
      nice_user(@options[:order_by] == 'user' ? user : user.owner).downcase
    end
    @users_postpaid_and_loss_calls.reverse! if @options[:order_desc].to_i.zero?
  end

  def default_user_errors_list
    @page_title, @page_icon, @help_link = [_('Default_users_are_set_to_postpaid_and_allowed_loss_calls'),
                                           'vcard.png',
                                           'http://wiki.kolmisoft.com/index.php/Loss_Making_Calls']

    ownr = Confline.get_default_user_pospaid_errors
    ids = []
    ownr.each { |owner| ids << owner['owner_id'] }
    @default_users_postpaid_and_loss_calls = User.where(id: ids)

    # order
    @options = params.reject { |key, _| %w(controller action).member? key.to_s }

    @options[:order_desc] = params[:order_desc].to_i
    @options[:order_by] = params[:order_by]

    @default_users_postpaid_and_loss_calls = User.where(id: ids).to_a.sort_by! { |user| nice_user(user).downcase }
    @default_users_postpaid_and_loss_calls.reverse! if @options[:order_desc].to_i.zero?
  end

  # we need to find all accountants that might be responsible for admins users, so that we could
  # show them in /users/edit/X or /users/default_user. but only for admin. and there would be no
  # purpose to show that list /users/edit/X if X would be smt other than simple admins users.
  # But that's in theory, at this moment we dont have infomration about user - @user is set in
  # controller's action, dont know why...
  def find_responsible_accountants
    @responsible_accountants = User.responsible_acc if admin? || accountant?
  end

  def reseller_users_restriction
    reseller? && (!reseller_active? || ((current_user.own_providers == 1) && !reseller_pro_active?))
  end

  def default_user_options(session_user_stats, its_list)
    default = {
      items_per_page: session[:items_per_page].to_i,
      page: '1',
      order_by: 'nice_user',
      order_desc: 0,
      s_username: '',
      s_first_name: '',
      s_last_name: '',
      s_agr_number: '',
      s_acc_number: '',
      s_clientid: '',
      sub_s: '-1',
      user_type: '-1',
      s_email: '',
      s_id: ''
    }
    default[:responsible_accountant_id] = '' if its_list

    options = params[:clean] || !session_user_stats ? default : session_user_stats

    default.each { |key, _value| options[key] = params[key].strip if params[key] }
    options[:order_by_full] = options[:order_by] + (options[:order_desc] == 1 ? ' DESC' : ' ASC')
    options[:order] = User.users_order_by(params, options)

    options
  end

  def get_users_map
    output = []
    style = "width='177px' style='margin-left:20px;padding-left:6px;font-size:10px;font-weight: normal;'"
    @user_str = params[:livesearch].to_s

    unless @user_str.blank?
      output, @total_users = User.seek_by_filter(current_user, @user_str, style, params)
    end

    if params[:empty_click].to_s == 'true'
      output << ["<tr><td id='-2' #{style}>" << _('Enter_value_here') << '</td></tr>']
    end

    render(text: output.join)
  end

  def get_partner_resellers_map
    user_str = params[:livesearch].to_s
    resellers = User.select("users.id, users.username, users.first_name, users.last_name, users.usertype, #{SqlExport.nice_user_sql}")
                    .joins("JOIN users AS resellers ON users.owner_id = resellers.id AND resellers.owner_id = #{current_user_id}")
    resellers_count = resellers.size
    output = Application.seek_by_filter_sql(resellers, resellers_count, params[:empty_click].to_s, user_str)
    render(text: output)
  end
  # TODO: SPRINT: 202
  # def user_reassigning
  # end

  # def reassign_user
  # end

  def carriers_list
    @page_title = _('Carriers_List')
    if @user.is_pbx?
      @client = kazoo_api_client(@user.id)
      if @client.present?
        @carriers = @client.get_carriers
        flash_array_errors_for(_('PBX_API_Errors'), @client.error) unless @client.error.empty?
      end
    else
      redirect_to(:root) && (return false)
    end
  end

  def carrier_new
    @page_title = _('New_Carrier')
    if @user.is_pbx? && @user.pbx_acc_id.present?
      @options = {
        caller_id_options: {type: 'external'},
        enabled: true,
        gateways: [{
            format_from_uri: 'true',
            codecs: %w[PCMU PCMA],
            progress_timeout: 6
        }],
        rules: [
            '^\+{0,1}1{0,1}(\d{10})$'
        ],
        peer: 'false'
      }
    else
      redirect_to(:root) && (return false)
    end
  end

  def carrier_create
    @page_title = _('New_Carrier')
    params[:id] = nil
    @options = params
    if @user.is_pbx?
      client = kazoo_api_client(@user.id)
      if client.present?
        params[:gateways][0][:progress_timeout] = params[:gateways][0][:progress_timeout].to_i
        carrier = client.create_carrier(params)
        client.validate_carriers(carrier)
        check_suffix_and_prefix(client)
        if client.error.present?
          flash_array_errors_for(_('PBX_API_Errors'), client.error)
          render(action: :carrier_new) && (return false)
        else
          flash[:status] = _('Carrier_successfully_created')
          redirect_to action: :carriers_list, id: @user.id
        end
      end
    else
      redirect_to(:root) && (return false)
    end
  end

  def carrier_edit
    @page_title = _('Edit_Carrier')
    @options = {}
    if @user.is_pbx? && params[:carrier_id].present?
      client = kazoo_api_client(@user.id)
      if client.present?
        carrier = client.get_carrier(params[:carrier_id])
        unless client.error.empty?
          flash_array_errors_for(_('PBX_API_Errors'), client.error)
          redirect_to(action: :carrier_list, id: @user.id) && (return false)
        end
        @options = carrier['data'].deep_symbolize_keys
      end
    else
      redirect_to(:root) && (return false)
    end
  end

  def carrier_update
    @page_title = _('Edit_Carrier')
    @options = params
    if @user.is_pbx?
      client = kazoo_api_client(@user.id)

      if client.present?
        carrier = client.change_carrier(params[:carrier_id], params)
        client.validate_carriers(carrier)
        check_suffix_and_prefix(client)
        if client.error.present?
          flash_array_errors_for(_('PBX_API_Errors'), client.error)
          render(action: :carrier_edit) && (return false)
        else
          flash[:status] = _('Carrier_successfully_updated')
          redirect_to action: :carriers_list, id: @user.id
        end
      end
    else
      redirect_to(:root) && (return false)
    end
  end

  def carrier_delete
    if @user.is_pbx?
      client = kazoo_api_client(@user.id)
      if client.present?
        @carriers = client.delete_carrier(params[:carrier_id])
        flash_array_errors_for(_('PBX_API_Errors'), client.error) unless client.error.empty?
        flash[:status] = _('Carrier_successfully_deleted') if client.error.empty?
        redirect_to action: :carriers_list, id: @user.id
      end
    else
      redirect_to(:root) && (return false)
    end
  end

  private

  def authorize_soa
    if !accountant? && (!(admin? || reseller?) || !(@user.is_user? || @user.is_pbx?) || @user.owner_id != corrected_user_id)
      dont_be_so_smart
      (redirect_to :root) && (return false)
    elsif accountant? && session[:acc_see_financial_data].to_i == 0
      not_authorized
    end
  end

  def check_blacklists
    @blacklists_on = true if admin? || partner? || reseller? || accountant_can_read?('w_b_list')
    @number_pools = NumberPool.where(owner_id: corrected_user_id).order('name ASC').all.to_a
  end

  def check_owner_for_user(user)
    user = User.where(id: user).first unless user.class == User
    user_id = user.id
    if user.blank?
      flash[:notice] = _('User_was_not_found')
      redirect_to(action: 'list') && (return false)
    end

    no_permission = _('You_have_no_permission')
    if accountant?
      owner_id = User.where(id: session[:user_id].to_i).first.get_owner.id.to_i
      if user_id == session[:user_id]
        redirect_to(action: 'personal_details') && (return true)
      elsif (user.is_admin? || user.is_accountant?) || (user.owner_id != owner_id)
         flash[:notice] = no_permission
        redirect_to(action: 'list') && (return false)
      elsif !current_user.acc_assigned_to_user?(user_id) &&
        current_user.show_only_assigned_users == 1
        dont_be_so_smart
        redirect_to(:root) && (return false)
      end

    else
      owner_id = session[:user_id]
    end

    if user.owner_id != owner_id
      flash[:notice] = no_permission
      redirect_to(action: 'list') && (return false)
    end
    true
  end

  # Checks if accountant is allowed to create devices.
  def check_for_accountant_create_user
    if accountant? && session[:acc_user_create] != 2
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  # Clears values accountant is not allowed to send.
  def sanitize_user_params_by_accountant_permissions(user = nil)
    if accountant?
      if session[:acc_user_create_opt_1] != 2
        if params[:action] != 'update'
          length = Confline.get_value('Default_User_password_length', correct_owner_id).to_i
          length = 8 if length <= 0
          params[:password] = {} if params[:password].nil?
          params[:password][:password] = random_password(length)
        else
          params[:password] = nil
        end
      end
      {acc_user_create_opt_2: [:usertype],
       acc_user_create_opt_3: [:lcr_id],
       acc_user_create_opt_4: [:tariff_id],
       acc_user_create_opt_5: [:balance],
       acc_user_create_opt_6: [:postpaid, :hidden],
       acc_user_create_opt_7: [:call_limit]
      }.each do |option, fields|
        fields.each { |field| params[:user].except!(field) if session[option] != 2 }
      end
      params[:password] = nil if user.try(:is_admin?)
    end
  end

  def check_params
    unless params[:user]
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def find_user
    join = ['LEFT JOIN `addresses` ON `addresses`.`id` = `users`.`address_id`']
    join << 'LEFT JOIN `taxes` ON `taxes`.`id` = `users`.`tax_id`'
    join << 'LEFT JOIN `tariffs` ON `tariffs`.`id` = `users`.`tariff_id`'
    @user = User.select('users.*, tariffs.purpose').joins([join.join(' ')])
                .where(['users.id = ?', params[:id].to_i]).first

    if !@user || (@user.owner_id != current_user.get_correct_owner_id && params[:action].to_s != 'edit')
      flash[:notice] = _('User_not_found')
      redirect_to(:root) && (return false)
    end
  end

  def find_user_from_session
    @user = User.where(id: session[:user_id]).first

    unless @user
      flash[:notice] = _('User_not_found')
      redirect_to(:root) && (return false)
    end
  end

  def find_devicegroup
    @devicegroup = Devicegroup.includes(:user).where(['devicegroups.id = ? AND users.owner_id = ?', params[:id], correct_owner_id]).references(:user).first
    unless @devicegroup
      flash[:notice] = _('Dev_group_not_found')
      redirect_to(:root) && (return false)
    end
  end

  def find_customrate
    @customrate = Customrate.where(id: params[:id]).first

    if @customrate.blank?
      flash[:notice] = _('Customrate_not_found')
      redirect_to(:root) && (return false)
    end
  end

  def find_ard
    @ard = Acustratedetail.where(id: params[:id]).first

    if @ard.blank?
      flash[:notice] = _('Acustratedetail_not_found')
      redirect_to(:root) && (return false)
    end
  end

  def find_ard_all
    if params[:action] == 'user_ard_time_edit'
      dt = params[:daytype] ? params[:daytype] : ''
    else
      dt = params[:dt] ? params[:dt] : ''
    end
    @ards = Acustratedetail.where(customrate_id: @customrate.id, start_time: params[:st], daytype: dt).order('acustratedetails.from ASC, artype ASC')
    if !@ards || (@ards && @ards.size.to_i == 0)
      flash[:notice] = _('Acustratedetails_not_found')
      redirect_to(:root) && (return false)
    end
  end

  def check_with_integrity
    session[:integrity_check] = current_user.integrity_recheck_user if current_user
  end

  def check_rs_user_count
    users_limit = 2
    if User.where(owner_id: current_user.id).count >= users_limit
      flash[:notice] = _('You_have_no_view_permission')
      redirect_to(:root) && (return false)
    end
  end

  def check_selected_rs_user_count
    users_count = User.where(owner_id: params[:id]).count
    if (params[:own_providers].to_i == 1) && (users_count > 2)
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def invoice_params_for_user
    value = 0
    %i(simplified_pdf simplified_csv i2 i3 i4 i5 i6 i7 xlsx).each { |key|
      value += params[key].to_i
    }
    value
  end

  def default_blacklist_thresholds_and_lcrs
    @bl_global_threshold, @bl_global_threshold_2, @bl_global_threshold_3 = User.find_global_thresholds
    @bl_default_lcr, @bl_default_lcr_2, @bl_default_lcr_3 = User.find_global_lcrs
  end

  def delete_some_params_if_partner
    # payments params
    params[:cyberplat_active] = '0'
    # privacy params
    params[:privacy] = { hide_destination_end: 0 }
    # recordings params
    params[:recording_enabled] = params[:recording_forced_enabled] = '0'
    params[:user][:recording_hdd_quota] = params[:user][:recordings_email] = ''
    params[:user][:recordings_delete_older_than] = '-1'
    # minimal charge params
    params[:minimal_charge_value], params[:minimal_charge_date] = ['0', nil]
    # blacklist params
    params[:user][:blacklist_enabled] = 'no'
    params[:user][:routing_threshold] = params[:user][:routing_threshold_2] = params[:user][:routing_threshold_3] = ''
    params[:user][:blacklist_lcr] = params[:user][:blacklist_lcr_2] = params[:user][:blacklist_lcr_3] = '-1'
  end

  def redirect_to_personal_details
    if params[:id].to_i.zero?
      redirect_to(action: 'personal_details')
      false
    end
  end

  def find_lcrs
    @lcrs = current_user.load_lcrs(order: 'name ASC')
  end

  def blacklist_whitelist_number_pool_params_fix
    if admin? || partner? || reseller? || accountant_can_write?('w_b_list')
      case params[:user][:enable_static_list].to_s
        when 'blacklist'
          params[:user][:static_list_id] = params[:user][:static_list_id_blacklist]
        when 'whitelist'
          params[:user][:static_list_id] = params[:user][:static_list_id_whitelist]
      end

      case params[:user][:enable_static_source_list].to_s
        when 'blacklist'
          params[:user][:static_source_list_id] = params[:user][:static_source_list_id_blacklist]
        when 'whitelist'
          params[:user][:static_source_list_id] = params[:user][:static_source_list_id_whitelist]
      end

      params[:user].delete(:static_list_id_blacklist)
      params[:user].delete(:static_list_id_whitelist)
      params[:user].delete(:static_source_list_id_blacklist)
      params[:user].delete(:static_source_list_id_whitelist)
    end
  end

  def acc_can_read?
    return if accountant_can_read?('user_manage') && accountant_can_read?('device_manage')
    not_authorized
  end

  def acc_can_write?
    return if accountant_can_read?('user_manage') && accountant_can_write?('device_manage')
    not_authorized
  end

  def check_suffix_and_prefix(client)
    client.error << _('Invalid_prefix') if !is_number_or_prefix?(params[:gateways][0][:prefix]) && params[:gateways][0][:prefix].present?
    client.error << _('Invalid_Suffix') if !is_number?(params[:gateways][0][:suffix]) && params[:gateways][0][:suffix].present?
    client
  end

  def check_pbx_server
    server = Server.where(id: @user.pbx_server_id).first
    access_denied unless server
  end

  def update_pbx_user(user, options)
    client = kazoo_api_client(user.id)
    if client.present?
      response = client.update_user(options)
      client.validate_users(response)
      flash_array_errors_for(_('PBX_API_Errors'), client.error) if client.error.present?
    end
  end

  def pbx_user_id(user)
    client = kazoo_api_client(user.id)
    user_id = ''
    if client.present?
      user_id = client.get_first_user_id
      flash_array_errors_for(_('PBX_API_Errors'), client.error) if client.error.present?
    end
    user_id
  end
end
