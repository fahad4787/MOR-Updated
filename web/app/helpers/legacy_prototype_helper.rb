# Prototype.js view helpers removed from Rails (remote_function, link_to_function, button_to_function).
# Ported from the prototype-rails 4.0.0 gem (MIT licence) so the old screens keep working unchanged.
module LegacyPrototypeHelper
  CALLBACKS = Set.new(%i[create uninitialized loading loaded interactive complete failure success] + (100..599).to_a)

  def remote_function(options)
    javascript_options = legacy_options_for_ajax(options)

    update = +''
    if options[:update].is_a?(Hash)
      parts = []
      parts << "success:'#{options[:update][:success]}'" if options[:update][:success]
      parts << "failure:'#{options[:update][:failure]}'" if options[:update][:failure]
      update = '{' + parts.join(',') + '}'
    elsif options[:update]
      update << "'#{options[:update]}'"
    end

    function = update.empty? ? +'new Ajax.Request(' : +"new Ajax.Updater(#{update}, "
    function << "'#{ERB::Util.html_escape(escape_javascript(url_for(options[:url])))}'"
    function << ", #{javascript_options})"

    function = "#{options[:before]}; #{function}" if options[:before]
    function = "#{function}; #{options[:after]}" if options[:after]
    function = "if (#{options[:condition]}) { #{function}; }" if options[:condition]
    function = "if (confirm('#{escape_javascript(options[:confirm])}')) { #{function}; }" if options[:confirm]
    function.html_safe
  end

  def link_to_function(name, *args)
    html_options = args.extract_options!.symbolize_keys
    function = args[0] || ''
    onclick = "#{"#{html_options[:onclick]}; " if html_options[:onclick]}#{function}; return false;"
    content_tag(:a, name, html_options.merge(href: html_options[:href] || '#', onclick: onclick))
  end

  def button_to_function(name, *args)
    html_options = args.extract_options!.symbolize_keys
    function = args[0] || ''
    onclick = "#{"#{html_options[:onclick]}; " if html_options[:onclick]}#{function};"
    tag(:input, html_options.merge(type: 'button', value: name, onclick: onclick))
  end

  private

  def legacy_options_for_ajax(options)
    js = {}
    options.each do |callback, code|
      js["on#{callback.to_s.capitalize}"] = "function(request){#{code}}" if CALLBACKS.include?(callback)
    end
    js['asynchronous'] = options[:type] != :synchronous
    if options[:method]
      m = options[:method]
      js['method'] = (m.is_a?(String) && m.include?("'")) ? m : "'#{m}'"
    end
    js['insertion'] = "'#{options[:position].to_s.downcase}'" if options[:position]
    js['evalScripts'] = options[:script].nil? || options[:script]

    if options[:form]
      js['parameters'] = +'Form.serialize(this)'
    elsif options[:submit]
      js['parameters'] = +"Form.serialize('#{options[:submit]}')"
    elsif options[:with]
      js['parameters'] = options[:with].to_s.dup
    end

    if protect_against_forgery? && !options[:form]
      js['parameters'] = js['parameters'] ? js['parameters'] + " + '&" : +"'"
      js['parameters'] << "#{request_forgery_protection_token}=' + encodeURIComponent('#{escape_javascript form_authenticity_token}')"
    end

    js.empty? ? '{}' : "{#{js.keys.map { |k| "#{k}:#{js[k]}" }.sort.join(', ')}}"
  end
end
