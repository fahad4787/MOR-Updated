# -*- encoding : utf-8 -*-
class IvrTimeperiod < ActiveRecord::Base
  attr_accessible :id, :name, :start_hour, :end_hour, :start_minute,
                  :end_minute, :start_weekday, :end_weekday, :start_day,
                  :end_day, :start_month, :end_month, :main_lcr_id,
                  :lcr_id, :active

  belongs_to :user
  has_many   :callflow_timeperiods, dependent: :destroy
  has_many   :callflows, through: :callflow_timeperiods

  before_create  :ivr_t_before_create
  before_destroy :check_associations

  @@weekdays = {
    'mon' => _('Monday'),
    'tue' => _('Tuesday'),
    'wed' => _('Wednesday'),
    'thu' => _('Thursday'),
    'fri' => _('Friday'),
    'sat' => _('Saturday'),
    'sun' => _('Sunday')
  }

  @@months = %w(January February March April May June July August September October November December)

  def ivr_t_before_create
    curr = User.current
    self.user_id = curr.is_accountant? ? 0 : curr.id
  end

  def start_weekday_name
    if self.start_weekday == "0"
      return ""
    else
      return @@weekdays[self.start_weekday]
    end
  end

  def end_weekday_name
    if self.end_weekday == "0"
      return ""
    else
      @@weekdays[self.end_weekday]
    end
  end

  def start_month_name
    @@months[self.start_month.to_i-1]
  end

  def end_month_name
    @@months[self.end_month.to_i-1]
  end

  def start_time
    tmpH = "0"+self.start_hour.to_s
    tmpH = tmpH[tmpH.size-2, tmpH.size]
    tmpM = "0"+self.start_minute.to_s
    tmpM = tmpM[tmpM.size-2, tmpM.size]
    tmpH+":"+tmpM
  end

  def end_time
    tmpH = "0"+self.end_hour.to_s
    tmpH = tmpH[tmpH.size-2, tmpH.size]
    tmpM = "0"+self.end_minute.to_s
    tmpM = tmpM[tmpM.size-2, tmpM.size]
    tmpH+":"+tmpM
  end

  def IvrTimeperiod.ivr_timeperiods_order_by(params, options)
    case options[:order_by].to_s.strip
    when "name"
      order_by = " ivr_timeperiods.name "
      order_by << " ASC" if options[:order_desc].to_i == 0 and order_by != ""
      order_by << " DESC" if options[:order_desc].to_i == 1 and order_by != ""
    when "start"
      order_by = []
                    ["start_month", "start_day", "start_hour", "start_minute"].each { |t|
                      order = t
                      order << " ASC" if options[:order_desc].to_i == 0 and order_by != ""
                      order << " DESC" if options[:order_desc].to_i == 1 and order_by != ""
                      order_by << order
                      }
      order_by = order_by.join(",")
    when "end"
      order_by = []
                    ["end_month", "end_day", "end_hour", "end_minute"].each { |t|
                      order = t
                      order << " ASC" if options[:order_desc].to_i == 0 and order_by != ""
                      order << " DESC" if options[:order_desc].to_i == 1 and order_by != ""
                      order_by << order
                      }
      order_by = order_by.join(",")
    else
      options[:order_by] ? order_by = "ivr_timeperiods.name" : order_by = "ivr_timeperiods.name"
      options[:order_desc] = 1
    end

    return order_by
  end

  def update_by(params)
    self.name = params[:period][:name] if params[:period] && params[:period][:name].present?
    self.start_month = params[:period][:start_month] if params[:period] && params[:period][:start_month]
    self.start_day = params[:period][:start_day] if params[:period] && params[:period][:start_day]
    self.start_weekday = params[:period][:start_weekday] if params[:period][:start_weekday]
    self.start_hour = params[:period][:start_hour] if params[:period] && params[:period][:start_hour].present?
    self.start_minute = params[:period][:start_minute] if params[:period] && params[:period][:start_minute].present?
    self.end_month = params[:period][:end_month] if params[:period] && params[:period][:end_month]
    self.end_day = params[:period][:end_day] if params[:period] && params[:period][:end_day]
    self.end_weekday = params[:period][:end_weekday] if params[:period][:end_weekday]
    self.end_hour = params[:period][:end_hour] if params[:period] && params[:period][:end_hour].present?
    self.end_minute = params[:period][:end_minute] if params[:period] && params[:period][:end_minute].present?
  end

  # Method generates an Asterisk dialplan command data using the
  #   Backus–Naur form for the ranges of GotoIfTime:
  #   <time range>,<days of week>,<days of month>,<months>
  # +time_zone+:: time zone part of a range
  def gotoiftime_range(time_zone)
    # Generates a time range (time is always provided)
    #   <time range>= <hour>':'<minute>'-'<hour>':'<minute>|"*"
    #   <hour> = a number, 0 to 23, inclusive
    #   <minute> = a number, 0 to 59, inclusive
    time_range = "#{start_time}-#{end_time}"

    # Generates a weekday range:
    #   <days of week> = <dayname>|<dayname>'-'<dayname>|"*"
    #   <dayname> = "sun"|"mon"|"tue"|"wed"|"thu"|"fri"|"sat"
    weekday_range = [start_weekday, end_weekday].reject { |val| val == '0' }
    weekday_range = weekday_range.empty? ? '*' : weekday_range.join('-')

    # Generates a monthday range:
    #   <days of month> = <daynum>|<daynum>'-'<daynum>|"*"
    #   <daynum> = a number, 1 to 31, inclusive
    day_range = [start_day, end_day].reject(&:blank?)
    day_range = day_range.empty? ? '*' : day_range.join('-')

    # Generates a month range:
    #   <months> = <monthname>|<monthname>'-'<monthname>|"*"
    #   <monthname> = "jan"|"feb"|"mar"|"apr"|"may"|"jun"|"jul"|"aug"|"sep"|"oct"|"nov"|"dec"
    months = %w(jan feb mar apr may jun jul aug sep oct nov dec)
    month_range = [start_month, end_month].reject(&:blank?).map { |val| months[val.to_i - 1] }
    month_range = month_range.empty? ? '*' : month_range.join('-')

    # Time zone if taken from a system file if /usr/share/zoneinfo/*
    #   using an ActiveSupport time zone proxy system
    time_zone_info = ActiveSupport::TimeZone[time_zone]
    time_zone = "/usr/share/zoneinfo/#{time_zone_info.tzinfo.name}" if time_zone_info

    "#{time_range},#{weekday_range},#{day_range},#{month_range},#{time_zone}"
  end

  private

  def check_associations
    callflows.empty?
  end
end
