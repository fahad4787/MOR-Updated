#-*- encoding : utf-8 -*-
module EsAggregates
  extend UniversalHelpers

  def self.get_data(options = {})
    data, es_options = variables(options)

    es_aggregates = Elasticsearch.safe_search_mor_calls(ElasticsearchQueries.aggregates(es_options))

    aggregates_data_prepare(data, es_aggregates)
  end

  def self.variables(options = {})
    data = {
        table_rows: [],
        table_totals: {
            billed_originator: 0, billed_originator_with_tax: 0, billed_terminator: 0,
            billed_duration_originator: 0, billed_duration_terminator: 0, duration: 0,
            answered_calls: 0, total_calls: 0, asr: 0, acd: 0, profit: 0
        },
        options: {
            answered_calls: options[:answered_calls].to_i,
            group_by: [],
            profit_show: options[:profit_show]
        }
    }

    @current_user = options[:current_user]
    @admin_users = User.where(owner_id: 0).pluck(:id)
    seconds_offset = (Time.zone.now.utc_offset().second - Time.now.utc_offset().second).to_i
    utc_offset = ActiveSupport::TimeZone.seconds_to_utc_offset(seconds_offset)

    # Filters
    es_options = {
        from: options[:from], till: options[:till],
        utc_offset: utc_offset,
        hour_offset: seconds_offset / 3600,
        group_by: [],
        user: options[:originator_id],
        device: options[:s_device].to_i > 0 ? options[:s_device] : nil,
        dst: options[:dst].present? && !(options[:dst].strip =~ /^%*$/) ? options[:dst] : nil,
        src: options[:src].present? && !(options[:src].strip =~ /^%*$/) ? options[:src] : nil,
        s_duration: options[:s_duration],
        profit_show: options[:profit_show],
        set_time_of_day: options[:set_time_of_day],
        from_time_of_day: options[:from_time_of_day],
        till_time_of_day: options[:till_time_of_day]
    }


    if options[:terminator].to_i > 0 || options[:provider].to_i > 0
      cond = []
      vars = []
      if options[:terminator].to_i > 0
        cond << 'terminator_id = ?'
        vars << options[:terminator]
      end
      if options[:provider].to_i > 0
        cond << 'id = ?'
        vars << options[:provider]
      end
      es_options[:providers] = Provider.where(cond.join(' AND '), *vars).pluck(:id)
      es_options[:providers_present] = true
    end

    if options[:dst_group].to_s.strip.present? && !(options[:dst_group].strip =~ /^%*$/)
      es_options[:destinationgroups] = Destinationgroup.where('name LIKE ?', options[:dst_group].to_s.strip).pluck(:id)
      es_options[:destinationgroups_present] = true
    end
    # End of Filters

    # Grouping options
    if options[:group_by_user].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_user', group_field: 'user_id'}
      data[:options][:group_by] << :user
    elsif options[:group_by_device].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_device', group_field: 'accountcode'}
      data[:options][:group_by] << :device
    end

    if options[:group_by_terminator].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_terminator', group_field: 'provider_id'}
      data[:options][:group_by] << :terminator
    elsif options[:group_by_provider].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_provider', group_field: 'provider_id'}
      data[:options][:group_by] << :provider
    end

    if options[:group_by_dst].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_dst', group_field: 'prefix'}
      data[:options][:group_by] << :dst
    end

    if options[:group_by_dst_group].to_i > 0 || options[:group_by_dst].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_dst_group', group_field: 'destinationgroup_id'}
      data[:options][:group_by] << :dst_group
    end

    if options[:group_by_day].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_day', interval: 'day', format: 'yyyy-MM-dd', group_field: 'date'}
      data[:options][:group_by] << :day
    end

    if options[:group_by_hour].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_hour', interval: 'hour', format: 'yyyy-MM-dd H', group_field: 'date'}
      data[:options][:group_by] << :hour
    end

    if options[:group_by_user_rate].to_i > 0 || options[:group_by_user_rate].to_i > 0
      es_options[:group_by] << {group_name: 'agg_by_user_rate', group_field: 'user_rate'}
      data[:options][:group_by] << :user_rate
    end
    # End of Grouping options
    # Ids of Providers which belong to Resellers PRO
    es_options[:rspro_prov_ids] = Confline.get_value('RSPRO_Active').to_i == 1 && options[:profit_show].to_i == 1 ? Provider.where('user_id > 0').pluck(:id) : []

    if @current_user && options[:s_user_id].to_i == 0 && @current_user.usertype == 'accountant' && @current_user.show_only_assigned_users.to_i == 1
      es_options[:show_only_assigned_users] = 1
      current_acc_id = @current_user.id
      es_options[:user_array] = User.where(usertype: 'user', responsible_accountant_id: current_acc_id).pluck(:id)
      es_options[:reseller_array] = User.where(usertype: 'reseller', responsible_accountant_id: current_acc_id).pluck(:id)
    end

    if @current_user && @current_user.show_only_assigned_providers.to_i == 1
      es_options[:show_only_assigned_providers] = 1
      current_acc_id = @current_user.id
      es_options[:provider_array] = Provider.assigned_providers(@current_user).pluck(:id) << 0
    end

    es_options[:use_real_billsec] = true if options[:use_real_billsec].to_i > 0
    es_options[:user_perspective] = true if options[:from_user_perspective].to_i > 0

    data[:options][:es_group_by] = es_options[:group_by]
    data[:options].merge!(default_formatting_options(@current_user, show_currency: options[:currency]))
    date_format = Confline.get_value('date_format', @current_user.try(:owner_id).to_i)
    date_format = date_format.present? ?
      date_format.gsub('%Y', 'yyyy').gsub('%m', 'MM').gsub('%d', 'dd').gsub('%H', 'HH').gsub('%M', 'mm').gsub('%S', 'ss') : 'yyyy-MM-dd HH:mm:ss'

    data[:options][:full_date_format] = date_format
    data[:options][:exchange_rate] = Currency.count_exchange_rate(options[:default_currency], options[:currency]).to_d
    return data, es_options
  end

  def self.aggregates_data_prepare(data, es_aggregates)
    if es_aggregates.present? && es_aggregates['aggregations'].present?
      groups = data[:options][:es_group_by]
      group_levels = groups.size

      data_out = []
      es_aggregates['aggregations'][groups[0][:group_name]]['buckets'].each do |level_one_data|
        input = {}
        input[groups[0][:group_field]] = level_one_data['key']
        input[:profit_show] = data[:options][:profit_show]

        if group_levels > 1
          level_one_data[groups[1][:group_name]]['buckets'].each do |level_two_data|
            input[groups[1][:group_field]] = level_two_data['key']
            add_input_values(data_out, input, level_two_data) if group_levels == 2

            if group_levels > 2
              level_two_data[groups[2][:group_name]]['buckets'].each do |level_three_data|
                input[groups[2][:group_field]] = level_three_data['key']
                add_input_values(data_out, input, level_three_data) if group_levels == 3

                if group_levels > 3
                  level_three_data[groups[3][:group_name]]['buckets'].each do |level_four_data|
                    input[groups[3][:group_field]] = level_four_data['key']
                    add_input_values(data_out, input, level_four_data) if group_levels == 4

                    if group_levels > 4
                      level_four_data[groups[4][:group_name]]['buckets'].each do |level_five_data|
                        input[groups[4][:group_field]] = level_five_data['key']
                        add_input_values(data_out, input, level_five_data) if group_levels == 5

                        if group_levels > 5
                          level_five_data[groups[5][:group_name]]['buckets'].each do |level_six_data|
                            input[groups[5][:group_field]] = level_six_data['key']
                            add_input_values(data_out, input, level_six_data) if group_levels == 6
                          end
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end

        add_input_values(data_out, input, level_one_data) if group_levels == 1
      end

      data_out = group_providers_into_terminators(data_out) if data[:options][:group_by].include?(:terminator)

      if data_out.present?
        data_cache = {dg_name: {}, user: {}, provider: {}, device: {}, destination_name: {}}
        data_out.each do |data_row|
          answered_calls = data_row['answered_calls']
          next if answered_calls < data[:options][:answered_calls]
          total_calls = data_row['total_calls']
          billed_originator = data_row['billed_originator'] * data[:options][:exchange_rate]
          billed_terminator = data_row['billed_terminator'] * data[:options][:exchange_rate]
          billed_duration_originator = data_row['billed_duration_originator']
          billed_duration_terminator = data_row['billed_duration_terminator']
          if data[:options][:profit_show].to_i == 1
            profit_from_users = data_row['profit_from_users']
            profit_from_partners = data_row['profit_from_partners']
            profit_from_resellers = data_row['profit_from_resellers']
            profit_from_rs_pro = data_row['profit_from_rs_pro']
            did_inc_price = data_row['did_inc_price']
            did_prov_price = data_row['did_prov_price']
            did_price = data_row['did_price']
            profit = ((profit_from_partners + profit_from_resellers + profit_from_users - profit_from_rs_pro +
              did_inc_price + did_prov_price + did_price) * data[:options][:exchange_rate] - billed_terminator)
          end
          duration = data_row['duration']

          to_row = {
              billed_originator: billed_originator,
              billed_originator_with_tax: 0.to_d,
              billed_terminator: billed_terminator,
              billed_duration_originator: billed_duration_originator,
              billed_duration_terminator: billed_duration_terminator,
              duration: duration,
              answered_calls: answered_calls,
              total_calls: total_calls,
              asr: ((answered_calls.to_d / total_calls.to_d) * 100),
              acd: (duration / answered_calls.to_d)
          }
          [:asr, :acd].each { |key| to_row[key] = 0.to_d if to_row[key].nan? || to_row[key].infinite? }

          dg_id = data_row['destinationgroup_id']
          if dg_id.present?
            if dg_id.to_i == 0
              to_row[:destination_group] = 'Unassigned Destination'
            else
              destination_group_name = data_cache[:dg_name][dg_id] ||= Destinationgroup.find_by(id: dg_id).try(:name)
              if dg_id.to_i > 0 && destination_group_name.blank?
                to_row[:destination_group] = 'Destination Group missing'
              else
                to_row[:destination_group] = destination_group_name
              end
            end
          end

          prefix = data_row['prefix']
          if prefix.present?
            to_row[:prefix] = prefix

            to_row[:destination_name] = data_cache[:destination_name][prefix] ||= Destination.find_by(prefix: prefix).try(:name)
          end

          user_id = data_row['user_id']
          if user_id.present?
            user = data_cache[:user][user_id] ||= User.select("#{SqlExport.nice_user_name_sql}, users.*").where(id: user_id).first
            to_row[:originator] = user.try(:nicename)
            to_row[:originator_id] = user_id if @admin_users.include?(user_id)
            to_row[:billed_originator_with_tax] = user.get_tax.apply_tax(data_row['billed_originator']) * data[:options][:exchange_rate] if user.present?
          end

          terminator = data_row['terminator']
          provider_id = data_row['provider_id']

          if terminator.present?
            to_row[:terminator] = terminator
          elsif provider_id.to_i > 0
            provider = data_cache[:provider][provider_id] ||= Provider.find_by(id: provider_id)
            to_row[:provider] = provider.try(:name)
            to_row[:provider_id] = provider_id if @admin_users.include?(provider.try(:user_id))
          end
          timestamp = data_row['date']
          if timestamp.present?
            time_format = '%Y-%m-%d'
            converted_time = Time.at(timestamp/1000).to_datetime
            time = converted_time.strftime(time_format)

            if data[:options][:group_by].include?(:hour)
              time_format = '%Y-%m-%d %H:%M:%S'
              converted_time = Time.at(timestamp/1000).utc.to_datetime
              time = @current_user.user_time(converted_time).strftime(time_format)
            end

            to_row[:date] = time
          end
          user_rate = data_row['user_rate']
          if user_rate.present?
            to_row[:user_rate] = user_rate  * data[:options][:exchange_rate]
          end
          device_id = data_row['accountcode']
          if device_id.present?
            device = data_cache[:device][device_id] ||= Device.find_by(id: device_id)
            to_row[:device_id] = device_id if @admin_users.include?(device.try(:user_id))
            to_row[:device] = if device
                                dev = "#{device.device_type}/"
                                dev << (device.host != 'dynamic' ? device.extension : device.name)
                                dev << " - #{device.description}" unless device.description.blank?
                                dev
                              end
          end

          total_fields = [
            :billed_originator, :billed_originator_with_tax, :billed_terminator, :billed_duration_originator,
            :billed_duration_terminator, :duration, :answered_calls, :total_calls
          ]

          if data[:options][:profit_show].to_i == 1
            to_row[:profit] = profit
            total_fields << :profit
          end

          total_fields.each { |key| data[:table_totals][key] += to_row[key] }
          data[:table_rows] << to_row
        end

        data[:table_totals][:asr] = ((data[:table_totals][:answered_calls].to_d / data[:table_totals][:total_calls].to_d) * 100)
        data[:table_totals][:acd] = (data[:table_totals][:duration] / data[:table_totals][:answered_calls].to_d)
        [:asr, :acd].each do |key|
          data[:table_totals][key] = 0.to_d if data[:table_totals][key].nan? || data[:table_totals][key].infinite?
        end
        totals_format(data)
      end
    end

    data
  end

  def self.add_input_values(data_out, input, level_data)
    input['billed_originator'] = level_data['agg_by_answered']['total_originator_price']['value'].to_d
    input['billed_terminator'] = level_data['agg_by_answered']['total_terminator_price']['value'].to_d
    input['billed_duration_originator'] = level_data['agg_by_answered']['total_originator_billsec']['value'].to_d
    input['billed_duration_terminator'] = level_data['agg_by_answered']['total_terminator_billsec']['value'].to_d
    input['duration'] = level_data['agg_by_answered']['total_billsec']['value'].to_d
    input['answered_calls'] = level_data['agg_by_answered']['doc_count'].to_i
    input['total_calls'] = level_data['doc_count'].to_i
    if input[:profit_show].to_i == 1
      input['profit_from_users'] = level_data['agg_by_answered']['calls_by_users']['total_profit_from_users']['value'].to_d
      input['profit_from_partners'] = level_data['agg_by_answered']['calls_by_partners']['total_profit_from_partners']['value'].to_d
      input['profit_from_resellers'] =  level_data['agg_by_answered']['non_partner_calls']['calls_by_resellers']['total_profit_from_resellers']['value'].to_d
      input['profit_from_rs_pro'] = level_data['agg_by_answered']['non_partner_calls']['calls_by_resellers']['calls_by_rspros']['total_rspro_profit']['value'].to_d
      input['did_inc_price'] = level_data['agg_by_answered']['total_did_inc_price']['value'].to_d
      input['did_prov_price'] = level_data['agg_by_answered']['total_did_prov_price']['value'].to_d
      input['did_price'] = level_data['agg_by_answered']['total_did_price']['value'].to_d
    end

    data_out.push(input.clone)
  end

  def self.group_providers_into_terminators(data_with_providers)
    terminator_cache = {}
    prov_cache = {}
    data_grouped_into_terminators = {}

    data_with_providers.each do |row|
      provider_id = row['provider_id'].to_i

      terminator_id = prov_cache[provider_id] ||= Provider.where(id: provider_id).first.try(:terminator_id).to_s
      terminator = terminator_cache[terminator_id] ||= Terminator.select(:id, :name).where(id: terminator_id).first if terminator_id.to_i > 0

      group_key = "#{row['user_rate']}|#{row['date']}|#{row['destinationgroup_id']}|#{row['prefix']}|#{row['user_id']}|#{terminator.try(:id)}"

      if data_grouped_into_terminators[group_key].present?
        table_fields = %w[billed_originator billed_terminator billed_duration_originator
          billed_duration_terminator duration answered_calls total_calls]
        if data_grouped_into_terminators[group_key]['did_price'].present?
          table_fields.push(*%w[profit_from_users profit_from_partners profit_from_resellers profit_from_rs_pro])
        end
        table_fields.each do |key|
          data_grouped_into_terminators[group_key][key] += row[key]
        end
      else
        data_grouped_into_terminators[group_key] = row
        data_grouped_into_terminators[group_key].delete('provider_id')
        data_grouped_into_terminators[group_key]['terminator_id'] = terminator.try(:id)
        data_grouped_into_terminators[group_key]['terminator'] = terminator.present? ? terminator.try(:name) : "<i>(#{_('Unassigned_Providers')})</i>".html_safe
      end
    end

    data_grouped_into_terminators.values
  end

  def self.totals_format(data)
    [:billed_originator, :billed_originator_with_tax, :billed_terminator, :profit].each do |key|
      data[:table_totals][key] = nice_number_with_separator(
          data[:table_totals][key], data[:options][:number_digits], data[:options][:number_decimal]
      )
    end

    [:billed_duration_originator, :billed_duration_terminator, :duration, :acd].each do |key|
      data[:table_totals][key] = nice_time(data[:table_totals][key], true)
    end

    [:answered_calls, :total_calls].each do |key|
      data[:table_totals][key] = data[:table_totals][key].to_i
    end

    data[:table_totals][:asr] = nice_number_with_separator(data[:table_totals][:asr], 2, data[:options][:number_decimal])
  end
end
