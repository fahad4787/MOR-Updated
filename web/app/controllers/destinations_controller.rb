# -*- encoding : utf-8 -*-
# Destinations managing and statistics.
class DestinationsController < ApplicationController
  layout 'callc'
  before_action :check_post_method, only: [:destroy, :create, :update]
  before_action :check_localization
  before_action :authorize
  before_action :find_destination, only: [:edit, :update, :destroy]
  before_action :find_direction, only: [:list, :create, :stats, :new, :create]

  def list
    @page_title = _('Destinations')

    @options ||= {}
    @destinations2 = @direction.destinations_with_groups

    destinations2_size = @destinations2.size
    fpage, @total_pages, @options = Application.pages_validator(session, @options, destinations2_size)
    @options[:page] = params[:page].to_i if params[:page]
    @page = @options[:page]

    if @page > @total_pages
      redirect_to(action: :list, page: @total_pages)
    end

    items_per_page = session[:items_per_page]
    @destinations = []
    iend = items_per_page * @page - 1
    iend = (destinations2_size - 1) if iend > (destinations2_size - 1)
    for item in (items_per_page * @page - items_per_page)..iend
      @destinations << @destinations2[item] if @destinations2[item]
    end

    @page_select_header_id = @direction.id

    store_location
  end

  def new
    @page_title = _('Add_new_destination')
    @page_icon = 'add.png'

    @destination = Destination.new
  end

  def create
    @page_title = _('Add_new_destination')
    direction_code = @direction.code
    param_destination = params[:destination]
    param_destination['direction_code'] = direction_code
    dest = Destination.where(["prefix = ?", param_destination[:prefix]]).first
    if dest && dest.direction
      flash[:notice] = _('Destination_exist_and_belong_to_Direction') + ' : ' + dest.direction.name.to_s
      redirect_to(action: :new, id: @direction) && (return false)
    end

    @dest = Destination.new(param_destination)

    @dest.name.to_s.strip!
    if @dest.save
      flash[:status] = _('Destination_was_successfully_created')
    else
      flash[:notice] = _('Destination_was_not_successfully_created')
    end
    redirect_to(action: :list, id: @direction)
  end

  def edit
    @page_title = _('Edit_destination')
    @page_icon = 'edit.png'
    @direction = Direction.all
    @destination_group_list = Destinationgroup.get_destination_groups
  end

  def update
    params[:destination][:destinationgroup_id] = nil if
      params[:destination] && params[:destination][:destinationgroup_id] &&
      params[:destination][:destinationgroup_id].to_s == 'none'
    params[:destination][:name].to_s.strip! if params[:destination]

    if @destination.update(params[:destination])
      @direction = @destination.direction
      flash[:status] = _('Destination_was_successfully_updated')
      redirect_to(action: :list, id: @direction)
    else
      flash[:notice] = _('Such_destination_exists_already')
      redirect_to(action: :edit, id: @destination)
    end
  end

  def destroy
    dd_id = @destination.direction.id
    if @destination.destroy
      flash[:status] = _('Destination_was_deleted')
    else
      flash_errors_for(_('Cant_delete_destination'), @destination)
    end
    redirect_back_or_default("/destinations/list/#{dd_id}")
  end

  #=========== Destinations stats =============

  def stats
    @page_title = _('Destination_stats')
    @page_icon = 'chart_bar.png'
    @destination = Destination.where(id: params[:des_id]).first
    unless @destination
      flash[:notice] = _('Destination_was_not_found')
      (redirect_to :root) && (return false)
    end
    change_date
    change_date_to_present if params[:clear]
    @html_flag = @direction.code
    @html_name = @direction.name
    @html_prefix_name = _('Prefix') + ' : '
    @html_prefix = @destination.prefix

    @calls, @calls_graph, @answered_calls, @no_answer_calls, @busy_calls, @failed_calls = Direction.get_calls_for_graph({a1: session_from_date, a2: session_till_date, destination: @destination.prefix, code: @direction.code})

    @sdate = Time.mktime(session[:year_from], session[:month_from], session[:day_from])

    year, month, day = last_day_month('till')
    @edate = Time.mktime(year, month, day)

    @a_date = []
    @a_calls = []
    @a_billsec = []
    @a_avg_billsec = []
    @a_calls2 = []
    @a_ars = []
    @a_ars2 = []

    @t_calls = 0
    @t_billsec = 0
    @t_avg_billsec = 0
    @t_normative = 0
    @t_norm_days = 0
    @t_avg_normative = 0

    i = 0
    while @sdate < @edate
      @a_date[i] = @sdate.strftime("%Y-%m-%d")

      @a_calls[i] = 0
      @a_billsec[i] = 0
      @a_calls2[i] = 0

      sql ="SELECT COUNT(calls.id) as \'calls\',  SUM(calls.billsec) as \'billsec\' FROM destinations, directions, calls WHERE (destinations.direction_code = directions.code) AND (directions.code = '#{@direction.code}' ) AND (destinations.prefix = #{q(@destination.prefix)}) AND (destinations.prefix = calls.prefix) " +
           "AND calls.calldate BETWEEN '#{@a_date[i]} 00:00:00' AND '#{@a_date[i]} 23:23:59'" +
           "AND disposition = 'ANSWERED'"
      res = ActiveRecord::Base.connection.select_all(sql)
      @a_calls[i] = res[0]["calls"].to_i
      @a_billsec[i] = res[0]["billsec"].to_i

      @a_avg_billsec[i] = 0
      @a_avg_billsec[i] = @a_billsec[i] / @a_calls[i] if @a_calls[i] > 0

      @t_calls += @a_calls[i]
      @t_billsec += @a_billsec[i]

      sqll ="SELECT COUNT(calls.id) as \'calls2\' FROM destinations, directions, calls WHERE (destinations.direction_code = directions.code) AND (directions.code = '#{@direction.code}' ) AND (destinations.prefix = #{q(@destination.prefix)}) AND (destinations.prefix = calls.prefix) " +
            "AND calls.calldate BETWEEN '#{@a_date[i]} 00:00:00' AND '#{@a_date[i]} 23:23:59'"
      res2 = ActiveRecord::Base.connection.select_all(sqll)
      @a_calls2[i] = res2[0]["calls2"].to_i

      @a_ars2[i] = (@a_calls[i].to_d / @a_calls2[i]) * 100 if @a_calls2[i] > 0
      @a_ars[i] = nice_number @a_ars2[i]
      @sdate += (60 * 60 * 24)
      i += 1
    end

    index = i

    @t_avg_billsec = @t_billsec / @t_calls if @t_calls > 0

    # Tariff and rate

    @rate = Rate.where(["destination_id=?", @destination.id])

    @rate_details = []
    @rate1 = []
    @rate2 = []
    for rat in @rate
      if rat.tariff

        rat_tariff_purpose = rat.tariff.purpose
        rat_tariff_name = rat.tariff.name
        rat_id = rat.id

        if rat_tariff_purpose == 'provider'
          @rate1[rat_id] = rat_tariff_name
        elsif rat_tariff_purpose == 'user_wholesale'
          @rate2[rat_id] = rat_tariff_name
        end

        @rate_details[rat_id] = Ratedetail.where(["rate_id=?", rat_id]).first
      end
    end

    #===== Graph=====================
    # formating graph for Calls

    ine = 0
    @Calls_graph2 = '['
    @Avg_Calltime_graph = '['
    @Asr_graph = '['
    while ine < index
      @Calls_graph2 << "[new Date('#{@a_date[ine]}'), #{@a_calls[ine]}],"
      @Avg_Calltime_graph << "[new Date('#{@a_date[ine]}'), #{@a_avg_billsec[ine]}],"
      @Asr_graph << "[new Date('#{@a_date[ine]}'), #{@a_ars[ine].to_f}],"
      ine += 1
    end
    @Calls_graph2 << ']'
    @Avg_Calltime_graph << ']'
    @Asr_graph << ']'
    # formating graph for Calltime

    i = 0
    @Calltime_graph = '['
    for i in 0..@a_billsec.size - 1
      @Calltime_graph << "[new Date('#{@a_date[i]}'), #{@a_billsec[i] / 60}],"
    end
    @Calltime_graph << ']'
  end

  private

  def find_direction
    @direction = Direction.where(id: params[:id]).first
    unless @direction
      flash[:notice] = _('Direction_was_not_found')
      (redirect_to :root) && (return false)
    end
  end
end
