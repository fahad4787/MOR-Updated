# Mass-assignment protection, as the old Rails 4.1 app had it through the `protected_attributes` gem
# (that gem does not exist for Rails 5+). 132 models call `attr_protected`, a few `attr_accessible`.
#
# Behaviour kept from the old app (whitelist_attributes = false, sanitizer :logger):
# - The primary key and the inheritance column are never mass-assigned.
# - `attr_protected :a, :b` also drops a and b; `attr_accessible :x` keeps only x.
# - Dropped keys are logged, not raised.
# Controllers still get `permit_all_parameters = true` (application.rb), so this is the only filter,
# the same as before.
module LegacyProtectedAttributes
  extend ActiveSupport::Concern

  included do
    class_attribute :_legacy_protected, instance_writer: false, default: []
    class_attribute :_legacy_accessible, instance_writer: false, default: nil
  end

  class_methods do
    def attr_protected(*names)
      names.extract_options! # old `as: :role` option, unused here
      self._legacy_protected = (_legacy_protected + names.map(&:to_s)).uniq
    end

    def attr_accessible(*names)
      names.extract_options!
      self._legacy_accessible = ((_legacy_accessible || []) + names.map(&:to_s)).uniq
    end

    def legacy_blocked_attribute?(name)
      return true if name == primary_key.to_s || name == inheritance_column.to_s
      return !_legacy_accessible.include?(name) if _legacy_accessible
      _legacy_protected.include?(name)
    end
  end

  def assign_attributes(new_attributes)
    if new_attributes.respond_to?(:each_pair)
      hash = new_attributes.respond_to?(:to_unsafe_h) ? new_attributes.to_unsafe_h : new_attributes.to_h
      dropped = hash.keys.select { |k| self.class.legacy_blocked_attribute?(k.to_s.split('(').first) }
      if dropped.any?
        Rails.logger.debug { "[mass assignment] #{self.class.name}: skipped #{dropped.join(', ')}" }
        new_attributes = hash.except(*dropped)
      end
    end
    super(new_attributes)
  end
  alias attributes= assign_attributes
end

ActiveSupport.on_load(:active_record) { include LegacyProtectedAttributes }
