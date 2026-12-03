class CloudPbxController < ApplicationController

  layout 'callc'

  before_action :check_post_method, only: [:pbx_server_add, :pbx_server_update]
  before_action :check_localization
  before_action :authorize

  before_action :find_server, only: [:acl, :pbx_servers_edit, :pbx_server_update, :acl_summary, :destroy, :deny_carrier,
                                     :remove_acl]
  before_action :access_denied_if_pbx_servers_disabled
  before_action :access_only_for_pbx, except: [:pbx_servers_list]
  before_action :check_ip, only: [:allow_carrier, :deny_carrier]
  before_action :check_server_for_deletion, only: [:pbx_server_destroy]

  def pbx_servers_list
    @page_title = _('PBX_Servers')
    @page_icon = 'server.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Multi_Server_support'
    @pbx_servers = Server.where(server_type: :pbx)
  end

  def pbx_server_add
    server = Server.pbx_server_add(params)
    if server.save
      flash[:status] = _('Server_created')
    else
      flash_errors_for(_('Server_not_created'), server)
    end
    redirect_to action: :pbx_servers_list
  end

  def pbx_servers_edit
    @page_title = _('PBX_Server_edit')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Multi_Server_support'
  end

  def pbx_server_update
    server = Server.pbx_server_update(params, @server)
    if server.save
      server_device = server.server_device
      server_device.assign_attributes({
                                        host: server.hostname,
                                        ipaddr: server.server_ip,
                                        port: server.port
                                      })
      server_device.save
      flash[:status] = _('Server_update')
    else
      flash_errors_for(_('Server_not_updated'), server)
    end
    redirect_to action: :pbx_servers_list
  end

  def acl
    @page_title = _('ACL')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Configure_SSH_connection_between_servers'
    @acl_summary = acl_summary.split("\n")
    @server_id = @server.id
  end

  def allow_carrier
    if params[:customer_name].present? && params[:ip].present?
      command = "/usr/sbin/sup -n ecallmgr ecallmgr_maintenance allow_carrier #{params[:customer_name]} #{params[:ip]}"
      result = run_ssh_command(command, @server)
      flash[:status] = _('ACL_updated') unless result == 'error'
    else
      @server.errors.add(:ip_cannot_be_empty, _('Server_IP_cannot_be_empty')) if params[:ip].blank?
      @server.errors.add(:customer_name_cannot_be_empty, _('Customer_Name_cannot_be_empty')) if params[:customer_name].blank?
      flash_errors_for(_('ACL_not_updated'), @server)
    end
    redirect_to action: :acl, id: @server.id
  end

  def remove_acl
    command = "/usr/sbin/sup -n ecallmgr ecallmgr_maintenance remove_acl #{params[:customer_name]}"
    result = run_ssh_command(command, @server)
    flash[:status] = _('ACL_updated') unless result == 'error'
    redirect_to action: :acl, id: @server.id
  end

  def deny_carrier
    command = "/usr/sbin/sup -n ecallmgr ecallmgr_maintenance deny_carrier #{params[:customer_name]} #{params[:ip]}"
    result = run_ssh_command(command, @server)
    flash[:status] = _('ACL_updated') unless result == 'error'
    redirect_to action: :acl, id: @server.id
  end

  def acl_summary
    command = "/usr/sbin/sup -n ecallmgr ecallmgr_maintenance acl_summary | grep -E 'trusted.*system_config' "
    run_ssh_command(command, @server)
  end

  def pbx_server_destroy
    if @server.destroy
      Device.where(name: "mor_server_#{@server.id}").first.try(:destroy)
      Serverprovider.where(server_id: @server).destroy_all
      flash[:status] = _('Server_deleted')
    else
      flash_errors_for(_('Server_Not_Deleted'), @server)
    end
    redirect_to(action: :pbx_servers_list)
  end

  private

  def find_server
    @server = Server.where(id: params[:id]).first
    unless @server
      flash[:notice] = _('Server_not_found')
      redirect_to(action: :pbx_servers_list) && (return false)
    end
  end

  def run_ssh_command(command, server)
    result = ''
    unless server.local?
      begin
        Net::SSH.start(
            server.server_ip.to_s, server.ssh_username.to_s,
            port: server.ssh_port.to_i, timeout: 10,
            keys: %w[/var/www/.ssh/id_rsa], auth_methods: %w[publickey]
        ) do |ssh|
          result = ssh.exec! command
        end
      rescue Net::SSH::Exception, SystemExit, ScriptError, StandardError => error
        MorLog.my_debug "error: #{error.message}"
        result = 'error'
        flash[:notice] = _('Something_is_wrong_please_consult_help_link')
        flash[:notice] += "<a id='exception_info_link' href='http://wiki.kolmisoft.com/index.php/Configure_SSH_connection_between_servers' target='_blank'><img alt='Help' src='#{Web_Dir}/images/icons/help.png' title='#{_('Help')}' /></a>".html_safe
      end
    end
    result.to_s
  end

  def access_only_for_pbx
    @server = Server.where(id: params[:id]).first
    if @server && ((@server.server_type != 'pbx'))
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def access_denied_if_pbx_servers_disabled
    unless pbx_servers_enabled?
      dont_be_so_smart
      redirect_to(:root) && (return false)
    end
  end

  def check_ip
    if !params[:ip].match(/(\A(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)(?:[.](?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)){3}\z)|(\A(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\-]*[a-zA-Z0-9])\.)+([A-Za-z]|[A-Za-z][A-Za-z0-9\-]*[A-Za-z0-9])\z)|^dynamic\z|^\z/)
      flash[:notice] = _('IP_is_not_valid')
      redirect_to(action: :acl, id: @server.id) && (return false)
    end
  end

  def check_server_for_deletion
    user = User.where(pbx_server_id: params[:id].to_i).first
    if user
      link = ":&nbsp;<a href='#{Web_Dir}/users/edit/#{user.id}'><img src='#{Web_Dir}/images/icons/user.png'></img>#{nice_user(user)}</a>"
      flash[:notice] = _('PBX_Server_is_assigned_to_user') + link
      redirect_to(action: :pbx_servers_list) && (return false)
    end
  end
end
