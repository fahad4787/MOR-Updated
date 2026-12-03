class ImportDids < ImportUserData

   ATTRIBUTES = %i(user_id device_id did_tx user device)

   attr_accessor *ATTRIBUTES

  def import
    return unless @file
    each_row_in_file do |row, element|
      set_attributes(row)
      errors = validate(row)
      if errors.blank?
        did_create
      else
        prepare_errors(element, errors)
      end
    end
  end

  private

  def did_create
    did = Did.create({
      did: did_tx,
      user: user,
      device: device,
      provider_id: session[:imp_did_provider].to_i,
      status: 'active'
      })
    if current_user.is_reseller?
      did.reseller_id = current_user.id
      did.provider_id = Confline.get_value('DID_default_provider_to_resellers').to_i.to_s
      did.save
    end
    device.primary_did = did
    device.save
  end

  def set_attributes(r_arr)
    @user_id = clean_value_all(r_arr[session[:imp_did_temp_user_id]])
    @device_id = clean_value_all(r_arr[session[:imp_did_device_id]])
    @did_tx = clean_value_all(r_arr[session[:imp_did_did]])
  end

  def validate(r_arr)
    err = ''
    if user_id.length == 0
      err += _('Temp_User_ID_Cant_Be_Empty') + '<br />'
    else
      @user = User.where("temporary_id = #{user_id.to_i}").first
      err += _('User_Was_Not_Found') + '<br />' if @user.blank?
    end

    if device_id.length == 0
      err += _('Temp_Device_ID_Cant_Be_Empty') + '<br />'
    else
      @device = Device.where("temporary_id = #{device_id.to_i}").first
      err += _('Device_Was_Not_Found') + '<br />' if @device.blank?
    end

    if did_tx.length == 0
      err += _('DID_Cant_Be_Empty') + '<br />'
    else
      if did_tx.to_s[0, 1] == '0'
        err += _('DID_Cant_Start_With_Zero') + '<br />'
      else
        err += _('DID_Must_Be_Unique') + '<br />' if Did.where(['did = ?', did_tx]).first
      end
    end

    err
  end
end