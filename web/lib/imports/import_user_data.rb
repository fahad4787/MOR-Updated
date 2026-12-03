class ImportUserData
  attr_accessor :current_user, :file, :include, :sep, :session, :error_array, :msg_array

  def initialize(options = {})
    @current_user = options[:current_user]
    @file = options[:file]
    @include = options[:include]
    @sep = options[:sep]
    @session = options[:session]
    @error_array = []
    @msg_array = []
  end

  def reseller_devices(devices)
    if current_user.is_reseller?
      devices = devices.joins('LEFT JOIN users ON users.id = devices.user_id').where("users.owner_id = #{current_user.id}")
    end
    devices
  end

  def get_file(opt_file)
    begin
      @file = opt_file.force_encoding('UTF-8')
      array = @file.split("\n")
    rescue
      @file = opt_file.force_encoding("ISO-8859-1").encode("utf-8", replace: nil)
    end
  end

  def each_row_in_file
    array = @file.split("\n")
    inc = 1 - @include
    array.each do |element|
      if inc == 0
        row = []
        row = element.split(@sep)
        yield(row, element)
      else
        inc = 0
      end
    end
  end

  def clean_value_all(value)
    value.to_s.gsub(/\A"+|"+\z/, '')
  end

  def my_debug(msg)
    MorLog.my_debug(msg)
  end

  def prepare_errors(element, errors)
    @error_array << element
    @msg_array << errors
  end
end