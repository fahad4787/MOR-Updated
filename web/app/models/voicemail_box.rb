# -*- encoding : utf-8 -*-
# For ActiveRecord relation
class VoicemailBox < ActiveRecord::Base

  attr_protected

  primary_key = 'uniqueid'
  belongs_to :device

  validates_uniqueness_of :device_id

  # The table has a column named `delete` (delete voicemail after e-mailing it), which clashes with
  # ActiveRecord#delete. Keep the column readable as vm[:delete] (devices_controller) but do not
  # generate accessor methods for it, so ActiveRecord#delete stays intact. Rails 4 allowed this; Rails 7 raises.
  def self.instance_method_already_implemented?(method_name)
    @delete_column_methods ||= attribute_method_patterns.map { |p| p.method_name('delete') }.to_set
    return true if @delete_column_methods.include?(method_name.to_s)
    super
  end
end
