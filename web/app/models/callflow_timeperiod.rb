# -*- encoding : utf-8 -*-
class CallflowTimeperiod < ActiveRecord::Base
  attr_protected

  belongs_to :callflow
  belongs_to :ivr_timeperiod
end
