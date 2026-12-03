class AggregateExportJob < JobInterface
  include UniversalHelpers
  ATTRIBUTES = %i[template options errors agg_export owner from till data filename es_options from_email till_email]
  attr_accessor *ATTRIBUTES

  def initialize(options = {})
    @errors = []
    @agg_export = options[:agg_export]
    @owner = User.find(0)
    @es_options = ActionController::Parameters.new
    set_correct_period
    set_template
  end

  def do_job
    return unless no_errors?
    @options = @template.to_hash
    get_data_from_elastic
    prepare_table
    log_to_action if send_email
    set_last_run_at
  end

  def next_run_at
    AggregateExportRuns.new(agg_export).set_run_at
  end

  private

  def agg_es_options
    params = ActionController::Parameters.new(@template.to_hash)
    params_originator, params_originator_id = [params[:s_originator], params[:s_originator_id]]

    params_answered = params[:answered_calls]

    @search_values = params
    @search_values.merge!(
        answered_calls: params_answered.blank? ? '1' : params_answered,
        devices: params_originator_id.to_i > 0 ? Device.where(user_id: params_originator_id).where.not(device_type: 'FAX', hide_from_user: 1) : [],
        originator: params_originator.blank? || User.find_by(id: params_originator_id) ? params_originator : '',
        originator_id: params_originator.blank? ? nil : params_originator_id,
        from: from.strftime('%Y-%m-%dT%H:%M:%S'),
        till: till.strftime('%Y-%m-%dT%H:%M:%S'),
        currency: owner.currency.name,
        current_user: owner
      )

    es_options.merge!(@search_values)
  end

  def get_data_from_elastic
    agg_es_options
    @data = EsAggregates.get_data(es_options.merge(default_currency: Currency.where(id: 1).first.name))
  end

  def set_last_run_at
    agg_export.last_run_at = agg_export.next_run_at
  end

  def log_to_action
    Action.add_action_hash(0, action: 'Auto_Aggregate_Job_run_successful', data: '', target_id: owner.id, target_type: 'User')
  end

  def log_to_action_error
    Action.add_action_hash(0, action: 'error', data: 'Auto_Aggregate_Job dont run', data4: errors[errors.count - 1], target_id: owner.id, target_type: 'User')
  end

  def set_template
    template = AggregateTemplate.where(id: agg_export.template_id).first
    errors << _('Template_is_empty') if template.blank?
    @template = template
  end

  def send_email
    smtp_options = Email.smtp_options
    email_variables = Email.email_variables(owner, nil,
      auto_aggregate_export_from: Email.nice_date(@from_email),
      auto_aggregate_export_till: Email.nice_date(@till_email),
      auto_aggregate_export_template: @template.name
      )
    email_template = Email.where(name: 'auto_aggregate_report', owner_id: 0).first
    system_call_response = system(
        ApplicationController.send_email_dry(
            smtp_options[:from], email_addresses, EmailsController.nice_email_sent(email_template, email_variables),
            email_template.try(:subject),
            "-a '/tmp/mor/#{filename}.csv'",
            smtp_options[:connection], email_template[:format]
        )
    )
    a = "/tmp/mor/#{filename}.csv"
    File.delete(a)
    return true
  rescue => err
    Action.add_action_hash(0, action: 'error', data: 'Auto_Aggregate_Job dont run', data4: err.message.to_s + ' ' + err.class.to_s, target_id: owner.id, target_type: 'User')
    return false
  end

  def email_addresses
    emails = agg_export.try(:email).to_s.gsub(',', ';')
    if agg_export.user_id > 0
      user = User.find(agg_export.user_id)
      emails += ';' + user.email.to_s
    end
    emails
  end

  def prepare_table
    require 'csv'

    @filename = ('aggregate_export_' + Time.now.to_fs(:db)).gsub(' ', '_')
    sep, dec = owner.csv_params

    CSV.open('/tmp/mor/' + filename + '.csv', 'w', {col_sep: sep, quote_char: "\""}) do |csv|
      originator_str = _('Originator')
      terminator_str = _('Terminator')
      headers = prepare_table_headers
      csv << headers
      time_format = Confline.get_value('time_format', owner.id)
      data[:table_rows].each_with_index do |line|
        csv << prepare_table_row(line, headers, time_format, dec)
      end
    end
  end

  def prepare_table_headers
    headers = []
    originator_str = _('Originator')
    terminator_str = _('Terminator')


    headers << _('Date') if %i[day hour].any? { |group| @data[:options][:group_by].include? group }
    headers << _('Destination_Group') if %i[dst dst_group].any? { |group| @data[:options][:group_by].include? group }
    if @data[:options][:group_by].include?(:dst)
      headers << _('Destination_Name')
      headers << _('Prefix')
    end

    if %i[user device].any? { |group| @data[:options][:group_by].include? group }
      headers << (@data[:options][:group_by].include?(:user) ? "#{_('Customer')} #{originator_str}" : "#{_('Customer')} #{_('Device')}")
    end

    if %i(terminator provider).any? { |group| @data[:options][:group_by].include? group }
      headers << (@data[:options][:group_by].include?(:terminator) ? "#{_('Customer')} #{terminator_str}" : "#{_('Customer')} #{_('Provider')}")
    end

    headers << "#{_('Billed')} #{originator_str}" if @options[:price_orig_show].to_i == 1
    headers << "#{_('Billed')} #{_('Originator_Price_with_Vat')}" if @options[:price_orig_show].to_i == 1 && @data[:options][:group_by].include?(:user)
    headers << "#{_('Billed')} #{terminator_str}" if @options[:price_term_show].to_i == 1
    headers << _('Profit') if @options[:profit_show].to_i == 1
    headers << "#{_('Billed_Duration')} #{originator_str}" if @options[:billed_time_orig_show].to_i == 1
    headers << "#{_('Billed_Duration')} #{terminator_str}" if @options[:billed_time_term_show].to_i == 1
    headers << _('Duration') if @options[:duration_show].to_i == 1
    headers << _('Originator_rate') if @data[:options][:group_by].include?(:user_rate)
    headers << _('Answered') if @options[:calls_answered_show].to_i == 1
    headers << _('Total') if @options[:calls_total_show].to_i == 1
    headers << "#{_('ASR')} %" if @options[:asr_show].to_i == 1
    headers << _('ACD') if @options[:acd_show].to_i == 1
    headers
  end

  def prepare_table_row(line, headers, time_format, dec)
    originator_str = _('Originator')
    terminator_str = _('Terminator')
    data_line = []
    data_line << line[:date] if headers.include?(_('Date'))
    data_line << line[:destination_group] if headers.include?(_('Destination_Group'))
    data_line << line[:destination_name] if headers.include?(_('Destination_Name'))
    data_line << line[:prefix] if headers.include?(_('Prefix'))
    data_line << line[:originator] if headers.include?("#{_('Customer')} #{originator_str}")
    data_line << line[:device] if headers.include?("#{_('Customer')} #{_('Device')}")
    data_line << line[:terminator] if headers.include?("#{_('Customer')} #{terminator_str}")
    data_line << line[:provider] if headers.include?("#{_('Customer')} #{_('Provider')}")

    data_line << nice_number_with_separator(line[:billed_originator].to_f).to_s.gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec) if headers.include?("#{_('Billed')} #{originator_str}")
    data_line << nice_number_with_separator(line[:billed_originator_with_tax].to_f).to_s.gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec) if headers.include?("#{_('Billed')} #{_('Originator_Price_with_Vat')}")
    data_line << nice_number_with_separator(line[:billed_terminator].to_f).to_s.gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec) if headers.include?("#{_('Billed')} #{terminator_str}")
    data_line << nice_number_with_separator(line[:profit].to_f).to_s.gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec) if headers.include?(_('Profit'))

    data_line << nice_time(line[:billed_duration_originator], false, format = time_format) if headers.include?("#{_('Billed_Duration')} #{originator_str}")
    data_line << nice_time(line[:billed_duration_terminator], false, format = time_format) if headers.include?("#{_('Billed_Duration')} #{terminator_str}")
    data_line << nice_time(line[:duration], false, format = time_format) if headers.include?(_('Duration'))

    data_line << nice_number_with_separator(line[:user_rate].to_f).to_s.gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec)  if headers.include?(_('Originator_rate'))
    data_line << line[:answered_calls].to_i if headers.include?(_('Answered'))
    data_line << line[:total_calls].to_i if headers.include?(_('Total'))

    data_line << nice_number_with_separator(line[:asr], 2).to_s.gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec) if headers.include?("#{_('ASR')} %")
    data_line << nice_time(line[:acd].to_i, false, format = time_format) if headers.include?(_('ACD'))
    data_line
  end

  def set_correct_period
    case agg_export.period_type.to_i
      when 1
        @from_email = agg_export.next_run_at.to_time - agg_export.period.hours
        @till_email = agg_export.next_run_at.to_time
        @from =  agg_export.next_run_at.to_time - agg_export.period.hours - Time.now.in_time_zone(owner.time_zone).utc_offset().second + Time.now.utc_offset().second
        @till = agg_export.next_run_at.to_time - Time.now.in_time_zone(owner.time_zone).utc_offset().second + Time.now.utc_offset().second
      when 2
        set_agg_time
        next_run = agg_export.next_run_at.to_time - 1.day
        @from_email = (next_run - agg_export.period.days + 1.day).change(hour: 0, min: 0, sec: 0)
        @till_email = next_run.change(hour: 23, min: 59, sec: 59)
        @from = (next_run - agg_export.period.days + 1.day).change(hour: 0, min: 0, sec: 0) - Time.now.in_time_zone(owner.time_zone).utc_offset().second + Time.now.utc_offset().second
        @till = next_run.change(hour: 23, min: 59, sec: 59) - Time.now.in_time_zone(owner.time_zone).utc_offset().second + Time.now.utc_offset().second
      when 3
        set_agg_time
        next_run = agg_export.next_run_at.to_time - 1.day
        @from_email = (next_run - agg_export.period.months).change(hour: 0, min: 0, sec: 0)
        @till_email = next_run.change(hour: 23, min: 59, sec: 59)
        @from = (next_run - agg_export.period.months).change(hour: 0, min: 0, sec: 0) - Time.now.in_time_zone(owner.time_zone).utc_offset().second + Time.now.utc_offset().second
        @till = next_run.change(hour: 23, min: 59, sec: 59) - Time.now.in_time_zone(owner.time_zone).utc_offset().second + Time.now.utc_offset().second
    end
  end

  def set_agg_time
    @es_options.merge!(
      set_time_of_day: 1,
      from_time_of_day: agg_export.from_time,
      till_time_of_day: agg_export.till_time
    )
  end

  def no_errors?
    count = errors.count
    if count > 0
      log_to_action_error
    end
    count == 0
  end
end