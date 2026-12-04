# Old code treats form parameters as a plain Hash: `params[:x].size`, `.map`, `.symbolize_keys`, `.update(...)`
# (about 50 places). In Rails 4 params was a Hash; since Rails 5 it is ActionController::Parameters, which
# lacks these methods. Reading methods work on a plain-hash copy; `update` changes the params themselves,
# as before. The app already permits all attributes (legacy_protected_attributes.rb), so this changes
# no access rules.
class ActionController::Parameters
  %i[size length count map collect flat_map each_with_index each_with_object symbolize_keys stringify_keys
     sort sort_by min_by max_by sum inject reduce find detect find_all any? all? none? partition group_by
     first values_at invert].each do |m|
    next if method_defined?(m)

    define_method(m) { |*args, **kw, &blk| to_unsafe_h.public_send(m, *args, **kw, &blk) }
  end

  def update(other)
    other.each { |k, v| self[k] = v }
    self
  end
end
