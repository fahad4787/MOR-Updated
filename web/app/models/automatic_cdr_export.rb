# -*- encoding : utf-8 -*-
class AutomaticCdrExport < ActiveRecord::Base
  include UniversalHelpers

  attr_protected
  belongs_to :user
  belongs_to :cdr_export_template, foreign_key: :template_id, primary_key: :id

  before_validation :remove_whitespaces

  attr_accessor :skip_before_save

  validate :validate_query_settings

  before_save :update_next_run_at, :update_cdr_sql, unless: :skip_before_save?

  def self.build_new(user)
    new(
        user_id: user.id, period: 'daily', timezone: user.time_zone,
        s_from: Time.now.at_beginning_of_day, s_till: Time.now.at_end_of_day,
        cdr_export_at_time: '00:00:00', cdr_export_at_datetime: Time.now.at_end_of_day
    )
  end

  def update_from_params(params = {})
    assign_attributes(
        params[:automatic_cdr_export].merge(
            {
                s_user: params[:s_user], s_user_id: params[:s_user_id], s_did_pattern: params[:s_did_pattern],
                filename_prefix: params[:filename_prefix].strip.to_s, archive_extension: params[:archive_extension]
            }
        )
    )

    self.s_device = params[:s_device].to_s if params[:s_device].present?

    self.calls_from_users = params[:calls_from_users].present? ? params[:calls_from_users].to_i : 0
    self.calls_to_users = params[:calls_to_users].present? ? params[:calls_to_users].to_i : 0
    self.calls_via_dids = params[:calls_via_dids].present? ? params[:calls_via_dids].to_i : 0

    [:s_provider, :s_reseller, :s_reseller_did, :s_did_provider].each do |selection|
      self.send("#{selection}=", nil) unless params[:automatic_cdr_export][selection]
    end

    if params[:send_cdr_to].to_i == 0
      self.send_to_user_id = (params[:s_username_id].to_i < 0 ? -2 : params[:s_username_id].to_i)
      self.send_to_email = ''
    else
      self.send_to_user_id = -1
    end
    case self.period
      when 'hourly'
        self.s_from = Time.now.at_beginning_of_day
        self.s_till = Time.now.at_end_of_day
        self.cdr_export_at_time = '00:00:00'
        self.cdr_export_at_datetime = Time.now.at_end_of_day
      when 'only_once'
        self.s_from = Time.new(params[:s_from][:year], params[:s_from][:month], params[:s_from][:day], params[:s_from][:hour], params[:s_from][:minute], 0)
        self.s_till = Time.new(params[:s_till][:year], params[:s_till][:month], params[:s_till][:day], params[:s_till][:hour], params[:s_till][:minute], 59)
        self.cdr_export_at_time = '00:00:00'
        self.cdr_export_at_datetime = Time.new(params[:cdr_export_at_datetime][:year], params[:cdr_export_at_datetime][:month], params[:cdr_export_at_datetime][:day], params[:cdr_export_at_datetime][:hour], params[:cdr_export_at_datetime][:minute], 0)
      when 'monthly'
        self.s_from = Time.now.at_beginning_of_day
        self.s_till = Time.now.at_end_of_day
        self.cdr_export_at_time = "#{params[:cdr_export_at_time][:hour]}:#{params[:cdr_export_at_time][:minute]}:00"
        self.monthly_export_day = params[:cdr_export_monthly_at_day].presence || 1
      else
        self.s_from = Time.now.at_beginning_of_day
        self.s_till = Time.now.at_end_of_day
        self.cdr_export_at_time = "#{params[:cdr_export_at_time][:hour]}:#{params[:cdr_export_at_time][:minute]}:00"
        self.cdr_export_at_datetime = Time.now.at_end_of_day
    end
  end

  def change_active_status
    update_attribute(:active, active == 0 ? 1 : 0)
    active
  end

  def search_options_devices
    user = User.where(id: s_user_id).first if s_user_id != -2
    user.present? ? user.devices(conditions: "device_type != 'FAX'") : []
  end

  def search_options_providers
    providers = Provider.find_all_for_select.map { |p| [p.name, p.id] }
    providers.unshift([_('All'), 'all']) if providers.present?

    providers
  end

  def search_options_resellers
    resellers_sql = "SELECT #{SqlExport.nice_user_sql}, id FROM users WHERE usertype = 'reseller' ORDER BY nice_user"
    resellers = ActiveRecord::Base.connection.select_all(resellers_sql).to_a

    if resellers.present?
      resellers.map! { |u| [u['nice_user'], u['id']] }
      resellers.unshift([_('All'), 'all'])
    end

    resellers
  end

  def search_options_resellers_with_dids
    resellers_with_dids =
        User.joins('JOIN dids ON (users.id = dids.reseller_id)').where('usertype = "reseller"').group('users.id').to_a

    if resellers_with_dids.present?
      resellers_with_dids.map! { |u| [nice_user(u), u.id.to_i] }
      resellers_with_dids.unshift([_('All'), 'all'])
    end

    resellers_with_dids
  end

  def settings_options_cdr_templates
    CdrExportTemplate.where("user_id = #{user_id} AND nice_columns != ''").order(:name).all.
        map { |template| [template.name, template.id] }
  end

  def send_to
    (send_to_user_id.to_i == -1 ? send_to_email : nice_user(User.where(id: send_to_user_id).first)).to_s
  end

  def send_to_user_email
    user = User.where(id: send_to_user_id).first
    user.email.to_s
  end

  def nice_period
    periods = {'hourly' => _('Hourly'), 'daily' => _('Daily'), 'weekly' => _('Weekly'), 'bi-weekly' => _('bi_weekly'), 'monthly' => _('Monthly'), 'only_once' => _('Only_once')}
    periods[period.to_s]
  end

  def template_name
    CdrExportTemplate.where(id: template_id).first.try(:name).to_s
  end

  def validate_query_settings
    if self.period == 'only_once'
      errors.add(:from_is_greater_than_till, _('Till_must_be_greater_than_From')) if self.s_from > self.s_till
      errors.add(:cdr_export_at_datetime_in_past, _('Start_CDR_Export_at_must_be_in_future')) if self.cdr_export_at_datetime < Time.now
    end

    errors.add(:name_must_be_present, _('Name_cannot_be_blank')) if self.name.blank?

    errors.add(:template_not_selected, _('Template_must_be_selected')) if self.template_id.to_i <= 0

    if self.send_to_user_id.to_i == -1
      errors.add(:send_to_email_invalid_format, _('Send_CDR_to_Email_invalid_format')) unless self.send_to_email.match(/^[a-zA-Z0-9_\+-]+(\.[a-zA-Z0-9_\+-]+)*@[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)*\.([a-zA-Z0-9_]{2,15})$/)
    else
      errors.add(:send_to_user_not_selected, _('Send_CDR_to_User_must_be_selected')) if self.send_to_user_id.to_i < 0
    end
    if self.filename_prefix.present?
      errors.add(:invalid_filename_prefix, _('Invalid_Filename_prefix')) unless self.filename_prefix.match(/\A[A-Za-z0-9_.-]+\z/)
    end
  end

  def update_next_run_at
    time_now = Time.now.in_time_zone(self.timezone)
    case self.period
      when 'hourly'
        self.next_run_at = (time_now.at_beginning_of_hour + 1.hour).strftime('%Y-%m-%d %H:%M:%S')

        self.s_from = self.next_run_at - 1.hour
        self.s_till = self.next_run_at - 1.second
      when 'daily'
        till = (time_now.at_beginning_of_day + 1.day).strftime('%Y-%m-%d %H:%M:%S').to_time
        self.next_run_at = (time_now.at_beginning_of_day.change(hour: self.cdr_export_at_time.hour, min: self.cdr_export_at_time.min) + 1.day).strftime('%Y-%m-%d %H:%M:%S')

        self.s_from = till - 1.day
        self.s_till = till - 1.second
      when 'weekly'
        till = (time_now.at_beginning_of_week + 1.week).strftime('%Y-%m-%d %H:%M:%S').to_time
        self.next_run_at = (time_now.at_beginning_of_week.change(hour: self.cdr_export_at_time.hour, min: self.cdr_export_at_time.min) + 1.week).strftime('%Y-%m-%d %H:%M:%S')

        self.s_from = till - 1.week
        self.s_till = till - 1.second
      when 'bi-weekly'
        if time_now.day < 16
          till = (time_now.at_beginning_of_month + 15.days).strftime('%Y-%m-%d %H:%M:%S').to_time
          self.next_run_at = (time_now.at_beginning_of_month.change(hour: self.cdr_export_at_time.hour, min: self.cdr_export_at_time.min) + 15.days).strftime('%Y-%m-%d %H:%M:%S')

          self.s_from = till.at_beginning_of_month
          self.s_till = till - 1.second
        else
          till = (time_now.at_end_of_month + 1.day).strftime('%Y-%m-%d %H:%M:%S').to_time
          self.next_run_at = (time_now.at_end_of_month.change(hour: self.cdr_export_at_time.hour, min: self.cdr_export_at_time.min) + 1.day).strftime('%Y-%m-%d %H:%M:%S')

          self.s_from = (till - 1.day).change(day: 16, hour: 0)
          self.s_till = till - 1.second
        end
      when 'monthly'
        export_day = get_monthly_export_day(time_now)
        plus_month = time_now.day >= export_day ? 1 : 0

        till = (time_now.at_beginning_of_month.change(day: export_day) + plus_month.month + ((monthly_export_day - export_day) * plus_month).days).strftime('%Y-%m-%d %H:%M:%S').to_time
        self.next_run_at = (time_now.at_beginning_of_month.change(day: export_day, hour: self.cdr_export_at_time.hour, min: self.cdr_export_at_time.min) + plus_month.month + ((monthly_export_day - export_day) * plus_month).days).strftime('%Y-%m-%d %H:%M:%S')
        self.s_from = till - 1.month
        self.s_from = s_from.change(day: get_monthly_export_day(s_from))
        self.s_till = till - 1.second
      when 'only_once'
        self.next_run_at = (self.cdr_export_at_datetime).strftime('%Y-%m-%d %H:%M:%S')
    end
  end

  def update_cdr_sql
    options = {
        s_call_type: self.s_call_type,
        s_device: self.s_device,
        s_provider: self.s_provider,
        s_did_provider: self.s_did_provider,
        s_hgc: self.s_hgc,
        s_user: self.s_user,
        s_user_id: self.s_user_id,
        s_did: 'all',
        s_did_pattern: self.s_did_pattern,
        s_destination: (self.s_destination.to_s.strip.match(/\A[0-9%]+\Z/) ? self.s_destination.to_s.strip : ''),
        s_country: '',
        s_reseller: self.s_reseller,
        s_source: self.s_source,
        s_reseller_did: self.s_reseller_did,
        s_card_number: !!self.s_card_number.match(/^[0-9%]+$/) ? self.s_card_number : '',
        s_card_pin: !!self.s_card_pin.match(/^[0-9%]+$/) ? self.s_card_pin : '',
        s_card_id: self.s_card_id,
        show_device_and_cid: Confline.get_value('Show_device_and_cid_in_last_calls', self.user_id),
        from: self.s_from.to_s[0..18],
        till: self.s_till.to_s[0..18],
        order_by_full: 'time DESC',
        order: 'calls.calldate DESC',
        direction: 'outgoing',
        call_type: self.s_call_type,
        destination: (self.s_destination.to_s.strip.match(/\A[0-9%]+\Z/) ? self.s_destination.to_s.strip : ''),
        exchange_rate: Currency.count_exchange_rate(Currency.where(id: 1).first, self.user.currency.try(:name)).to_d,
        source: self.s_source,
        current_user: self.user,
        can_see_finances: true,
        user_perspective: false,
        show_full_src: Confline.get_value('Show_Full_Src'),
        csv: true,
        cdr_template_id: self.template_id,
        automatic_cdr_export: true,
        seconds_interval: (Time.now.in_time_zone(self.timezone).utc_offset.second - Time.now.utc_offset.second).to_i,
        can_see_all_finances: true,
        calls_from_users: self.calls_from_users,
        calls_to_users: self.calls_to_users,
        calls_via_dids: self.calls_via_dids
    }

    options[:collumn_separator], options[:column_dem] = self.user.csv_params

    options[:user] = User.where(id: self.s_user_id).first if self.s_user_id.present? && (self.s_user_id.to_i != -2)
    options[:device] = Device.where(id: self.s_device).first if self.s_device.present? && self.s_device != 'all'
    options[:hgc] = Hangupcausecode.where(id: self.s_hgc).first if self.s_hgc.to_i > 0
    options[:provider] = Provider.where(id: self.s_provider).first if self.s_provider.to_i > 0
    options[:did_provider] = Provider.where(id: self.s_did_provider).first if self.s_did_provider.to_i > 0
    options[:reseller] = User.where(id: self.s_reseller).first if self.s_reseller.present? && self.s_reseller != 'all'
    options[:destination_group_id] = self.s_destination_group.to_i if self.s_destination_group.to_i > 0

    [:user, :device, :hgc, :provider, :did_provider, :reseller, :destination_group_id].each do |key|
      options.delete(key) if options[key].nil?
    end

    self.cdr_sql = Call.last_calls_csv(options)
  end

  private

  def remove_whitespaces
    [
        :name, :s_source, :s_destination, :s_did_pattern, :s_card_number, :s_card_pin, :s_card_id, :send_to_email
    ].each { |value| self[value].to_s.strip! }
  end

  def get_monthly_export_day(time_now)
    return monthly_export_day if time_now.end_of_month.day > monthly_export_day
    time_now.end_of_month.day
  end

  def skip_before_save?
    @skip_before_save
  end
end
