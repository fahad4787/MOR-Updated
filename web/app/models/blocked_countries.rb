# -*- encoding : utf-8 -*-
# Blocked Countries model
class BlockedCountries < ActiveRecord::Base
  attr_accessible :state, :direction_id
  belongs_to :direction

  def self.update(ids)
    return false if ids && ids.size >= BlockedCountries.valid.size

    state = ids ? "IF(id IN(#{ids.map { |key, _| key }.join ','}),1,0)" : '0'
    ActiveRecord::Base.connection.execute("UPDATE blocked_countries SET state = #{state}")

    true
  end

  def self.list
    BlockedCountries.valid.order('directions.name')
  end

  def self.map_data
    BlockedCountries.valid.pluck(:iso3166code, :state, :name)
  end

  def self.valid
    BlockedCountries.joins(:direction).select(:id, :name, :code, :iso3166code, :state)
                    .where('iso3166code != "00"')
  end
end
