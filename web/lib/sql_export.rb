# -*- encoding : utf-8 -*-
module SqlExport
  def SqlExport.nice_user_sql(users = "users", name = "nice_user")
    # "IF(#{users}.id IS NULL, '', IF((LENGTH(#{users}.first_name )> 0 OR (LENGTH(#{users}.last_name) > 0)),CONCAT(#{users}.first_name, ' ', #{users}.last_name), #{users}.username))#{" AS '#{name}'" if name}"
    "IF(#{users}.id IS NULL, '', IF((LENGTH(#{users}.first_name )> 0 AND (LENGTH(#{users}.last_name) > 0)),CONCAT(#{users}.first_name, ' ', #{users}.last_name), IF((LENGTH(#{users}.first_name )> 0), #{users}.first_name, IF((LENGTH(#{users}.last_name )> 0), #{users}.last_name, #{users}.username)))) #{" AS '#{name}'" if name}"
  end

  def self.nice_user_name_sql(as_nicename = 'nicename')
    "(IF(LENGTH(TRIM(CONCAT(first_name, ' ', last_name))) > 0, TRIM(CONCAT(first_name, ' ', last_name)), username)) AS #{as_nicename}"
  end

  # marks type possitions in user.hide_destination_end numbers
  @@types = {"gui" => 1, "csv" => 2, "pdf" => 3}

  def SqlExport.checked_possition?(permission_number, possition)
    (permission_number.to_i & 2**(possition.to_i-1)) != 0
  end

  def SqlExport.hide_last_numbers(number)
    number = number.to_s
    if number.length < 3
      return "X" * number.length
    else
      number[-3..-1] = "XXX"
      return number
    end
  end

  def SqlExport.hide_last_numbers_sql(column, options={})
    opts = {
        :with => "XXX",
        :last => 3,
        :as => column
    }.merge(options)
    "concat(substring(#{column}, 1, length(#{column})-#{opts[:last]}), '#{opts[:with]}') as #{opts[:as]}"
  end

  def SqlExport.hide_dst_for_user_sql(user, type, dst, options)
    reference = options[:as].to_s.blank? ? dst : options[:as].to_s
    (SqlExport.checked_possition?(user.hide_destination_end, @@types[type]) and user.usertype == 'user') ? SqlExport.hide_last_numbers_sql(dst, options) : SqlExport.column_escape_null(dst, reference, "")
  end

  def hide_dst_for_user(user, type, dst, hide = nil)
    (SqlExport.checked_possition?(hide || user.hide_destination_end, @@types[type]) and user.usertype == 'user') ? SqlExport.hide_last_numbers(dst) : dst
  end

  def SqlExport.column_escape_null(column, reference = nil, escape_to = "")
    escape_to = "'#{escape_to}'" if escape_to.kind_of?(String)
    "IFNULL(#{column}, #{escape_to}) #{"AS #{reference}" unless reference.blank?}"
  end

  def SqlExport.nice_src(cdr_template, hide_caller_id)
    nice_name = cdr_template ?  'clid' : 'nice_src'
    brackets = Confline.get_value('Use_Brackets_Cdr_Export').to_i == 1 ? %w(< >) : %w(( ))
    if hide_caller_id
      "IF(privacy = 1 , '' ,IF(INSTR(clid, ' '), CONCAT(src, ' #{brackets[0]}', REPLACE(SUBSTRING_INDEX(clid, ' ', 1), '\"', ''), '#{brackets[1]}'), src)) AS #{nice_name}"
    else
      "IF(INSTR(clid, ' '), CONCAT(src, ' #{brackets[0]}', TRIM(REPLACE(SUBSTRING_INDEX(clid, '<', 1), '\"', '')), '#{brackets[1]}'), src) AS #{nice_name}"
    end
  end


  def SqlExport.nice_date(column, opt={})
    "DATE_FORMAT(DATE_ADD(#{column}, INTERVAL #{opt[:offset] ? opt[:offset].to_i : 0 } SECOND ), '#{opt[:format].blank? ? '%Y-%m-%d %H:%i:%S' : opt[:format]}') #{"AS #{opt[:reference]}" unless opt[:reference].blank?}"
  end

  def SqlExport.replace_sep(column, replase_from = "", replase_to = "", reference = nil)
    replase_to = "'#{replase_to}'" if replase_to.kind_of?(String)
    escape_to = "'#{escape_to}'" if escape_to.kind_of?(String)
    "REPLACE(#{column}, '#{replase_from}', '#{replase_to}') #{"AS #{reference}" unless reference.blank?} "
  end

  def SqlExport.replace_dec(column, replase_to = "", reference = nil)
    escape_to = "'#{escape_to}'" if escape_to.kind_of?(String)
    "REPLACE(#{column}, '.', '#{replase_to}') #{"AS #{reference}" unless reference.blank?} "
  end

  def SqlExport.replace_dec_round(column, replace_to = '', reference = nil)
    escape_to = "'#{escape_to}'" if escape_to.kind_of?(String)
    digits = Confline.get_value("Nice_Number_Digits").to_i
    "REPLACE(ROUND(#{column}, #{digits}), '.', '#{replace_to}') #{"AS #{reference}" unless reference.blank?} "
  end

  def SqlExport.replace_price(column, opt={})
    z = opt[:ex] ? opt[:ex].to_f : User.current.currency.exchange_rate.to_f
    "(#{column} * #{z}) #{"AS #{opt[:reference]}" unless opt[:reference].blank?}"
  end

  def SqlExport.replace_with_tax(column, opt={})
    z = opt[:ex] ? opt[:ex].to_f : 1
    "(#{column} * #{z}) #{"AS #{opt[:reference]}" unless opt[:reference].blank?}"
  end

  def SqlExport.summary_originator_price_with_vat(string)
    "IF(taxes.compound_tax is not null,
      IF(taxes.compound_tax = 1,
        (((((#{string})/100*(tax1_value+100))/100*IF(tax2_enabled = 1,tax2_value+100,100))/100*IF(tax3_enabled = 1,tax3_value+100,100))/100*IF(tax4_enabled = 1,tax4_value+100,100)),
        (#{string})/100*(tax1_value+IF(tax2_enabled = 1,tax2_value,0)+IF(tax3_enabled = 1,tax3_value,0)+IF(tax4_enabled = 1,tax4_value,0)+100)
      ),
      #{string}
    )"
  end

  def SqlExport.clean_filename(string)
    string.to_s.gsub(/[^\w\.\-]/, "_")
  end

  #========================== BILLING sql ======================================
  # if reseller pro provider call reseller_price = provider_price

  def SqlExport.reseller_provider_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0,  calls.provider_price, calls.reseller_price))"
    else
      "calls.reseller_price"
    end
  end

  def SqlExport.calls_old_reseller_provider_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0,  provider_price, reseller_price))"
    else
      "calls_old.reseller_price"
    end
  end

  def SqlExport.reseller_provider_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0, provider_rate, calls.reseller_rate))"
    else
      "calls.reseller_rate"
    end
  end

  def SqlExport.calls_old_reseller_provider_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0, provider_rate, calls_old.reseller_rate))"
    else
      "calls_old.reseller_rate"
    end
  end

  def SqlExport.user_price_sql
    "(calls.user_price + calls.did_inc_price)"
  end

  def SqlExport.calls_old_user_price_sql
    "(calls_old.user_price + calls_old.did_inc_price)"
  end


  def SqlExport.user_did_price_sql
    "(calls.did_price)"
  end

  def SqlExport.calls_old_user_did_price_sql
    "(calls_old.did_price)"
  end


  def SqlExport.user_rate_sql
    "calls.user_rate"
  end

  def SqlExport.calls_old_user_rate_sql
    "calls_old.user_rate"
  end

  def SqlExport.reseller_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0, 0, reseller_price) + calls.did_inc_price)"
    else
      "(calls.reseller_price + calls.did_inc_price)"
    end
  end

  def SqlExport.partner_price_sql
    'IF(calls.partner_price IS NULL, 0, calls.partner_price)'
  end

  def SqlExport.calls_old_partner_price_sql
    'IF(calls_old.partner_price IS NULL, 0, calls_old.partner_price)'
  end


  def SqlExport.calls_old_reseller_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0, 0, reseller_price) + calls_old.did_inc_price)"
    else
      "(calls_old.reseller_price + calls_old.did_inc_price)"
    end
  end

  def SqlExport.reseller_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0,reseller_rate)"
    else
      "calls.reseller_rate"
    end
  end

  def SqlExport.calls_old_reseller_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0,reseller_rate)"
    else
      "calls_old.reseller_rate"
    end
  end

  def SqlExport.reseller_profit_no_dids_sql(user)
    if user.usertype == 'partner'
      "(#{SqlExport.reseller_provider_price_sql} - #{SqlExport.partner_price_sql})"
    else
      "(#{SqlExport.user_price_no_dids_sql} - #{SqlExport.reseller_provider_price_sql})"
    end
  end

  def SqlExport.calls_old_reseller_profit_sql(user)
    if user.usertype == 'partner'
      "(#{SqlExport.calls_old_reseller_provider_price_sql} - #{SqlExport.calls_old_partner_price_sql})"
    else
      "(#{SqlExport.calls_old_user_price_sql} - #{SqlExport.calls_old_reseller_provider_price_sql})"
    end
  end

  def SqlExport.calls_old_reseller_profit_no_dids_sql(user)
    if user.usertype == 'partner'
      "(#{SqlExport.calls_old_reseller_provider_price_sql} - #{SqlExport.calls_old_partner_price_sql})"
    else
      "(#{SqlExport.calls_old_user_price_no_dids_sql} - #{SqlExport.calls_old_reseller_provider_price_sql})"
    end
  end

  def SqlExport.admin_profit_sql
    "(IF(calls.partner_id > 0 AND calls.reseller_id > 0 AND calls.user_id > 0 AND calls.did_id = 0, #{SqlExport.partner_price_sql}, #{SqlExport.admin_user_price_sql}) - #{SqlExport.admin_provider_price_sql})"
  end

  def SqlExport.calls_old_admin_profit_sql
    "(IF(calls_old.partner_id > 0 AND calls_old.reseller_id > 0 AND calls_old.user_id > 0 AND calls_old.did_id = 0, #{SqlExport.calls_old_partner_price_sql}, #{SqlExport.calls_old_admin_user_price_sql}) - #{SqlExport.calls_old_admin_provider_price_sql})"
  end

  def SqlExport.admin_user_price_sql
    if (Confline.get_value('RS_Active').to_i == 1)
      "IF(calls.reseller_id > 0,#{SqlExport.admin_reseller_price_sql},#{SqlExport.user_price_sql})"
    else
      "#{SqlExport.user_price_sql}"
    end
  end

  def SqlExport.calls_old_admin_user_price_sql
    if (Confline.get_value('RS_Active').to_i == 1)
      "IF(calls_old.reseller_id > 0,#{SqlExport.calls_old_admin_reseller_price_sql},#{SqlExport.calls_old_user_price_sql})"
    else
      "#{SqlExport.calls_old_user_price_sql}"
    end
  end

  def SqlExport.admin_user_rate_sql
    "#{SqlExport.user_rate_sql}"
  end

  def SqlExport.calls_old_admin_user_rate_sql
    "#{SqlExport.calls_old_user_rate_sql}"
  end

  def SqlExport.admin_provider_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      #        "IF(providers.user_id != calls.reseller_id, calls.provider_price, 0)"
      "IF(providers.user_id > 0, 0, calls.provider_price)"
    else
      "calls.provider_price"
    end
  end

  def SqlExport.calls_old_admin_provider_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      #        "IF(providers.user_id != calls.reseller_id, calls.provider_price, 0)"
      "IF(providers.user_id > 0, 0, calls_old.provider_price)"
    else
      "calls_old.provider_price"
    end
  end

  def SqlExport.admin_provider_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0 ,calls.provider_rate)"
    else
      "calls.provider_rate"
    end
  end

  def SqlExport.calls_old_admin_provider_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0 ,calls_old.provider_rate)"
    else
      "calls_old.provider_rate"
    end
  end

  def SqlExport.admin_reseller_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0, 0 , reseller_price) + calls.did_inc_price)"
    else
      "(calls.reseller_price + calls.did_inc_price)"
    end
  end

  def SqlExport.calls_old_admin_reseller_price_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "(IF(providers.user_id > 0, 0 , reseller_price) + calls_old.did_inc_price)"
    else
      "(calls_old.reseller_price + calls_old.did_inc_price)"
    end
  end

  def SqlExport.admin_reseller_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0 , reseller_rate)"
    else
      "calls.reseller_rate"
    end
  end

  def SqlExport.calls_old_admin_reseller_rate_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0 , reseller_rate)"
    else
      "calls_old.reseller_rate"
    end
  end

  def SqlExport.left_join_reseler_providers_to_calls_sql
    " LEFT JOIN providers ON (providers.id = calls.provider_id) "
  end

  def SqlExport.calls_old_left_join_reseler_providers_to_calls_sql
    " LEFT JOIN providers ON (providers.id = calls_old.provider_id) "
  end

  # ===================== withoud dids ==================================

  def SqlExport.user_price_no_dids_sql
    "calls.user_price"
  end

  def SqlExport.calls_old_user_price_no_dids_sql
    "calls_old.user_price"
  end

  def SqlExport.reseller_price_no_dids_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0, reseller_price)"
    else
      "calls.reseller_price"
    end
  end

  def SqlExport.partner_price_no_dids_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0, partner_price)"
    else
      "calls.partner_price"
    end
  end


  def SqlExport.old_call_partner_price_no_dids_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0, partner_price)"
    else
      "calls_old.partner_price"
    end
  end

  def SqlExport.calls_old_reseller_price_no_dids_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id > 0, 0, reseller_price)"
    else
      "calls_old.reseller_price"
    end
  end


  def SqlExport.admin_user_price_no_dids_sql
    if (Confline.get_value('RS_Active').to_i == 1)
      "IF(calls.reseller_id > 0,#{SqlExport.admin_reseller_price_no_dids_sql},#{SqlExport.user_price_no_dids_sql})"
    else
      "#{SqlExport.user_price_no_dids_sql}"
    end
  end

  def SqlExport.calls_old_admin_user_price_no_dids_sql
    if (Confline.get_value('RS_Active').to_i == 1)
      "IF(calls_old.reseller_id > 0,#{SqlExport.calls_old_admin_reseller_price_no_dids_sql},#{SqlExport.calls_old_user_price_no_dids_sql})"
    else
      "#{SqlExport.calls_old_user_price_no_dids_sql}"
    end
  end


  def SqlExport.admin_profit_no_dids_sql
    "(#{SqlExport.admin_user_price_no_dids_sql} - #{SqlExport.admin_provider_price_sql})"
  end

  def SqlExport.calls_old_admin_profit_no_dids_sql
    "(#{SqlExport.calls_old_admin_user_price_no_dids_sql} - #{SqlExport.calls_old_admin_provider_price_sql})"
  end


  def SqlExport.admin_reseller_price_no_dids_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id >  0,  0 ,reseller_price)"
    else
      "calls.reseller_price"
    end
  end

  def SqlExport.calls_old_admin_reseller_price_no_dids_sql
    if (Confline.get_value('RSPRO_Active').to_i == 1)
      "IF(providers.user_id >  0,  0 ,reseller_price)"
    else
      "calls_old.reseller_price"
    end
  end

  def self.is_zero_condition
    "REGEXP '^-?[0]+(,|.|;)?[0]*$'"
  end

  def self.cmp_rates(rate_col, sep, value)
    "REPLACE(col_#{rate_col}, '#{sep}', '.') > #{value}"
  end

  # ------------------ Old Calls sql queries ---------------------
  #            Separated for querying ARW Aurora DB

  # Returns old calls select fields for a given user
  def self.old_calls_fields(user, exrate)
    old_calls_common_fields(user, exrate) +
      case user.usertype
      when /admin|accountant/
        old_calls_admin_fields(exrate)
      when 'reseller'
        old_calls_reseller_fields(user, exrate)
      when 'partner'
        old_calls_partner_fields(user, exrate)
      else
        []
      end
  end

  # Returns old calls totals select fields for a given user
  def self.old_calls_total_fields(user, exrate)
    old_calls_common_total_fields(exrate) +
      case user.usertype
      when /admin|accountant/
        old_calls_admin_total_fields(exrate)
      when 'reseller'
        old_calls_reseller_total_fields(user, exrate)
      when 'partner'
        old_calls_partner_total_fields(user, exrate)
      else
        []
      end
  end

  # Returns old calls csv select fields for a given user
  def self.old_calls_csv_fields(user, options)
    old_calls_csv_common_fields(user, options).merge(
      case user.usertype
      when /admin|accountant/
        old_calls_csv_admin_fields(options)
      when 'reseller'
        old_calls_csv_reseller_fields(user, options)
      when 'partner'
        old_calls_csv_partner_fields(user, options)
      else
        []
      end
    ).slice(*old_calls_csv_field_names)
  end

  # Returns common old calls fields for all user types
  def self.old_calls_common_fields(user, exrate)
    fields = [
      'calls_old.*', OldCall.nice_billsec_sql, nice_user_sql,
      "#{OldCall.nice_disposition} AS disposition",
      "(#{calls_old_reseller_rate_sql} * #{exrate}) AS reseller_rate_exrate",
      "IF(resellers.id > 0, #{nice_user_sql("resellers", nil)}, '') AS 'nice_reseller'"
    ]
    unless user.is_partner?
      fields += %w(did_price did_inc_price did_prov_price).map { |fld| "(#{fld} * #{exrate}) AS #{fld}_exrate" }
    end
    fields
  end

  # Returns admin's old calls fields
  def self.old_calls_admin_fields(exrate)
    [
      "(#{calls_old_user_price_no_dids_sql} * #{exrate}) AS user_price_exrate",
      "(#{calls_old_admin_reseller_price_no_dids_sql} * #{exrate}) AS reseller_price_exrate",
      "(#{calls_old_admin_user_rate_sql} * #{exrate}) AS user_rate_exrate",
      "(#{calls_old_admin_provider_rate_sql} * #{exrate}) AS provider_rate_exrate",
      "(#{calls_old_admin_provider_price_sql} * #{exrate}) AS provider_price_exrate",
      "(#{calls_old_admin_profit_sql} + calls_old.did_price + calls_old.did_prov_price) * #{exrate} AS profit"
    ]
  end

  # Returns reseller's old calls fields
  def self.old_calls_reseller_fields(reseller, exrate)
    id = reseller.id
    fields = [
      "(#{calls_old_user_price_no_dids_sql} * #{exrate}) AS user_price_exrate",
      "(#{calls_old_reseller_price_no_dids_sql} * #{exrate}) AS reseller_price_exrate",
      "(#{calls_old_user_rate_sql} * #{exrate}) AS user_rate_exrate",
      "(#{calls_old_reseller_profit_no_dids_sql(reseller)} * #{exrate}) AS profit"
    ]
    unless reseller.owner.is_partner?
      fields += [
        "(IF(users.owner_id = #{id}, 0, did_price) * #{exrate}) AS did_price_exrate",
        "(IF(users.owner_id = #{id}, did_inc_price, 0) * #{exrate}) AS did_inc_price_exrate",
        "(did_prov_price * #{exrate}) AS did_prov_price_exrate"
      ]
    end
    if reseller.reseller_allow_providers_tariff?
      fields += [
        "(#{calls_old_reseller_provider_rate_sql} * #{exrate}) AS provider_rate_exrate",
        "(#{calls_old_reseller_provider_price_sql} * #{exrate}) AS provider_price_exrate"
      ]
    end
    fields
  end

  # Returns partner's old calls fields
  def self.old_calls_partner_fields(partner, exrate)
    [
      "(#{calls_old_partner_price_sql} * #{exrate}) AS partner_price",
      "(#{calls_old_user_price_no_dids_sql} * #{exrate}) AS user_price_exrate",
      "(#{calls_old_reseller_price_no_dids_sql} * #{exrate}) AS reseller_price_exrate",
      "(#{calls_old_user_rate_sql}  * #{exrate}) AS user_rate_exrate",
      "(#{calls_old_reseller_profit_no_dids_sql(partner)} * #{exrate}) AS profit"
    ]
  end

  # Returns common old calls totals fields for all user types
  def self.old_calls_common_total_fields(exrate)
    [
      'COUNT(*) AS total_calls',
      "SUM(#{calls_old_user_price_no_dids_sql} * #{exrate}) AS total_user_price",
      "SUM(did_prov_price * #{exrate}) AS total_did_prov_price"
    ]
  end

  # Returns admin's old calls totals fields
  def self.old_calls_admin_total_fields(exrate)
    [
      'SUM(IF((billsec = 0 AND real_billsec > 0), CEIL(real_billsec), billsec)) AS total_duration',
      "SUM(#{calls_old_admin_provider_price_sql} * #{exrate}) AS total_provider_price",
      "SUM(#{calls_old_admin_reseller_price_no_dids_sql} * #{exrate}) AS total_reseller_price",
      "SUM(did_inc_price * #{exrate}) AS total_did_inc_price",
      "SUM(did_price * #{exrate}) AS total_did_price",
      "SUM((#{calls_old_admin_profit_sql} + calls_old.did_price + calls_old.did_prov_price) * #{exrate}) AS total_profit"
    ]
  end

  # Returns reseller's old calls totals fields
  def self.old_calls_reseller_total_fields(reseller, exrate)
    id = reseller.id
    [
      'SUM(IF((billsec = 0 AND real_billsec > 0), CEIL(real_billsec), billsec)) AS total_duration',
      "SUM(#{calls_old_reseller_provider_price_sql} * #{exrate}) AS total_provider_price",
      "SUM(#{calls_old_reseller_price_no_dids_sql} * #{exrate}) AS total_reseller_price",
      "SUM(IF(users.owner_id = #{id}, did_inc_price, 0) * #{exrate}) AS total_did_inc_price",
      "SUM(IF(users.owner_id = #{id}, 0, did_price) * #{exrate}) AS total_did_price",
      "SUM(IF(calls_old.user_id = #{id}, 0, #{calls_old_reseller_profit_no_dids_sql(reseller)}) * #{exrate}) AS total_profit"
    ]
  end

  # Returns partner's old calls totals fields
  def self.old_calls_partner_total_fields(partner, exrate)
    id = partner.id
    [
      'SUM(CEIL(partner_billsec)) AS total_duration',
      "SUM(#{calls_old_reseller_provider_price_sql} * #{exrate}) AS total_provider_price",
      "SUM(#{calls_old_reseller_price_no_dids_sql} * #{exrate}) AS total_reseller_price",
      "SUM(#{old_call_partner_price_no_dids_sql} * #{exrate}) AS total_partner_price",
      "SUM(IF(users.owner_id = #{id}, did_inc_price, 0) * #{exrate}) AS total_did_inc_price",
      "SUM(IF(users.owner_id = #{id}, 0, did_price) * #{exrate}) AS total_did_price",
      "SUM(IF(calls_old.user_id = #{id}, 0, #{calls_old_reseller_profit_no_dids_sql(partner)}) * #{exrate}) AS total_profit"
    ]
  end

  # Returns an ordered list of old calls csv field names
  def self.old_calls_csv_field_names
    %i(
      calldate2 src dst prefix destination nice_billsec dispod server_id provider_name provider_rate
      provider_price nice_reseller reseller_rate reseller_price user user_rate user_price did
      did_prov_price did_inc_price did_price profit
    )
  end

  # Returns common old calls csv select fields for all user types
  def self.old_calls_csv_common_fields(user, options)
    full_src = options[:show_full_src].to_i == 1
    frmt = Confline.get_value('Date_format', user.is_accountant? ? user.owner_id : user.id).to_s.gsub('M', 'i')
    offs = user.time_offset
    {
      calldate2: column_escape_null(nice_date('calls_old.calldate', format: frmt, offset: offs), 'calldate2'),
      src: full_src ? column_escape_null('calls_old.clid', 'src') : column_escape_null('calls_old.src', 'src'),
      dst: column_escape_null("calls_old.localized_dst", "dst"),
      destination: "CONCAT(#{column_escape_null("directions.name")}, ' ', " \
        "#{column_escape_null("destinations.name")}) AS destination",
      nice_billsec: OldCall.nice_billsec_sql
    }
  end

  # Returns admin's old calls csv fields
  def self.old_calls_csv_admin_fields(options)
    can_see_finances = options[:can_see_finances]
    can_see_all_finances = can_see_finances && options[:can_see_all_finances]
    exrate = (options[:exchange_rate] || 1).to_d
    dec = options[:column_dem] || '.'

    fields = {
      server_id: column_escape_null('calls_old.server_id', 'server_id'),
      provider_name: column_escape_null('providers.name', 'provider_name'),
      dispod: "CONCAT(#{column_escape_null("calls_old.disposition")}, '(', " \
        "#{column_escape_null("calls_old.hangupcause")}, ')') AS dispod",
      user: "IF(calls_old.card_id = 0 , IFNULL(NULLIF(CONCAT_WS(' ', NULLIF(users.first_name, ''), " \
        "NULLIF(users.last_name, '')), ''), users.username), CONCAT('Card#', IF(cards.number IS NULL, '', " \
        'cards.number))) AS user',
      did: "IFNULL(dids.did, '') AS did",
      prefix: column_escape_null('calls_old.prefix', 'prefix')
    }

    if can_see_all_finances
      fields.merge!(
        provider_rate: replace_dec(
          "(IF(providers.user_id > 0, 0, IFNULL(#{calls_old_admin_provider_rate_sql}, 0)) * #{exrate})", dec, 'provider_rate'
        ),
        provider_price: replace_dec(
          "(IF(providers.user_id > 0, 0, IFNULL(#{calls_old_admin_provider_price_sql}, 0)) * #{exrate})", dec, 'provider_price'
        ),
        did_prov_price: replace_dec("(IFNULL(calls_old.did_prov_price, 0) * #{exrate}) ", dec, 'did_prov_price'),
        did_inc_price: replace_dec("(IFNULL(calls_old.did_inc_price, 0) * #{exrate}) ", dec, 'did_inc_price'),
        did_price: replace_dec("(IFNULL(calls_old.did_price, 0) * #{exrate}) ", dec, 'did_price'),
        profit: replace_dec(
          "((#{calls_old_admin_profit_sql} + calls_old.did_price + calls_old.did_prov_price) * #{exrate})", dec, 'profit'
        )
      )
    elsif can_see_finances
      fields[:did_inc_price] = replace_dec("(IFNULL(calls_old.did_inc_price, 0) * #{exrate}) ", dec, 'did_inc_price')
    end

    if can_see_finances
      fields.merge!(
        user_rate: replace_dec("(IFNULL(#{calls_old_user_rate_sql}, 0) * #{exrate})", dec, 'user_rate'),
        user_price: replace_dec("(IFNULL(#{calls_old_user_price_no_dids_sql}, 0) * #{exrate}) ", dec, 'user_price')
      )
    end

    if Confline.get_value('RS_Active').to_i == 1
      fields[:nice_reseller] =
        "IFNULL(IF(resellers.id != 0,IF(LENGTH(resellers.first_name + resellers.last_name) > 0, " \
        "CONCAT(resellers.first_name, ' ', resellers.last_name), resellers.username), ' '), ' ') AS nice_reseller"
      if can_see_all_finances
        fields.merge!(
          reseller_rate: replace_dec("(#{calls_old_admin_reseller_rate_sql} * #{exrate}) ", dec, 'reseller_rate'),
          reseller_price: replace_dec("(#{calls_old_admin_reseller_price_no_dids_sql} * #{exrate}) ", dec, 'reseller_price')
        )
      end
    end
    fields
  end

  # Returns reseller's old calls csv fields
  def self.old_calls_csv_reseller_fields(reseller, options)
    exrate = (options[:exchange_rate] || 1).to_d
    dec = options[:column_dem] || '.'
    id = reseller.id
    fields = {}

    fields[:dispod] = if Confline.get_value('Show_HGC_for_Resellers').to_i == 1
      "CONCAT(#{column_escape_null("calls_old.disposition")}, '(', " \
      "#{column_escape_null("calls_old.hangupcause")}, ')') AS dispod"
    else
      "#{column_escape_null("calls_old.disposition")} AS dispod"
    end

    if reseller.show_billing_info == 1
      fields.merge!(
        reseller_rate: replace_dec("(#{calls_old_reseller_rate_sql} * #{exrate}) ", dec, 'reseller_rate'),
        reseller_price: replace_dec("(#{calls_old_reseller_price_no_dids_sql} * #{exrate}) ", dec, 'reseller_price'),
        user: "IF(calls_old.card_id = 0, IFNULL(NULLIF(CONCAT_WS(' ', NULLIF(users.first_name, ''), " \
          "NULLIF(users.last_name, '')), ''), users.username), CONCAT('Card#', IFNULL(cards.number, ''))) AS user",
        user_rate: replace_dec("(#{calls_old_user_rate_sql} * #{exrate}) ", dec, 'user_rate'),
        user_price: replace_dec(
          "(IF(#{calls_old_user_price_no_dids_sql} != 0, (#{calls_old_user_price_no_dids_sql}), 0) * #{exrate}) ", dec, 'user_price'),
        did: "IFNULL(dids.did, '') AS did",
        did_inc_price: replace_dec(
          "(IF(calls_old.did_inc_price IS NULL OR users.owner_id = #{id}, calls_old.did_inc_price, 0) * #{exrate} ) ", dec, 'did_inc_price'
        ),
        did_price: replace_dec(
          "(IF(calls_old.did_price IS NULL OR users.owner_id != #{id}, 0, calls_old.did_price) * #{exrate}) ", dec, 'did_price'
        ),
        profit: replace_dec("(#{calls_old_reseller_profit_sql(reseller)} * #{exrate})", dec, 'profit')
      )
    end

    if reseller.reseller_allow_providers_tariff?
      fields.merge!(
        provider_name: column_escape_null(
          "IF(providers.user_id = 0 AND providers.common_use = 0, 'admin', IF(providers.common_use = 1, " \
          "CONCAT('#{_('Provider')} ', providers.id), providers.name))", 'provider_name'
        ),
        provider_rate: replace_dec("(IFNULL(#{calls_old_reseller_provider_rate_sql}, 0) * #{exrate})", dec, 'provider_rate'),
        provider_price: replace_dec("(IFNULL(#{calls_old_reseller_provider_price_sql}, 0) * #{exrate}) ", dec, 'provider_price')
      )
    end
    fields
  end

  # Returns partner's old calls csv fields
  def self.old_calls_csv_partner_fields(partner, options)
    exrate = (options[:exchange_rate] || 1).to_d
    dec = options[:column_dem] || '.'
    nice_reseller =
      "IF(resellers.id != 0,IF(LENGTH(resellers.first_name+resellers.last_name) > 0, " \
      "CONCAT(resellers.first_name, ' ',resellers.last_name ), resellers.username), ' ')"
    {
      dispod: column_escape_null(
        "CONCAT(#{column_escape_null('calls_old.disposition')}, '(', #{column_escape_null('calls_old.hangupcause')}, ')')", 'dispod'
      ),
      server_id: column_escape_null('calls_old.server_id', 'server_id'),
      partner_rate: replace_dec(
        "(IF(calls_old.partner_rate IS NULL, 0, calls_old.partner_rate) * #{exrate})", dec, 'partner_rate'
      ),
      partner_price: replace_dec(
        "(IF(calls_old.partner_price IS NULL, 0, calls_old.partner_price) * #{exrate}) ", dec, 'partner_price'
      ),
      nice_reseller: "IF(#{nice_reseller} IS NULL, ' ', #{nice_reseller}) AS nice_reseller",
      reseller_rate: replace_dec("(#{calls_old_reseller_rate_sql} * #{exrate} ) ", dec, 'reseller_rate'),
      reseller_price: replace_dec("(#{calls_old_reseller_price_no_dids_sql} * #{exrate} ) ", dec, 'reseller_price'),
      user: "IF(calls_old.card_id = 0 ,IF(users.first_name = '' and users.last_name = '', users.username, " \
        "(#{nice_user_sql('users', false)})), CONCAT('Card#', IF(cards.number IS NULL, '', cards.number))) AS user",
      user_rate: replace_dec(
        "(IF(calls_old.user_rate IS NULL, 0, #{calls_old_user_rate_sql}) * #{exrate} )", dec, 'user_rate'
      ),
      user_price: replace_dec(
        "(IF(calls_old.user_price IS NULL, 0, #{calls_old_user_price_no_dids_sql}) * #{exrate} ) ",dec, 'user_price'
      ),
      profit: replace_dec("(#{calls_old_reseller_profit_no_dids_sql(partner)} * #{exrate})", dec, 'profit')
    }
  end
end
