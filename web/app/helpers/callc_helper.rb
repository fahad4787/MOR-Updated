# Callc Helper
module CallcHelper
  def find_user(value)
    user = User.find(value)
  end

  def find_engine_gateway
    engine = GatewayEngineHook.find(:enabled, {for_user: current_user.id}).enabled_by(current_user.owner_id)
  end

  def request_maches
    request_http = request.env['HTTP_USER_AGENT']
    request_http and (request_http.match('iPhone') or request_http.match('iPod'))
  end

  def b_cog
    image_tag('icons/cog.png') + ' '
  end

  def nice_web(string)
    if string.include?('http//') || string.include?('http://') || string.include?('https//') || string.include?('https://')
      web = string
    else
      web = 'http://' + string.to_s
    end

    web.to_s
  end

  def gateway_link(name, engine, gateway)
    external = gateway.settings['external'].to_s
    refined_name = name.to_s.gsub('_', ' ').capitalize
    if external == 'true' # external payments have no menu, so show only logo IMG
      return gateway_logo(gateway, {style: 'border-style:none', title: refined_name})
    else
      return link_to(gateway_logo(gateway, {style: 'border-style:none', title: refined_name}), {controller: "payment_gateways/#{engine}/#{name}"}, {id: "#{engine}_#{name}"})
    end
  end

  def can_view_forgot_password?
    return (
      (Confline.get_value('Email_Sending_Enabled', 0).to_i == 1) &&
      (!Confline.get_value('Email_Smtp_Server', 0).to_s.blank?) &&
      (Confline.get_value('Show_forgot_password', session[:owner_id].to_i).to_i == 1)
      )
  end

  def date_for_last_calls(mode)
    time = Time.now.in_time_zone(@user.time_zone)
    time = Time.now - 1.day if mode == 'from_24hours'
    time = Time.now - 14.days if mode == 'from_14days'
    time = Time.now - 6.months if mode == 'from_6months'

    case mode
    when 'month_from'
      {year: time.year, month: time.month, day: '1', hour: '00', minute: '00'}
    when 'month_till'
      {year: time.year, month: time.month, day: time.end_of_month.day, hour: '23', minute: '59'}
    when 'day_from'
      {year: time.year, month: time.month, day: time.day, hour: '00', minute: '00'}
    when 'day_till'
      {year: time.year, month: time.month, day: time.day, hour: '23', minute: '59'}
    when 'from_24hours'
      {year: time.year, month: time.month, day: time.day, hour: time.hour, minute: time.min}
    when 'till_24hours'
      {year: time.year, month: time.month, day: time.day, hour: time.hour, minute: time.min}
    when 'from_14days'
      {year: time.year, month: time.month, day: time.day, hour: time.hour, minute: time.min}
    when 'till_14days'
      {year: time.year, month: time.month, day: time.day, hour: time.hour, minute: time.min}
    when 'from_6months'
      {year: time.year, month: time.month, day: time.day, hour: time.hour, minute: time.min}
    when 'till_6months'
      {year: time.year, month: time.month, day: time.day, hour: time.hour, minute: time.min}
    end
  end
end
