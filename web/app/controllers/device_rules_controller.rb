# Device Rules.
class DeviceRulesController < ApplicationController
  layout 'callc'

  before_action :allow_to_use
  before_action :check_post_method, only: %w[destroy create update]
  before_action :check_localization
  before_action :authorize
  before_action :find_device, only: %w[list create]
  before_action :find_device_rule, only: %w[change_status destroy edit update]
  before_action :not_authorized, only: %w[destroy edit create update change_status], if: -> {accountant? && !accountant_can_write?('device_manage')}

  def list
    @page_title = _('Device_rules')
    @page_icon = 'page_white_gear.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Device_Rules'
    @rules = @device.devicerules
    device_id = @device.id
    devicerulegroup_id = @device.devicerulegroup_id
    @devicerulegroupname = Devicerulegroup.where(['id = ?', devicerulegroup_id]).pluck(:name)
    @rules_dst = Devicerule.where(['device_id = ? and pr_type = ?', device_id, 'dst'])
    @rules_src = Devicerule.where(['device_id = ? and pr_type = ?', device_id, 'src'])
    if devicerulegroup_id != 0
      @rules_group_dst = Devicerule.where(['devicerulegroup_id = ? and pr_type = ?', devicerulegroup_id, 'dst'])
      @rules_group_src = Devicerule.where(['devicerulegroup_id = ? and pr_type = ?', devicerulegroup_id, 'src'])
    end
  end

  def change_status
    if @devicerule.change_status
      flash[:status] = _('Rule_enabled')
    else
      flash[:status] = _('Rule_disabled')
    end
    @devicerule.save
    redirect_to action: :list, id: @devicerule.device_id
  end

  def create
    if params[:name].blank? || (params[:cut].blank? && params[:add].blank?)
      flash[:notice] = _('Please_fill_all_fields')
      redirect_to(action: :list, id: params[:id]) && (return false)
    end
    device_id = @device.id
    rule = Devicerule.new(device_id: device_id,
                          enabled:  1,
                          pr_type: params[:pr_type].to_s.strip
                         )
    rule.update_by(params)
    if rule.save
      flash[:status] = _('Rule_added')
    else
      notice = _('Add_Failed')
      if rule.cut_eq_add?
        flash[:notice] = notice + ' : ' + _('Cut_Equals_Add')
      else
        flash[:notice] = notice
      end
    end
    redirect_to action: :list, id: device_id
  end

  def destroy
    dev_id = @devicerule.device_id
    @devicerule.destroy
    flash[:status] = _('Rule_deleted')
    redirect_to action: 'list', id: dev_id
  end

  def edit
    @page_title = _('Device_rule_edit')
    @page_icon = 'edit.png'
  end

  def update
    device_id = @devicerule.device_id
    if params[:name].empty? || (params[:cut].empty? && params[:add].empty?)
      flash[:notice] = _('Please_fill_all_fields')
      redirect_to(action: :list, id: device_id) && (return false)
    end

    @devicerule.update_by(params)
    if @devicerule.save
      flash[:status] = _('Rule_updated')
    else
      flash[:notice] = _('Update_Failed')
    end
    redirect_to action: 'list', id: device_id
  end

  private

  def find_device
    @device = Device.where('devices.id=?', params[:id]).includes([:user, :dids]).first

    unless @device
      flash[:notice] = _('Device_was_not_found')
      (redirect_to :root) && (return false)
    end

    if @device.user.owner_id.to_i != current_user_id && !allow_for_accountant(@device.user)
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end
  end

  def find_device_rule
    @devicerule = Devicerule.where('devicerules.id=?', params[:id]).includes([:device]).first

    unless @devicerule
      flash[:notice] = _('Devicerule_was_not_found')
      (redirect_to :root) && (return false)
    end

    unless Device.where(id: @devicerule.device_id).first
      flash[:notice] = _('Database_corruption_device_rule_does_not_have_device')
      (redirect_to :root) && (return false)
    end

    if @devicerule.device.user.owner_id.to_i != current_user_id && !allow_for_accountant(@devicerule.device.user)
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end
  end

  def allow_to_use
    if current_user.blank? || %w[user].include?(current_user.usertype)
      dont_be_so_smart
      (redirect_to :root) && (return false)
    elsif accountant? && !accountant_can_read?('device_manage')
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end
  end

  def allow_for_accountant(user)
    return false unless accountant?
    if current_user.show_only_assigned_users == 1
      user.try(:responsible_accountant_id).to_i == current_user_id
    else
      user.try(:owner_id) == current_user.owner_id
    end
  end
end
