class UserReassigningService

  ACTIONS = %i[
    check_devices_dependencies
    validate_user
    create_new_user
    move_devices
    set_new_user_settings
  ].freeze

  def initialize(params = {})
    @user = params[:user]
    @owner = params[:old_owner]
    @new_owner = params[:new_owner]
    @tariff = params[:tariff_id]
    @lcr = params[:lcr_id]
    @pbx_pool_id = params[:pbx_pool_id]
    @disable_warnings = params[:disable_warnings]
    @status = :initialize
    @status_messages = []
    @new_user = false
    @primary_device = @user.primary_device
  end

  def perform
    ACTIONS.each do |action|
      if @status != :error || @status != :warning
        method(action).call
      else
        if @new_user.present?
         @new_user.destroy_everything
        end
       return [@status, @status_messages]
      end
    end
    log_action
    status_success(_('User_was_reassigned'))
    [@status, @status_messages]
  end

  private

  def check_devices_dependencies
    @user.devices.each do |device|
			# TODO: Some method that checks device dependencies
			@status = :error unless true
		end
	end

	def validate_user
		check_user_dependencies
		status_error(_('Cannot_reassign_User_to_same_Owner')) if @owner.id == @new_owner.id
		status_error(_('Owner_not_found')) if @owner.blank? || @new_owner.blank?
		status_error(_('User_not_found')) if @user.blank?
		status_error(_('Only_Simple_User_can_be_reassigned')) if @user.usertype != 'user'
		status_error(_('Hidden_user_cannot_be_reassigned')) if @user.hidden == 1
		status_error(_('User_is_already_reassigned_to_another_owner')) if @user.reassigned_new_user_id > 0
		status_error(_('New_Tariff_must_be_selected')) if @tariff <= 0
		status_error(_('New_LCR_must_be_selected')) if @lcr <= 0
	end

	def check_user_dependencies
    user_id = @user.id

    status_warning(_('User_has_responsible_accountant')) if @user.responsible_accountant_id > 0

    dev_size = AstQueue.joins('LEFT JOIN devices ON (devices.id = queues.failover_data)').where("queues.failover_action = 'device' AND devices.user_id = #{user_id}").count
    status_error(_('User_Has_queues')) if dev_size > 0

    agents_size = QueueAgent.joins('LEFT JOIN devices ON (devices.id = queue_agents.device_id)').where("devices.user_id = #{user_id}").count
    status_error(_('User_Has_queue_agents')) if agents_size > 0

    status_error(_('User_Has_alerts')) if Alert.where(check_type: 'user', check_data: user_id).first

    status_error(_('User_Has_Ivrs')) if @user.allowed_ivrs.size > 0

    status_error(_('User_has_an_active_subscriptions')) if @user.subscriptions.where('activation_end > ?', Time.now).size > 0

    status_error(_('Blakclist_and_whitelist_must_be_disabled')) unless @user.enable_static_list == 'no' && @user.enable_static_source_list == 'no'

    status_error(_('Blakclist_lcr_must_be_global')) if @user.blacklist_lcr > -1

    status_error(_('Routing_Threshold_must_be_global')) if @user.routing_threshold > 0

    status_warning(_('User_has_an_active_cron_actions')) if CronSetting.where('user_id = ? AND valid_till > ?', @user.id, Time.now).size > 0

    status_warning(_('User_has_an_unpaid_credit_notes')) if CreditNote.where(user_id: @user.id, pay_date: nil).size > 0
	end

  def create_new_user
    @new_user = @user.dup

    change_old_user
    copy_user_group
    new_user_settings

    unless @new_user.save
      status_error(_('New_user_cannot_be_created'))
      return false
    end
  end

  def move_devices
    @user.devices.each do |device|
      new_device = device.reassign_to_user(@user, @new_user)
      status_error(_('Devices_was_not_reassigned')) unless new_device.is_a?(Device)
    end
  end

  def set_new_user_settings
    if @primary_device.present?
      primary_device_id = Device.where(id: @primary_device.id).first.reassigned_new_device_id.to_i
      @new_user.update_attribute(primary_device_id: primary_device_id)
    end
    @user.update_attribute(:reassigned_new_user_id, @new_user.id)
    copy_custom_rates
  end

  def new_user_settings
    @new_user.lcr_id = @lcr
    @new_user.tariff_id = @tariff
    @new_user.owner_id = @new_owner.id
    @new_user.pbx_pool_id = @pbx_pool_id
  end

  def copy_custom_rates
    @user.customrates.each do |rate|
      new_rate = rate.dup
      new_rate.user_id = @new_user.id
      status_error(_('custom_rates_connot_be_copied')) unless new_rate.save
    end
  end

  def copy_user_group
    return if @user.simple_user_group_id == 0
    new_group = @user.simple_user_group.dup
    new_group.save
    @user.simple_user_group.simple_user_group_rights.each do |right|
      new_right = right.dup
      new_right.simple_user_group_id = new_group.id
      new_right.save
    end
  end

  def change_old_user
    @user.update_attribute(:username, "#{@user.username}(REASSIGNED)")
    @user.update_attribute(:first_name, "#{@user.first_name}(REASSIGNED)")
    @user.update_attribute(:last_name, "#{@user.last_name}(REASSIGNED)")
    @user.update_attribute(:hidden, 1)
  end

  def log_action
    # For old owner
    reassigning_action_hash(@owner)
    # For new owner
    reassigning_action_hash(@new_owner)
    # For admin
    reassigning_action_hash(0)
  end

  def reassigning_action_hash(user_id)
    Action.add_action_hash(
      @owner,
      {
        action: 'user_reassigned', target_id: @user.id, target_type: 'user',
        data: "From Owner (id: #{@owner.id}, username: #{@owner.username}) Reassigned to Owner (id: #{reassign_to_user.id}, username: #{reassign_to_user.username})"
      }
    )
  end

  def status_error(msg)
    @status = :error
    @status_messages << msg
  end

  def status_warning(msg)
    return if @disable_warnings.to_i == 1
    @status = :warning
    @status_messages << msg
  end

  def status_success(msg)
    @status = :success
    @status_messages << msg
  end
end