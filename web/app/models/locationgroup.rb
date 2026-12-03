# -*- encoding : utf-8 -*-
# The locationrule class is responsible for Location groups.
class Locationgroup < ActiveRecord::Base
  attr_accessible :name, :owner_id
  has_many :locationgroup_rules, -> { order('name ASC') }
  belongs_to :user
  belongs_to :locationrule

  validates_presence_of :name, message: _('Name_cannot_be_blank')

  def destroy_all
    if Locationrule.where(locationgroup_id: id).present?
      errors.add(:locationrule, _('Locationgroup_is_in_use'))
      return false
    end
    locationgroup_rules.each(&:destroy)
    self.destroy
  end
end