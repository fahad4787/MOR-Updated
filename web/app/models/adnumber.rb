# -*- encoding : utf-8 -*-
# AutoDialer numbers
class Adnumber < ActiveRecord::Base
  attr_protected

  belongs_to :campaign
  has_many :ivr_action_logs
end
