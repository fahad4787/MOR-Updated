class ImportUsers < ImportUserData
  attr_accessor :warn_array, :warn, :warn_msg, :temporary_id

  def initialize(options = {})
    super(options)
    @warn_array = []
    @warn_msg = []
  end

  def import
    return unless @file
    get_file(file)
    each_row_in_file do |row, element|
      @warn = ''
      set_attributes(row)
      errors = validate(row)
      if errors.blank?
        address = create_address(row)
        user = create_user(row, address)
        set_default_email(user)
        user.assign_default_tax
        set_warns(element)
      else
        prepare_errors(element, errors)
      end
    end
  end

  private

  def set_attributes(r_arr)
    @temporary_id = clean_value_all(r_arr[session[:imp_user_temp_id]]).to_i
  end

  def set_warns(element)
    return if @warn.blank?
    @warn_array << element
    @warn_msg << @warn
    my_debug(@warn_msg)
    my_debug(@warn_array)
  end

  def set_default_email(user)
    # if email is not set than it should be userID@not.exist
    return if user.address.try(:email).present? || user.address.blank?
    fake_email = 'user' + user.id.to_s + '@not.exist'
    user.address.update(email: fake_email)
    user.save
  end

  def create_user(r_arr, address)
    user = User.new(
      imported_user: true,
      temporary_id: temporary_id,
      username: clean_value_all(r_arr[session[:imp_user_username]]),
      password: Digest::SHA1.hexdigest(clean_value_all(r_arr[session[:imp_user_password]]))
      )

    my_debug('Password:')
    my_debug(clean_value_all(r_arr[session[:imp_user_password]]))

    user.usertype = 'user'
    user.postpaid = session[:imp_user_payment_type] ? clean_value_all(r_arr[session[:imp_user_payment_type]]).to_i : 0

    user.assign_attributes({
      balance: (clean_value_all(r_arr[session[:imp_user_balance]]) if session[:imp_user_balance] >= 0),
      credit: (clean_value_all(r_arr[session[:imp_user_credit]]) if session[:imp_user_credit] >= 0),
      credit: (clean_value_all(r_arr[session[:imp_user_credit_unlimited]]) if session[:imp_user_credit_unlimited] >= 0),
      first_name: (clean_value_all r_arr[session[:imp_user_first_name]]),
      last_name: (clean_value_all r_arr[session[:imp_user_last_name]])
      }.reject {|_, value| value == nil})

    warn = assign_optional_attributes(user, r_arr)

    user.clientid = clean_value_all r_arr[session[:imp_user_personal_id]] if session[:imp_user_personal_id] > 0
    user.agreement_date = Time.now
    user.agreement_number = User.next_agreement_number
    user.taxation_country = Direction.get_direction_by_country(clean_value_all(r_arr[session[:imp_user_country]]))
    user.vat_number = clean_value_all r_arr[session[:imp_user_vat_reg_number]] if session[:imp_user_vat_reg_number] >= 0
    user.address_id = address.id
    user.owner_id = current_user.id

    unless user.save
      user.errors.each { |key, value| MorLog.my_debug("#{key} - #{value}") }
      address.destroy
    end
    user
  end

  def assign_optional_attributes(user, r_arr)
    if session[:imp_user_lcr] >= 0
      lcr_id = clean_value_all(r_arr[session[:imp_user_lcr]]).to_i

      if current_user.lcrs.where("id = #{lcr_id}").first
        user.lcr_id = lcr_id
      else
        @warn += _('LCR_Was_Not_Found_Default_Assigned')+ '<br />'
        user.lcr_id = Confline.get_value('LCR_for_registered_users').to_i
      end
    else
      user.lcr_id = Confline.get_value('LCR_for_registered_users').to_i
    end

    if session[:imp_user_tariff] >= 0
      tariff_id = clean_value_all(r_arr[session[:imp_user_tariff]]).to_i

      if Tariff.where(id: tariff_id).first
        user.tariff_id = tariff_id
      else
        @warn += _('Tariff_Was_Not_Found_Default_Assigned') + '<br />'
        user.tariff_id = Confline.get_value('Tariff_for_registered_users').to_i
      end
    else
      user.tariff_id = Confline.get_value('Tariff_for_registered_users').to_i
    end
  end

  def create_address(r_arr)
    address = Address.new({
      direction_id: Direction.get_direction_by_country(clean_value_all(r_arr[session[:imp_user_country]])),
      state: (clean_value_all r_arr[session[:imp_user_state]] if session[:imp_user_state] >= 0),
      county: (clean_value_all r_arr[session[:imp_user_country]]),
      city: (clean_value_all r_arr[session[:imp_user_city]] if session[:imp_user_city] >= 0),
      postcode: (clean_value_all r_arr[session[:imp_user_postcode]] if session[:imp_user_postcode] >= 0),
      address: (clean_value_all r_arr[session[:imp_user_address]] if session[:imp_user_address] >= 0),
      phone: (clean_value_all r_arr[session[:imp_user_phone]] if session[:imp_user_phone] >= 0),
      mob_phone: (clean_value_all r_arr[session[:imp_user_mob_phone]] if session[:imp_user_mob_phone] >= 0),
      fax: (clean_value_all r_arr[session[:imp_user_fax]] if session[:imp_user_fax] >= 0),
      email: ((clean_value_all r_arr[session[:imp_user_email]]).strip if session[:imp_user_email].to_i != -1),
      }.reject {|key, value| key != :email && value == nil})
    address.email = nil if address.email.to_s.blank?

    address.save
    address
  end

  def validate(r_arr)
    err = ''
    username = r_arr[@session[:imp_user_username]].to_s.gsub("\"", '')
    if clean_value_all(r_arr[@session[:imp_user_temp_id]]).to_i == ''
      err += _('Temp_User_ID_Cant_Be_Empty') + '<br />'
    end

    if username.length == 0
      err += _('Please_enter_username') + '<br />'
    end

    if User.where(username: username).first
      err += _('Such_username_is_already_taken') + '<br />'
    end

    if User.where(temporary_id: temporary_id).first
      err += _('Temporary_id_must_be_unique')
    end

    if clean_value_all(r_arr[@session[:imp_user_password]]).length < 5
      err += _('Password_is_too_short') + '<br />'
    end

    if clean_value_all(r_arr[@session[:imp_user_first_name]]).length == 0
      err += _('Please_enter_first_name') + '<br />'
    end

    if clean_value_all(r_arr[@session[:imp_user_last_name]]).length == 0
      err += _('Please_enter_last_name') + '<br />'
    end

    if Address.where(email: (clean_value_all r_arr[@session[:imp_user_email]]).strip).first
      err += _('Email_Must_Be_Unique')
    end

    unless Email.address_validation(clean_value_all(r_arr[@session[:imp_user_email]]).strip)
      err += _('Please_enter_valid_email') + '<br />'
    end
    err
  end
end