# -*- encoding : utf-8 -*-
class Did < ActiveRecord::Base
  extend UniversalHelpers
  attr_accessible :id, :did, :status, :user_id, :device_id, :subscription_id, :reseller_id
  attr_accessible :closed_till, :dialplan_id, :language, :provider_id, :comment, :call_limit
  attr_accessible :sound_file_id, :grace_time, :t_digit, :t_response, :reseller_comment, :cid_name_prefix
  attr_accessible :tonezone, :call_count, :cc_tariff_id, :owner_tariff_id, :max_call_duration, :active_from
  attr_accessible :active_till, :custom_sip_header, :blacklist_source_number_pool_id, :sound_file_mode
  attr_accessor :skip_conditions_callback

  attr_protected

  belongs_to :device
  belongs_to :user
  has_many :didrates
  belongs_to :dialplan
  belongs_to :provider
  has_many :activecalls
  has_many :calls
  has_many :first_call, -> { limit(1) }, class_name: 'Call', foreign_key: 'did_id'

  validates_uniqueness_of :did, message: _('DID_must_be_unique')
  validates_presence_of :did, message: _('Enter_DID')
  validates_format_of :did, with: /\A\d+\z/, message: _('DID_must_consist_only_of_digits'), on: [:create, :update]
  before_create :validate_provider, :reseller_did_creation
  before_save :validate_device, :validate_user, :check_collisions_with_qf_rules, :conditions, :validate_pin, :validate_custom_sip_header
  before_destroy :find_if_used_in_calls

  # ----- scopes -----------------------------
  # get all
  scope :dids_all, -> { } # so that rails wouldn't go mad
  # get all dids where status = 'closed'
  scope :closed, -> { where('status = "closed"') }
  # get all dids where status = 'free'
  scope :free, -> { where('status = "free"') }
  # get all dids where status = 'active'
  scope :active, -> { where('status = "active"') }
  # get all dids where status = 'reserved'
  scope :reserved, -> { where('status = "reserved"') }
  # get all dids where status = 'terminated'
  scope :terminated, -> { where('status = "terminated"') }


  attr_accessor :closing

  def conditions
    unless @skip_conditions_callback
      if (self.user.try(:usertype).to_s == 'reseller') and self.dialplan_id.to_i > 0
        errors.add(:did, _('Dont_be_so_smart'))
        return false
      end
    end
  end

  def validate_pin
    self.pin = '' unless pin =~ /^[0-9]+$/
  end

  def validate_provider
    if !['admin', 'accountant'].include?(User.current.usertype)
      c_u = User.current
      reseller_provicer_not_default = c_u.usertype == 'reseller' && provider && provider.id.to_i != Confline.get_value('DID_default_provider_to_resellers').to_i
      if reseller_provicer_not_default && c_u.own_providers.to_i == 1 && !c_u.providers.where("providers.id = #{provider.id}").first
        errors.add(:provider, _('Provider_not_found'))
        return false
      end

      if reseller_provicer_not_default && c_u.own_providers.to_i == 0
        errors.add(:provider, _('Provider_not_found'))
        return false
      end

    end
  end

  def validate_device
    usertype = User.current.try(:usertype)
    if User.current && !['admin', 'accountant'].include?(usertype)
      	if usertype == 'reseller' && device && !User.current.load_users_devices({first: true, conditions: "devices.id = #{device.id}",status: self.status})
        	errors.add(:device, _('Device_not_found'))
        	return false
      	end
    end
    if self.device and self.device.is_trunk? and User.current.is_reseller? and not User.current.allowed_to_assign_did_to_trunk? and not self.closing
      self.errors.add(:device, _('DID_cannot_be_assigned_to_trunk'))
      return false
    end
  end

  def validate_user
    usertype = User.current.try(:usertype)
    if User.current && !['admin', 'accountant'].include?(usertype)
      if usertype == 'reseller' && status == 'reserved' && user && !User.where("users.id = #{user.id} and users.owner_id = #{User.current.id}").first
        errors.add(:user, _('User_not_found'))
        return false
      end
    end
  end

  def validate_custom_sip_header
    self.custom_sip_header.to_s.strip!
  end

  def reseller
    @attributes['reseller'] ||= User.where(["users.id = ? and users.usertype='reseller'", self.reseller_id]).first
  end

  def reseller=(reseller)
    @attributes['reseller'] = reseller
    @attributes['reseller_id'] = reseller.id if reseller.class == User
  end

  def did_prov_rates(day_type ='')
    did_check_rates('provider', day_type)
  end

  def did_incoming_rates(day_type ='')
    did_check_rates('incoming', day_type)
  end

  def did_owner_rates(day_type ='')
    did_check_rates('owner', day_type)
  end

  def did_check_rates(type, day_type)
    cond = day_type ? ['did_id = ? AND rate_type = ? AND daytype = ?', self.id, type, day_type] : ['did_id = ? AND rate_type = ?', self.id, type]
    Didrate.where(cond).order('start_time ASC').all
  end

  def check_did_rates
    r_size = Didrate.where(['did_id = ?', id]).group("rate_type").all

    if !r_size or r_size.to_a.size < 3
      %w[provider incoming owner].each { |rtype|
        if !Didrate.where(['did_id = ? AND rate_type = ? ', id, rtype]).first
          dr = Didrate.new(did_id: id, rate_type: rtype.to_s)
          dr.save
        end
      }
    end
  end

  def make_free
    self.user_id = 0
    self.device_id = 0
    self.dialplan_id = 0
    # ticket 6224 if did was assigned to reseller we should reset cc_tariff_if, because
    # the tariff might be reseller's whitch no one else can see or use.
    if self.reseller_id != 0
      self.cc_tariff_id = 0
    end
    self.reseller_id = 0
    self.status = 'free'
    self.save
  end

  def make_free_for_reseller
    self.user_id = 0
    self.device_id = 0
    self.dialplan_id = 0
    self.status = 'free'
    self.save
  end

  def assign(device_id)
    dev = Device.find(device_id)
    if dev.primary_did_id == 0
      dev.primary_did_id = self.id
      dev.save
    end

    self.device_id = device_id
    self.external_server = ''
    self.status = 'active'
    self.save
  end

  def unassing
    if dev = self.device
      dev.primary_did_id = 0
      dev.save
    end
    self.device_id = 0
    self.save
  end

  def assign_server(server)
    self.external_server = server
    self.device_id = -2
    self.status = 'active'
    self.save
  end

  def close
    dev = Device.where(['id = ?', device_id]).first
    if dev and dev.primary_did_id == self.id
      dev.primary_did_id = 0
      dev.save
      # dev.update_cid(self.device.name)
    end
    self.status = 'closed'
    self.closed_till = (Time.now + Confline.get_value('Days_for_did_close').to_i.days).strftime('%Y-%m-%d %H:%M:%S')
    self.closing = true
    self.save
  end

  def reserve(user_id)
    did_user = User.where(['id = ?', user_id]).first
    if did_user and did_user.is_reseller?
      self.update({reseller_id: did_user.id, user_id: 0, device_id: 0, status: 'free', cc_tariff_id: 0})
    else
      self.update({user_id: user_id, status: 'reserved'})
    end
  end

  def terminate
    self.user_id = 0
    self.device_id = 0
    self.reseller_id = 0
    self.status = 'terminated'
    self.save
  end

  # debug
  # put value into file for debugging
  def my_debug(msg)
    File.open(Debug_File, 'a') { |file|
      file << msg.to_s
      file << "\n"
    }
  end

  def Did.find_all_for_select
    current_user = User.current
    if current_user.usertype == 'reseller'
      select('id, did').where(reseller_id: current_user.id).all
    else
      select('id, did').all
    end
  end

  def Did.free_dids_for_select(id = 0)
    current_user = User.current
    if current_user.usertype == 'reseller'
      reseller = current_user.id
    else
      reseller = 0
    end
    select('id, did').where(["status = 'free' and reseller_id = ? AND id != ?", reseller, id]).order('did ASC')
  end

  def Did.forward_dids_for_select(id = 0)
    if User.current.usertype == 'reseller'
      reseller = User.current.id
    else
      reseller = 0
    end
    select('id, did').where(['dialplan_id != 0 and reseller_id = ? AND id != ?', reseller, id]).order('did ASC')
  end

=begin
  Checks whether did has associated calls with if or not.

  *Returns*
  *boolean* - true if did has no associated calls with it, else returns false
=end
  def find_if_used_in_calls
    # Call.where("did_id = #{self.id}").first ? false : true
    self.call_count.to_i > 0 ? false : true
  end

  # cc_tariff_if can only be integer greater than 0 or by default 0
  def cc_tariff_id=(value)
    write_attribute(:cc_tariff_id, value.to_i)
  end

  def reseller_did_creation
    if User.current.usertype.downcase == 'reseller'
      did = self.did
      rules = did.blank? ? [] : QuickforwardsRule.where(["'#{did}' REGEXP(concat('^',replace(replace(rule_regexp, '%', ''),'|','|^'))) and user_id = 0 and id != ?", User.current.quickforwards_rule_id])
      if rules.size > 0
        errors.add(:qf_rule_collision,_('Collisions_with_Quickforwards_Rules_rs'))
        return false
      end
    end
  end

  def check_collisions_with_qf_rules
    if self.find_collisions_with_qf_rules
      errors.add(:qf_rule_collision,_('Collisions_with_Quickforwards_Rules'))
      return false
    end
  end

  def find_collisions_with_qf_rules
    dids = self.find_qf_rules
    if dids.to_i > 0  and (self.dialplan and self.dialplan.dptype != 'quickforwarddids' or self.status == 'reserved')
      return true
    else
      return false
    end
  end

  def find_qf_rules
     rules = self.did.blank? ? [] : QuickforwardsRule.where("'#{did}' REGEXP(concat('^',replace(replace(rule_regexp, '%', ''),'|','|^')))")
     rule_ids = rules.collect(&:id)
     counter = 0

     rules.each do |rule|
       if rule.user_id.to_i == 0
         counter += 1
       else
         if ((rule_ids.include? User.where(id: rule.user_id).first.quickforwards_rule.id) rescue false)
           counter += 1
         else
           next
         end
       end
     end
     return counter
  end

  # order_by
  def Did.dids_order_by(options)
    order_type = options[:order_desc].to_i == 0 ? ' ASC' : ' DESC'
    case options[:order_by].to_s.strip
      when 'DID' then
        order_by = 'dids.did'
      when 'Language' then
        order_by = 'dids.language'
      when 'Status' then
        order_by = 'status'
      when 'Provider' then
        order_by = 'providers.name'
      when 'Device' then
        order_by = 'devices.name'
      when 'Dialplan' then
        order_by = 'dialplans.name'
      when 'Simultaneous_Call_limit' then
        order_by = 'call_limit'
      when 'Comment' then
        order_by = 'dids.comment'
      when 'Tone_zone' then
        order_by = 'dids.tonezone'
      when 'Reseller' then
        order_by = 'nice_reseller'
      when 'Owner'
        order_by = 'nice_user' + order_type + ',' + ' dids.status'
      when 'id'
        order_by = 'dids.id'
      when 'Active_from'
        order_by = 'dids.active_from'
      when 'Active_till'
        order_by = 'dids.active_till'
      else
        order_by = 'dids.id'
    end
    order_by += order_type
    order_by += ', dids.id' + order_type
    return order_by
  end

  def self.assign_did_to_calling_card_dp(did, answer, number_length, pin_length)
    dp = Dialplan.new
    dp.name = "CallingCard DP, answer: #{answer}, nl: #{number_length}, pl: #{pin_length}"
    dp.dptype = 'callingcard'
    dp_id = dp.id
    dp.save

    dp_ext = 'dp' + dp_id.to_s

    did.dialplan_id = dp_id
    did.status = 'active'
    did.save

    # Delete old config
    # Extline.destroy_all ["exten = ?", did.did]
    # Extline.mcreate(Default_Context, 1, "Goto", dp_ext+"|1", did.did, 0)

    # dp extlines
    answeri = 0
    answeri = 1 if answer

    Extline.mcreate(Default_Context, 1, 'Set', "MORCC_ANSWER=#{answeri}", dp_ext, 0)
    Extline.mcreate(Default_Context, 2, 'Set', "MORCC_NUMBER_LENGTH=#{number_length}", dp_ext, 0)
    Extline.mcreate(Default_Context, 3, 'Set', "MORCC_PIN_LENGTH=#{pin_length}", dp_ext, 0)
    Extline.mcreate(Default_Context, 4, 'Set', "MORCC_DESTINATION=#{did.did}", dp_ext, 0)
    Extline.mcreate(Default_Context, 5, 'Set', "MOR_TELL_TIME=1", dp_ext, 0)
    Extline.mcreate(Default_Context, 6, 'Set', "MOR_TELL_BALANCE=1", dp_ext, 0)
    Extline.mcreate(Default_Context, 7, 'Set', "MOR_TELL_RTIME_WHEN_LEFT=120", dp_ext, 0)
    Extline.mcreate(Default_Context, 8, 'Set', "MOR_TELL_RTIME_EVERY=60", dp_ext, 0)
    Extline.mcreate(Default_Context, 9, 'Set', "LIMIT_TIMEOUT_FILE=mor/morcc_credit_low", dp_ext, 0)
    Extline.mcreate(Default_Context, 10, 'Set', "CHANNEL(language)=#{did.language}", dp_ext, 0)
    Extline.mcreate(Default_Context, 11, 'morcc', '', dp_ext, 0)
    Extline.mcreate(Default_Context, 12, 'Hangup', '', dp_ext, 0)
  end

  def update_provider_did(params, current_user)
    params_did = params[:did]
    self.language = params_did[:language].to_s.strip
    old_did_number = nil

    if params_did[:provider_id]
      current_provider = provider if provider.present?
      admin = User.current_user.is_admin?
      if !admin || User.current_user.id == current_provider.try(:user_id)
        self.provider_id = params_did[:provider_id].to_s.strip
      elsif admin
        bad_provider = true
      end
    end

    self.call_limit = params_did[:call_limit].to_i
    self.call_limit = 0 if self.call_limit < 0

    reseller = current_user.usertype == 'reseller'

    unless reseller
      old_did_number = did
      if params_did[:did] && params_did[:did] != self.did
        self.did = params_did[:did].to_s.strip
      end
      self.comment = params_did[:comment].to_s.strip
      self.device_id = params[:device_id] if params[:device_id]
      self.t_digit = params_did[:t_digit]
      self.t_response = params_did[:t_response]
      self.grace_time = params_did[:grace_time]
      self.max_call_duration = params_did[:max_call_duration]
      self.max_call_duration = 0 if self.max_call_duration.to_i < 0
      # DID PIN update
      self.pin = params_did[:pin].to_s.strip
      params_retries = params_did[:pin_retries].to_s.strip
      self.pin_retries = params_retries =~ /^[0-9]+$/ ? params_retries : 3
      self.pin_retry_sound_file_id = params_did[:pin_retry_sound_file_id].to_i
      self.pin_fail_ivr_id = params_did[:pin_fail_ivr_id].to_i
      self.moh_id = params_did[:moh_id].to_i
    else
      self.reseller_comment = params_did[:reseller_comment].to_s.strip
    end

    rspro = reseller && current_user.own_providers == 1

    user_id_condition = params[:user_id] && (!reseller || rspro)
    self.user_id = params[:user_id] if user_id_condition

    self.cid_name_prefix = params_did[:cid_name_prefix]
    self.tonezone = params_did[:tonezone]
    self.cc_tariff_id = params_did[:cc_tariff_id]
    self.sound_file_id = params_did[:sound_file_id]
    self.sound_file_mode = params_did[:sound_file_mode]
    self.active_from = params_did[:active_from]
    self.active_till = params_did[:active_till]
    self.custom_sip_header = params_did[:custom_sip_header]
    self.blacklist_source_number_pool_id = params_did[:blacklist_source_number_pool_id].to_i
    [old_did_number, bad_provider]
  end

  def self.did_rates_index(did_i)
    did = {prov_rates_c: did_i.did_prov_rates, incoming_rates_c: did_i.did_incoming_rates,
           owner_rates_c: did_i.did_owner_rates, prov_rates_f: did_i.did_prov_rates('FD'),
           incoming_rates_f: did_i.did_incoming_rates('FD'), owner_rates_f: did_i.did_owner_rates('FD'),
           prov_rates_w: did_i.did_prov_rates('WD'), incoming_rates_w:did_i.did_incoming_rates('WD'),
           owner_rates_w: did_i.did_owner_rates('WD')
    }

    return did.values
  end

  def self.seek_by_filter(filter, current_user, did_str, style)
    output = []
    cond = ['dids.id > 0']
    var = []
    cond << 'dids.reseller_id = ?' and var << current_user.id if current_user.is_reseller?
    is_reseller = (current_user.is_reseller? ? ' AND dids.reseller_id = ' << current_user.id.to_s : false)
    cond << 'did LIKE ?' and var << did_str + '%' if did_str.to_s != ''
    case filter
    when 'ringgroup'
      cond << '(device_id != 0 OR dialplan_id != 0)'
      seeker = Did.where([cond.join(' AND ')].concat(var)).order('dids.did ASC')
      seek = seeker.limit(20).map { |did| ["<tr><td id='" << did.id.to_s << "' #{style}>" << did.did << '</td></tr>'] }
    when 'callback'
      cond << 'dialplans.dptype != "callback"'
      seeker = Did.where([cond.join(" AND ")].concat(var)).order("dids.did ASC").joins('INNER JOIN dialplans ON (dids.dialplan_id = dialplans.id)')
      seek = seeker.limit(20).map { |did| ["<tr><td id='" << did.id.to_s << "' #{style}>" << did.did << " - " << did.dialplan.name << '</td></tr>'] }
    when 'ivrs'
      cond << 'dids.status = "active"'
      seeker = Did.where([cond.join(' AND ')].concat(var)).order('dids.did ASC')
      seek = seeker.limit(20).map { |did| ["<tr><td id='" << did.id.to_s << "' #{style}>" << did.did << ' (' << did.status << ')</td></tr>'] }
    when 'forward_dids'
      cond << 'dialplan_id != 0'
      seeker = Did.where([cond.join(' AND ')].concat(var)).order('dids.did ASC')
      seek = seeker.limit(20).map { |did| ["<tr><td id='" << did.id.to_s << "' #{style}>" << did.did << '</td></tr>'] }
    else
      seeker = Did.where([cond.join(' AND ')].concat(var)).order('dids.did ASC')
      seek = seeker.limit(20).map { |did| ["<tr><td id='" << did.id.to_s << "' #{style}>" << did.did << '</td></tr>'] }
    end
    output << seek
    total_dids = seeker.size - 20
    if total_dids > 0
      output << "<tr><td id='-2' #{style}>" << _('Found') << " " << total_dids.to_s << ' ' << _('more') << '</td></tr>'
    elsif seek.size == 0
      output = ["<tr><td id='-2' #{style}>" << _('No_value_found') << '</td></tr>']
    end

    return output, total_dids
  end

  def assign_to_dp(dial_plan)
    self.dialplan = dial_plan
    self.status = 'active'
    self.save
  end

  def self.available_ids(condition)
    self.connection.select_all("SELECT dids.id FROM dids WHERE #{condition}").map(){|record| record['id'] }.join(', ')
  end

  def self.get_quickforwarddids(current_user, options, api = 0)
    user_id = current_user.id
    current_user_owner = current_user.owner
    #select admins set rules
    user = current_user.owner_id != 0 ? current_user_owner : current_user
    qf_rule = user.quickforwards_rule
    if qf_rule
      qf_regexp = qf_rule.rule_regexp
      if qf_regexp.blank?
        regexp = '$'
      else
        regexp = qf_regexp.delete('%')
      end
    end
    # if no rule set or blank - no dids for user
    cond = qf_rule ? "AND dids.did REGEXP('^(#{regexp})')" : "AND dids.did REGEXP('^$')"
    sql = "SELECT quickforwarddids.*, dids.did FROM quickforwarddids
      JOIN dids ON (dids.id = quickforwarddids.did_id)
      JOIN dialplans ON (dids.dialplan_id = dialplans.id)
      WHERE dialplans.dptype = 'quickforwarddids'  #{cond} AND quickforwarddids.user_id = '#{user_id}'
      GROUP BY quickforwarddids.id
      ORDER BY dids.did ASC"
    #  sql = "SELECT dids.id as 'dids_id', dids.did, quickforwarddids.* FROM dids JOIN dialplans ON (dids.dialplan_id = dialplans.id AND dialplans.dptype = 'quickforwarddids') LEFT JOIN quickforwarddids ON (quickforwarddids.did_id = dids.id AND quickforwarddids.user_id = '#{user_id}') ORDER BY dids.did ASC"
    # @dids = []
    active_record_sql = ActiveRecord::Base.connection.select_all(sql)
    did_id = []
    active_record_sql.each { |connection| did_id << connection['did_id'] } if active_record_sql
    did_cond = active_record_sql.size.to_i > 0 ? " AND dids.id NOT IN (#{did_id.join(',')}) " : ''
    order_by = (api == 1 ? '': "ORDER BY  #{ActiveRecord::Base::sanitize(options[:order_by_full])[1..-2]}")
    sql = "SELECT * FROM (SELECT 0 AS qid, dids.did, 1 as not_edit, dids.id as did_id, '' as number, '' as description FROM dids
    JOIN dialplans ON (dids.dialplan_id = dialplans.id)
    WHERE dialplans.dptype = 'quickforwarddids'  #{cond}  #{did_cond}
    GROUP BY dids.did
    UNION
    SELECT quickforwarddids.id as qid, dids.did, 0 as not_edit, dids.id as did_id, number, description FROM quickforwarddids
    JOIN dids ON (dids.id = quickforwarddids.did_id)
    JOIN dialplans ON (dids.dialplan_id = dialplans.id)
     WHERE dialplans.dptype = 'quickforwarddids'  #{cond} AND quickforwarddids.user_id = '#{user_id}'
    GROUP BY quickforwarddids.id) AS v
    #{order_by}"

    # if resellers user - select dids according to admins rule to reseller, then resellers rule to user
    if current_user_owner.usertype == "reseller"
      resellers_user = current_user
      resellers_quickforward_regexp = resellers_user.quickforwards_rule && resellers_user.quickforwards_rule.rule_regexp
      if !resellers_user.quickforwards_rule or resellers_quickforward_regexp.blank?
        regexp_second = '$'
      else
        regexp_second = resellers_quickforward_regexp.delete('%')
      end
      reseller_sql = "SELECT * FROM (#{sql}) AS c WHERE did REGEXP('^(#{regexp_second})') #{order_by}"
      @dids = ActiveRecord::Base.connection.select_all(reseller_sql)
    else
      @dids = ActiveRecord::Base.connection.select_all(sql)
    end
  end

  def self.get_dids(current_user, only_count = 0, search_user='', search_user_id='', search_language='all', search_did='', search_did_owner='', search_device='', search_provider='', search_dialplan='', search_status='', search_hide_terminated_dids='0', search_usertype = '', search_userbalance_from = '', search_userbalance_till = '', search_userstatus = '', exrate = 1)
    search_did_strip = search_did.strip
    admin = current_user.is_admin?
    reseller = current_user.is_reseller?
    exrate = exrate.to_f

    cond = ['dids.id > 0']
    var = []
    cond << 'did like ?' and var << search_did_strip if search_did_strip.length > 0
    cond << "dids.status != 'free'" if search_did_owner.strip.length > 0
    cond << 'dids.provider_id = ?' and var << search_provider if search_provider.length > 0
    cond << 'dids.dialplan_id = ?' and var << search_dialplan if search_dialplan.length > 0
    cond << 'dids.language = ? ' and var << search_language if search_language != 'all'
    if search_status.length > 0
      if admin && %w[free].include?(search_status) # Why thou?: (http://trac.kolmisoft.com/trac/ticket/3842)
        cond << '(dids.status = "free" AND reseller_id = 0)'
      elsif admin && search_status == 'reserved'
        cond << '((dids.status = "reserved") OR (dids.status = "free" AND reseller_id > 0))'
      else
        cond << 'dids.status = ?' and var << search_status
      end
    end
    cond << "(dids.user_id = ? OR (reseller_id = ? AND reseller_id > 0))" and var += [search_user_id, search_user_id] if search_user_id.present? && search_user_id.to_i != -2 || search_user.present?
    cond << "dids.device_id = ?" and var << search_device if search_device.length > 0  and  search_device != 'all'
    cond << "dids.reseller_id = ?" and var << current_user.id if current_user.usertype == 'reseller'
    cond << 'dids.status != ?' and var << 'terminated' if search_hide_terminated_dids == '1'

    cond <<  "dids.user_id > 0" if search_usertype == 'user'
    cond <<  "dids.reseller_id > 0" if search_usertype == 'reseller'
    cond <<  "users.postpaid = 1" if search_usertype == 'postpaid'
    cond <<  "users.postpaid = 0" if search_usertype == 'prepaid'

    if search_userbalance_from.length > 0 && search_userbalance_till.length > 0
      cond <<  "users.balance * #{exrate} BETWEEN ? AND ?"
      var << search_userbalance_from.to_f
      var << search_userbalance_till.to_f
    elsif search_userbalance_from.length > 0
      cond <<  "users.balance * #{exrate} >= ?"
      var << search_userbalance_from.to_f
    elsif search_userbalance_till.length > 0
      cond <<  "users.balance * #{exrate} <= ?"
      var << search_userbalance_till.to_f
    end

    cond <<  'users.hidden = 1' if search_userstatus == 'hidden'
    cond <<  'users.blocked = 1' if search_userstatus == 'blocked'

    if search_did_owner.to_s.present?
      cond << "(#{SqlExport.nice_user_sql('users', false)} LIKE ?)"
      var << "%#{search_did_owner.to_s.strip}"
    end

    dids_joins = 'left join users on (users.id = dids.user_id AND dids.user_id >= 0) '
    dids_joins << 'left join users as resellers on (resellers.id = dids.reseller_id AND dids.reseller_id > 0) '
    dids_joins << 'left join devices on devices.id = dids.device_id '
    dids_joins << 'left join providers on providers.id = dids.provider_id '
    dids_joins << 'left join dialplans on dialplans.id = dids.dialplan_id '

    status_str = "IF(dids.reseller_id > 0 AND dids.status = 'free','reserved',dids.status) AS status," unless reseller

    if only_count.to_i == 1
      Did.joins(dids_joins).where([cond.join(' AND ')].concat(var)).count
    else
      Did.select("dids.*, #{status_str} #{SqlExport.nice_user_sql}, #{SqlExport.nice_user_sql('resellers', 'nice_reseller')}").joins(dids_joins).where([cond.join(' AND ')].concat(var))
    end
  end

  def self.system_stats
    {
        total: self.count,
        free: self.where(status: 'free').count,
        active: self.where(status: 'active').count,
        reserved: self.where(status: 'reserved').count,
        closed: self.where(status: 'closed').count,
        terminated: self.where(status: 'terminated').count,
    }
  end

  def comment_short
    did_comment_short = if User.current.is_reseller?
                          reseller_comment.to_s
                        else
                          comment.to_s
                        end

    if did_comment_short.length > 25
      did_comment_short = did_comment_short[0, 25] + '...'
    end

    did_comment_short
  end

  def self.tonezones
    %w(
      at au be br ch cl cn cz de dk ee es fi fr gr hu it
      lt mx ml no nz pl pt ru se sg uk us us-old tw ve za il
    )
  end

  def self.cc_tariffs(owner_id)
    Tariff.where("purpose NOT IN ('provider', 'user_by_provider') AND owner_id = ?", owner_id)
  end

  def self.one_did_fields
    %i(
      provider_id language call_limit comment reseller_comment reseller_id
      sound_file_id grace_time t_digit t_response cid_name_prefix tonezone
      cc_tariff_id pin pin_retries pin_retry_sound_file_id pin_fail_ivr_id
      max_call_duration active_from active_till moh_id custom_sip_header blacklist_source_number_pool_id
      sound_file_mode
    )
  end

  def self.importable_attrs
    %i(
      did provider_id language call_limit max_call_duration comment sound_file_id
      pin pin_retries pin_retry_sound_file_id pin_fail_ivr_id grace_time t_digit
      t_response cid_name_prefix tonezone cc_tariff_id provider_rate incoming_rate
      owner_rate active_from active_till custom_sip_header blacklist_source_number_pool_id
      sound_file_mode
    )
  end

  def self.sound_files(user)
    rspro = user.is_reseller? && !user.reseller_allow_providers_tariff?
    owner = user.is_admin? || user.is_accountant? || rspro ? 0 : user.id
    IvrSoundFile.includes(:ivr_voice).where(user_id: owner)
  end

  def update_provider_tariff(params)
    self.provider_tariff_id = params[:tariff_id].to_i
    self.allow_call_reject_provider = (params[:failover_action].to_s == 'reject') ? 1 : 0
    save
  end

  def update_owner_tariff(params)
    self.owner_tariff_id = params[:tariff_id].to_i
    self.allow_call_reject = (params[:failover_action].to_s == 'reject') ? 1 : 0
    save
  end

  # CSV import analysis part
  class << self
    # Runs a csv file analysis and validation, returns a report
    # +import_data+:: meta data of an imported csv (col map, table, etc.)
    # +user+:: user performing the analysis
    # +return+:: analysis report
    def analyze_import(import_data, user)
      table = import_data[:table_name]
      c_map = import_data[:col_map]
      c_man = import_data[:col_man]

      did_p = c_map[:did] >= 0
      pro_p = c_map[:provider_id] >= 0 || c_man[:provider_id].to_i > 0

      # User is not allowed, table is gone or columns are missing
      return if user.is_user? || !did_p || !pro_p ||
                !CsvImportHelper.file_on_db?(table)

      # Reset analysis results in case of a previous one
      connection = ActiveRecord::Base.connection
      connection.execute("
        UPDATE #{table} SET changed = 0, f_error = 0, nice_error = 0
      ")

      analyze_did(table, c_map[:did])                             # Code 1, 2
      analyze_provider(table, c_map[:provider_id], user)          # Code 3
      analyze_sound_files(table, c_map, user)                     # Code 4
      analyze_tone_zone(table, c_map[:tonezone])                  # Code 5
      analyze_cc_tariff(table, c_map[:cc_tariff_id], user)        # Code 6
      analyze_numbers(table, c_map)                               # Code 7
      analyze_prices(table, c_map, import_data[:dec])             # Code 8
      analyze_ivr(table, c_map[:pin_fail_ivr_id], user)           # Code 9
      analyze_active_dates(table, c_map, c_man)                   # code 10, 11
      analyze_blacklist_source_number_pool_id(table, c_map, user) # code 12, 13
      analyze_sound_file_mode(table, c_map[:sound_file_mode])     # code 14

      man_status = analyze_manual(c_man)

      # Mark analysis as completed
      connection.execute("
        UPDATE #{table} SET changed = 1
      ")

      analysis_report(table, man_status)
    end

    # Creates dids fro csv together with didrates
    # +import_data+:: meta data of an imported csv (col map, table, etc.)
    # +user+:: user performing the import
    def create_from_csv(import_data, user)
      rates = %i(provider_rate incoming_rate owner_rate)
      table = import_data[:table_name]

      # Selects only assigned columns
      c_map = import_data[:col_map].select { |_, id| id >= 0 }
      # Selects all non-blank manual values except for user name
      c_man = import_data[:col_man].reject { |key, val| val.blank? || key == :user_name }

      pro_p = c_map[:provider_id] || c_man[:provider_id]
      # User is not allowed, table is gone or columns are missing
      return if user.is_user? || !c_map[:did] || !pro_p ||
                !CsvImportHelper.file_on_db?(table)

      # Analysis is not yet completed
      changed =
        ActiveRecord::Base.connection.select_value("
          SELECT COUNT(*) FROM #{table} WHERE changed = 1
        ").to_i
      return if changed.zero?

      create_dids(table, c_map.except(*rates), c_man.except(*rates), user)
      create_didrates(table, c_map.slice(*rates), c_man.slice(*rates), c_map[:did])
    end

    # Generates a hash with default column values for did import
    # +return+:: hash of default values {attr: val}
    def import_defaults
      defaults = Didrate.column_defaults.slice('rate').merge(column_defaults)
      defaults.symbolize_keys
    end

    # Generates a list of invalid did data from csv
    # +import_data+:: meta data of an imported csv (col map, table, etc.)
    # +code+:: nice_error code for filtering
    # +return+:: hash with invalid did meta data (invalid, used_cols, headers)
    def invalid_from_import(import_data, code)
      used_cols = import_data[:col_map].select { |_, col| col >= 0 }

      cond = code.zero? ? '> 1' : "= #{code}"
      {
        invalid: ActiveRecord::Base.connection.select_all("
            SELECT * FROM #{import_data[:table_name]}
            WHERE f_error = 1 AND nice_error #{cond}
          "),
        used_cols: used_cols,
        used_head: importable_attrs.select { |attr| used_cols.key?(attr) }
      }
    end

    # Generates a list of required did import columns
    # +user+:: user performing the import
    def req_imp_cols(user)
      user.is_reseller? && !user.allow_manage_providers_tariffs? ? %i(did) : %i(did provider_id)
    end

    # List of reseller importable cols
    def res_imp_cols(user)
      req_imp_cols(user) + %i(language comment sound_file_id cid_name_prefix tonezone cc_tariff_id blacklist_source_number_pool_id)
    end

    # Modify columns in temporary table before inserting to main table
    # +import_data+:: meta data of an imported csv (col map, table, etc.)
    def modify_columns(import_data)
      table = import_data[:table_name]
      c_map = import_data[:col_map]

      convert_date_format(table, c_map[:active_from], import_data[:active_from_date_format])
      convert_date_format(table, c_map[:active_till], import_data[:active_till_date_format])
      modify_active_till(table, c_map[:active_till])
      modify_sound_file_mode(table, c_map[:sound_file_mode])
    end

    private

    # Creates dids from provided csv columns and a table
    # +table+:: table name with imported dids
    # +col_map+:: map of all columns {col: index}
    # +user+:: user performing the import
    def create_dids(table, col_map, col_man, user)
      is_res  = user.is_reseller?
      col_map = col_map.slice(*res_imp_cols(user)) if is_res

      cols = Hash[
        (col_map.keys | col_man.keys).map do |col|
          [
            # Comment is assigned to reseller comment when needed
            is_res && col == :comment ? 'reseller_comment' : col.to_s,
            # Value is either a column or a manual when column is not assigned
            col_map.key?(col) ? "col_#{col_map[col]}" : ActiveRecord::Base.sanitize(col_man[col])
          ]
        end
      ]

      ActiveRecord::Base.connection.execute("
        INSERT INTO dids (#{cols.keys.join(', ')}, reseller_id)
        SELECT #{cols.values.join(', ')}, #{is_res ? user.id : 0} FROM #{table}
        WHERE f_error = 0
      ")
    end

    # Creates dids rates from provided csv columns and a table
    # +table+:: table name with imported dids
    # +col_map+:: map of all columns {col: index}
    # +did_col+:: index of a did column used for joining
    def create_didrates(table, col_map, col_man, did_col)
      (col_map.keys | col_man.keys).each do |col|
        # Value is either a column or a manual when column is not assigned
        val = col_map.key?(col) ? "col_#{col_map[col]}" : col_man[col]
        ActiveRecord::Base.connection.execute("
          INSERT INTO didrates (rate_type, rate, did_id)
          SELECT '#{col.to_s.sub('_rate', '')}', #{val}, dids.id FROM #{table}
            JOIN dids ON dids.did = col_#{did_col}
          WHERE f_error = 0
        ")
      end
    end

    # Converts active date format from user given format to default MySQL format
    # +table+:: table name with imported dids
    # +active_date_col+:: index of active date column in a table
    def convert_date_format(table, active_date_col, date_format)
      return if active_date_col < 0

      ActiveRecord::Base.connection.execute("
        UPDATE #{table} SET col_#{active_date_col} = NULL WHERE col_#{active_date_col} = ''
      ")
      ActiveRecord::Base.connection.execute("
        UPDATE #{table} SET col_#{active_date_col} = STR_TO_DATE(col_#{active_date_col}, '#{date_format} %H:%i:%s')
      ")
    end

    def modify_active_till(table, active_date)
      if active_date.to_i != -1
        ActiveRecord::Base.connection.execute(
          "UPDATE #{table} SET col_#{active_date} = CONCAT(DATE(col_#{active_date}), ' 23:59:59')" \
          " WHERE TIME(col_#{active_date}) = TIME('00:00:00')"
        )
      end
    end

    # Convert Text mode to numbers.
    # +table+:: table name with imported dids
    # +col+:: index of sound file mode in a table
    def modify_sound_file_mode(table, col)
      return if col.to_i < 0

      ActiveRecord::Base.connection.execute(
          "UPDATE #{table} SET col_#{col} = IF(col_#{col} = 'early media', '1'," \
          " IF(col_#{col} = 'answer and play', '0', col_#{col}))"
        )
    end

    # Sets errors for non-numeric did numbers (code 1, 2)
    # +table+:: table name with imported dids
    # +did_col+:: index of did column in a table
    def analyze_did(table, did_col)
      CsvImportHelper.add_index(table, did_col)
      connection = ActiveRecord::Base.connection
      connection.execute("
        UPDATE #{table} SET f_error = 1, nice_error = 2
        WHERE f_error = 0 AND col_#{did_col} NOT REGEXP '^[0-9]+$'
      ")
      # Marks duplicates
      connection.execute("
        UPDATE #{table} LEFT JOIN dids ON dids.did = col_#{did_col}
        SET f_error = 1, nice_error = 1
        WHERE dids.id IS NOT NULL AND f_error = 0
      ")
      connection.execute("
        UPDATE #{table} t1
          JOIN (
            SELECT col_#{did_col}, MIN(id) AS id FROM #{table}
            GROUP BY col_#{did_col}
          ) t2
          ON t1.col_#{did_col} = t2.col_#{did_col} AND t1.id > t2.id
        SET t1.f_error = 1, t1.nice_error = 1 WHERE f_error = 0;
      ")
    end

    # Sets errors for providers that are not manageable by user (code 3)
    # +table+:: table name with imported dids
    # +prov_col+:: index of provider column in a table
    # +user+:: user performing the analysis
    def analyze_provider(table, prov_col, user)
      # Skip provider analysis when column is not assigned or when user is a simple reseller
      return if prov_col < 0 || (user.is_reseller? && !user.reseller_allow_providers_tariff?)

      # Retrieves ids of providers manageable by user
      owner = user.is_admin? || user.is_accountant? ? 0 : user.id
      provs = Provider.where(hidden: 0, user_id: owner).pluck(:id).join(',')

      # If no providers are found marks all dids as faulty
      conds = provs.blank? ? '' : "AND col_#{prov_col} NOT IN (#{provs})"
      ActiveRecord::Base.connection.execute(
        "UPDATE #{table} SET f_error = 1, nice_error = 3 WHERE f_error = 0 #{conds}"
      )
    end

    # Sets errors for sound files that not manageable by user (code 4)
    # +table+:: table name with imported dids
    # +sound_col+:: index of sound file column in a table
    def analyze_sound_files(table, col_map, user)
      # Retrieves ids of sound files manageable by user
      # If no files are found marks all dids as faulty
      files = sound_files(user).pluck(:id).join(',')

      %i(sound_file_id pin_retry_sound_file_id).each do |col|
        col_id = col_map[col]
        next if col_id < 0

        conds = files.blank? ? '' : "AND col_#{col_id} NOT IN (#{files})"
        ActiveRecord::Base.connection.execute(
          "UPDATE #{table} SET f_error = 1, nice_error = 4 WHERE f_error = 0 #{conds}"
        )
      end
    end

    # Sets errors for tone zones that are not in a valid value range (code 5)
    # +table+:: table name with imported dids
    # +tz_col+:: index of tone zone column in a table
    def analyze_tone_zone(table, tz_col)
      return if tz_col < 0

      ActiveRecord::Base.connection.execute("
        UPDATE #{table} SET f_error = 1, nice_error = 5
        WHERE f_error = 0 AND col_#{tz_col}
        NOT IN (#{tonezones.map { |tz| "'#{tz}'" }.join(',')})
      ")
    end

    # Sets errors for tariffs that are not manageable by user (code 6)
    # +table+:: table name with imported dids
    # +tariff_col+:: index of cc tariff column in a table
    # +user+:: user performing the analysis
    def analyze_cc_tariff(table, tariff_col, user)
      return if tariff_col < 0

      # Retrieves ids of tariffs manageable by user
      owner = user.is_admin? || user.is_accountant? ? 0 : user.id
      tariffs = cc_tariffs(owner).pluck(:id).join(',')

      # If no tariffs are found marks all dids as faulty
      conds = tariffs.blank? ? '' : "AND col_#{tariff_col} NOT IN (#{tariffs})"
      ActiveRecord::Base.connection.execute(
        "UPDATE #{table} SET f_error = 1, nice_error = 6 WHERE f_error = 0 #{conds}"
      )
    end

    # Sets errors for values that should be positive integers but are not (code 7)
    # +table+:: table name with imported dids
    # +col_map+:: map of all columns {col: index}
    def analyze_numbers(table, col_map)
      %i(
        call_limit max_call_duration grace_time t_digit t_response
        pin pin_retries
      ).each do |col|
        col_id = col_map[col]
        next if col_id < 0

        ActiveRecord::Base.connection.execute("
          UPDATE #{table} SET f_error = 1, nice_error = 7
          WHERE f_error = 0 AND col_#{col_id} NOT REGEXP '^[0-9]+$'
        ")
      end
    end

    # Sets errors for values that should be numeric but are not (code 8)
    # +table+:: table name with imported dids
    # +col_map+:: map of all columns {col: index}
    def analyze_prices(table, col_map, dec)
      %i(provider_rate incoming_rate owner_rate).each do |col|
        col_id = col_map[col]
        next if col_id < 0

        # Change the decimal separator to a dot
        connection = ActiveRecord::Base.connection
        if dec != '.'
          connection.execute(
            "UPDATE #{table} SET col_#{col_id} = REPLACE(col_#{col_id}, '#{dec}', '.')"
          )
        end

        connection.execute("
          UPDATE #{table} SET f_error = 1, nice_error = 8 WHERE f_error = 0
          AND col_#{col_id} NOT REGEXP '^-?[0-9]*.?[0-9]+$'
        ")
      end
    end

    # Sets errors for ivrs that are not manageable by user (code 9)
    # +table+:: table name with imported dids
    # +ivr_col+:: index of ivr column in a table
    # +user+:: user performing the analysis
    def analyze_ivr(table, ivr_col, user)
      return if ivr_col < 0

      # Retrieves ids of ivrs manageable by user
      owner = user.is_admin? || user.is_accountant? ? 0 : user.id
      ivrs  = Ivr.where(user_id: owner).pluck(:id).join(',')

      # If no ivrs are found marks all dids as faulty
      conds = ivrs.blank? ? '' : "AND col_#{ivr_col} NOT IN (#{ivrs})"
      ActiveRecord::Base.connection.execute(
        "UPDATE #{table} SET f_error = 1, nice_error = 9 WHERE f_error = 0 #{conds}"
      )
    end

    # Checks if dates were automaticlly imported or manually selected
    # If dates were given then check if date_from > date_till
    def analyze_active_dates(table, c_map, c_man)
      active_from = if c_map[:active_from] == -1
                      c_man[:active_from].to_time.to_i if c_man[:active_from].present?
                    else
                      "UNIX_TIMESTAMP(col_#{c_map[:active_from]})"
                    end

      active_till = if c_map[:active_till] == -1
                      c_man[:active_till].to_time.to_i if c_man[:active_till].present?
                    else
                      "UNIX_TIMESTAMP(col_#{c_map[:active_till]})"
                    end

      if active_from.present? && active_till.present?
        conds = "AND #{active_from} > #{active_till}"
        ActiveRecord::Base.connection.execute(
          "UPDATE #{table} SET f_error = 1, nice_error = 10 WHERE f_error = 0 #{conds}"
        )
      end

      if c_map[:active_from] != -1
        ActiveRecord::Base.connection.execute(
          "UPDATE #{table} SET f_error = 1, nice_error = 11 WHERE f_error = 0 AND col_#{c_map[:active_from]} IS NULL"
        )
      end
      if c_map[:active_till] != -1
        ActiveRecord::Base.connection.execute(
          "UPDATE #{table} SET f_error = 1, nice_error = 11 WHERE f_error = 0 AND col_#{c_map[:active_till]} IS NULL"
        )
      end
    end

    def analyze_blacklist_source_number_pool_id(table, c_map, user)
      if c_map[:blacklist_source_number_pool_id] != -1
        pools = ActiveRecord::Base.connection.execute("SELECT col_#{c_map[:blacklist_source_number_pool_id]} FROM #{table}")

        pools.each do |pool_id|
          if pool_id[0].to_i.to_s == pool_id[0] && (pool = NumberPool.where(id: pool_id[0].to_i).first)
            if pool.owner_id != user.get_corrected_owner_id
              ActiveRecord::Base.connection.execute(
                  "UPDATE #{table} SET f_error = 1, nice_error = 12 WHERE f_error = 0 AND col_#{c_map[:blacklist_source_number_pool_id]} = #{ActiveRecord::Base::sanitize(pool_id[0])}"
              )
            end
          else
            ActiveRecord::Base.connection.execute(
                "UPDATE #{table} SET f_error = 1, nice_error = 13 WHERE f_error = 0 AND col_#{c_map[:blacklist_source_number_pool_id]} = #{ActiveRecord::Base::sanitize(pool_id[0])}"
            )
          end
        end
      end
    end

    # Sets errors for values that are not 1 or 0 code 14
    # +table+:: table name with imported dids
    # +col+:: index of sound file mode column in a table
    def analyze_sound_file_mode(table, col)
      return if col < 0

      ActiveRecord::Base.connection.execute(
        "UPDATE #{table} SET f_error = 1, nice_error = 14 WHERE f_error = 0 AND col_#{col} NOT IN ('1', '0')"
      )
    end

    # Checks if manual values are valid
    # +col_man+:: map of all column manual values {col: value}
    # +return+:: analysis status (true when all valid)
    def analyze_manual(col_man)
      errors = 0
      # Validates integers
      pos = %i(call_limit max_call_duration grace_time t_digit t_response)
      col_man.slice(*pos).each do |key, val|
        next if val.blank?
        next if val =~ /^[0-9]+$/

        col_man[key] = nil
        errors += 1
      end

      # Validates decimals
      dec = %i(provider_rate incoming_rate owner_rate)
      col_man.slice(*dec).each do |key, val|
        next if val.blank?
        col_man[key].gsub!(/[;,]/, '.')
        next if val =~ /^-?[0-9]*.?[0-9]+$/

        col_man[key] = nil
        errors += 1
      end

      errors.zero?
    end

    # Generates a report of did import analysis
    # +table+:: table name with imported dids
    # +return+:: analysis report
    def analysis_report(table, man_status)
      connection = ActiveRecord::Base.connection
      {
        errors: connection.select_value(
          "SELECT COUNT(*) FROM #{table} WHERE f_error = 1 AND nice_error > 1"
        ).to_i,
        create: connection.select_value(
          "SELECT COUNT(*) FROM #{table} WHERE f_error = 0"
        ).to_i,
        exists: connection.select_value("
          SELECT COUNT(*) FROM #{table}
          WHERE f_error = 1 AND nice_error = 1
        ").to_i,
        manual: man_status
      }
    end
  end
end
