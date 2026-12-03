# -*- encoding : utf-8 -*-
# MOR Interactive Voice Response time periods managing.
class IvrTimePeriodsController < ApplicationController

  layout 'callc'
  before_action :check_post_method, only: [:destroy, :create, :update]
  before_action :check_localization
  before_action :authorize

  before_action :find_ivr_time_periods, only: [:destroy, :edit, :update]
  before_action :check_reseller
  before_action :check_pbx_addon

  before_action :acc_can_read?, if: :accountant?
  before_action :acc_can_write?, if: :accountant?, only: %i[new create update destroy]

  def index
    @page_title = _('IVR_Timeperiods')
    @page_icon = 'play.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/IVR_system#Time_Periods'

    # order
    session[:ivr_timeperiods_order_by_options] ? @options = session[:ivr_timeperiods_order_by_options] : @options = {}

    @options[:page] = params[:page]  if params[:page].present?

    params[:order_by] ? @options[:order_by] = params[:order_by].to_s : (@options[:order_by] ?  @options[:order_by]  : @options[:order_by] = 'name')
    params[:order_desc] ? @options[:order_desc] = params[:order_desc].to_i : (@options[:order_desc] ? @options[:order_desc] : @options[:order_desc] = 0)

    order_by = IvrTimeperiod.ivr_timeperiods_order_by(params, @options)

    # page params
    current_user.id = current_user.correct_id
    @ivr_timeperiods_size = current_user.ivr_timeperiods.size
    @fpage, @total_pages, @options = Application.pages_validator(session, @options, @ivr_timeperiods_size)
    @page = @options[:page]

    @ivr_timeperiod =  current_user.ivr_timeperiods.order(order_by).limit("#{@fpage}, #{session[:items_per_page].to_i}").all

    session[:ivr_timeperiods_order_by_options] = @options
  end

  def new
    @page_title = _('New_IVR_Timeperiod')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/IVR_system#Time_Periods'
  end

  def create
    @page_title = _('New_IVR_Timeperiod')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/IVR_system#Time_Periods'
    @period = IvrTimeperiod.new(params[:period])
    @period.update_by(params)

    if params[:period][:name] && params[:period][:name].size > 0
      if @period.save
        flash[:status] = _('Timeperiod_Created')
      else
        flash[:notice] = _('Error_While_Creating_Timeperiod')
      end
    else
      flash[:notice] = _('Cannot_Create_Timeperdiod_Without_Name')
      render(action: :new) && (return false)
    end
    redirect_to action: :index
  end

  def destroy
    current_user.id = current_user.correct_id
    if current_user.dialplans.where("dptype = 'ivr' and (data1= ? or data3 = ? or data5 = ?)", @period.id, @period.id, @period.id).first || !@period.destroy
      flash[:notice] = _('IVR_Timeperiod_Is_In_Use')
    else
      flash[:status] = _('IVR_Timeperiod_Deleted')
    end
    redirect_to action: :index
  end

  def edit

    @page_title = _('Edit_IVR_Timeperiod')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/IVR_system#Time_Periods'

    @start_date = {}
    @end_date = {}

    @start_date['month'] = @period.start_month
    @start_date['day'] = @period.start_day
    @end_date['month'] = @period.end_month
    @end_date['day'] = @period.end_day
  end

  def update
    @period.update_by(params)
    if params[:period] && params[:period][:name].present?
      if @period.save
        renew_callflows(@period.callflows.pluck(:device_id))
        flash[:status] = _('Timeperiod_Updated')
        critical_update(@period)
        redirect_to action: :index
      else
        flash[:notice] = _('Error_While_Creating_Timeperiod')
        render :edit
      end
    else
      flash[:notice] = _('Cannot_Create_Timeperdiod_Without_Name')
      render :edit
    end

  end

  private

  def find_ivr_time_periods
    current_user.id = current_user.correct_id
    @period = current_user.ivr_timeperiods.where(['id = ?', params[:id]]).first
    unless @period
      flash[:notice] = _('IVR_Timeperiod_Not_Found')
      redirect_to(action: :index) && (return false)
    end
  end

  # Is called when some value is changed and there is need to regenerate coresponding extlines.
  # +object+ - IvrAction, IvrBlock, IvrExtension, IvrTimeperiod and of those objects are accepted as params. Finds IvrBlock and regenerates Extlines for this block.
  #

  def critical_update(object)
    plans = current_user.dialplans.where(["dptype = 'ivr' and (data1 = ? or data3 = ? or data5 = ?)", object.id, object.id, object.id])
    for plan in plans do
      plan.regenerate_ivr_dialplan
    end

  end

  def check_reseller
    if reseller? and current_user.own_providers.to_i == 0
      dont_be_so_smart
      redirect_to :root
    end
  end

  def check_pbx_addon
    if !pbx_active?
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      (redirect_to :root) && (return false)
    end
  end

  # Renews call flow extension lines when needed
  # +device_ids+:: list of device ids that need to be updated
  def renew_callflows(device_ids)
    device_ids.each.each { |id| configure_extensions(id, current_user: current_user) }
  end

  def acc_can_read?
    return if accountant_can_read?('manage_ivr')
    not_authorized
  end

  def acc_can_write?
    return if accountant_can_write?('manage_ivr')
    not_authorized
  end
end
