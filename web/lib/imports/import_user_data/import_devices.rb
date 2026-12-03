class ImportDevices < ImportUserData

  ATTRIBUTES = %i(
    device_type device_temp_id user_temp_id cli_name
    cli_number device_extension location pin port loc user
    )

  attr_accessor *ATTRIBUTES

  def import(params_device, configure_extensions)
    return unless @file
    each_row_in_file do |row, element|
      set_attributes(row)
      errors = validate(row)
      if errors.blank?
        device = create_device(params_device, row)
        return false unless check_device(device, element, configure_extensions)
      else
        prepare_errors(element, errors)
      end
    end
  end

  private

  def create_device(params_device, r_arr)
    my_debug('ADDING')
    device = Device.new(params_device)
    get_location
    device_assign_attributes(device, r_arr)
    device.save
    device.accountcode = device.id
    device
  end

  def check_device(device, element, configure_extensions)
    if device.save
      extensions = configure_extensions.call(device.id, current_user: current_user)
      return false if !extensions
    else
      @error_array << element
      msq = ''
      device.errors.each do |key, value|
        msq += "<br> * #{value}"
      end
      if device.respond_to?(:errors)
        @msg_array << msq
      end
    end
    true
  end

  def device_assign_attributes(device, r_arr)
    device.assign_attributes({
    location: loc,
    user: user,
    temporary_id: device_temp_id,
    context: "mor_local",
    extension: clean_value_all(r_arr[session[:imp_device_extension]]),
    name: clean_value_all(r_arr[session[:imp_device_username]]),
    username: clean_value_all(r_arr[session[:imp_device_username]]),
    secret: clean_value_all(r_arr[session[:imp_device_password]]),
    pin: pin,
    device_type: ['SIP', 'IAX2', 'H323', 'FAX'].include?(device_type.upcase) ? device_type.upcase : (['dahdi'].include?(device_type.downcase) ? device_type.downcase : device_type.capitalize),
    permit: '0.0.0.0/0.0.0.0',
    host: clean_value_all(r_arr[session[:imp_device_host]]),
    port: port,
    istrunk: 0,
    ani: 0,
    qualify: Confline.get_value('Default_device_qualify', session[:user_id]),
    call_limit: Confline.get_value('Default_device_call_limit', session[:user_id]),
    callgroup: nil,
    pickupgroup: nil,
    fromuser: nil,
    fromdomain: nil,
    insecure: nil,
    callerid: "\"#{cli_name}\"<#{cli_number}>"
    }.reject {|key, value| key == :pin && value == ''})
  end


  def get_location
    if location.present?
      @loc = Location.where(name: location).first
      if loc.blank?
        @loc = Location.new
        @loc.name = location
        @loc.save
      end
    else
      # if reseller , importin device with no location , find default location
      # if no default location, create it and use
      if current_user.is_reseller?
        @loc = Location.where(name: 'Default location', user_id: current_user.id).all
        if loc.blank?
          current_user.create_reseller_localization
          @loc = Location.where(name: 'Default location').first
        end
      else
        @loc = Location.where(name: 'Global').first
      end
    end
  end

  def set_attributes(r_arr)
    @device_type = clean_value_all(r_arr[session[:imp_device_type]])
    @device_temp_id = clean_value_all(r_arr[session[:imp_device_temp_device_id]])
    @user_temp_id = clean_value_all(r_arr[session[:imp_device_temp_user_id]])
    @cli_name = clean_value_all(r_arr[session[:imp_device_cli_name]])
    @cli_number = clean_value_all(r_arr[session[:imp_device_cli_number]])
    @device_extension = clean_value_all(r_arr[session[:imp_device_extension]])
    @location = clean_value_all(r_arr[session[:imp_device_location]])
    @pin = clean_value_all(r_arr[session[:imp_device_pin]])
  end

  def validate(r_arr)
    err = ''
    if device_temp_id.length == 0
      err += _('Temp_Device_ID_Cant_Be_Empty') + '<br />'
    else
      device = Device.where("temporary_id = #{device_temp_id.to_i}").first
      if device
        err += _('Temp_Device_ID_Already_Taken') + '<br />'
      end
    end

    if user_temp_id.length == 0
      err += _('Temp_User_ID_Cant_Be_Empty') + '<br />'
    else
      @user = User.where("temporary_id = #{user_temp_id.to_i}").first
      if @user.blank?
        err += _('User_Was_Not_Found') + '<br />'
      end
    end
    allow_dahdi = Confline.get_value('Resellers_Allow_Use_dahdi_Device').to_i
    allow_virtual = Confline.get_value('Resellers_Allow_Use_Virtual_Device').to_i
    if device_type.upcase != 'SIP' && device_type.upcase != 'IAX2' && device_type.downcase != 'dahdi' && device_type.upcase != 'FAX' && device_type.upcase != 'H323' && device_type.capitalize != 'Virtual' || (current_user.is_reseller? && ((device_type.downcase == 'dahdi' && allow_dahdi == 0) || (device_type.capitalize == 'Virtual' && allow_virtual == 0)))
      err += _('Invalid_Device_type') + '<br />'
    else
      if device_type.upcase == 'SIP'
        @port = 5060
      elsif device_type.upcase == 'IAX2'
        @port = 4569
      elsif device_type.upcase == 'H323'
        @port = 1720
      else
        @port = 0
      end
    end

    if device_extension.length == 0
      err += _('Device_Extension_Cant_Be_Empty') + '<br />'
    else
      if Device.where(extension: device_extension).first
        err += _('Device_Extension_Must_Be_Unique') + '<br />'
      end
    end

    if clean_value_all(r_arr[session[:imp_device_password]]).length == 0
      err += _('Password_cant_be_empty') + '<br />'
    end

    if clean_value_all(r_arr[session[:imp_device_username]]).length == 0
      err += _('Username_Cant_Be_Empty') + '<br />'
    end

    if clean_value_all(r_arr[session[:imp_device_host]]).length == 0
      err += _('Host_Cant_Be_Empty') + '<br />'
    end

    if cli_name.length == 0
     err += _('CLI_Name_Cant_Be_Empty') + '<br />'
    end

    if cli_number.length == 0
      err += _('CLI_Number_Cant_Be_Empty') + '<br />'
    end
    err
  end
end