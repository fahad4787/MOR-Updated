# Services and Subscriptions
# A Service is a product that can be sold to the client that is charged every month, day or just one time.
class ServicesController < ApplicationController
  layout 'callc'

  before_action :check_post_method, only: [:destroy, :create, :update]
  before_action :check_localization

  before_action :authorize
  @@susbscription_view = [:subscriptions, :subscriptions_list]
  @@susbscription_edit = [
      :subscription_new, :subscription_create, :subscription_destroy, :subscription_confirm_destroy, :subscription_edit,
      :subscription_update
  ]
  @@service_view = [:list]
  @@service_edit = [:new, :create, :update, :edit, :destroy]

  before_action do |method|
    method.instance_variable_set :@allow_read, true
    method.instance_variable_set :@allow_edit, true
  end

  before_action(only: @@susbscription_view + @@susbscription_edit) do |method|
    allow_read, allow_edit = method.check_read_write_permission(
        @@susbscription_view, @@susbscription_edit, {role: 'accountant', right: :acc_manage_subscriptions_opt_1}
    )
    method.instance_variable_set :@allow_read, allow_read
    method.instance_variable_set :@allow_edit, allow_edit
    true
  end

  before_action(only: @@service_view + @@service_edit) do |method|
    allow_read, allow_edit = method.check_read_write_permission(
        @@service_view, @@service_edit, {role: 'accountant', right: :acc_services_manage}
    )
    method.instance_variable_set :@allow_read, allow_read
    method.instance_variable_set :@allow_edit, allow_edit
    true
  end

  before_action :find_service, only: [
      :show, :edit, :update, :destroy, :destination_prefix_find, :destinations, :destination_add, :destination_destroy,
      :destination_prefix_find, :destination_prefixes
  ]
  before_action :find_services, only: %i(subscriptions)
  before_action :find_dropdown_services, only: %i[subscription_new subscription_create subscriptions]
  before_action :find_user, only: [:subscriptions_list, :subscription_create, :subscription_new]
  before_action :find_subscription, only: [:subscription_edit, :subscription_update, :subscription_confirm_destroy]
  before_action :set_instances_from_params, only: [
      :subscriptions_list, :subscription_edit, :subscription_update,
      :subscription_confirm_destroy, :subscription_confirm_destroy
  ]

  def list
    @page_title = _('Services')
    @help_link  = 'http://wiki.kolmisoft.com/index.php/Services'

    @options = session[:services_list_options] || {}

    param_keys = %w(order_by order_desc)
    params.select { |key, _| param_keys.member?(key) }.each { |key, value| @options[key.to_sym] = value.to_s }

    @services = Service.where(owner_id: corrected_user_id).order_by(@options)

    session[:services_list_options] = @options
  end

  # @service in before filter
  def show
    @page_title = _('Service')
  end

  def new
    @page_title = _('New_service')
    @page_icon  = 'add.png'
    @service    = Service.new
  end

  def create
    @page_title = _('New_service')
    @page_icon  = 'add.png'
    %w[, ;].each do |symbol|
      params[:service][:price] = params[:service][:price].to_s.gsub(symbol, '.')
      params[:service][:selfcost_price] = params[:service][:selfcost_price].to_s.gsub(symbol, '.')
    end
    @service = Service.new(params[:service])
    @service.assign_attributes(owner_id: correct_owner_id)
    if @service.valid_by_params?(params[:service])
      @service.save
      flash[:status] = _('Service_was_successfully_created')
      redirect_to action: :list
    else
      flash_errors_for(_('Service_was_not_created'), @service)
      render :new
    end
  end

  # @service in before filter
  def edit
    @page_title = _('Edit')
    @page_icon = 'edit.png'
  end

  # @service in before filter
  def update
    @page_title = _('Edit')
    @page_icon = 'edit.png'

    services_update_params_fix

    if @service.update_if_params_valid(params[:service])
      flash[:status] = _('Service_was_successfully_updated')
      redirect_to action: :list
    else
      flash_errors_for(_('Service_was_not_updated'), @service)
      render :edit
    end
  end

  # @service in before filter
  def destroy
    if @service.destroy
      flash[:status] = _('Service_deleted')
    else
      flash_errors_for(_('Service_was_not_deleted'), @service)
    end
    redirect_to action: 'list'
  end

  # @service in before filter
  def destinations
    dynamic = @service.servicetype == 'dynamic_flat_rate'
    @page_title = dynamic ? _('Dynamic_Flat_rate_destinations') : _('Flat_rate_destinations')
    @page_icon = 'actions.png'
    @enabled_labels = [[_('Include'), 1], [_('Exclude'), 0]]

    @flatrate_destinations = FlatrateDestination.get_by_service_id(params[:id])

    @directions = Direction.all
    @diff_directions = @flatrate_destinations.map { |dest| dest.destination.direction_code if (dest and dest.destination) }.uniq
    @prefixes = @flatrate_destinations.map { |fl| fl.destination.prefix }
    @destinations = Destination.where(['direction_code = ?', @directions[0].code])
    @destination_groups = Destinationgroup.order(:name).all
    @destinations = @destinations.map { |destination| destination if !@prefixes.include?(destination.prefix) }.compact
  end

  # @service in before filter
  def destination_add
    dynamic = @service.servicetype == 'dynamic_flat_rate'
    params_submit_icon = params[:submit_icon]
    service_id =  @service.id

    case params_submit_icon
    when 'prefix_find'
      @destination = Destination.where(['prefix = ?', params[:search_1]]).first
      @enabled = params[:enabled_1].to_i
    when 'country_find'
      @destination = Destination.where(['prefix = ?', params[:pre]]).first
      @enabled = params[:enabled].to_i
    when 'destination_group_find'
      @enabled = params[:enabled].to_i
      count = 0
      Destination.where(['destinationgroup_id = ?', params[:dst_group_id]]).each do |dst|
        unless FlatrateDestination.where(['destination_id = ? AND service_id = ?', dst.id, service_id]).first
          FlatrateDestination.new(service: @service, destination: dst, active: @enabled.to_i).save
          count += 1
        end
      end

      if count == 1
        flash[:status] = count.to_s + ' ' + (dynamic ? _('Dynamic_Flatrate_destination_created') : _('Flatrate_destination_created'))
      elsif count > 1
        flash[:status] = count.to_s + ' ' + (dynamic ? _('Dynamic_Flatrate_destinations_created') : _('Flatrate_destinations_created'))
      elsif count == 0
        flash[:notice] = _('Destinations_already_in_flatrate')
      end

      redirect_to(action: 'destinations', id: service_id) && (return false)
    end

    if @destination
      if FlatrateDestination.where(['destination_id = ? AND service_id = ?', @destination.id, service_id]).first
        flash[:notice] = _('Destination_already_in_flatrate')
        redirect_to(action: 'destinations', id: service_id) and return false
      end
    else
      flash[:notice] = _('Destination_not_found')
      redirect_to(action: 'destinations', id: service_id) and return false
    end

    flatrate_destination = FlatrateDestination.new(service: @service, destination: @destination, active: @enabled.to_i)

    if flatrate_destination && flatrate_destination.save
      flash[:status] = dynamic ? _('Dynamic_Flatrate_destination_created') : _('Flatrate_destination_created')
    else
      flash[:notice] = dynamic ? _('Dynamic_Flatrate_destination_not_created') : _('Flatrate_destination_not_created')
    end

    redirect_to(action: 'destinations', id: service_id)
  end

  # @service in before filter
  def destination_destroy
    dynamic = @service.servicetype == 'dynamic_flat_rate'
    @flatrate_destination = @service.flatrate_destinations.where(['flatrate_destinations.id = ?', params[:destination_id]]).first
    unless @flatrate_destination
      flash[:notice] = dynamic ? _('Dynamic_Flatrate_destination_not_found') : _('Flatrate_destination_not_found')
      redirect_to action: :list and return false
    end

    if @flatrate_destination.destroy
      flash[:status] = dynamic ? _('Dynamic_Flatrate_destination_destroyed') : _('Flatrate_destination_destroyed')
    else
      flash[:notice] = dynamic ? _('Dynamic_Flatrate_destination_not_destroyed') : _('Flatrate_destination_not_destroyed')
    end
    redirect_to action: 'destinations', id: @flatrate_destination.service_id
  end

  # @service in before filter
  def destination_prefix_find
    service_id = @service.id
    params_direction = params[:direction]
    @flatrate_destinations = FlatrateDestination.includes(:destination).where(service_id: service_id).all
    @prefixes = @flatrate_destinations.map { |fl| fl.destination.prefix }
    params_find_by = params[:find_by]
    if params_find_by == 'direction'
      @destinations = Destination.where(direction_code: params_direction)
      @destinations = @destinations.map { |dest| dest unless @prefixes.include?(dest.prefix) }.compact
      render(layout: false) && (return false)
    end

    if params_find_by == 'prefix'
      @dest = Destination.where(['prefix = SUBSTRING(?, 1, LENGTH(destinations.prefix))', params_direction]).
                          order('LENGTH(destinations.prefix) DESC').first if @phrase != ''
      @results = ''

      @direction, @results, @message = @dest.get_direction(service_id, @service.servicetype) if @dest
      render(layout: false)
    end
  end

  # @service in before filter
  def destination_prefixes
    params[:page].to_i > 0 ? @page = params[:page].to_i : @page = 1
    @per_page = Confline.get_value('Items_Per_Page').to_i
    @pos = []
    @neg = []
    params_direction = params[:direction]
    @direction = Direction.where(['code = ?', params_direction]).first
    unless @direction
      @message = _('Direction_not_found')
    end
    @flatrate_destinations = FlatrateDestination.includes(:destination).joins("LEFT JOIN destinations ON (flatrate_destinations.destination_id = destinations.id)").where(["destinations.direction_code = ? and service_id = ?", params_direction, params[:id]]).order("length(destinations.prefix)").all
    @destinations = []

    @flatrate_destinations.each { |dest|
      @dest = Destination.where(['prefix LIKE ?', dest.destination.prefix.to_s + '%'])
      dest.active.to_i == 1 ? @destinations += @dest : @destinations -= @dest
    }

    @total_pages = (@destinations.size.to_d / session[:items_per_page].to_d).ceil
    @destinations = @destinations[(@page - 1) * session[:items_per_page], session[:items_per_page]].to_a

    render(layout: 'layouts/mor_min')
  end

  # =============== Subscriptions groups =================
  def subscriptions
    @page_title, @page_icon = _('Subscriptions'), 'layers.png'
    @help_link =
      'http://wiki.kolmisoft.com/index.php/Subscriptions'
    @options = session[:subscriptions_list] || {}

    change_date
    search_params(params)
    page_params
    order_by = numbers_order_by(@options)
    @options[:fpage] = @fpage
    @options[:owner_id] = correct_owner_id
    @devices = Device.where(user_id: @options[:search][:s_user_id]).where.not(hide_from_user: '1').all if params[:s_user_id].to_i >= 0

    @subs = Subscription.find_by_search(@options,
                                           session[:items_per_page], order_by)

    session[:subscriptions_list] = @options
  end

  def search_params(params)
    clear_search if params[:clear]
    @options[:search] ||= {}
    @options[:search][:from] = session_from_datetime
    @options[:search][:till] = session_till_datetime
    %i(s_memo s_user s_user_id s_service s_service_id s_device).each do |key|
      param_key = params[key]
        @options[:show_clear] = true
        @options[:search][key] = param_key if params[key]
    end

    %i(until_canceled active).each do |key|
      param_key = params[key]
      @options[:search][key] = param_key.present? ? 1 : 0 if params[:search_pressed] == 'true'
    end

    clear_search if params[:clear]
  end

  def page_params
    subscriptions = Subscription.all_subscriptions(@options)
    page_number_params
    order_params
    order_by_params
    # page params
    @total_subscriptions_size = subscriptions.count
    session_items_per_page = session[:items_per_page]
    @total_pages = (@total_subscriptions_size.to_d / session_items_per_page.to_d).ceil
    total_pages_number = @total_pages.to_i
    @options[:page] = @total_pages if
      @options[:page].to_i > total_pages_number && total_pages_number > 0
    @page = @options[:page]
    @fpage = ((@options[:page] - 1) * session_items_per_page).to_i
  end

  def page_number_params
    params_page = params[:page]
    params_page ? @options[:page] =
      params_page.to_i : (@options[:page] = 1 unless @options[:page])
  end

  def numbers_order_by(options)
    order_by_option = options[:order_by].to_s.strip
    order_cols = %w(username active device_id service_id price added activation_start activation_end memo)
    order_by = order_cols.include?(order_by_option) ? order_by_option : 'id'

    if order_by != ''
      order_by << (options[:order_desc].to_i == 0 ? ' ASC' : ' DESC')
    end

    order_by
  end

  def clear_search
    @options[:show_clear] = false
    change_date_to_present
    %i(s_memo s_user s_user_id s_service s_service_id s_device until_canceled active).each do |key|
      @options[:search][key] = nil
    end
  end

  def page_number_params
    params_page = params[:page]
    params_page ? @options[:page] =
      params_page.to_i : (@options[:page] = 1 unless @options[:page])
  end

  def order_params
    order_desc = params[:order_desc]
    order_desc ? @options[:order_desc] =
    order_desc.to_i :
    (@options[:order_desc] = 0 unless @options[:order_desc])
  end

  def order_by_params
    order_by = params[:order_by]
    order_by ? @options[:order_by] =
    order_by.to_s :
    (@options[:order_by] = 'name' unless @options[:order_by])
  end

  # @user in before filter
  def subscriptions_list
    @page_title, @page_icon = _('Subscriptions'), 'layers.png'

    redirect_to(action: 'subscriptions') && (return false) if params[:id].to_i == 0

    if @user.try :is_accountant?
      flash[:notice] = _('Subscriptions_were_not_found')
      (redirect_to :root) && (return false)
    end

    @subs = @user.subscriptions(include: [:service])
  end

  def services_livesearch
    style = "width='177px' style='margin-left:20px;padding-left:6px;font-size:10px;font-weight: normal;'"
    wcard = params[:livesearch]

    if params[:empty_click] == 'true'
      render(text: "<tr><td id='-2' #{style}>#{_('Enter_value_here')}</td></tr>") && return
    end

    head(:ok) && return if wcard.blank?

    max = 20
    opt = params[:options]
    opt = {} if opt.blank?
    services, count = Service.seek_by_filter(User.find_by(id: corrected_user_id).try(:id), wcard, max)
    services.map! do |serv|
      price = opt[:show_price].to_i.zero? ? '' : ", #{_('Price')}: #{nice_number(serv[2])}"
      ["<tr><td usertype='#{serv[3]}' id='#{serv[0]}' #{style}>#{serv[1]}#{price}</td></tr>"]
    end

    if count > max
      services << ["<tr><td id='-2' #{style}>#{_('Found')} #{count - max} #{_('more')}</td></tr>"]
    elsif count.zero?
      services << ["<tr><td id='-2' #{style}>#{_('No_value_found')}</td></tr>"]
    end

    render(text: services.join) && return
  end

  # @services in before filter
  def subscription_new
    @page_title = _('New_subscription')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Subscriptions'
    @until_canceled = 1

    if @user.try(:is_accountant?)
      flash[:notice] = _('User_was_not_found')
      redirect_to(:root) && return
    end

    @sub = Subscription.new
    @sub.activation_start = @sub.activation_end = Time.now

    if Service.where(owner_id: correct_owner_id).count.zero?
      flash[:notice] = _('No_services_to_subscribe')
      redirect_to(action: :subscriptions_list, id: @user.id) && return
    end
  end

  def subscription_create
    attrs = [
        params[:services] || [],
        (params[:subscription] || {}).merge!(parse_activations),
        params.slice(:until_canceled, :no_expire)
      ]
    @until_canceled = params[:until_canceled].to_i
    error, @services = Subscription.bulk_create(*attrs, @user)
    user_id = params[:id]
    if error.blank?
      flash[:status] = _('Subscriptions_created')
      redirect_to(action: :subscriptions_list, id: user_id) && return
    else
      @sub = Subscription.new_placeholder(*attrs[1..2])
      flash[:notice] = "#{_('Subscriptions_not_created')}<br> * #{error}"
      render(action: :subscription_new, id: user_id) && return
    end
  end

  # @sub in before filter
  def subscription_edit
    @page_title = _('Edit')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/Subscriptions'

    # form cache
    session[:subscription_edit].try(:each) do |key, val|
      @sub[key.to_sym] = val if @sub.respond_to? key.to_sym
    end
    session.try(:delete, :subscription_edit)

    @user = @sub.user
    @services = Service.order('name ASC')
  end

  # @sub in before filter
  def subscription_update
    @until_canceled = params[:until_canceled].to_i
    activations_param_order_fix
    @service = @sub.service
    @sub.memo = params[:memo]
    @sub.discount_percent = params[:discount_percent].to_d
    @sub.no_expire = params[:no_expire].to_i unless @service.servicetype == 'dynamic_flat_rate'
    last_day_a = last_day_of_month(params[:activation_start][:year], params[:activation_start][:month]).to_i
    params[:activation_start][:day] = last_day_a if params[:activation_start][:day].to_i > last_day_a.to_i

    activation_end = nil
    if (@until_canceled == 0) && !['one_time_fee', 'dynamic_flat_rate'].include?(@service.servicetype)
      if params[:activation_end].blank?
        redirect_to action: 'subscription_edit', id: @sub.id and return false
      else
        last_day_b = last_day_of_month(params[:activation_end][:year], params[:activation_end][:month]).to_i
        params[:activation_end][:day] = last_day_b if params[:activation_end][:day].to_i > last_day_b.to_i
        activation_end   = user_time_from_params(*params['activation_end'].values)
      end
    end

    activation_start = user_time_from_params(*params['activation_start'].values)

    case @service.servicetype
      when 'flat_rate'
        activation_start = activation_start.beginning_of_month.change(hour: 0, min: 0, sec: 0)
        activation_end = activation_end.end_of_month.change(hour: 23, min: 59, sec: 59) unless @until_canceled == 1
    end

    @sub.assign_attributes(activation_start: activation_start, activation_end: activation_end) unless @service.servicetype == 'dynamic_flat_rate'

    if @sub.save
      flash[:status] = _('Subscription_updated')
      if @back.to_s == 'subscriptions'
        redirect_to action: 'subscriptions', s_memo: @search_memo, s_service: @search_service, s_user: @search_user, s_device: @search_device, s_date_from: @search_date_from, s_date_till: @search_date_till, page: @page
      else
        redirect_to action: 'subscriptions_list', id: @sub.user.id
      end
    else
      flash_errors_for(_('subscription_not_updated'), @sub)
      redirect_to action: 'subscription_edit', id: @sub.id, back: @back.to_s, s_memo: @search_memo, s_service: @search_service, s_user: @search_user, s_device: @search_device, s_date_from: @search_date_from, s_date_till: @search_date_till, page: @page
      session[:subscription_edit] = @sub.edit_hash
    end
  end

  def subscription_confirm_destroy
    @page_title = _('Subscriptions')
    @page_icon = 'delete.png'
    @user = @sub.user
    unless @user
      flash[:notice] = _('User_not_found')
      redirect_to action: 'subscriptions' and return false
    end
  end

  def subscription_destroy
    @sub, notice = Subscription.get_subscription(params[:id])
    unless notice.blank?
      flash[:notice] = notice
      if notice == _('Subscription_not_found')
        redirect_to action: 'subscriptions' and return false
      else
        (redirect_to :root) && (return false)
      end
    end

    status = @sub.delete_by_option(params[:delete], current_user_id)
    unless status.blank?
      flash[:status] = status
      @sub.destroy unless status == _('Subscription_disabled')
    end

    if @back.to_s == 'subscriptions'
      redirect_to action: 'subscriptions', s_memo: @search_memo, s_service: @search_service, s_user: @search_user, s_device: @search_device, s_date_from: @search_date_from, s_date_till: @search_date_till, page: @page
    else
      redirect_to action: 'subscriptions_list', id: @sub.user.id
    end
  end

  def user_subscriptions
    @page_title = _('Subscriptions')
    @page_icon = 'layers.png'

    unless user? or reseller?
      dont_be_so_smart
      (redirect_to :root) && (return false)
    end

    @user = User.where(id: session[:user_id]).first
    @subs = @user.subscriptions(:include => [:service])
  end

  def get_destination_group_prefixes
    return unless request.xhr? && params[:id].present?
    destinations = Destination.where(destinationgroup_id: params[:id])
    render json: {
      count: destinations.size,
      prefixes: destinations.map(&:prefix)
    }
  end

  private

  def find_service
    @service = Service.where(['id = ? AND owner_id = ? ', params[:id], correct_owner_id]).first
    unless @service
      flash[:notice] = _('Service_was_not_found')
      (redirect_to :root) && (return false)
    end
  end

  def find_user
    @user = User.includes([:subscriptions]).where(['users.id = ? AND users.owner_id = ?', params[:id], correct_owner_id]).first
    unless @user
      flash[:notice] = _('User_Was_Not_Found')
      (redirect_to :root) && (return false)
    end
  end

  def find_subscription
    @sub = Subscription.includes(:user, :service).where(['subscriptions.id = ? ', params[:id]]).first
    service = @sub.try(:service)
    if !(@sub && service && service.owner_id == correct_owner_id)
      flash[:notice] = _('Subscription_not_found')
      (redirect_to :root) && (return false)
    end
  end

  def set_instances_from_params
    page = params[:page]
    back = params[:back]
    s_user = params[:s_user]
    s_service = params[:s_service_id]
    device_id = params[:device_id]
    s_memo = params[:s_memo]
    s_date_from = params[:s_date_from]
    s_date_till = params[:s_date_till]

    @page = page if page
    @back = back if back
    @search_user = s_user if s_user
    @search_service = s_service if s_service
    @search_device = device_id if device_id
    @search_memo = s_memo if s_memo
    @search_date_from = s_date_from if s_date_from
    @search_date_till = s_date_till if s_date_till
  end

  def activations_param_order_fix
    activation_start, activation_end = params[:activation_start], params[:activation_end]
    params[:activation_start] = {
      year: activation_start[:year].to_s,
      month: activation_start[:month].to_s,
      day: activation_start[:day].to_s,
      hour: activation_start[:hour].to_s,
      minute: activation_start[:minute].to_s
    }
    if activation_end.present?
      params[:activation_end] = {
        year: activation_end[:year].to_s,
        month: activation_end[:month].to_s,
        day: activation_end[:day].to_s,
        hour: activation_end[:hour].to_s,
        minute: activation_end[:minute].to_s
      }
    end
  end

  def services_update_params_fix
    # protection from fake forms
    params[:service][:servicetype] = @service.servicetype

    if accountant? && !accountant_can_write?('see_financial_data')
      params[:service].delete(:price)
      params[:service].delete(:selfcost_price)
    end
    %w[, ;].each do |symbol|
      params[:service][:price] = params[:service][:price].to_s.gsub(symbol, '.')
      params[:service][:selfcost_price] = params[:service][:selfcost_price].to_s.gsub(symbol, '.')
    end
  end

  def parse_activations
    s_sorted = sort_date_correctly(params[:activation_start])
    e_sorted = sort_date_correctly(params[:activation_end])
    {
      activation_start: user_time_from_params(*s_sorted),
      activation_end: params[:until_canceled].to_i.zero? ? user_time_from_params(*e_sorted) : nil
    }
  end

  # metaprogramming
  %w[services dropdown_services].each do |attr|
    define_method :"find_#{attr}" do
      value = Service.where(['services.owner_id = ?', correct_owner_id]).order('name ASC')
      instance_variable_set("@#{attr}", value)
    end
  end
end
