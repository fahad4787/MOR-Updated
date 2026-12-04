# -*- encoding : utf-8 -*-
# Emails managing and sending.
class EmailsController < ApplicationController
  require 'enumerator'
  require 'net/pop'
  include ApplicationHelper
  # require 'pop_ssl'
  BASE_DIR = "/tmp/attachements"
  layout 'callc'

  before_action :check_post_method, only: [:destroy, :create, :update]
  before_action :check_localization
  before_action :authorize, except: [:email_callback]
  before_action :find_email, only: [:edit, :update, :show_emails, :list_users, :destroy, :send_emails, :send_emails_from_cc]
  before_action :find_session_user, only: [:edit, :update, :show_emails, :destroy]

  def index
    redirect_to(action: :list) && (return false)
  end

  def new
    @page_title = _('New_email')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Email_variables'
    @email = Email.new
    #   @user = User.find(session[:user_id])
  end

  def create
    @page_title = _('New_email')
    @page_icon = "add.png"

    @email = Email.new(params[:email])
    @email.assign_attributes(date_created: Time.now, callcenter: session[:user_cc_agent], owner: current_user)
    if @email.save
      flash[:status] = _('Email_was_successfully_created')
      if session[:user_cc_agent].to_i != 1
        redirect_to action: :list
      else
        redirect_to action: :emeils_callcenter
      end
    else
      flash[:notice] = _('Email_was_not_created')
      render :new
    end
  end

  # In before filter : @email, @user
  def edit
    @help_link = 'http://wiki.kolmisoft.com/index.php/Email_variables'
    @page_title = _('Edit_email') + ': ' + @email.name
    @page_icon = 'edit.png'
    ['subject', 'body'].each { |attribute|
      @email.assign_attributes(attribute => to_utf(@email.send(attribute)).html_safe)
    }
  end

  # In before filter : @email, @user
  def update
    @user = User.where(id: session[:user_id]).first
    unless @user
      flash[:notice] = _('User_was_not_found')
      render(controller: :callc, action: :main)
    end

    if @email.update(params[:email])
      @email.save
      flash[:status] = _('Email_was_successfully_updated')
      if session[:user_cc_agent].to_i != 1
        redirect_to action: :list
      else
        redirect_to action: :emeils_callcenter
      end
    else
      flash[:notice] = _('Email_was_not_updated') + ': ' + _('Wrong_email_variables') + " <a href='http://wiki.kolmisoft.com/index.php/Email_variables'>wiki</a>"
      render action: :edit, id: params[:id], ccc: @ccc
    end
  end

  def list
    @page_title = _('Emails')
    @page_icon = 'email.png'

    @emails = Email.select('*').where(["owner_id= ? and (callcenter='0' or callcenter is null)", session[:user_id]]).joins("LEFT JOIN (SELECT data, data2, COUNT(*) as emails FROM actions WHERE (action = 'email_sent' or action = 'warning_balance_send') GROUP BY data2) as actions ON (emails.id = actions.data2)").all
    @email_sending_enabled = Confline.get_value('Email_Sending_Enabled', 0).to_i == 1
    if @emails.size.to_i == 0 && session[:usertype] == 'reseller'
      user = User.find(session[:user_id])
      user.create_reseller_emails
      @emails = Email.where(["owner_id= ? and (callcenter='0' or callcenter is null)", session[:user_id]])
      .joins("LEFT JOIN (SELECT data, data2, COUNT(*) as emails FROM actions WHERE (action = 'email_sent' or action = 'warning_balance_send') GROUP BY data2) as actions ON (emails.id = actions.data2)")
    end
  end

  def emeils_callcenter
    @page_title = _('Emails')
    @page_icon = 'email.png'
    @emails = (session[:usertype].to_s != 'admin') ?
        Email.where(["(owner_id= ? or owner_id='0') and callcenter='1'", session[:user_id]]) :
        Email.where("callcenter='1'")
    @email_sending_enabled = Confline.get_value('Email_Sending_Enabled', 0).to_i == 1
  end

# In before filter : @email, @user

  def show_emails
    @page_title = _('show_emails') + ': ' + @email.name
    @page_icon = 'email.png'
  end

# In before filter : @email

  def list_users
    @page_title = _('Email_sent_to_users') + ': ' + @email.name
    @page_icon = 'view.png'

    @page = 1
    params_page = params[:page]
    @page = params_page.to_i if params_page && params_page.to_i > 0
    items_per_page = session[:items_per_page]
    params_id = params[:id]
    @total_pages = (Action.where(["data2 = ? AND (action = 'email_sent' or action = 'warning_balance_send')", params_id]).to_a.size.to_d / items_per_page.to_d).ceil

    @actions = Action.where(["data2 = ? AND (action = 'email_sent' or action = 'warning_balance_send')", params_id])
    .offset((@page - 1) * items_per_page)
    .limit(items_per_page).all
  end

  # In before filter : @email
  def destroy
    @email.destroy
    flash[:status] = _('Email_deleted')
    if session[:user_cc_agent].to_i != 1
      redirect_to action: :list
    else
      redirect_to action: :emeils_callcenter
    end
  end

  # In before filter : @email
  def send_emails
    @page_title = _('Send_email') + ': ' + @email.name
    @page_icon = 'email_go.png'

    @email_sending_enabled = Confline.get_value('Email_Sending_Enabled', 0).to_i == 1

    if !@email_sending_enabled || @email.template != 0
      dont_be_so_smart
      redirect_to(controller: 'emails', action: 'list') && (return false)
    end

    send_emails_params

    @users, @search = User.get_users_with_emails(session[:user_id], @options)
    @user_id_max = User.maximum('id')
    @user_types = %w(all postpaid prepaid reseller user)

    # find selected users and send email to them
    @users_list = []
    to_email = params[:to_be_sent]

    if to_email && params[:send]
      to_email.each do |user_id, do_it|
        if do_it == 'yes'
          user = User.find(user_id)
          @users_list << user
        end
      end
      if @users_list.blank?
        flash[:notice] = _('no_users_selected')
        redirect_to(action: 'list')
      else
        send_all(@users_list, @email)
      end
      # sent email to users
    end
    redirect_to(action: 'list') unless @users_list.empty?
  end

  def send_emails_params
    owner = accountant? ? 0 : session[:user_id]
    tariffs = %w(user user_wholesale user_by_provider)
    @tariffs = Tariff.where("owner_id = ? AND purpose IN (?)", owner, tariffs).order(:name)
    default_options = {shu: 1, sbu: 1}
    params_clean = params[:clean]
    params_balance = params[:email][:balance]
    params[:email][:balance] = is_numeric?(params_balance) ? params_balance : ''
    params_email = params[:email]
    send_email_session = session[:send_email_options]
    @options = params_clean ? default_options : send_email_session ? send_email_session : default_options

    if params_clean
      @options = default_options
      @options[:search] = 0
    elsif params_email
      @options = params_email
      @options[:search] = 1
    end

    session[:send_email_options] = @options
  end

  # In before filter : @email
  def send_emails_from_cc
    @page_title = _('Send_email') + ': ' + @email.name.to_s
    @page_icon = 'email_go.png'

    @search_agent = params[:agent]
    @agents = User.where(call_center_agent: 1)

    @clients = CcClient.whit_main_contact(@search_agent)

    @page = 1
    params_page = params[:page]
    @page = params_page.to_i if params_page

    @total_pages = (@clients.size.to_d / session[:items_per_page].to_d).ceil
    @all_clients = @clients
    @clients = []
    @a_number = []
    iend = ((session[:items_per_page] * @page) - 1)
    all_clients_size = @all_clients.size - 1
    iend = all_clients_size if iend > all_clients_size
    for index in ((@page - 1) * session[:items_per_page])..iend
      @clients << @all_clients[index]
    end

    # Find selected users and send email to them
    @clients_list = []
    # My_debug params[:to_be_sent].to_yaml
    to_email = params[:to_be_sent]
    if to_email
      to_email.each do |client_id, do_it|
        if do_it == 'yes'
          client = CcClient.whit_email(client_id)
          @clients_list << client
        end
      end

      # Sent email to users
      send_all(@clients_list, @email)
    end

    redirect_to(action: :emeils_callcenter) unless @clients_list.empty?
  end

  def send_all(users, email)
    session_user_id = session[:user_id]
    status = Email.send_email(email, users, Confline.get_value('Email_from', session_user_id.to_i), 'send_all', owner: session_user_id)
    email_sent = _('Email_sent')
    if status.first == email_sent
      flash[:status] = email_sent
    else
      if session[:usertype] == 'admin'
        flash[:notice] = _('Something_is_wrong_please_consult_help_link')
        flash[:notice] += "<a id='exception_info_link' href='http://wiki.kolmisoft.com/index.php/Configuration_from_GUI#Emails' target='_blank'><img alt='Help' src='#{Web_Dir}/images/icons/help.png' title='#{_('Help')}' /></a>".html_safe
      else
        flash[:notice] = "#{_('There_were_errors')}. #{_('Contact_Administrator')}"
      end
    end
  end

  # Send_all
  def EmailsController::send_test(id)
    user = User.find(id)
    email = Email.where(["name = 'registration_confirmation_for_user' AND owner_id = ?", id]).first

    users = []
    users << user
    variables = Email.email_variables(user, nil, owner: id)

    # Ticket #9050 - send test_email the same way invoices are sent
    # Send_email(email, Confline.get_value("Email_from", id), users, variables)

    status = _('email_not_sent')
    if Confline.get_value('Email_Sending_Enabled', 0).to_i == 1
      smtp_server = Confline.get_value('Email_Smtp_Server', id).to_s.strip
      smtp_user = Confline.get_value('Email_Login', id).to_s.strip
      smtp_pass = Confline.get_value('Email_Password', id).to_s.strip
      smtp_port = Confline.get_value('Email_Port', id).to_s.strip

      from = Confline.get_value('Email_from', id).to_s

      to = variables[:user_email]

      email_body = nice_email_sent(email, variables)
      email_subject = nice_email_subject(email, variables)
      begin
        system_call = ApplicationController::send_email_dry(from.to_s, to.to_s, email_body, email_subject, '', "'#{smtp_server}:#{smtp_port}' -xu '#{smtp_user}' -xp $'#{smtp_pass.gsub("'", "\\\\'")}'", email[:format], id)

        if defined?(NO_EMAIL) and NO_EMAIL.to_i == 1
          # Do nothing
        else
          email_sent = system(system_call)
          status = _('Email_sent') if email_sent
        end
      rescue
        return status
      end
    else
      status = _('Email_disabled')
    end

    status
  end

  def EmailsController::send_to_users_paypal_email(order)
    email = Email.where("name = 'calling_cards_data_to_paypal' AND owner_id = #{0}").first

    users = []
    users << order
    user_mail = order.email
    cards = order.cards

    admin = []
    adm = User.find(0)
    admin << adm

    admin_email = adm.email
    details = (ActionController::Base.new.render_to_string partial: 'emails/email_calling_cards_purchase', locals: {cards: cards}).html_safe
    user = User.new(usertype: 'user', username: 'Card', first_name: order.first_name, last_name: order.last_name)
    varables = Email.email_variables(user, nil, {cc_purchase_details: details}, {user_email_card: order.email})
    EmailsController::send_email(email, admin_email, users, varables)
    MorLog.my_debug '_____________________________'
    MorLog.my_debug admin_email
    MorLog.my_debug user_mail
    MorLog.my_debug '_____________________________'
    EmailsController::send_email(email, user_mail, admin, cc_purchase_details: details)
  end

  def EmailsController::send_email(email, email_from, users, assigns = {})
    if Confline.get_value('Email_Sending_Enabled', 0).to_i == 1
      status = Email.send_email(email, users, email_from, 'send_email', assigns: assigns, owner: assigns[:owner], api: assigns[:api])
      status.uniq.each { |index| @e = index + '<br>' }
      return @e
    else
      return _('Email_disabled')
    end
  end

  # View used to fill in email templates (<%= variable %>). Rails 7's ActionView::Base.new needs a
  # lookup context and a compiled-template class (Rails 4 took just the assigns).
  def EmailsController.email_view(assigns)
    @email_view_class ||= ActionView::Base.with_empty_template_cache
    @email_view_class.new(ActionView::LookupContext.new([]), assigns || {}, nil)
  end

  def EmailsController::nice_email_sent(email, assigns = {})
    email_builder = EmailsController.email_view(assigns)
    email_builder.render(
        inline: EmailsController::nice_email_body(email.try(:body)),
        locals: assigns
    ).gsub("'", "&#8216;")
  end

  def EmailsController::nice_email_subject(email, assigns = {})
    email_builder = EmailsController.email_view(assigns)
    email_builder.render(
        inline: EmailsController::nice_email_body(email.try(:subject)),
        locals: assigns
    ).gsub("'", "&#8216;")
  end

  def EmailsController::nice_email_body(email_body)
    nice_body = email_body.gsub(/(<%=?\s*\S+\s*%>)/) { |symbol| symbol.gsub(/<%=/, '??!!@proc#@').gsub(/%>/, '??!!@proc#$') }
    nice_body = nice_body.gsub(/<%=|<%|%>/, '').gsub('??!!@proc#@', '<%=').gsub('??!!@proc#$', '%>')
    nice_body.gsub(/(<%=?\s*\S+\s*%>)/) { |symbol| symbol if Email::ALLOWED_VARIABLES.include?(symbol.match(/<%=?\s*(\S+)\s*%>/)[1]) }
  end

  def EmailsController::send_invoices(email, to, from, files = [], number = 0)
    smtp_server = Confline.get_value('Email_Smtp_Server', email[:owner_id].to_i).to_s.strip
    smtp_user = Confline.get_value('Email_Login', email[:owner_id].to_i).to_s.strip
    smtp_pass = Confline.get_value('Email_Password', email[:owner_id].to_i).to_s.strip
    smtp_port = Confline.get_value('Email_Port', email[:owner_id].to_i).to_s.strip

    smtp_connection = "'#{smtp_server}:#{smtp_port}'"
    smtp_connection << " -xu '#{smtp_user}' -xp $'#{smtp_pass.gsub("'", "\\\\'")}'" if smtp_user.present?

    filename_number = number.to_s.gsub(/[<,>,:,",|,?,*,\\,\/]/, '')

    address_id = Address.where(email: to).first
    user = User.where(address_id: address_id.id).first if address_id
    successfully_sent_once = 0

    to.split(';').each do |send_email_to|
      send_email_to.to_s.strip!
      begin
        to_address = if Confline.get_value('add_recipient_info').to_i == 1
                       ApplicationController::email_with_recipient(user, send_email_to)
                     else
                       send_email_to
                     end

        if user.try(:not_blocked_and_in_group)
          files.each do |file|
            File.open('/tmp/mor/invoices/' + filename_number + '_' + file[:filename].to_s.gsub(' ', '_'), 'wb') { |f_to_write| f_to_write.write(file[:file]) }
          end
          filenames = files.map { |file| "'/tmp/mor/invoices/" + filename_number + '_' + file[:filename].to_s.gsub(' ', '_') + "'" }.join(' ').to_s
          system_call = ApplicationController::send_email_dry(from.to_s, to_address, email.body.to_s, email.subject.to_s, "-a #{filenames}", smtp_connection, email[:format])

          if defined?(NO_EMAIL) && NO_EMAIL.to_i == 1
            # Do nothing
          else
            successfully_sent_once += 1 if system(system_call)
          end

          files.each do |file|
            File.delete('/tmp/mor/invoices/' + filename_number + '_' + file[:filename].to_s.gsub(' ', '_'))
          end
        end
      rescue
        return false
      end
    end

    return 'true' if successfully_sent_once > 0
  end

  def email_pop3_cronjob
    pop3_server = Confline.get_value('SMS_Email_pop3_Server')
    login = Confline.get_value('SMS_Email_Login')
    psw = Confline.get_value('SMS_Email_Password')

    sql = "SELECT sms_messages.*, sms_providers.*, sms_messages.id as 'sms_id' FROM sms_messages
         LEFT JOIN sms_providers on (sms_providers.id = sms_messages.provider_id)
         WHERE sms_providers.provider_type = 'sms_email' AND  sms_messages.status_code = '0'"
    res = ActiveRecord::Base.connection.select_all(sql)

    gres = []

    gres = Email.email_pop3_cronjob_creates(res, gres)

    Net::POP3.enable_ssl(OpenSSL::SSL::VERIFY_NONE)
    Net::POP3.start(pop3_server, Net::POP3.default_pop3s_port, login, psw) do |pop|
      if pop.mails.empty?
        'No mail.'
        #     my_debug a
      else
        pop.each_mail do |email|
          msg = email.pop
          Email.email_pop3_cronjob(gres, msg)
          email.delete
        end

      end

    end
    redirect_to(controller: :emails, action: :list) && (return false)
  end

  def email_callback
    if callback_active?
      old_callerid = params[:param1].to_s
      new_callerid = params[:param2].to_s
      if params[:subject].to_s.downcase == 'change'
        Callerid.set_callback_from_emails(old_callerid, new_callerid)
      end

      if params[:subject].to_s.downcase == 'callback'
        auth_callerid = old_callerid.gsub(/[^0-9]/, '')
        first_number = new_callerid.gsub(/[^0-9]/, '')
        second_number = params[:param3].to_s.gsub(/[^0-9]/, '')

        my_debug params.to_yaml

        auth_dev_callerid = Callerid.where("cli = '#{auth_callerid}'").first
        if auth_dev_callerid and auth_dev_callerid.email_callback.to_i == 1

          MorLog.my_debug "email2callback by #{auth_callerid} authenticated."
          # Initiating callback between #{ first_number} and #{second_number}"

          if first_number.to_i > 0 and second_number.to_i > 0

            device = Device.where("id = #{auth_dev_callerid.device_id}").first

            if device

              st = originate_call(device.id, first_number, "Local/#{first_number}@mor_cb_src/n", 'mor_cb_dst', second_number, device.callerid)

              if st.to_i == 0
                MorLog.my_debug "email callback - originating callback to '#{first_number}' and '#{second_number}'"
                Action.add_action_second(0, 'email_callback_originate', 'done', "originating callback to '#{first_number}' and '#{second_number}'")
              else
                MorLog.my_debug "#{_('Cannot_connect_to_asterisk_server')} :: email callback - originating callback to '#{first_number}' and '#{second_number}'"
                Action.add_action_second(0, 'email_callback_originate', _('Cannot_connect_to_asterisk_server'), "originating callback to '#{first_number}' and '#{second_number}'")
              end
            else
              MorLog.my_debug 'email2callback error - auth. device not found'
              Action.add_action_second(0, 'email_callback_originate', 'error', "auth. device not found, '#{first_number}' - '#{second_number}'")
            end

          else
            MorLog.my_debug "email2callback can't be initiated because bad numbers '#{first_number}' and/or '#{second_number}'"
            Action.add_action_second(0, 'email_callback_originate', 'error', "can't be initiated because bad numbers '#{first_number}' and/or '#{second_number}'")
          end

        else
          MorLog.my_debug "email2callback fail by auth_callerid: #{auth_callerid}"
          Action.add_action_second(0, 'email_callback_originate', 'error', "fail by auth_callerid: #{auth_callerid}, dst: '#{second_number}'")
        end

      end

      if params[:subject].to_s.downcase != 'callback' and params[:subject].to_s.downcase != 'change'
        MorLog.my_debug "ERROR, Subject is not correct , [#{params[:subject]}]"
        Action.add_action_second(0, 'email_callback', 'error - Unknown Action', "#{params[:subject]}")
      end
    else
      MorLog.my_debug 'ERROR, Callback addon is disabled'
      Action.add_action_second(0, 'email_callback', 'error - Callback addon is disabled', '')
    end
  end

  # Sends conmirmation email for user after registration.
  def self.send_user_email_after_registration(user, device, variables, gui = false)
    owner_id = user.owner_id
    owner = User.where(id: owner_id).first
    if (%w(admin reseller).include?(owner.usertype)) &&
        ((Confline.get_value('Send_Email_To_User_After_Registration', owner_id).to_i == 1 && !gui) ||
            (gui && Confline.get_value('Send_Email_To_User_After_Gui_Registration', owner_id).to_i == 1))
      # send mail to user with device details
      email = Email.find_by(name: 'registration_confirmation_for_user', owner_id: owner_id)
      if gui
        email = Email.find_by(name: 'registration_confirmation_for_user_gui', owner_id: owner_id)
        device = nil
      end
      email_variables = {
          password: variables[:password], reg_ip: variables[:reg_ip],
          free_ext: variables[:free_ext], email: email, owner_id: owner_id
      }
      num = self.send_email_after_registration(user, [user], device, email_variables)
      if num.to_s.gsub('<br>', '') == _('Email_sent')
        return 1, false
      else
        return 0, true
      end
    end
    return 0, false
  end

  # Send mail to admin or reseller with registered user details
  def self.send_owner_email_after_registration(user, device, variables, gui = false)
    owner_id = user.owner_id
    owner = User.where(id: owner_id).first
    owner_userype = owner.usertype
    sent_to_admin = (Confline.get_value('Send_Email_To_Admin_After_Registration').to_i == 1 && !gui) ||
        (gui && Confline.get_value('Send_Email_To_Admin_After_Gui_Registration').to_i == 1)
    sent_to_reseller = (Confline.get_value('Send_Email_To_Reseller_After_Registration', owner_id).to_i == 1 && !gui) ||
        (gui && Confline.get_value('Send_Email_To_Reseller_After_Gui_Registration', owner_id).to_i == 1)
    if (owner_userype == 'admin' && sent_to_admin) || (owner_userype == 'reseller' && sent_to_reseller)
      email = Email.find_by(name: 'registration_confirmation_for_admin', owner_id: owner_id)
      if gui
        email = Email.find_by(name: 'registration_confirmation_for_admin_gui', owner_id: owner_id)
        device = nil
      end
      email_variables = {
          password: variables[:password], reg_ip: variables[:reg_ip],
          free_ext: variables[:free_ext], email: email, owner_id: owner_id
      }
      self.send_email_after_registration(user, [owner], device, email_variables)
    end
  end

  def self.send_email_after_registration(user, users, device, variables)
    email_data = Email.email_variables(user, device,
                                       {user_ip: variables[:user_ip], login_password: variables[:password],
                                        free_ext: variables[:free_ext]}
    )
    owner_email = Confline.get_value('Email_from', variables[:owner_id])
    email_from = owner_email.blank? ? Confline.get_value('Email_from', 0) : owner_email
    EmailsController.send_email(variables[:email], email_from, users, email_data)
  end

  private

  def find_email
    @email = Email.where(id: params[:id]).first
    unless @email
      flash[:notice] = _('Email_was_not_found')
      (redirect_to :root) && (return false)
    end
    check_user_for_email(@email)
  end

  def find_session_user
    @user = User.where(id: session[:user_id]).first
    unless @user
      flash[:notice] = _('User_was_not_found')
      render controller: :callc, action: :main
    end
  end

  def check_user_for_email(email)
    email = Email.where(id: email).first if email.class.to_s == 'Integer'
    if email.owner_id != session[:user_id]
      dont_be_so_smart
      redirect_to(controller: :emails, action: :list) && (return false)
    end
    true
  end
end
