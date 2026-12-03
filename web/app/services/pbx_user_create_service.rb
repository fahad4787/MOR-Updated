class PbxUserCreateService

  ACTIONS = %i[
    set_realm
    make_user_pbx
    save_user
    create_user_on_kazoo_server
    save_user
    create_virtual_device
    create_cli
  ].freeze

  ATTRIBUTES = %i[user server status status_messages password kazoo_response current_user device]
  attr_accessor *ATTRIBUTES

  def initialize(options = {})
    @user = options[:user]
    @password = options[:password]
    @current_user = options[:current_user]
    @server = Server.where(id: user.pbx_server_id.to_i).first
    @status = Status.new(:ok)
  end

  def perform
    ACTIONS.each do |action|
      if status.is_not_critical?
        method(action).call
      else
        add_errors
        return self
      end
    end
    status.success = 'User_created' if status.is_not_critical?
    self
  end

  private

  def set_realm
    return if user.random_realm == 0
    status.error = _('Error') if user.id.to_i <= 0
    user.realm = user.id.to_s + '.' + server.hostname.to_s
  end

  def make_user_pbx
    user.usertype = 'user'
    user.user_is_pbx = 1
  end

  def save_user
    user.save
  end

  def create_user_on_kazoo_server
    command = '/usr/sbin/sup crossbar_maintenance create_account ' + user.username + ' ' + user.realm + ' ' + user.username + ' ' + password
    MorLog.my_debug '+++++++++++++++++++++++++++++++++++++++'
    MorLog.my_debug '++++  CREATE USER ON KAZOO SERVER  ++++'
    MorLog.my_debug '+++++++++++++++++++++++++++++++++++++++'
    MorLog.my_debug '++++++++++++++  Command  ++++++++++++++'
    MorLog.my_debug command
    kazoo_response = server.run_ssh_command(command)
    MorLog.my_debug '++++++++++++++  RESPONSE  +++++++++++++'
    MorLog.my_debug kazoo_response
    if kazoo_response.include?('ok')
      user.pbx_acc_id = kazoo_response.to_s.split(/\'(.*?)\'/)[1]
      user.pbx_user_id = kazoo_response.to_s.split(/\'(.*?)\'/)[5]
      user.is_pbx_enabled = 1
    else
      status.error = _('User_was_not_created_on_Pbx_server')
    end
  end

  def create_virtual_device
    extension = DeviceFreeExtension.random_extension(current_user.id)
    fextension = DeviceFreeExtension.renew_extensions(extension)
    device = user.create_default_device(device_ip_authentication_record: 1, description: 'PBX Auto-created Device', device_type: 'Virtual', dev_group: '', free_ext: fextension, secret: ApplicationController::random_password(12).to_s, username: fextension, pin: new_device_pin)
    if device.save && device.errors.messages.blank?
      Device.server_device_relations(device)
      device.adjust_for_api(device.device_type)
      Thread.new { configure_extensions(device.id, {api: 1, current_user: current_user}); ActiveRecord::Base.connection.close }
      @device = device
    else
      status.warning = _('PBX_device_was_not_created')
    end
    @device = device
  end

  def create_cli
    cli = Callerid.create_cli(cli_options)
    unless cli.save && cli.errors.messages.blank?
      status.warning = _('PBX_Cli_was_not_created')
      cli.errors.each do |key, value|
        status.warning = value
      end
    end
  end

  def cli_options
    {
      device_id: device.try(:id),
      cli_domain: user.realm,
      comment: 'PBX Auto-created CLI'
    }
  end

  def add_errors
    status.each_error_message do |msg|
      user.errors.add(:pbx_user_create, msg)
    end
  end

  def new_device_pin
    good = 0
    pin_length = Confline.get_value('Device_PIN_Length').to_i
    pin_length = 6 if pin_length == 0

    while good == 0
      pin = random_digit_password(pin_length)
      good = 1 unless Device.where(pin: pin).first
    end
    pin
  end

  def random_digit_password(size = 8)
    chars = ((0..9).to_a)
    (1..size).map { |char| chars[rand(chars.size)] }.join
  end
end
