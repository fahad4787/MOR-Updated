# Destination Groups.
class DestinationGroupsController < ApplicationController
  layout 'callc'
  before_action :check_post_method, only: [:destroy, :create, :update, :dg_add_destinations, :dg_destination_delete]
  before_action :check_localization
  before_action :authorize, except: :dg_list_user_destinations
  before_action :dg_list_authentication, only: :dg_list_user_destinations
  before_action :find_destination, only: [:dg_destination_delete, :dg_destination_stats]
  before_action :save_params, only: [:bulk_management_confirmation, :bulk_rename_confirm, :bulk, :list]
  before_action :find_destination_group,
                only: [
                    :bulk_management_confirmation, :bulk_assign, :edit, :update, :destroy,
                    :destinations, :dg_new_destinations, :dg_add_destinations,
                    :dg_list_user_destinations, :stats
                ]
  before_action :strip_params, only: [:create, :update]

  def list
    @page_title = _('Destination_groups')
    @help_link = 'http://wiki.kolmisoft.com/index.php/Destinations_Groups'

    @st = 'A'
    @st = params[:st].upcase if params[:st]
    @destinationgroups = Destinationgroup.where('name like ?', @st + '%').order('name ASC')
    store_location
  end

  def list_json
    render json: Destinationgroup.get_destination_groups.to_json
  end

  def new
    @page_title = _('New_destination_group')
    @dg = Destinationgroup.new
  end

  def create
    @dg = Destinationgroup.new(params[:dg])
    if @dg.save
      flash[:status] = _('Destination_group_was_successfully_created')
      redirect_to action: 'list', st: @dg.name[0, 1]
    else
      flash[:notice] = _('Destination_group_was_not_created')
      redirect_to action: 'new'
    end
  end

  def edit
    @page_title = _('Edit_destination_group')
  end

  def update
    if @dg.update(params[:dg])
      flash[:status] = _('Destination_group_was_successfully_updated')
      redirect_to action: 'list', st: @dg.name[0, 1]
    else
      flash[:notice] = _('Destination_group_was_not_updated')
      redirect_to action: 'new'
    end
  end

  def destroy
    first_letter = @dg.name[0, 1]

    if @dg.destroy
      flash[:status] = _('Destination_group_deleted') + @dg.message
      redirect_to(action: 'list', st: first_letter)
    else
      flash_errors_for(_('Destination_group_was_not_deleted'), @dg)
      redirect_to(action: 'list', st: first_letter) && (return false)
    end
  end

  def destinations
    if current_user.usertype == 'accountant'
      perm = AccGroupRight.where(acc_group_id: current_user.acc_group_id, acc_right_id: 19).first
      if (perm.present? && perm.value < 1) || perm.blank?
        flash[:notice] = _('You_have_no_view_permission')
        (redirect_to :root) && (return false)
      end
    end
    @page_title = _('Destinations')

    # pagination
    store_location
    @options ||= {page: params[:page]}
    @destinations_size = @destgroup.destinations.count
    @fpage, @total_pages, @options = Application.pages_validator(session, @options, @destinations_size)
    @destinations = @destgroup.destinations.limit("#{session[:items_per_page].to_i}").offset("#{@fpage}.to_i").all
  end

  def dg_new_destinations

    @free_dest_size = Destination.where(['destinationgroup_id < ?', 1]).size

    @page_title = _('New_destinations')

    @st = params[:st].blank? ? 'A' : params[:st].upcase

    @page = 1
    @page = params[:page].to_i if params[:page]
    items_per_page = session[:items_per_page]
    @free_destinations = @destgroup.free_destinations_by_st(@st)
    @total_pages = (@free_destinations.size.to_d / session[:items_per_page].to_d).ceil

    @destinations = []
    iend = ((session[:items_per_page] * @page) - 1)
    iend = (@free_destinations.size - 1) if iend > (@free_destinations.size - 1)
    for index in ((@page - 1) * session[:items_per_page])..iend
      @destinations << @free_destinations[index]
    end

    @letter_select_header_id = @destgroup.id
    @page_select_header_id = @destgroup.id
  end

  def dg_add_destinations
    @st = params[:st].upcase if params[:st]
    @free_destinations = @destgroup.free_destinations_by_st(@st)
    destination_id = @destgroup.id

    @free_destinations.each do |free_dest|
      free_dest.update(destinationgroup_id: destination_id) if params[free_dest.prefix.intern] == '1'
    end

    flash[:status] = _('Destinations_added')
    redirect_to action: :destinations, id: @destgroup.id
  end

  def dg_destination_delete
    @destgroup = Destinationgroup.where(id: params[:dg_id]).first

    unless @destgroup
      flash[:notice] = _('Destinationgroup_was_not_found')
      redirect_to(action: :index) && (return false)
    end

    @destination.update(destinationgroup_id: 0)

    flash[:status] = _('Destination_deleted')
    redirect_to action: :destinations, id: @destgroup.id
  end

  # for final user

  def dg_list_user_destinations
    @page_title = _('Destinations')
    @destinations = @destgroup.destinations
    render(layout: 'layouts/mor_min')
  end

  def dest_mass_update
    @page_title = _('Destination_mass_update')
    @page_icon = 'application_edit.png'

    @prefix_s = params[:prefix_s].blank? ? '%' : params[:prefix_s]
    @name_s = params[:name_s].blank? ? '%' : params[:name_s]
    @name = params[:name].blank? ? '' : params[:name]

    if @name != ''

      @prefix_s = session[:prefix_s]
      @name_s = session[:name_s]

      @destinations = Destination.where("prefix LIKE '" + @prefix_s + "' and name LIKE '" + @name_s + "'")
      for destination in @destinations
        destination.update(name: @name) if @name.present?
      end
      flash[:status] = _('Destinations_updated')
    end

    @destinations = Destination.where("prefix LIKE '" + @prefix_s + "' and name LIKE '" + @name_s + "'")

    session[:prefix_s] = @prefix_s
    session[:name_s] = @name_s
  end

  def destinations_to_dg
    @page_title = _('Destinations_without_Destination_Groups')
    @page_icon = 'wrench.png'
    @last_assigned_destinations_report = File.file?('/tmp/mor/Assigned_Destinations_report.csv')

    @options = session[:destinations_destinations_to_dg_options] || {}
    @options[:page] = params[:page].to_i
    @options[:page] = 1 if @options[:page].to_i <= 0

    @options[:order_desc] = params[:order_desc] || @options[:order_desc] || 0
    @options[:order_by] = params[:order_by] || @options[:order_by] || 'country'

    @options[:order] = Destinationgroup.destinationgroups_order_by(params, @options)

    @destination_count = Destination.where('destinationgroup_id = 0 OR destinationgroup_id IS NULL').to_a.size
    _fpage, @total_pages, @options = Application.pages_validator(session, @options, @destination_count)

    @destinations_without_dg = Destination.select_destination_assign_dg(@options[:page], @options[:order])
    dgs = Destinationgroup.select('id, name as gname').order('name ASC')
    @dgs = dgs.map { |destination| [destination.gname.to_s, destination.id.to_s] }

    session[:destinations_destinations_to_dg_options] = @options
  end

  def assign_all_unassigned_destinations_configuration
    unless admin?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    @page_title = _('Fix_all_Unassigned_Destinations')
    @page_icon = 'wrench.png'
  end

  def assign_all_unassigned_destinations
    unless admin?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    result = Destination.assign_all_unassigned_destinations(
        {
            individual_destination_action: params[:individual_destinations_action].to_i,
            fixed_unassigned_destination_prefix_difference: params[:fixed_unassigned_destination_prefix_difference].to_i
        }
    )

    if result[:error].present?
      flash[:notice] = result[:error]
    elsif result[:success]
      require 'csv'

      filename = 'Assigned_Destinations_report'
      sep, dec = current_user.csv_params

      CSV.open('/tmp/mor/' + filename + '.csv', 'w', {col_sep: sep, quote_char: "\""}) do |csv|
        # Headers
        csv << [
            "#{_('Destination')} #{_('ID')}",
            "#{_('Destination')} #{_('Prefix')}",
            "#{_('Destination')} #{_('Name')}",
            "#{_('Assigned_Destination_Group')} #{_('ID')}",
            "#{_('Assigned_Destination_Group')} #{_('Name')}"
        ]
        # Data
        result[:assigned_destinations].each do |destination|
          csv << [
              destination['id'],
              destination['prefix'],
              destination['name'],
              destination['destinationgroup_id'],
              destination['destinationgroup_name']
          ]
        end
      end

      flash[:status] = _('Automatic_assigning_Unassigned_Destinations_to_Destination_Groups_was_successfully_completed')
    end

    redirect_to(action: :destinations_to_dg) && (return false)
  end

  def download_last_report_for_assigned_destinations
    unless admin?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    file_path = '/tmp/mor/Assigned_Destinations_report.csv'
    if File.exist?(file_path)
      data = File.open(file_path).try(:read)
      send_data(data, filename: 'Assigned_Destinations_report.csv', content_type: 'text/csv')
    else
      flash[:notice] = _('File_was_not_found')
      redirect_to(action: :destinations_to_dg) && (return false)
    end
  end

  def destinations_to_dg_update
    # Hide for now, ticket  #12066
    dont_be_so_smart
    (redirect_to :root) && (return false)
    @options = session[:destinations_destinations_to_dg_options]
    ds = Destination.select_destination_assign_dg(session[:destinations_destinations_to_dg_options][:page], @options[:order])
    dgs = []
    ds.each { |dest| dgs << dest.id.to_s }
    if dgs and dgs.size.to_i > 0
      @destinations_without_dg = Destination.where("id IN (#{dgs.join(',')})")
      counter = 0
      if @destinations_without_dg and @destinations_without_dg.size.to_i > 0
        size = @destinations_without_dg.size
        for dest in @destinations_without_dg
          if dest.update_by(params)
            dest.save
            counter += 1
          end
        end

        session[:integrity_check] = FunctionsController.integrity_recheck

        not_updated = size - counter
      end
      if not_updated == 0
        flash[:status] = _('Destinations_updated')
      else
        flash[:notice] = "#{not_updated} " + _('Destinations_not_updated')
        flash[:status] = "#{counter} " +_('Destinations_updated_successfully')
      end
    else
      flash[:notice] = _('No_Destinations')
    end

    redirect_to(action: 'destinations_to_dg') && (return false)
  end

  def retrieve_destinations_remote
    tariff = params[:tariff_id].to_s

    destinations = Rate.select("rates.*, CONCAT_WS(' ', destinations.name, CONCAT('(', rates.prefix, ')')) as full_name, ratedetails.rate as destination_rate")
                       .joins('LEFT JOIN ratedetails ON ratedetails.rate_id = rates.id LEFT JOIN destinations on rates.destination_id = destinations.id')
                       .where("rates.tariff_id = #{tariff} AND destinations.name LIKE #{ActiveRecord::Base::sanitize(params[:mask].to_s)} COLLATE utf8_general_ci")
                       .order('destinations.name, rates.prefix').limit(1001)

    respond_to do |format|
      format.json do
        render text: destinations.map{|destination| {name: destination.full_name, rate: (destination.destination_rate ? Application.nice_number(destination.destination_rate) : '-')} }.to_json
      end
    end
    if destinations.first.present?
      destination_fletter = destinations.first.full_name.first.to_s
      session[:destination_first_letter] = destination_fletter.blank? ? 'A' : destination_fletter
    else
      session[:destination_first_letter] = 'A'
    end
  end

  def auto_assign_warning
    # Hide for now, ticket  #12066
    dont_be_so_smart
    (redirect_to :root) && (return false)
    @page_title = _('Destinations_Auto_assign_warning')
    @page_icon = 'exclamation.png'
  end

  def auto_assign_destinations_to_dg
    # Hide for now, ticket  #12066
    dont_be_so_smart
    (redirect_to :root) && (return false)
    Destination.auto_assignet_to_dg
    flash[:status] = _('Destinations_assigned')
    redirect_to(controller: 'functions', action: 'integrity_check') && (return false)
  end

  def bulk_management_confirmation
    @page_title = _('Bulk_management')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Destinations_Groups'

    @saved[:prefix_2] = params[:prefix].to_s if @saved && params[:prefix]

    begin
      @destinations = Destination.dst_by_prefix(params[:prefix])

      if @destinations.blank?
        flash[:notice] = _('Invalid_prefix')
        redirect_to action: :bulk, params: params
      end
    rescue
      flash[:notice] = _('Invalid_prefix')
      redirect_to action: :bulk, params: params
    end

    @prefix = params[:prefix]
  end

  def bulk_assign
    begin
      @destinations = Destination.dst_by_prefix(params[:prefix])
    rescue
      flash[:notice] = _('Invalid_prefix')
      redirect_to action: :bulk, params: params
    end

    @prefix = params[:prefix]

    size = 0

    for destination in @destinations
      destination.destinationgroup = @dg
      destination.skip_name_validations = true
      size += 1 if destination.save
    end

    pr = _('assigned_to')
    flash[:status] = _('Destinations') + ': ' + size.to_s + ' ' + pr + ' - ' + @dg.name
    redirect_back_or_default('/callc/main')
  end

  # ========================================= Destinations group stats ================================================

  def stats
    @page_title = _('Destination_group_stats')
    @page_icon = 'chart_bar.png'
    change_date
    if params[:clear]
      change_date_to_present
    end
    destinationgroup_flag = @destinationgroup.flag
    @html_flag = destinationgroup_flag
    @html_name = @destinationgroup.name
    @html_prefix_name = ''
    @html_prefix = ''

    @calls, @calls_graph, @answered_calls, @no_answer_calls, @busy_calls, @failed_calls = Direction.get_calls_for_graph({a1: session_from_date, a2: session_till_date, code: destinationgroup_flag})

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

    index = 0
    while @sdate < @edate
      @a_date[index] = @sdate.strftime('%Y-%m-%d')

      @a_calls[index] = 0
      @a_billsec[index] = 0
      @a_calls2[index] = 0

      sql = "SELECT COUNT(calls.id) as \'calls\',  SUM(calls.billsec) as \'billsec\' FROM destinations, destinationgroups, calls WHERE (destinations.direction_code = destinationgroups.flag) AND (destinationgroups.flag ='#{destinationgroup_flag}' ) AND (destinations.prefix = calls.prefix) " +
          "AND calls.calldate BETWEEN '#{@a_date[index]} 00:00:00' AND '#{@a_date[index]} 23:23:59'" +
          "AND disposition = 'ANSWERED'"
      res = ActiveRecord::Base.connection.select_all(sql)
      @a_calls[index] = res[0]['calls'].to_i
      @a_billsec[index] = res[0]['billsec'].to_i

      @a_avg_billsec[index] = 0
      @a_avg_billsec[index] = @a_billsec[index] / @a_calls[index] if @a_calls[index] > 0

      @t_calls += @a_calls[index]
      @t_billsec += @a_billsec[index]

      sqll = "SELECT COUNT(calls.id) as \'calls2\' FROM destinations, destinationgroups, calls WHERE (destinations.direction_code = destinationgroups.flag) AND (destinationgroups.flag ='#{destinationgroup_flag}' ) AND (destinations.prefix = calls.prefix) " +
          "AND calls.calldate BETWEEN '#{@a_date[index]} 00:00:00' AND '#{@a_date[index]} 23:23:59'"
      res2 = ActiveRecord::Base.connection.select_all(sqll)
      @a_calls2[index] = res2[0]['calls2'].to_i

      @a_ars2[index] = (@a_calls[index].to_d / @a_calls2[index]) * 100 if @a_calls[index] > 0
      @a_ars[index] = nice_number @a_ars2[index]

      @sdate += (60 * 60 * 24)
      index+=1
    end

    @t_avg_billsec = @t_billsec / @t_calls if @t_calls > 0

    format_graphs(index)
  end

  # ========================================= Dg destination stats =====================================================

  def dg_destination_stats
    @page_title = _('Dg_destination_stats')
    @page_icon = 'chart_bar.png'
    @destinationgroup = Destinationgroup.where(id: params[:dg_id]).first
    unless @destinationgroup
      flash[:notice]=_('Destinationgroup_was_not_found')
      redirect_to(action: :index) && (return false)
    end

    change_date
    if params[:clear]
      change_date_to_present
    end
    destinationgroup_flag = @destinationgroup.flag
    @dest = @destination
    @html_flag = destinationgroup_flag
    @html_name = @destinationgroup.name
    @html_prefix_name = _('Prefix') + ' : '
    @html_prefix = @dest.prefix

    @calls, @calls_graph, @answered_calls, @no_answer_calls, @busy_calls, @failed_calls = Direction.get_calls_for_graph({a1: session_from_date, a2: session_till_date, destination: @html_prefix, code: destinationgroup_flag})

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

    index = 0
    while @sdate < @edate
      @a_date[index] = @sdate.strftime('%Y-%m-%d')

      @a_calls[index] = 0
      @a_billsec[index] = 0
      @a_calls2[index] = 0

      sql = "SELECT COUNT(calls.id) as \'calls\',  SUM(calls.billsec) as \'billsec\' FROM destinations, destinationgroups, calls WHERE (destinations.direction_code = destinationgroups.flag) AND (destinationgroups.flag ='#{destinationgroup_flag}' ) AND (destinations.prefix = '#{@html_prefix}') AND (destinations.prefix = calls.prefix) " +
          "AND calls.calldate BETWEEN '#{@a_date[index]} 00:00:00' AND '#{@a_date[index]} 23:23:59'" +
          "AND disposition = 'ANSWERED'"
      res = ActiveRecord::Base.connection.select_all(sql)
      @a_calls[index] = res[0]['calls'].to_i
      @a_billsec[index] = res[0]['billsec'].to_i


      @a_avg_billsec[index] = 0
      @a_avg_billsec[index] = @a_billsec[index] / @a_calls[index] if @a_calls[index] > 0


      @t_calls += @a_calls[index]
      @t_billsec += @a_billsec[index]

      sqll = "SELECT COUNT(calls.id) as \'calls2\' FROM destinations, destinationgroups, calls WHERE (destinations.direction_code = destinationgroups.flag) AND (destinationgroups.flag ='#{destinationgroup_flag}' ) AND (destinations.prefix = '#{@html_prefix}') AND (destinations.prefix = calls.prefix) " +
          "AND calls.calldate BETWEEN '#{@a_date[index]} 00:00:00' AND '#{@a_date[index]} 23:23:59'"
      res2 = ActiveRecord::Base.connection.select_all(sqll)
      @a_calls2[index] = res2[0]['calls2'].to_i

      @a_ars2[index] = (@a_calls[index].to_d / @a_calls2[index]) * 100 if @a_calls[index] > 0
      @a_ars[index] = nice_number @a_ars2[index]


      @sdate += (60 * 60 * 24)
      index += 1
    end

    @t_avg_billsec = @t_billsec / @t_calls if @t_calls > 0

    # Tariff and rate

    @rate = Rate.where(['destination_id=?', @dest.id])

    @rate_details = []
    @rate1 = []
    @rate2 = []
    @rate.each do |rat|
      rat_id = rat.id
      rat_tariff = rat.tariff
      unless rat_tariff.blank?
        if rat.tariff.purpose == 'provider'
          @rate1[rat_id] = rat_tariff.name
          @rate_details[rat_id] = Ratedetail.where(['rate_id=?', rat_id]).first
        elsif rat.tariff.purpose == 'user_wholesale'
          @rate2[rat_id] = rat_tariff.name
          @rate_details[rat_id] = Ratedetail.where(['rate_id=?', rat_id]).first
        end
      end
    end

    # ===== Graph =====================

    format_graphs(index)
  end

  # If at least one destination found redirect to confirmation page, else
  # redirect back to /destination_groups/list and inform user that nothing was found
  def bulk_rename_confirm
    @page_title = _('Bulk_management')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Destinations_Groups'
    @prefix = params[:prefix]
    @saved[:prefix_1] = params[:prefix].to_s if params[:prefix]

    begin
      @destinations = Destination.dst_by_prefix(@prefix)

      if @destinations.present?
        @destination_count = @destinations.size
        @destination_name = params[:destination]
      else
        flash[:notice] = _('No_destinations_found')
        redirect_to action: :bulk, params: params
      end
    rescue
      flash[:notice] = _('Invalid_prefix')
      redirect_to action: :bulk, params: params
    end
  end

  # Update destination names by prefix that matches supplied pattern
  # redirect back to /destination_groups/list and inform user that nothing was found
  def bulk_rename
    Destination.rename_by_prefix(params[:destination].strip, params[:prefix])
    flash[:status] = _('Destinations_were_renamed')
    redirect_to action: :bulk, params: params
  end

  def bulk
    @page_title = _('Bulk_management')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Destinations_Groups'

    if @saved && params[:prefix]
      @saved[:prefix_2] = params[:prefix].to_s
    elsif params[:prefix]
      @saved[:prefix_1] = params[:prefix].to_s
    end
  end

  private

  def check_authentication
    card_id = session[:card_id]
    if (!card_id || card_id.size == 0)
      flash[:notice] = _('Must_login_first')
      return false
    end
  end

  def dg_list_authentication
    if session[:user_id]
      authorize
    else
      check_authentication
    end
  end

  def format_graphs(index)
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

    ind = 0
    @Calltime_graph = '['
    for ind in 0..@a_billsec.size - 1
      @Calltime_graph << "[new Date('#{@a_date[ind]}'), #{@a_billsec[ind] / 60}],"
    end
    @Calltime_graph << ']'
  end

  def find_destination_group
    @dg = Destinationgroup.where(['id=?', params[:id]]).first
    @page_title = _('Bulk_management')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Destinations_Groups'
    unless @dg
      flash[:notice] = _('Destinationgroup_was_not_found')
      redirect_to action: :bulk, params: params
    end
    @destgroup = @dg
    @destinationgroup = @dg
  end

  def find_destination
    @destination = Destination.where(['id=?', params[:id]]).first
    unless @destination
      flash[:notice] = _('Destination_was_not_found')
      render controller: :directions, action: :bulk && (return false)
    end
    @dest = @destination
  end

  def save_params
    @saved = {
        prefix_1: '',
        prefix_2: '',
        destination: ''
    }

    @saved[:destination] = params[:destination].to_s.strip if params[:destination]
  end

end