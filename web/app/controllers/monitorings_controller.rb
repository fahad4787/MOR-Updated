# -*- encoding : utf-8 -*-
# MOR Monitoring Addon.
class MonitoringsController < ApplicationController
  layout 'callc'

  before_action :access_denied,
                if: -> { !admin? || !monitorings_addon_active? },
                except: [
                    :blocked_ips, :blocked_ip_unblock, :blocked_ips_access_denied, :blocked_ip_block,
                    :blocked_countries, :blocked_countries_update, :blocked_countries_map, :blocked_numbers,
                    :blocked_numbers_update
                ]
  before_action :blocked_ips_access_denied,
                if: -> { !(admin? || accountant?) },
                only: [
                    :blocked_ips, :blocked_ip_unblock, :blocked_ip_block, :blocked_countries,
                    :blocked_countries_update, :blocked_countries_map
                ]
  before_action :acc_monitorings_can_read?,
                if: :accountant?,
                only: [:blocked_ips]
  before_action :acc_monitorings_can_write?,
                if: :accountant?,
                only: [:blocked_ip_unblock, :blocked_ip_block]
  before_action :check_post_method, only: [:chanspy, :blocked_ip_unblock, :blocked_countries_update]
  before_action :blocked_ip, only: [:blocked_ip_unblock]
  before_action :new_block_ip, only: [:blocked_ips, :blocked_ip_block]
  before_action :check_if_bc_installed, only: [:blocked_countries, :blocked_countries_update, :blocked_countries_map]

  # Enable or disable channel spying globaly. Only admin has rights to set this setting and
  #   reseller if he has sufficient privileges
  def chanspy
    # Checkboxes
    %w[blacklist_enabled default_bl_rules disable_chanspy].each do |key|
      params[key] = params[key].to_i
    end

    session[:ma_setting_options] = params

    if params['default_src_score']
      src_score = Src_new_score.where(value: 'default').first
      src_score.score = params['default_src_score'].to_s.strip if src_score
      err = 1 unless src_score and src_score.save
    end

    if params['default_dst_score']
      dst_score = Dst_new_score.where(value: 'default').first
      dst_score.score = params['default_dst_score'].to_s.strip
      err = 1 unless dst_score.save
    end

    if params['default_ip_score']
      ip_score = IpNewScore.where(value: 'default').first
      ip_score.score = params['default_ip_score'].to_s.strip
      err = 1 unless ip_score.save
    end

    if err.to_i.zero?
      Confline.set_chanspy_values(params, current_user.get_correct_owner_id)

      begin
        Server.where(server_type: 'asterisk').each { |server| server.ami_cmd('mor reload') }
        flash[:status] = _('Monitorings_settings_saved')
        session[:ma_setting_options] = {}
      rescue => excep
        flash[:notice] = excep.to_s
      end
    else
      flash[:notice] = _('Score_should_be_a_natural_number')
    end

    redirect_to(action: :settings) && (return false)
  end

  def settings
    @page_title, @page_icon = [_('Dynamic_blacklisting_settings'), 'magnifier.png']

    @options = session[:ma_setting_options] || Hash.new(nil)
    @lcrs = Lcr.where(user_id: 0)

    @blacklist_enabled, @default_bl_rules, @chanspy_disabled,
    @default_routing_threshold, @default_routing_threshold_2, @default_routing_threshold_3,
    @selected_lcr_1, @selected_lcr_2, @selected_lcr_3 = Confline.set_monitorings_settings(@options)

    @default_src = Src_new_score.default_score
    @default_dst = Dst_new_score.default_score
    @default_ip = IpNewScore.default_score
  end

  def blocked_ips
    @page_title = _('Blocked_IPs')
    @page_icon = 'world_delete.png'
    @blocked_ips = BlockedIP.monitorings_blocked_ips
    @servers = Server.select("id, CONCAT('ID: ', id, ' IP: ', server_ip) AS server_name").all
  end

  def blocked_ip_unblock
    @blocked_ip.unblock
    flash[:status] = _('IP_will_be_unblocked')
    redirect_to(action: :blocked_ips) && (return false)
  end

  def blocked_ips_access_denied
    dont_be_so_smart
    (redirect_to :root) && (return false)
  end

  def blocked_ip_block
    for_all_servers = params[:blocked_ip][:server_id] == 'all'
    if @block_ip.validate_ip_for_blocking(!for_all_servers)
      for_all_servers ? block_ip_in_all_servers : @block_ip.save
      flash[:status] = _('IP_will_be_blocked_in_1_minute')
      redirect_to(action: :blocked_ips)
    else
      flash_errors_for(_('IP_was_not_blocked'), @block_ip)
      redirect_to(action: :blocked_ips, blocked_ip: params[:blocked_ip])
    end
  end

  def blocked_countries
    @page_title = _('Blocked_Countries')
    @page_icon = 'world_delete.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Blocked_Countries'

    @countries = BlockedCountries.list
  end

  def blocked_countries_map
    @map_data = BlockedCountries.map_data.to_json
    render layout: false
  end

  def blocked_countries_update
    if BlockedCountries.update(params[:cb_state_ids])
      flash[:status] = _('Blocked_Countries_saved')
    else
      flash[:notice] = _('All_Countries_cannot_be_blocked')
    end
    redirect_to(action: :blocked_countries) && (return true)
  end

  def blocked_numbers
    @page_title = _('Blocked_Numbers')
    @page_icon = 'world_delete.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Blocked_Numbers'

    @number_pools = NumberPool.where(owner_id: current_user_id).order(:name).all.collect { |pool| [pool.name, pool.id] }
    @src_list = Confline.get_value('Monitorings_global_src_list').to_s
    @dst_list = Confline.get_value('Monitorings_global_dst_list').to_s
    @src_list_id = Confline.get_value('Monitorings_global_src_list_id').to_i
    @dst_list_id = Confline.get_value('Monitorings_global_dst_list_id').to_i
  end

  def blocked_numbers_update
    Confline.set_global_number_blacklisting(params)
    @servers = Server.where(active: 1, server_type: 'asterisk').all
    @servers.each { |server| server.ami_cmd('mor reload') }
    flash[:status] = _('Settings_saved')
    redirect_to(action: :blocked_numbers) && (return true)
  end

  private

  def block_ip_in_all_servers
    @servers = Server.select(:id).all
    @servers.each do |server|
      @block_ip.server_id = server.id
      @block_ip = BlockedIP.new(blocked_ip: @block_ip.blocked_ip, server_id: @block_ip.server_id, chain: @block_ip.chain, unblock: 2)
      @block_ip.save unless BlockedIP.where(blocked_ip: @block_ip.blocked_ip, server_id: server.id).present?
    end
  end

  def blocked_ip
    @blocked_ip = BlockedIP.where(id: params[:id]).first
    if @blocked_ip.blank?
      flash[:notice] = _('Blocked_IP_was_not_found')
      redirect_to(action: :blocked_ips) && (return false)
    end
  end

  def new_block_ip
    options = {blocked_ip: {}}
    [:blocked_ip, :server_id, :chain].each { |key| options[:blocked_ip][key] = params[:blocked_ip][key].to_s.strip }

    @block_ip = BlockedIP.new(options[:blocked_ip].merge(unblock: 2))
  end

  def check_if_bc_installed
    if Confline.get_value('Blocked_Countries_installed').to_i.zero?
      flash[:notice] = _('Blocked_Countries_installation_problem')
      (redirect_to :root) && (return false)
    end
  end

  def acc_monitorings_can_read?
    return if accountant_can_read?('monitorings_manage')
    not_authorized
  end

  def acc_monitorings_can_write?
    return if accountant_can_write?('monitorings_manage')
    not_authorized
  end
end
