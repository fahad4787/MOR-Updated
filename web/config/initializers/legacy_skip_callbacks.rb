# Rails 4.1 ignored `skip_before_filter :x` when no `before_filter :x` existed. Rails 5+ raises.
# The old controllers skip filters that only some parents define, so keep the old behaviour.
ActiveSupport.on_load(:action_controller) do
  class << self
    %i[skip_before_action skip_after_action skip_around_action skip_action_callback].each do |name|
      next unless method_defined?(name)
      original = instance_method(name)
      define_method(name) do |*names, **options, &block|
        original.bind_call(self, *names, raise: false, **options, &block)
      end
    end
  end
end
