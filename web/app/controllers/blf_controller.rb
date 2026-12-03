# -*- encoding : utf-8 -*-
# BLF is an acronym for Busy Lamp Field, which is a light on an IP phone
#   that tells you whether another extension connected to the same PBX is busy or not.
class BlfController < ApplicationController
  layout 'callc'

  before_action :access_denied, if: -> { !(admin? || reseller? || user? || accountant?) }
  before_action :authorize_for_user
  before_action :authorize
  before_action :check_pbx_addon
  before_action :check_post_method, only: [
    :create, :update, :destroy,
    :subscribe_device_create, :subscribe_device_destroy,
    :assign_device_create, :assign_device_update, :assign_device_destroy
  ]
  before_action :find_blf_group, only: [
    :edit, :update, :destroy,
    :group_subscriptions, :subscribe_device_new, :subscribe_device_create, :subscribe_device_destroy,
    :group_devices, :assign_device_new, :assign_device_create, :assign_device_edit, :assign_device_update,
    :assign_device_destroy
  ]
  before_action :find_blf_group_assigned_device, only: [:assign_device_edit, :assign_device_update]

  blf_read = [
    :list, :new, :create, :edit, :update, :destroy,
    :group_subscriptions, :subscribe_device_new, :subscribe_device_create, :subscribe_device_destroy,
    :group_devices, :assign_device_new, :assign_device_create, :assign_device_edit, :assign_device_update,
    :assign_device_destroy
  ]
  before_action(only: blf_read) { |method|
    allow_read, allow_edit = method.check_read_write_permission(
      blf_read, [], {role: 'reseller', right: :res_pbx_functions, ignore: true}
    )
    method.instance_variable_set(:@allow_pbx_pool_read, allow_read)
    method.instance_variable_set(:@allow_pbx_pool_edit, allow_edit)
    true
  }
  before_action -> { accountant_access_denied('', %w[new create update destroy], 'manage_blf') }

  def list
    @page_title = _('BLF_Groups')
    @page_icon = 'device.png'

    @blf_groups = BlfGroup.where(user_id: corrected_user_id).order(:name)
  end

  def new
    @page_title = _('New_BLF_Group')
    @page_icon = 'add.png'

    @blf_group = BlfGroup.new
  end

  def create
    @page_title = _('New_BLF_Group')
    @page_icon = 'add.png'

    blf_group_param = params[:blf_group]
    @blf_group = BlfGroup.new(
      user_id: corrected_user_id, name: blf_group_param[:name], comment: blf_group_param[:comment]
    )

    if @blf_group.save
      flash[:status] = _('BLF_Group_successfully_created')
      redirect_to action: :list
    else
      flash_errors_for(_('BLF_Group_not_created'), @blf_group)
      render :new
    end
  end

  def edit
    @page_title = _('BLF_Group_Edit')
    @page_icon = 'edit.png'
  end

  def update
    @page_title = _('BLF_Group_Edit')
    @page_icon = 'edit.png'

    blf_group_param = params[:blf_group]
    if @blf_group.update(name: blf_group_param[:name], comment: blf_group_param[:comment])
      flash[:status] = _('BLF_Group_successfully_updated')
      redirect_to action: :list
    else
      flash_errors_for(_('BLF_Group_not_updated'), @blf_group)
      render :edit
    end
  end

  def destroy
    if @blf_group.destroy
      flash[:status] = _('BLF_Group_deleted')
    else
      dont_be_so_smart
    end
    redirect_to action: :list
  end

  def group_subscriptions
    @page_title = _('BLF_Group_Subscribed_Devices')
    @page_icon = 'device.png'

    @blf_group_subscriptions = @blf_group.blf_group_subscriptions
  end

  def subscribe_device_new
    @page_title = _('BLF_Group_Subscribe_Device')
    @page_icon = 'add.png'

    @devices = current_user.devices.where(hide_from_user: 0) if user?
  end

  def subscribe_device_create
    params[:device_id] = 0 if params[:s_user_id].to_i < 0
    blf_group_subscription = @blf_group.subscribe_device(params[:device_id].to_i)

    if blf_group_subscription.valid?
      flash[:status] = _('Device_successfully_subscribed')
    else
      flash_errors_for(_('Device_was_not_subscribed'), blf_group_subscription)
    end

    redirect_to action: :group_subscriptions, id: @blf_group.id
  end

  def subscribe_device_destroy
    @blf_group.unsubscribe_device(params[:device_id].to_i)
    flash[:status] = _('Device_successfully_unsubscribed')
    redirect_to action: :group_subscriptions, id: @blf_group.id
  end

  def group_devices
    @page_title = _('BLF_Group_Assigned_Devices')
    @page_icon = 'device.png'

    @blf_group_devices = @blf_group.blf_group_devices
  end

  def assign_device_new
    @page_title = _('BLF_Group_Assign_Device')
    @page_icon = 'add.png'

    user_id = params[:s_user_id].to_i
    @devices = current_user.devices.where(hide_from_user: 0) if user?
    @live_devices = user_id > 0 ? Device.where(user_id: user_id) : []
  end

  def assign_device_create
    blf_group_device = @blf_group.assign_device(params)
    blf_group_id = @blf_group.id

    if blf_group_device.valid?
      flash[:status] = _('Device_successfully_assigned')
      redirect_to action: :group_devices, id: blf_group_id
    else
      flash_errors_for(_('Device_was_not_assigned'), blf_group_device)
      redirect_to(
        action: :assign_device_new, id: blf_group_id, extension: params[:extension],
        s_user: params[:s_user], s_user_id: params[:s_user_id], device_id: params[:device_id]
      )
    end
  end

  def assign_device_edit
    @page_title = _('BLF_Group_Assigned_Device_Edit')
    @page_icon = 'edit.png'

    user_id = params[:s_user_id].to_i
    params[:device_id] = 0 if user_id < 0

    assigned_device_id = @blf_group_assigned_device.device.id
    @devices = current_user.devices.where('hide_from_user = 0 OR id = ?', assigned_device_id) if user?
    id_user = user_id > 0 ? user_id : @blf_group_assigned_device.device.user_id
    @live_devices = Device.where('user_id = ? AND (hide_from_user = 0 OR id = ?)', id_user, assigned_device_id)
  end

  def assign_device_update
    user_id = params[:s_user_id].to_i
    device_id = user_id < 0 ? 0 : params[:device_id].to_i
    blf_group_id = @blf_group.id

    if @blf_group_assigned_device.update(device_id: device_id, extension: params[:extension].to_s.strip)
      flash[:status] = _('Assigned_Device_successfully_updated')
      redirect_to action: :group_devices, id: blf_group_id
    else
      flash_errors_for(_('Assigned_Device_was_not_updated'), @blf_group_assigned_device)
      redirect_to(
        action: :assign_device_new, id: blf_group_id, assigned_device_id: @blf_group_assigned_device.id,
        extension: params[:extension], s_user: params[:s_user], s_user_id: user_id,
        device_id: device_id
      )
    end
  end

  def assign_device_destroy
    @blf_group.unassign_device(params[:device_id].to_i)
    flash[:status] = _('Device_successfully_unassigned')
    redirect_to action: :group_devices, id: @blf_group.id
  end

  private

  def check_pbx_addon
    unless pbx_active?
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      (redirect_to :root) && (return false)
    end
  end

  def authorize_for_user
    owner = current_user.owner
    owner_is_reseller = owner.is_reseller?
    if user? && !(
        ((owner_is_reseller && current_user.has_reseller_pbx_permission?) || !owner_is_reseller) &&
        authorize_simple_user_permissions(controller: :blf, action: :list, no_redirect_return: 1)
    )
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      (redirect_to :root) && (return false)
    end
  end

  def find_blf_group
    @blf_group = BlfGroup.where(id: params[:id], user_id: corrected_user_id).first
    unless @blf_group
      flash[:notice] = _('BLF_Group_not_found')
      redirect_to(action: :list) && (return false)
    end
  end

  def find_blf_group_assigned_device
    @blf_group_assigned_device = BlfGroupDevice.where(id: params[:assigned_device_id], blf_group_id: @blf_group.id).first
    unless @blf_group_assigned_device
      flash[:notice] = _('Assigned_Device_not_found')
      redirect_to(action: :list) && (return false)
    end
  end
end
