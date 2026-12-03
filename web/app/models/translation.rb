# -*- encoding : utf-8 -*-
# Translation identifier
class Translation < ActiveRecord::Base
  has_many :user_translations, dependent: :destroy

  attr_protected

  def self.default
    translation = order(:position).first

    translation ? translation.name : 'English'
  end

  def self.get_flag_by_short_name(short_name)
    translation = Translation.where(short_name: short_name).first
    translation.present? ? translation.flag : 'gbr'
  end

  def self.get_name_by_short_name(short_name)
    translation = Translation.where(short_name: short_name).first
    translation.present? ? translation.name : 'English'
  end
end
