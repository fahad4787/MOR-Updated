# -*- encoding : utf-8 -*-
class Callflow < ActiveRecord::Base
  attr_protected

  belongs_to :device
  has_many   :callflow_timeperiods, dependent: :delete_all
  has_many   :ivr_timeperiods, through: :callflow_timeperiods

  # Assigns time periods to call flow
  # +ids+:: list of ivr time period ids
  def assign_timeperiods(ids)
    ids ||= []
    CallflowTimeperiod.where(callflow_id: id).delete_all
    CallflowTimeperiod.create(ids.map { |pid| {callflow_id: id, ivr_timeperiod_id: pid} })
  end

  def cleanup_timeperiods
    CallflowTimeperiod.where(callflow_id: id).delete_all
  end
end
