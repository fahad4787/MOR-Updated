# Rails 4.1 `render text: ...` (used about 90 times) was removed in Rails 5.1.
# It sent the string as-is with content type text/html; `render html: ...html_safe` does the same.
module LegacyRender
  def render(*args, &block)
    options = args.first
    if options.is_a?(Hash) && options.key?(:text)
      options = options.dup
      options[:html] = options.delete(:text).to_s.html_safe
      args[0] = options
    end
    super(*args, &block)
  end
end
