class ImportClis < ImportUserData

   ATTRIBUTES = %i(cli device_id)

   attr_accessor *ATTRIBUTES

  def import(params_cli)
    return unless @file
    each_row_in_file do |row, element|
      set_attributes(row)
      errors = validate
      if errors.blank?
        create_cli(params_cli)
      else
        prepare_errors(element, errors)
      end
    end
  end

  private

  def create_cli(params_cli)
    my_debug('ADDING')
    new_cli = Callerid.new(params_cli)
    new_cli.prepare_new_cli(cli, @device)
    unless new_cli.save
      @error_array << arr
      @msg_array << new_cli.errors.each { |key, value| msq += "<br> * #{value}" } if new_cli.respond_to?(:errors)
    end
  end

  def set_attributes(row)
    @cli = clean_value_all(row[@session[:imp_cli_cli]])
    @device_id = clean_value_all(row[@session[:imp_cli_device_id]])
  end

  def validate
    err = ''
    if device_id.length == 0
      err += _('Device_ID_Cant_Be_Empty') + '<br />'
    else
      where_clause = (@session[:imp_cli_device_id_type] == 0) ? "devices.id = #{device_id.to_i}" : "devices.temporary_id = #{device_id.to_i}"
      device = Device.where(where_clause)
      device = reseller_devices(device)
      @device = device.first
      err += _('Device_not_found') + '<br />' if @device.blank?
    end

    if cli.length == 0
      err += _('CLI_Cant_Be_Empty') + '<br />'
    else
      callerid = Callerid.where("cli = '#{cli}'").first
      err += _('cli_already_exists') + '<br />' if callerid
    end
    err
  end
end