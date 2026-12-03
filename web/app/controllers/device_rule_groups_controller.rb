# Device Rules.
class DeviceRuleGroupsController < ApplicationController
  layout 'callc'

  before_action :allow_to_use
  before_action :check_post_method, only: [:device_rule_group_destroy, :update]
  before_action :authorize
  before_action :find_device_rule_group, only: [
    :device_rule_group_destroy, :edit, :update, :device_rule_group_clone,
 		:group_devices, :group_rules, :create, :group_destroy
  ]
  before_action :not_authorized, only: [
    :edit_rule, :edit, :create, :update, :change_status, :group_destroy, :device_rule_group_add
  ],
    if: -> {accountant? && !accountant_can_write?('device_manage')}

  def list
    @page_title = _('Device_Rule_Groups')
    @page_icon = 'page_white_gear.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Device_Rules'
    @device_rule_groups = corrected_current_user.devicerulegroups
  end

  def device_rule_group_add
    group = Devicerulegroup.new(name: params[:name])
    group.save ? flash[:status] = _('Group_added') : flash_errors_for(_('Please_enter_name'), group)
    redirect_to(action: 'list') && (return false)
  end

  def group_rules
    @page_title = _('Device_Rule_Groups')
    @page_icon = 'page_white_gear.png'
    devicerulegroup_id = @device_rule_group.id
    @rules_dst = Devicerule.where(['device_id = 0 and pr_type = ? and devicerulegroup_id = ?', 'dst', devicerulegroup_id])
    @rules_src = Devicerule.where(['device_id = 0 and pr_type = ? and devicerulegroup_id = ?', 'src', devicerulegroup_id])
  end

  def edit
    @page_title = _('Device_Rule_Group_edit') + ': ' + @device_rule_group.name
    @page_icon  = 'edit.png'
  end

  def change_status
    @devicerule = Devicerule.where('devicerules.id=?', params[:id]).first
    if @devicerule.change_status
      flash[:status] = _('Rule_enabled')
    else
      flash[:status] = _('Rule_disabled')
    end
    @devicerule.save
    redirect_to action: 'group_rules', id: @devicerule.devicerulegroup_id
  end

  def edit_rule
    @page_title = _('Device_rule_edit')
    @page_icon = 'edit.png'
    @devicerule = Devicerule.where('devicerules.id=?', params[:id]).first
    unless @devicerule
      flash[:notice] = _('Devicerule_was_not_found')
      (redirect_to :root) && (return false)
    end

    # if @devicerule.devicerulegroup.user.owner_id.to_i != current_user_id && !allow_for_accountant(@devicerule.device.user)
    #   dont_be_so_smart
    #   (redirect_to :root) && (return false)
    # end
  end

  def update_rule
    @devicerule = Devicerule.where('devicerules.id=?', params[:id]).first
    devicerulegroup_id = @devicerule.devicerulegroup_id
    if params[:name].empty? || (params[:cut].empty? && params[:add].empty?)
      flash[:notice] = _('Please_fill_all_fields')
      redirect_to(action: :edit_rule, id: params[:id]) && (return false)
    end

    @devicerule.update_by(params)
    if @devicerule.save
      flash[:status] = _('Rule_updated')
    else
      flash[:notice] = _('Update_Failed')
    end
    redirect_to action: 'group_rules', id: devicerulegroup_id
  end

  def update
    @device_rule_group.name = params[:name].to_s.strip
    if @device_rule_group.save
      flash[:status] = _('Location_group_updated')
    else
      flash_errors_for(_('Location_group_not_updated'), @device_rule_group)
    end
    redirect_to(action: :list) && (return false)
  end

  def find_device_rule_group
    @device_rule_group = corrected_current_user.devicerulegroups.where(id: params[:id]).first
    unless @device_rule_group
      flash[:notice] = _('Device_rule_group_was_not_found')
      redirect_to(action: :list) && (return false)
    end
  end

  def device_rule_group_clone
    @device_rule_group.create_clone
    flash[:status] = _('Device_rule_group_successfully_cloned')
    redirect_to(action: :list) && (return false)
  end

  def group_devices
    @page_title = _('Devices_rule_group')
    @page_icon = 'device.png'
    @device_rule_groups = corrected_current_user.devicerulegroups
    @devices = @device_rule_group.devices
  end

  def rule_group_change
    device = Device.where(id: params[:id]).first
    unless device
      flash[:notice] = _('Device_was_not_found')
      redirect_to(action: :list) && (return false)
    end
    old_rule = device.devicerulegroup_id
    device.devicerulegroup_id = params[:rule_group]
    if device.save
      flash[:status] = _('Device_rule_group_changed_and_moved_to_another_group')
    else
      flash_errors_for(_('Device_rule_group_dont_changed'), device)
    end
    redirect_to(action: :group_devices, id: old_rule) && (return false)
  end

  def create
	  if params[:name].blank? || (params[:cut].blank? && params[:add].blank?)
	    flash[:notice] = _('Please_fill_all_fields')
      redirect_to(action: :group_rules, id: params[:id]) && (return false)
    end
    devicerulegroup_id = @device_rule_group.id
    rule = Devicerule.new(device_id: 0,
	                        enabled:  1,
	                        pr_type: params[:pr_type].to_s.strip,
                          devicerulegroup_id: devicerulegroup_id)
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
    redirect_to action: :group_rules, id: devicerulegroup_id
  end

  def destroy
    @devicerule = Devicerule.where('devicerules.id=?', params[:id]).first
	  dev_id = @devicerule.devicerulegroup_id
	  @devicerule.destroy
    flash[:status] = _('Rule_deleted')
    redirect_to action: :group_rules, id: dev_id
  end

  def group_destroy
    devices = @device_rule_group.devices.size

    if devices == 0 && @device_rule_group.destroy_all
      flash[:status] = _('Device_rule_group_deleted')
    elsif devices > 0
      flash[:notice] = _('Device_rule_group_is_assigned_to_device')
    else
      flash_errors_for(_('Device_rule_group_was_not_deleted'), @device_rule_group)
    end
    redirect_to(action: 'list')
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
end
