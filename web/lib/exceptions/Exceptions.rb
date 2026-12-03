module Exceptions
  class UserRateError < StandardError
    def initlialize(msg)
      super(msg)
    end
  end
end