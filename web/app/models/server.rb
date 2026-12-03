# -*- encoding : utf-8 -*-
class Server < ActiveRecord::Base
  attr_accessible :id, :server_ip, :stats_url, :server_type, :active, :comment, :hostname
  attr_accessible :maxcalllimit, :ami_port, :ami_secret, :ami_username, :port
  attr_accessible :ssh_username, :ssh_port, :gateway_active, :version, :uptime
  attr_accessible :gui, :db, :core, :load_ok
  attr_accessible :pbx_username, :pbx_secret, :pbx_account_name, :ssh_secret

  include UniversalHelpers

  has_many :serverproviders
  has_many :providers
  has_one :gateway
  has_many :activecalls
  has_many :server_devices
  has_many :devices, through: :server_devices
  has_many :server_loadstats

  require 'rami'

  before_destroy :check_if_no_providers_own_server, :check_if_no_devices_own_server, :gui_db_core?
  before_destroy :check_if_server_is_resellers_server
  before_destroy :check_if_no_queue_own_server
  after_save :check_server_device
  before_update :check_role

  validates_presence_of :server_ip, unless: -> { self.server_type == 'pbx' }, message: _('Server_IP_for_SIP_cannot_be_empty')
  validates_presence_of :server_ip, if: -> { self.server_type == 'pbx' }, message: _('Server_IP_cannot_be_empty')
  validates_presence_of :hostname, unless: -> { self.server_type == 'pbx' }, message: _('Hostname_for_SIP_cannot_be_empty')
  validates_presence_of :hostname, if: -> { self.server_type == 'pbx' }, message: _('Realm_cannot_be_empty')

  validates_format_of :server_ip, with: /(\A(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)(?:[.](?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)){3}\z)|(\A(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\-]*[a-zA-Z0-9])\.)+([A-Za-z]|[A-Za-z][A-Za-z0-9\-]*[A-Za-z0-9])\z)|^dynamic\z|^\z/, unless: -> { self.server_type == 'pbx' }, message: _('Server_IP_for_SIP_is_not_valid')
  validates_format_of :server_ip, with: /(\A(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)(?:[.](?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)){3}\z)|(\A(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\-]*[a-zA-Z0-9])\.)+([A-Za-z]|[A-Za-z][A-Za-z0-9\-]*[A-Za-z0-9])\z)|^dynamic\z|^\z/, if: -> { self.server_type == 'pbx' }, message: _('Server_IP_is_not_valid')
  validates_uniqueness_of :server_ip, unless: -> { self.server_type == 'pbx' }, message: _('Server_IP_for_SIP_is_not_valid')
  validates_uniqueness_of :server_ip, if: -> { self.server_type == 'pbx' }, message: _('Server_IP_is_not_valid')
  validates_uniqueness_of :hostname, unless: -> { self.server_type == 'pbx' }, message: _('Hostname_for_SIP_is_not_valid')
  validates_uniqueness_of :hostname, if: -> { self.server_type == 'pbx' }, message: _('Realm_is_not_valid')
  validates_format_of :hostname, with: /(\A(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)(?:[.](?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)){3}\z)|(\A(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\-]*[a-zA-Z0-9])\.)+([A-Za-z]|[A-Za-z][A-Za-z0-9\-]*[A-Za-z0-9])\z)|^dynamic\z|^\z/, unless: -> { self.server_type == 'pbx' }, message: _('Hostname_for_SIP_is_not_valid')
  validates_format_of :hostname, with: /(\A(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)(?:[.](?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)){3}\z)|(\A(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\-]*[a-zA-Z0-9])\.)+([A-Za-z]|[A-Za-z][A-Za-z0-9\-]*[A-Za-z0-9])\z)|^dynamic\z|^\z/, if: -> { self.server_type == 'pbx' }, message: _('Realm_is_not_valid')

  def check_if_no_devices_own_server
    if ServerDevice.where(server_id: self).count.to_i > 0
      errors.add(:id, _('Server_Has_Devices'))
      return false
    end
  end

  def check_if_no_queue_own_server
    if AstQueue.where(server_id: self).count.to_i > 0
      errors.add(:id, _('Server_Has_queues'))
      return false
    end
  end

  def check_if_no_providers_own_server
    if Serverprovider.where(server_id: self).count.to_i > 0
      errors.add(:id, _('Server_Has_Providers'))
      return false
    end
  end

  def check_if_server_is_resellers_server
    if Confline.get_value('Resellers_server_id') == self.id
      errors.add(:id, _('Server_is_default_resellers_server'))
      return false
    end
  end

  def check_server_device
    unless self.server_device
      if self.id.to_i > 0
        (self.server_type == 'pbx') ? self.create_pbx_server_device(11000) : self.create_server_device
      end
    end
  end

  def serverprovider
    Serverprovider.where(provider_id: self).all
  end

  def providers
    Provider.find_by_sql("SELECT providers.* FROM providers, serverproviders
                          WHERE serverproviders.server_id = '#{self.id}' AND
                                serverproviders.provider_id = providers.id  AND
                                providers.hidden = 0 ORDER BY providers.id;")
  end

  # deletes realtime device from cache
  # device_id -1 means that it should work on all servers, always load - for backwards compatibility
  def prune_peer(device_name, reload = 1, sip = 1, iax2 = 1, device_id = -1)
    if self.active == 1 && self.server_type != 'other'
      server = Rami::Server.new({'host' => self.server_ip, 'username' => self.ami_username,
                                 'secret' => self.ami_secret})
      server.console = 1
      server.event_cache = 100
      server.run

      client = Rami::Client.new(server)
      client.timeout = 3

      device_username = device_name

      # clean in all servers
      client.command('sip prune realtime peer ' + device_username) if sip == 1
      client.command('iax2 prune realtime ' + device_username) if iax2 == 1

      # should we load by device server and CCL status? #6795
      # https://docs.google.com/spreadsheets/d/1W43xiN66Wd4euhlB04yuV9tbStDUwpsAwNUMmO171nc/edit#gid=0

      load = 0
      if device_id.to_i == -1
        load = 1
      else
        device_servers = []
        device = Device.find(device_id.to_i)
        provider = Provider.where(device_id: device.id).first
        if provider
          provider.servers.each { |server| device_servers << server.id }
        else
          device_servers << device.server_id
        end
        if device
          ccl_active = Confline.get_value('CCL_Active').to_i
          load = 1 if device.device_type.to_s == 'IAX2' && device_servers.include?(self.id.to_i)
          load = 1 if device.device_type.to_s == 'SIP' && ccl_active.to_i != 1 && device_servers.include?(self.id.to_i)
          load = 1 if device.device_type.to_s == 'SIP' && device.host.to_s != 'dynamic' && ccl_active.to_i == 1
        else
          load = 1
        end
      end

      if reload == 1 && load == 1
        client.command('sip show peer ' + device_username + ' load') if sip == 1
        client.command('sip show user ' + device_username + ' load') if sip == 1
        client.command('iax2 show peer ' + device_username + ' load') if iax2 == 1
      end

      client.respond_to?(:stop) ? client.stop : false
    end
  end

  def reload(check_active = 1)
    if ((self.active == 1 && check_active == 1) || (check_active == 0)) && self.server_type != 'other'
      server = Rami::Server.new({'host' => self.server_ip, 'username' => self.ami_username,
                                 'secret' => self.ami_secret})
      server.console = 1
      server.event_cache = 100
      server.run

      client = Rami::Client.new(server)
      client.timeout = 3
      client.command('sip reload')
      client.command('iax2 reload')

      client.stop
    end
  end

  def ami_cmd(cmd)
    if self.active == 1 && self.server_type != 'other'
      begin
        server = Rami::Server.new({'host' => self.server_ip, 'username' => self.ami_username,
                                   'secret' => self.ami_secret})
        server.console = 1
        server.event_cache = 100
        server.run
        client = Rami::Client.new(server)
        client.timeout = 3
        client.command(cmd)
        client.stop
      rescue SystemExit
        MorLog.my_debug('Rami tried connecting to Asterisk, but failed.')
        return false
      end
    end
  end

  def create_server_device
    dev = Device.new
    dev.name = "mor_server_#{self.id}"
    dev.fromuser = dev.name
    dev.host = hostname
    dev.secret = '' # random_password(10)
    dev.context = 'mor_direct'
    dev.ipaddr = server_ip
    dev.device_type = 'SIP' # IAX2 sux
    dev.port = 5060 # make dynamic later
    dev.proxy_port = 5060 # proxy_port == port (if not changed manually)
    dev.extension = dev.name
    dev.username = dev.name
    dev.user_id = 0
    dev.allow = 'all'
    dev.nat = 'no'
    dev.canreinvite = 'no'
    dev.server_id = self.id
    dev.description = 'DO NOT EDIT'
    dev.qualify = 'no'
    dev.trunk = 'no'
    dev.ani = 0
    if dev.save
    else
      if _(dev.errors.values.first.try(:first).to_s) == _('Device_extension_must_be_unique')
        errors.add(:device, _('Server_device_extension_not_unique', "mor_server_#{self.id}"))
        return false
      end
    end
  end

  def create_pbx_server_device(port = 5060)
    ast_server_id = Server.where(server_type: 'asterisk').first.id
    dev = Device.new
    dev.name = "mor_server_#{self.id}"
    dev.fromuser = nil
    dev.host = hostname
    dev.secret = '' # random_password(10)
    dev.context = 'mor_direct'
    dev.ipaddr = server_ip
    dev.device_type = 'SIP' # IAX2 sux
    dev.port = port # make dynamic later
    dev.proxy_port = 5060 # proxy_port == port (if not changed manually)
    dev.extension = dev.name
    dev.username = dev.name
    dev.user_id = -100
    dev.allow = 'all'
    dev.nat = 'no'
    dev.canreinvite = 'no'
    dev.server_id = ast_server_id
    dev.description = 'DO NOT EDIT'
    dev.qualify = 'no'
    dev.trunk = 'yes'
    dev.istrunk = 1
    dev.ani = 1
    if dev.save
      server_device = ServerDevice.new_relation(ast_server_id, dev.id)
      server_device.save
      Device.server_device_relations(dev) if Confline.get_value('CCL_Active').to_i == 1
    else
      if _(dev.errors.values.first.try(:first).to_s) == _('Device_extension_must_be_unique')
        errors.add(:device, _('Server_device_extension_not_unique', "mor_server_#{self.id}"))
        return false
      end
    end
  end

  def server_device
    Device.where(name: "mor_server_#{self.id}").first
  end

  def check_role
    if self.db.to_i == 1
      ActiveRecord::Base.connection.execute("UPDATE `servers` SET `db` = 1 WHERE `db` = 0 AND `id`  = #{id}")
    end

    if self.gui.to_i == 1
      ActiveRecord::Base.connection.execute("UPDATE `servers` SET `gui` = 1 WHERE `gui` = 0 AND `id`  = #{id}")
    end

    if self.gui.to_i == 0 && Server.where(gui: 1).where.not(id: self).count.zero?
      errors.add(:gui, _('Must_have_minimum_one_gui')) && (return false)
    end

    if self.db.to_i == 0 && Server.where(db: 1).where.not(id: self).count.zero?
      errors.add(:db, _('Must_have_minimum_one_db')) && (return false)
    end

    if self.core.to_i == 0 && Server.where(core: 1).where.not(id: self).count.zero?
      errors.add(:core, _('Must_have_minimum_one_core')) && (return false)
    end
  end

  def gui_db_core?
    if [self.gui, self.db, self.core].include? 1
      errors.add(:server, _('Server_is_used_as_GUI_DB_or_core')) && (return false)
    end
  end

  def which_loadstats?
    varied_labels = [('cpu_mysql_load' if db == 1), ('cpu_ruby_load' if gui == 1), ('cpu_asterisk_load' if core == 1)]
    return varied_labels.compact
  end

  def self.add_provider_to_server_if_not_serv_prov(server, provider, provider_id)
    server_id = server.id

    Serverprovider.create(server_id: server.id, provider_id: provider_id)

    dev = provider.device
    if dev && dev.user_id != -1
      server_device = ServerDevice.new_relation(server_id, dev.id)
      server_device.save if ServerDevice.where(server_id: server_id, device_id: dev.id).first.blank?
    end
  end

  def self.server_add(params)
    server_type = params[:server_type].to_s
    server = Server.new({
                            hostname: params[:server_hostname].to_s.strip,
                            server_ip: params[:server_ip].to_s.strip,
                            server_type: %w[asterisk other].include?(server_type) ? server_type : 'asterisk',
                            version: params[:version].to_s.strip,
                            uptime: params[:uptime].to_s.strip,
                            comment: params[:server_comment].to_s.strip,
                            active: 1
                        })

    maxcalls = 1000
    maxcalls = params[:server_maxcalllimit].to_i if (params[:server_maxcalllimit]) &&
                                                    (params[:server_maxcalllimit].length > 0)

    server.maxcalllimit = (maxcalls <= 2) ? 2 : maxcalls

    # Validate "Server IP for SIP"
    check_ami_ip(server, params[:server_ip_for_ami]) if server_type == 'asterisk'

    serv = Rami::Server.new({'host' => server.server_ip, 'username' => server.ami_username,
                             'secret' => server.ami_secret})
    serv.console = 1
    serv.event_cache = 100

    return server, serv
  end

  def self.pbx_server_add(params)
    server = Server.new({
                            hostname: params[:hostname].to_s.strip,
                            server_ip: params[:server_ip].to_s.strip,
                            ssh_username: params[:ssh_username].to_s.strip,
                            ssh_secret: params[:ssh_secret].to_s.strip,
                            pbx_username: params[:pbx_username].to_s.strip,
                            pbx_secret: params[:pbx_secret].to_s.strip,
                            pbx_account_name: params[:pbx_account_name].to_s.strip,
                            comment: params[:comment].to_s.strip,
                            server_type: 'pbx',
                            port: 11000
                        })
    server.save
    server
  end

  def self.server_update(params, server)
    server_type = params[:server_type].to_s
    server.assign_attributes({
                                  hostname: params[:server_hostname].to_s.strip,
                                  server_ip: params[:server_ip].to_s.strip,
                                  stats_url: params[:server_url].to_s.strip,
                                  comment: params[:server_comment].to_s.strip,
                                  ami_username: params[:server_ami_username].to_s.strip,
                                  ami_secret: params[:server_ami_secret].to_s.strip,
                                  port: params[:server_port].to_s.strip,
                                  ssh_username: params[:server_ssh_username].to_s.strip,
                                  ssh_port: params[:server_ssh_port].to_s.strip
                              })
    server.server_type = params[:server_type].to_s.strip if params[:server_type].present? &&
                                                            server.server_type != 'sip_proxy'

    # just in case if server does not have device
    server.create_server_device unless server.server_device

    dev, errors = server.server_device, 0

    server_maxcalllimit = params[:server_maxcalllimit].to_i
    server.maxcalllimit = (server_maxcalllimit <= 2 ? 2 : server_maxcalllimit)

    check_ami_ip(server, params[:server_ip_for_ami]) if server_type.to_s == 'asterisk'

    [dev, server, errors]
  end

  def self.pbx_server_update(params, server)
    server.assign_attributes({
                                 server_ip: params[:server_ip].to_s.strip,
                                 hostname: params[:hostname].to_s.strip,
                                 port: params[:server_port].to_s.strip,
                                 ssh_username: params[:ssh_username].to_s.strip,
                                 ssh_secret: params[:ssh_secret].to_s.strip,
                                 ssh_port: params[:ssh_port].to_s.strip,
                                 pbx_username: params[:pbx_username].to_s.strip,
                                 pbx_secret: params[:pbx_secret].to_s.strip,
                                 pbx_account_name: params[:pbx_account_name].to_s.strip,
                                 comment: params[:comment].to_s.strip
                             })
    server
  end

  def self.check_ami_ip(server, server_ami_ip)
    if server_ami_ip.present?
      unless server_ami_ip =~ /(\A(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)(?:[.](?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)){3}\z)|(\A(([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9\-]*[a-zA-Z0-9])\.)+([A-Za-z]|[A-Za-z][A-Za-z0-9\-]*[A-Za-z0-9])\z)|^dynamic\z|^\z/
        server.errors.add(:server_ami_ip, _('Server_IP_for_AMI_is_not_valid'))
      end
    else
      server.errors.add(:server_ami_ip, _('Server_IP_for_AMI_cannot_be_empty'))
    end
  end

  def check_asterisk_status
    notice = ''

    begin
      self.ami_cmd('core show uptime')
    rescue SystemExit
      notice = _('asterisk_unreachable')
    rescue => crash
      notice = _('server_unreachable')
    end

    notice
  end

  def self.integrity_recheck
    limit = Confline.get_value('Server_free_space_limit')
    limit = limit.blank? ? 20 : limit.to_i

    (where("hdd_free_space < #{limit}").count > 0) ? 1 : 0
  end

  # Check if a server is running locally
  def local?
    ip = server_ip.to_s
    is_localhost = ip == '127.0.0.1'
    is_in_ifconfig = `/sbin/ifconfig -a`.include? ip
    is_in_ip_addr = `/sbin/ip addr show`.include? ip
    is_localhost || is_in_ifconfig || is_in_ip_addr
  rescue => err
    (MorLog.my_debug '#{err.message}') && (return false)
  end

  def self.all_quick_stats
    data = []

    where(active: 1).each do |server|
      data << server.quick_stats
    end

    data
  end

  def quick_stats
    data = {
        id: id,
        tooltip_description: "<b>#{_('Type')}:</b> #{server_type}<br/><b>#{_('Description')}:</b> #{comment}<br/><b>IP:</b> #{server_ip}",
        uptime: system_uptime,
    }

    data[:core_uptime] = core_uptime if core.to_i == 1

    data
  end

  def system_uptime
    uptime = execute_command_in_server("awk '{print $1}' /proc/uptime")

    begin
      uptime.present? ? uptime_from_seconds(uptime.to_i) : '-'
    rescue
      '-'
    end
  end

  def core_uptime
    case server_type.to_s
      when 'asterisk'
        core_asterisk_uptime
      else
        ''
    end
  end

  def core_asterisk_uptime
    uptime = self.uptime_core.to_i
    (uptime > 0) ? uptime_from_seconds(uptime) : '-'
  end

  def execute_command_in_server(command = '')
    if local?
      result = `#{command}`
    else
      begin
        # Before doing this, connection between servers should be established using:
        #   http://wiki.kolmisoft.com/index.php/Configure_SSH_connection_between_servers
        Net::SSH.start(
          server_ip.to_s, ssh_username.to_s, port: ssh_port.to_i, timeout: 10,
          keys: %w[/var/www/.ssh/id_rsa], auth_methods: %w[publickey]
        ) { |ssh| result = ssh.exec! command }
      rescue Net::SSH::Exception, SystemExit, ScriptError, StandardError => error
        MorLog.my_debug "Command execution in Server (id: #{id}, IP: #{server_ip}) failed, error:\n #{error.message}"
        return false
      end
    end
    result
  end

  def self.reload_servers(servers)
    [servers].flatten.each do |server|
      server.ami_cmd('queue reload all')
      server.ami_cmd('dialplan reload')
      server.ami_cmd('moh reload')
    end
    rescue StandardError => error
      MorLog.my_debug error.to_yaml
  end

  def self.get_servers_for_reload(ccl_active, queue_server_id)
    if ccl_active
      where(server_type: 'asterisk')
    else
      where(id: queue_server_id, server_type: 'asterisk').first
    end
  end

  def load_stats(date)
    report = {hdd_util: [], cpu_general_load: [], cpu_loadstats1: [], service_load: []}

    server_loadstats
      .select('server_loadstats.*, DATE_FORMAT(datetime, "%Y %m %d %H %i") AS date')
      .where('DATE(datetime) = ?', date)
      .group('YEAR(datetime), MONTH(datetime), DAY(datetime), HOUR(datetime), MINUTE(datetime)')
      .each do |stat|
        date = "new Date(#{stat['date'].split.map(&:to_i).join(',')})"

        report[:hdd_util]         << "[#{date}, #{stat['hdd_util'].to_f}]"
        report[:cpu_general_load] << "[#{date}, #{stat['cpu_general_load'].to_f}]"
        report[:cpu_loadstats1]   << "[#{date}, #{stat['cpu_loadstats1'].to_f}]"
        report[:service_load] <<
          '[' \
            "#{date}," \
            "#{stat['cpu_mysql_load'].to_f}," \
            "#{stat['cpu_ruby_load'].to_f}," \
            "#{stat['cpu_asterisk_load'].to_f}," \
            "#{stat['cpu_java_load'].to_f}" \
          ']'
      end
    report.each { |key, val| report[key] = "[#{val.join(',')}]" }
    report
  end

  def self.execute_command_on_remote_server(options = {})
    if options[:server_ip].to_s == 'local'
      result = `#{options[:command]}`
    else
      begin
        # Before doing this, connection between servers should be established using:
        #   http://wiki.kolmisoft.com/index.php/Configure_SSH_connection_between_servers
        MorLog.my_debug 'Elasticsearch synchronization started on remote server'
        MorLog.my_debug "server_ip: #{options[:server_ip]}"
        MorLog.my_debug "ssh_username: #{options[:ssh_username]}"
        MorLog.my_debug "ssh_port: #{options[:ssh_port]}"
        MorLog.my_debug "command: #{options[:command]}"
        Net::SSH.start(
          options[:server_ip].to_s, options[:ssh_username].to_s, port: options[:ssh_port].to_i, timeout: 10,
          keys: %w[/var/www/.ssh/id_rsa], auth_methods: %w[publickey]
        ) { |ssh| result = ssh.exec! options[:command] }
      rescue Net::SSH::Exception, SystemExit, ScriptError, StandardError => error
        MorLog.my_debug "Command execution on Remote Server (IP: #{options[:server_ip]}, Commad = #{options[:server_ip]}) failed, error:\n #{error.message}"
        return false
      end
    end
    result
  end

  def self.pbx_servers
    where(server_type: 'pbx')
  end

  def run_ssh_command(command)
    result = ''
    unless local?
      begin
        Net::SSH.start(
            server_ip.to_s, ssh_username.to_s,
            port: ssh_port.to_i, timeout: 10,
            keys: %w[/var/www/.ssh/id_rsa], auth_methods: %w[publickey]
        ) do |ssh|
          result = ssh.exec! command
        end
      rescue Net::SSH::Exception, SystemExit, ScriptError, StandardError => error
        MorLog.my_debug "error: #{error.message}"
        result = 'error'
      end
    end
    result
  end
end
