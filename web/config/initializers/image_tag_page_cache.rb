# The same icon appears on every row of big lists (15 per user on Users, 10 per device on Devices).
# Building an <img> tag means a Sprockets lookup and, for the icons kept in public/images, a deprecation
# message with a stack trace: slow. Build each distinct tag once per page (per view) and hand out copies.
# The HTML is identical. Prepended to Rails' own helper so no helper module can shadow it.
module ImageTagPageCache
  CACHEABLE = ->(v) { v.nil? || v == true || v == false || v.is_a?(String) || v.is_a?(Symbol) || v.is_a?(Numeric) }

  def image_tag(source, options = {})
    return super unless source.is_a?(String) && options.is_a?(Hash) && options.each_value.all?(&CACHEABLE)
    ((@_image_tag_page_cache ||= {})[[source, options.to_a]] ||= super).dup
  end
end

ActiveSupport.on_load(:action_view) { ActionView::Helpers::AssetTagHelper.prepend(ImageTagPageCache) }
