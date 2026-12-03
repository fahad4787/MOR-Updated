class Status
	ATTRIBUTES = %i[status messages]
	attr_reader *ATTRIBUTES

	def initialize(default_status = :ok, options = {})
		@status = default_status
		@disabled_warnings = options[:disable_warnings].to_i
		@messages = []
		@error_messages = []
		@warning_messages = []
	end

	def set_status(status, message = '')
    @status = status
    @messages << message
	end

	def is_error?
		@status == :error
	end

	def is_warning?
		@status == :warning
	end

	def is_ok?
		@status == :ok
	end

	def is_not_critical?
		@status != :error && (@status != :warning || @disabled_warnings.to_i == 1)
	end

	def is_critical?
		@status == :error || (@status == :warning && @disabled_warnings.to_i == 0)
	end

	def error=(msg)
    @status = :error
    @error_messages << msg
  end

  def warning=(msg)
    @status = :warning
    @warning_messages << msg
  end

  def success=(msg)
    @status = :success
    @messages << msg
  end

  def disable_warnings
    @disabled_warnings = 1
  end

  def each_error_message
  	@error_messages.each do |message|
  		yield message
  	end
  end

  def each_warning_message
  	@warning_messages.each do |message|
  		yield message
  	end
  end
end
