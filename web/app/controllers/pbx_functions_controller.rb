# -*- encoding : utf-8 -*-
# Private Branch Exchange Functions Addon.
class PbxFunctionsController < ApplicationController

  require 'yaml'
  layout 'callc'
  before_action :authorize
  before_action :check_post_method, only:
    [:destroy, :create, :update, :set_allow, :pbx_pool_destroy,
     :pbx_pool_create, :pbx_pool_update]
  before_action :access_denied, only:
    [:pbx_pools_list, :pbx_pool_new, :pbx_pool_create, :pbx_pool_edit,
     :pbx_pool_update, :pbx_pool_users, :pbx_pool_destroy],
                 if: -> { !(admin? || reseller? || accountant?) }
  before_action :check_localization
  before_action :find_pbx_function, only: [:edit, :update, :set_allow]
  before_action :check_pbx_addon, only: [:edit, :list]
  # before_action :find_pbx_number, only: [:pbx_pool_destroy]

  pbx_pool_read = [:pbx_pools_list, :pbx_pool_new, :pbx_pool_create,
                   :pbx_pool_edit, :pbx_pool_update, :pbx_pool_users,
                   :pbx_pool_destroy]

  before_action(only: pbx_pool_read) { |method|
    allow_read, allow_edit = method.check_read_write_permission(pbx_pool_read, [], { role: 'reseller', right: :res_pbx_functions, ignore: true })
    method.instance_variable_set(:@allow_pbx_pool_read, allow_read)
    method.instance_variable_set(:@allow_pbx_pool_edit, allow_edit)
    true
  }

  before_action :find_pbx_pool, only:
    %i(pbx_pool_edit pbx_pool_update pbx_pool_destroy pbx_pool_users extensions)
  before_action -> { accountant_access_check(%w[pbx_pools_list pbx_pool_edit pbx_pool_users extensions], %w[pbx_pool_new pbx_pool_create update destroy edit], 'manage_pbx_pools') }
  before_action -> { accountant_access_check(%w[list], %w[set_allow], 'manage_pbx_functions') }
  def list
    @page_title = _('Pbx_functions')
    @pbx_functions = Pbxfunction.order('pf_type ASC')
  end

  def edit
    @page_title = _('Pbx_functions_edit')
  end

  def update
    @pbx_function.update(params[:pbx_function])
    @pbx_function.save ? flash[:status] = _('Pbx_function_updated') :
      flash[:notice] = _('Pbx_function_not_updated')
    redirect_to(action: :list) && (return false)
  end

  def set_allow
    @pbx_function.allow_resellers =
      @pbx_function.allow_resellers.to_i == 1 ? 0 : 1
    @pbx_function.save ? flash[:status] = _('Pbx_function_updated') :
      flash[:notice] = _('Pbx_function_not_updated')
    redirect_to(action: :list) && (return false)
  end

  def pbx_pools_list
    @page_title = _('Pbx_pools')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Pools'

    # Ordering
    session_pbx_pools = session[:pbx_pools_order_by_options]
    @options = session_pbx_pools ? session_pbx_pools : {}
    page_params
    order_by = PbxPool.pbx_pools_order_by(params, @options)

    # Pagination
    current_user_id = current_user.id
    @pbx_pools_size = PbxPool.where(owner_id: corrected_user_id).count
    @options[:page] = @options[:page].to_i < 1 ? 1 : @options[:page].to_i
    session_items_per_page = session[:items_per_page]
    @total_pages = (@pbx_pools_size.to_d / session_items_per_page.to_d).ceil
    total_pages_number = @total_pages.to_i
    @options[:page] = @total_pages if
      @options[:page].to_i > total_pages_number && total_pages_number > 0
    @page = @options[:page]
    @fpage = ((@options[:page] - 1) * session_items_per_page).to_i

    @pbx_pools = PbxPool.select('pbx_pools.*, COUNT(users.id) AS user_count')
                 .where(owner_id: corrected_user_id)
                 .joins('LEFT JOIN users ON (pbx_pools.id = users.pbx_pool_id)')
                 .group('pbx_pools.id').order(order_by)
                 .limit("#{@fpage}, #{session_items_per_page.to_i}").all
    # atkomentuoti, kai bus sukurtas numbers pridejimas ir istrinti
    # virs esancia eilute
    # @pbx_pools = PbxPool.select("pbx_pools.*, COUNT(users.id)
    #              AS user_count, COUNT(n.id) AS num")
    #              .where(owner_id: current_user.id)
    #              .order(order_by)
    #              .joins('LEFT JOIN users
    #              ON (pbx_pools.id = users.pbx_pool_id)')
    #              .joins("LEFT JOIN pbx_numbers n
    #              ON (n.pbx_pool_id = pbx_pools.id)")
    #              .group("pbx_pools.id")
    #              .order(order_by)

    session[:pbx_pools_order_by_options] = @options
  end

  def page_params
    page_number_params
    order_params
    order_by_params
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
    (@options[:order_desc] ? @options[:order_desc] : @options[:order_desc] = 0)
  end

  def order_by_params
    order_by = params[:order_by]
    order_by ? @options[:order_by] =
    order_by.to_s :
    (@options[:order_by] ? @options[:order_by] : @options[:order_by] = 'id')
  end

  def pbx_pool_new
    @page_title = _('pbx_pool_new')
    @page_icon = 'add.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Pools'

    @pbx_pool = PbxPool.new
  end

  def pbx_pool_create
    pbx_pool_new
    params[:pbx_pool].update(owner_id: corrected_user_id) unless params[:pbx_pool].blank?
    @pbx_pool.assign_attributes(params[:pbx_pool])

    if @pbx_pool.save
      flash[:status] = _('pbx_pool_successfully_created')
      redirect_to(action: :pbx_pools_list)
    else
      flash_errors_for(_('pbx_pool_not_created'), @pbx_pool)
      render :pbx_pool_new
    end
  end

  def pbx_pool_edit
    @page_title = _('pbx_pool_edit')
    @page_icon = 'edit.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Pools'
  end

  def pbx_pool_update
    pbx_pool_edit
    @pbx_pool.assign_attributes(params[:pbx_pool])

    if @pbx_pool.save
      flash[:status] = _('pbx_pool_successfully_updated')
      redirect_to(action: :pbx_pools_list)
    else
      flash_errors_for(_('pbx_pool_not_updated'), @pbx_pool)
      render :pbx_pool_edit
    end
  end

  def pbx_pool_destroy
    @pbx_pool.destroy ? flash[:status] = _('pbx_pool_successfully_deleted') :
      flash_errors_for(_('pbx_pool_not_deleted'), @pbx_pool)
    redirect_to(action: :pbx_pools_list) && (return false)
  end

  def pbx_pool_users
    @page_title = _('pbx_pool_users')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Pools'
    params_page = params[:page]
    @options = {page: 1, total_pages: 0}
    @options[:page] = params_page.to_i if params_page.present?
    total = @pbx_pool.users.count
    items_per_page = session[:items_per_page]
    fpage, @options[:total_pages], @options = Application.pages_validator(session, @options, total)
    @pbx_pool_users = @pbx_pool.users.select("users.*, #{SqlExport.nice_user_sql}")
                      .limit("#{fpage}, #{items_per_page.to_i}")
                      .order('nice_user')
    @users = User.where(owner_id: current_user.id, usertype: 'user', pbx_pool_id: 0).all
  end

  def extensions
    @page_title = _('Extensions')
    @page_icon = 'details.png'
    @help_link = 'http://wiki.kolmisoft.com/index.php/PBX_Pools'

    @options = pagination_opts(@pbx_pool.numbers_count).merge(sort_opts)
    @extensions = @pbx_pool.extensions(@options)
  end

  private

  def pagination_opts(items_count)
    page, total_pages, options =
      Application.pages_validator(
        session, {page: (params[:page] || 1).to_i}, items_count
      )

    options.merge(
      fpage: page, total_pages: total_pages,
      page_size: session[:items_per_page].to_i
    )
  end

  def sort_opts
    order_by = params[:order_by].to_s

    if order_by != 'extension'
      session[:pbx_extensions_sort] || {order_by: 'extension', order_desc: 0}
    else
      session[:pbx_extensions_sort] = {
        order_by: order_by,
        order_desc: params[:order_desc].to_i
      }
    end
  end

  def find_pbx_function
    @pbx_function = Pbxfunction.where(id: params[:id]).first
    unless @pbx_function
      flash[:notice] = _('Pbx_functions_was_not_found')
      redirect_to(controller: :pbx_functions, action: :pbx_functions) && (return false)
    end
  end

  def check_pbx_addon
    unless pbx_active?
      flash[:notice] = _('You_are_not_authorized_to_view_this_page')
      (redirect_to :root) && (return false)
    end
  end

  def find_pbx_pool
    @pbx_pool = PbxPool.where(id: params[:id], owner_id: corrected_user_id).first
    unless @pbx_pool
      flash[:notice] = _('pbx_pool_was_not_found')
      redirect_to(action: :pbx_pools_list) && (return false)
    end
  end
end
