# -*- encoding : utf-8 -*-
# Aggregated Calls' statistics.
class AggregatesController < ApplicationController

  layout 'callc'

  include UniversalHelpers
  before_action :check_localization
  before_action :check_post_method, only: [:aggregates_download_table_data]
  before_action :access_denied, except: [:calls_per_hour], if: -> { !current_user.present? || user? }
  before_action :access_denied, only: [:list, :aggregates_download_table_data], if: -> { !(admin? || accountant?) }
  before_action :calls_per_hour_access_denied, only: [:calls_per_hour],
                if: -> { !current_user.present? || user? || reseller? }
  before_action :reset_min_sec, only: [:list]
  before_action :agg_page_setup, only: [:list]
  before_action :agg_es_options, only: [:list]

  acc_stats_view = [:list, :calls_per_hour]
  before_action(only: acc_stats_view) { |method|
    allow_read, allow_edit = method.check_read_write_permission(
        acc_stats_view, [], {role: 'accountant', right: :acc_statistics}
    )
    method.instance_variable_set :@allow_read, allow_read
    method.instance_variable_set :@allow_edit, allow_edit
    true
  }

  def list
    redirect_to(action: :list) && (return false) if @search_pressed && @errors.to_i > 0
    @options[:default_currency] = session[:default_currency]
    @options[:currency] = session[:show_currency]
    @data = EsAggregates.get_data(@options) if @searching
    session[:aggregate_options] = @options
  end

  def aggregates_download_table_data
    filename = agg_download_table_csv(params, current_user)
    filename = archive_file_if_size(filename, 'csv', Confline.get_value('CSV_File_size').to_d)

    cookies['fileDownload'] = 'true'
    send_data(File.open(filename).read, filename: filename.sub('/tmp/', ''))
  end

  def calls_per_hour
    @page_title, @page_icon = _('Calls_per_Hour'), 'chart_bar.png'
    calls_per_hour_search_options

    if @options[:searching]
      @es_calls_per_hour = EsCallsPerHour.get_data(
          calls_per_hour_data_search_variables.merge(current_user: current_user)
      )
    end
  end

  def calls_per_hour_data_expand
    # Only called by the Calls per hour page, with the row's day; opened on its own: back to that page.
    redirect_to(action: :calls_per_hour) and return if params[:day].blank?
    data = EsCallsPerHour.get_data(calls_per_hour_data_expand_params.merge(current_user: current_user))
    output = calls_per_hour_data_expand_rows(data, params)
    render(text: output)
  end

  def ajax_get_templates_list
    return dont_be_so_smart && redirect_to(:root) unless request.xhr?
    render layout: false
  end

  private

  def agg_es_options
    return unless @search_pressed

    params_originator, params_originator_id = [params[:s_originator], params[:s_originator_id]]

    allowed_params = %w(terminator dst destination_group use_real_billsec
        from_user_perspective answered_calls  provider s_device src dst dst_group
        group_by_user group_by_device group_by_terminator group_by_provider
        group_by_dst_group group_by_dst group_by_hour group_by_day group_by_user_rate
        s_duration
      )

    params_answered = params[:answered_calls]

    @search_values = params.select { |key, _| allowed_params.member?(key) }.symbolize_keys
    @search_values.merge!(
        answered_calls: params_answered.blank? ? '1' : params_answered,
        devices: params_originator_id.to_i > 0 ? Device.where(user_id: params_originator_id).where.not(device_type: 'FAX', hide_from_user: 1) : [],
        originator: params_originator.blank? || User.find_by(id: params_originator_id) ? params_originator : '',
        originator_id: params_originator.blank? ? nil : params_originator_id,
        from: es_session_from,
        till: es_session_till,
        currency: session[:show_currency],
        current_user: current_user
      )

    @options.merge!(@search_values)
  end

  def agg_page_setup
    @page_title = _('calls_aggregate')
    @show_currency_selector = 1
    @clean = params[:clean].to_i == 1
    @options = session[:aggregate_options] ||= {}
    @search_pressed = params[:search_pressed]
    @options[:search_on] = 1 if @search_pressed
    @searching = !@clean && (@options[:search_on] == 1 || params[:search_on].to_i == 1)
    agg_check_params
  end

  def agg_check_params
    @errors = 0
    agg_vlaidate_grouping
    change_date
    reset_min_sec
    agg_validate_time
    agg_clear_options
    agg_answered_calls(params[:answered_calls])
    @terminators = current_user.load_terminators
    @providers = Provider.assigned_providers(current_user).order(:name)
  end

  def agg_answered_calls(answered_calls)
    answered_calls = '0' if answered_calls.to_i < 0
    Confline.set_value('answered_calls_aggregate', answered_calls.strip.to_i, current_user_id) if answered_calls.present?
  end

  def agg_clear_options
    return if !(@options.blank? || @search_pressed || @clean)
    @default = !@searching
    agg_default_columns
    unless @search_pressed
      @options.merge!(
          originator: '', originator_id: '-1', terminator: '', destination_group: '', dst: '',
          provider: '', src: '', s_device: '', devices: [], from_user_perspective: 0, answered_calls: 1,
          use_real_billsec: 0, from_user_perspective: 0, answered_calls: 1, dst_group: '', search_on: 0,
          s_duration: ''
        )
      change_date_to_present
    end
  end

  def agg_validate_time
    invalid_range = Time.parse(session_from_datetime) > Time.parse(session_till_datetime)
    @errors += 1 if invalid_range
  end

  def agg_vlaidate_grouping
    group_params = %i(group_by_user group_by_device group_by_terminator
      group_by_provider group_by_dst_group group_by_dst group_by_day group_by_hour group_by_user_rate)
    # Do not allow no grouping
    if @search_pressed && group_params.none? { |group| params[group].to_i == 1 }
      flash[:notice] = _('At_least_one_grouping_option_must_be_selected')
      @errors += 1
    end
  end

  def agg_default_columns
    checkboxes = %i(price_orig_show price_term_show billed_time_orig_show billed_time_term_show
        duration_show acd_show calls_answered_show asr_show calls_total_show group_by_user
        group_by_device group_by_terminator group_by_provider group_by_dst_group group_by_dst
        group_by_day group_by_hour group_by_user_rate profit_show
      )

    checkboxes.each do |check|
      @options[check] = if @default
                          %i(group_by_device group_by_provider group_by_dst group_by_hour group_by_day group_by_user_rate profit_show).member?(check) ? 0 : 1
                        else
                          @search_pressed ? params[check].to_i : @options[check]
                        end
    end

    @options[:price_orig_show], @options[:price_orig_show] = [0, 0] unless can_see_finances?
  end

  def agg_download_table_csv(params, user)
    require 'csv'

    filename = 'Aggregates'
    sep, dec = user.csv_params

    table_data = JSON.parse(params[:table_content])
    table_data_keys = table_data.present? ? table_data[0].keys : []
    currency = session[:show_currency]
    CSV.open('/tmp/' + filename + '.csv', 'w', {col_sep: sep, quote_char: "\""}) do |csv|
      headers = []
      table_data_keys.each do |header|
        headers <<  case header
                    when _('Device')
                      "#{_('Customer')} #{_('Device')}"
                    when _('Provider')
                      "#{_('Customer')} #{_('Provider')}"
                    when _('Answered')
                      "#{_('Answered')} #{_('Calls')}"
                    when _('Total')
                      "#{_('Total')} #{_('Calls')}"
                    when _('Originator')
                      "#{_('Customer')} #{_('Originator')}"
                    when _('Terminator')
                      "#{_('Customer')} #{_('Terminator')}"
                    when "#{_('Originator')} "
                      "#{_('Billed')} #{_('Originator')}"
                    when _('with_Tax')
                      "#{_('Billed')} #{_('Originator_Price_with_Vat')}"
                    when "#{_('Terminator')} "
                      "#{_('Billed')} #{_('Terminator')}"
                    when " #{_('Originator')} "
                      "#{_('Billed_Duration')} #{_('Originator')}"
                    when " #{_('Terminator')} "
                      "#{_('Billed_Duration')} #{_('Terminator')}"
                    else
                      header
                    end
      end

      csv << headers

      table_data.each_with_index do |line|
        data_line = []

        %w(Date Destination_Group Destination_Name Prefix Device Provider Originator Terminator).each do |column|
          data_line << line[_(column)] if table_data_keys.include?(_(column))
        end

        %w(Originator with_Tax Terminator Profit).each do |column|
          column_value = (column == 'with_Tax') ? _(column) : "#{_(column)} "
          data_line << line[column_value].gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec) if table_data_keys.include?(column_value)
        end

        %w(Originator Terminator).each {|column| data_line << nice_time(line[" #{_(column)} "].to_i) if table_data_keys.include?(" #{_(column)} ")}

        data_line << nice_time(line[_('Duration')].to_i) if table_data_keys.include?(_('Duration'))
        data_line << line[_('Originator_rate')].gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec)  if table_data_keys.include?(_('Originator_rate'))

        %w(Answered Total).each {|column| data_line << line[_(column)].to_i if table_data_keys.include?(_(column))}


        data_line << line["#{_('ASR')} %"].gsub(/(,|;)/, '.').to_f.to_s.gsub('.', dec) if table_data_keys.include?("#{_('ASR')} %")
        data_line << nice_time(line[_('ACD')].to_i) if table_data_keys.include?(_('ACD'))

        csv << data_line
      end
    end

    return filename
  end


  def reset_min_sec
    session[:minute_from], session[:minute_till] = '00', '59'
  end

  def calls_per_hour_search_options
    change_date
    @options = params
    @options[:terminators] = current_user.load_terminators
    @options[:destination_groups] = Destinationgroup.order(:name).all

    if @options.try(:[], [:searching]) && Time.parse("#{session_from_date} 00:00:00") > Time.parse("#{session_till_date} 23:59:59")
      redirect_to(action: :calls_per_hour) && (return false)
    end

    if params[:search_pressed]
      @options[:searching] = true
    elsif params[:clear]
      @options[:searching] = false
      change_date_to_present
    end
  end

  def calls_per_hour_data_search_variables
    {
        from: es_session_from, till: es_session_till,
        prefix: @options[:prefix].to_s.strip,
        terminator: @options[:terminator].to_i,
        destination_group: @options[:destination_group].to_i,
        user: @options[:s_user].blank? ? 0 : @options[:s_user_id].to_i
    }
  end

  def calls_per_hour_data_expand_params
    query_date = DateTime.strptime(params[:day], session[:date_format].to_s).strftime('%Y-%m-%d')
    query_time = params[:time].to_s.split(' ').last
    array_of_hours = []
    query_time.present? ? 2.times { |time| array_of_hours << query_time.to_i } : array_of_hours = [00, 23]
    time_from, time_till = ["#{query_date} #{array_of_hours[0]}:00:00", "#{query_date} #{array_of_hours[1]}:59:59"]

    level = params[:row_id].to_s.count('.').to_i
    search_user = params[:search_user]
    search_terminator = params[:search_terminator]
    search_destination_group = params[:search_dg]
    search_prefix = params[:search_prefix]
    originator_id = search_user.to_i > 0 ? search_user : params[:originator]
    terminator_id = search_terminator if search_terminator.to_i > 0
    query_destination = search_prefix.present? ? search_prefix : params[:destination].to_s.split('(').last.try(:chop)
    query_date_time_from, query_date_time_till = Time.parse(current_user.system_time(time_from)).to_s[0, 19].sub(' ', 'T'), Time.parse(current_user.system_time(time_till)).to_s[0, 19].sub(' ', 'T')

    {
        from: query_date_time_from, till: query_date_time_till,
        prefix: query_destination,
        terminator: terminator_id.to_i,
        destination_group: search_destination_group.to_i,
        user: originator_id.to_i,
        level: level.to_i
    }
  end

  def calls_per_hour_data_expand_rows(data_calls, query)
    row_id = query[:row_id].to_s
    level = row_id.count('.').to_i
    rows = []
    case level
      when 0
        data_calls[:table_rows].each_with_index do |call, index|
          row_index = "#{row_id}.#{index}"
          rows << "
            <tr data-tt-id='#{row_index}' data-tt-parent-id='#{row_id}' data-tt-branch='true' style='height: 21px;' data-tt-user_id='#{call[:secret_user_id]}'>
                <td id='cph_day_map_#{row_index}' align='left'>#{call[:branch]}</td>
                <td id='cph_day_user_call_attempts_#{row_index}' align='right'>#{call[:user_call_attempts]}</td>
                <td id='cph_day_user_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_user_acd_#{row_index}' align='center'>#{nice_time(call[:user_acd], true)}</td>
                <td id='cph_day_user_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:user_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_admin_call_attempts_#{row_index}' align='right'>#{call[:admin_call_attempts]}</td>
                <td id='cph_day_admin_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_admin_acd_#{row_index}' align='center'>#{nice_time(call[:admin_acd], true)}</td>
                <td id='cph_day_admin_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:admin_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_duration_#{row_index}' align='center'>#{nice_time(call[:duration], true)}</td>
                <td id='cph_day_call_list_link_#{row_index}' align='center'>
                  <a href='#{Web_Dir}/stats/last_calls?day_from=#{call[:day].to_s[8..9]}&day_till=#{call[:day].to_s[8..9]}&hour_from=0&hour_till=23&minute_from=0&minute_till=59&month_from=#{call[:day].to_s[5..6]}&month_till=#{call[:day].to_s[5..6]}&year_from=#{call[:day].to_s[0..3]}&year_till=#{call[:day].to_s[0..3]}&s_user=#{call[:branch]}&s_user_id=#{call[:secret_user_id]}&s_destination=' id='call_list_link_#{row_index}'><img alt='Call' src='#{Web_Dir}/images/icons/call.png' title=''> </a>
                </td>
            </tr>
          "
        end
      when 1
        index = -1
        23.downto(0) do |hour|
          index += 1
          row_index = "#{row_id}.#{index}"
          if data_calls[:table_rows].any? { |call| call[:hour].to_i == hour }
            call = data_calls[:table_rows].select { |call| call[:hour].to_i == hour }.first
            call_hour = call[:hour].to_i
            rows << "
            <tr data-tt-id='#{row_index}' data-tt-parent-id='#{row_id}' data-tt-branch='true' style='height: 21px;'>
                <td id='cph_day_map_#{row_index}' align='left'>Hour #{call_hour}</td>
                <td id='cph_day_user_call_attempts_#{row_index}' align='right'>#{call[:user_call_attempts]}</td>
                <td id='cph_day_user_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_user_acd_#{row_index}' align='center'>#{nice_time(call[:user_acd], true)}</td>
                <td id='cph_day_user_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:user_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_admin_call_attempts_#{row_index}' align='right'>#{call[:admin_call_attempts]}</td>
                <td id='cph_day_admin_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_admin_acd_#{row_index}' align='center'>#{nice_time(call[:admin_acd], true)}</td>
                <td id='cph_day_admin_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:admin_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_duration_#{row_index}' align='center'>#{nice_time(call[:duration], true)}</td>
                <td id='cph_day_call_list_link_#{row_index}' align='center'>
                  <a href='#{Web_Dir}/stats/last_calls?day_from=#{call[:day].to_s[8..9]}&day_till=#{call[:day].to_s[8..9]}&hour_from=#{call_hour}&hour_till=#{call_hour}&minute_from=0&minute_till=59&month_from=#{call[:day].to_s[5..6]}&month_till=#{call[:day].to_s[5..6]}&year_from=#{call[:day].to_s[0..3]}&year_till=#{call[:day].to_s[0..3]}&s_user=#{call[:nice_username]}&s_user_id=#{call[:secret_user_id]}&s_destination=' id='call_list_link_#{row_index}'><img alt='Call' src='#{Web_Dir}/images/icons/call.png' title=''> </a>
                </td>
            </tr>
          "
          else
            rows << "
            <tr data-tt-id='#{row_index}' data-tt-parent-id='#{row_id}' data-tt-branch='false' style='height: 21px;'>
                <td id='cph_day_map_#{row_index}' align='left'>Hour #{hour}</td>
                <td id='cph_day_user_call_attempts_#{row_index}' align='right'>0</td>
                <td id='cph_day_user_answered_calls_#{row_index}' align='right'0</td>
                <td id='cph_day_user_acd_#{row_index}' align='center'></td>
                <td id='cph_day_user_asr_#{row_index}' align='right'></td>
                <td id='cph_day_admin_call_attempts_#{row_index}' align='right'>0</td>
                <td id='cph_day_admin_answered_calls_#{row_index}' align='right'>0</td>
                <td id='cph_day_admin_acd_#{row_index}' align='center'></td>
                <td id='cph_day_admin_asr_#{row_index}' align='right'></td>
                <td id='cph_day_duration_#{row_index}' align='center'></td>
                <td id='cph_day_call_list_link_#{row_index}' align='center'></td>
            </tr>
          "
          end
        end
      when 2
        data_calls[:table_rows].each_with_index do |call, index|
          call_hour = call[:hour].to_i
          row_index = "#{row_id}.#{index}"
          rows << "
            <tr data-tt-id='#{row_index}' data-tt-parent-id='#{row_id}' data-tt-branch='true' style='height: 21px;'>
                <td id='cph_day_map_#{row_index}' align='left'>#{call[:dest_prefix]}</td>
                <td id='cph_day_user_call_attempts_#{row_index}' align='right'>#{call[:user_call_attempts]}</td>
                <td id='cph_day_user_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_user_acd_#{row_index}' align='center'>#{nice_time(call[:user_acd], true)}</td>
                <td id='cph_day_user_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:user_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_admin_call_attempts_#{row_index}' align='right'>#{call[:admin_call_attempts]}</td>
                <td id='cph_day_admin_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_admin_acd_#{row_index}' align='center'>#{nice_time(call[:admin_acd], true)}</td>
                <td id='cph_day_admin_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:admin_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_duration_#{row_index}' align='center'>#{nice_time(call[:duration], true)}</td>
                <td id='cph_day_call_list_link_#{row_index}' align='center'>
                  <a href='#{Web_Dir}/stats/last_calls?day_from=#{call[:day].to_s[8..9]}&day_till=#{call[:day].to_s[8..9]}&hour_from=#{call_hour}&hour_till=#{call_hour}&minute_from=0&minute_till=59&month_from=#{call[:day].to_s[5..6]}&month_till=#{call[:day].to_s[5..6]}&year_from=#{call[:day].to_s[0..3]}&year_till=#{call[:day].to_s[0..3]}&s_user=#{call[:nice_user]}&s_destination=#{call[:prefix]}%25&s_user_id=#{call[:secret_user_id]}' id='call_list_link_#{row_index}'><img alt='Call' src='#{Web_Dir}/images/icons/call.png' title=''> </a>
                </td>
            </tr>
          "
        end
      when 3
        data_calls[:table_rows].each_with_index do |call, index|
          row_index = "#{row_id}.#{index}"
          rows << "
            <tr data-tt-id='#{row_index}' data-tt-parent-id='#{row_id}' data-tt-branch='false' style='height: 21px;'>
                <td id='cph_day_map_#{row_index}' align='left'>#{call[:terminator_name]}</td>
                <td id='cph_day_user_call_attempts_#{row_index}' align='right'>#{call[:user_call_attempts]}</td>
                <td id='cph_day_user_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_user_acd_#{row_index}' align='center'>#{nice_time(call[:user_acd], true)}</td>
                <td id='cph_day_user_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:user_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_admin_call_attempts_#{row_index}' align='right'>#{call[:admin_call_attempts]}</td>
                <td id='cph_day_admin_answered_calls_#{row_index}' align='right'>#{call[:answered_calls]}</td>
                <td id='cph_day_admin_acd_#{row_index}' align='center'>#{nice_time(call[:admin_acd], true)}</td>
                <td id='cph_day_admin_asr_#{row_index}' align='right'>#{nice_number_with_separator(call[:admin_asr], 2, data_calls[:options][:number_decimal])}</td>
                <td id='cph_day_duration_#{row_index}' align='center'>#{nice_time(call[:duration], true)}</td>
                <td id='cph_day_call_list_link_#{row_index}' align='center'>
                </td>
            </tr>
          "
        end
    end
    rows.join
  end

  def calls_per_hour_access_denied
    dont_be_so_smart
    redirect_to(:root) && (return false)
  end
end
