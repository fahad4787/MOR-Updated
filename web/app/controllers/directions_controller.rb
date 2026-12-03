# -*- encoding : utf-8 -*-
# Directions managing and statistics.
class DirectionsController < ApplicationController
  layout 'callc'

  before_action :check_post_method, only: [:destroy, :create, :update]
  before_action :check_localization
  before_action :authorize
  before_action :find_destination, only: [:destination_edit, :destination_update]
  before_action :find_direction, only: [:edit, :update, :destroy, :stats]
  before_action :strip_params, only: [:update]

  def list
    @page_title = _('Directions')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Directions_and_Destinations'

    # order
    session[:directions_order_by_options] ? @options = session[:directions_order_by_options] : @options = {}

    params[:page] ? @options[:page] = params[:page].to_i : (@options[:page] = 1 unless @options[:page])

    if params[:order_by]
      @options[:order_by] = params[:order_by].to_s
    elsif @options[:order_by]
      @options[:order_by]
    else
      @options[:order_by] = 'name'
    end

-   if params[:order_desc]
      @options[:order_desc] = params[:order_desc].to_i
    elsif @options[:order_desc]
      @options[:order_desc]
    else
      @options[:order_desc] = 0
    end

    order_by = Direction.directions_order_by(@options)

    store_location

    # Page params
    @directions_size = Direction.count
    @fpage, @total_pages, @options = Application.pages_validator(session, @options, @directions_size)

    @page = @options[:page]

    @directions =  Direction.order(order_by).limit("#{@fpage}, #{session[:items_per_page].to_i}").all

    respond_to do |format|
      format.html {}
      format.json {
        render json: @directions.map { |dir| [dir.code.to_s, dir.name.to_s] }.to_json
      }
    end

    session[:directions_order_by_options] = @options

  end

  def new
    @page_title = _('Create_new_direction')
    @page_icon = 'add.png'
    @direction = Direction.new
    @help_link = 'http://wiki.kolmisoft.com/index.php/Directions_and_Destinations'
  end

  def create
    @page_title = _('Create_new_direction')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Directions_and_Destinations'
    params[:direction].values.each { |value| value.to_s.strip! if value }
    @direction = Direction.new(params[:direction])
    @direction.code = @direction.code.to_s.upcase
    if @direction.save
      flash[:status] = _('Direction_was_successfully_created')
      redirect_to action: 'list'
    else
      flash_errors_for(_('Direction_not_updated'), @direction)
      render :new
    end
  end

  def edit
    @page_title = _('Edit_direction') + ': ' + @direction.name
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Directions_and_Destinations'
  end

  def update
    if @direction.update(params[:direction])
      flash[:status] = _('Direction_was_successfully_updated')
      redirect_to action: 'list', id: @direction
    else
      flash_errors_for(_('Direction_not_updated'), @direction)
      render :edit
    end
  end

  def destroy
    name = @direction.name.to_s
    if @direction.destinations.size > 0
      flash[:notice] = _('Cant_delete_direction_destinations_exist') + ': ' + name
      redirect_to action:'list' and return false
    end

    @direction.destroy_everything
    flash[:status] = _('Direction') + ": #{name.to_s} " + _('successfully_deleted')
    redirect_to action: 'list'
  end

  # ===================== Directions stats ======================
  def stats
    @page_title = _('Directions_stats')
    @page_icon = 'chart_bar.png'

    change_date
    if params[:clear]
      change_date_to_present
    end
    @html_flag = @direction.code
    @html_name = @direction.name
    @html_prefix_name = ''
    @html_prefix = ''

    @calls, @calls_graph, @answered_calls, @no_answer_calls, @busy_calls, @failed_calls = Direction.get_calls_for_graph({ a1: session_from_date, a2: session_till_date, code: @direction.code })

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
      @a_date[i] = @sdate.strftime('%Y-%m-%d')
      @a_calls[i] = 0
      @a_billsec[i] = 0
      @a_calls2[i] = 0

      sql = "SELECT COUNT(calls.id) as \'calls\',
            SUM(calls.billsec) as \'billsec\'
            FROM destinations, directions, calls
            WHERE (destinations.direction_code = directions.code)
            AND (directions.code ='#{@direction.code}' )
            AND (destinations.prefix = calls.prefix) " +
            "AND calls.calldate BETWEEN '#{@a_date[i]} 00:00:00'
            AND '#{@a_date[i]} 23:23:59'" +
            "AND disposition = 'ANSWERED'"
      res = ActiveRecord::Base.connection.select_all(sql)
      @a_calls[i] = @a_billsec[i] = res[0]['calls'].to_i

      @a_avg_billsec[i] = 0
      @a_avg_billsec[i] = @a_billsec[i] / @a_calls[i] if @a_calls[i] > 0

      @t_calls += @a_calls[i]
      @t_billsec += @a_billsec[i]

      sqll = "SELECT COUNT(calls.id) as \'calls2\'
             FROM destinations, directions, calls
             WHERE (destinations.direction_code = directions.code)
             AND (directions.code ='#{@direction.code}' )
             AND (destinations.prefix = calls.prefix) " +
             "AND calls.calldate BETWEEN '#{@a_date[i]} 00:00:00'
             AND '#{@a_date[i]} 23:23:59'"
      result = ActiveRecord::Base.connection.select_all(sqll)
      @a_calls2[i] = result[0]['calls2'].to_i

      @a_ars2[i] = (@a_calls[i].to_d / @a_calls2[i]) * 100 if @a_calls[i] > 0
      @a_ars[i] = nice_number @a_ars2[i]

      @sdate += (60 * 60 * 24)
      i += 1
    end

    index = i

    @t_avg_billsec = @t_billsec / @t_calls if @t_calls > 0


    # ================= Graph =====================

    # Formating graph for Calls
    ine=0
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
    #formating graph for Calltime

    i = 0
    @Calltime_graph = '['
    for i in 0..@a_billsec.size-1
      @Calltime_graph << "[new Date('#{@a_date[i]}'), #{@a_billsec[i] / 60}],"
    end
    @Calltime_graph << ']'

  end

  private

  def find_direction
    @direction = Direction.where({ id: params[:id] }).first
    unless @direction
      flash[:notice] = _('Direction_was_not_found')
      (redirect_to :root) && (return false)
    end
  end
end