# MOR aggregate templates controller.
class AggregateTemplatesController < ApplicationController

  layout 'callc'

  before_action :check_localization
  before_action :authorize
  before_action :find_template, only: %i[destroy edit update]
  before_action :set_attributes, only: %i[create update]
  before_action :check_post_method, only: %i[create update]
  before_action :access_denied, only: %i[index new edit update destroy create], if: -> { !(admin? || accountant?) }
  acc_stats_view = [:index]
  acc_stats_read = [:new, :destroy, :update, :create]
  before_action(only: acc_stats_view) { |method|
    allow_read, allow_edit = method.check_read_write_permission(
        acc_stats_view, [], {role: 'accountant', right: :acc_statistics}
    )
    method.instance_variable_set :@allow_read, allow_read
    method.instance_variable_set :@allow_edit, allow_edit
    true
  }

  def index
    @page_title = _('Aggregate_Templates')
    @page_icon = 'excel.png'

    @templates = AggregateTemplate.where(user_id: current_user_id)
  end

  def new
    @page_title = _('New_Aggregate_Template')
    @page_icon = 'add.png'
    @template = AggregateTemplate.new
    prepare_options_hash
    set_global_options
    set_default_options unless returned?
  end

  def edit
    @page_title = _('Edit_Aggregate_Template')
    @page_icon = 'edit.png'
    prepare_options_hash
    set_global_options
  end

  def destroy
    safe_destroy
    redirect_to(action: :index) && (return false)
  end

  def update
    @template.update(@attributes)
    safe_save 'updated' do
      redirect_to(action: :edit, id: @template.id, params: @attributes) && (return false)
    end
    redirect_to(action: :index) && (return false)
  end

  def create
    @template = AggregateTemplate.new(@attributes)
    safe_save 'created' do
      redirect_to(action: :new, params: @attributes) && (return false)
    end
    redirect_to(action: :index) && (return false)
  end

  def ajax_create_template
    return unless request.xhr?
    AggregateTemplate.create(slice_params)
  end

  def ajax_get_template
    return unless request.xhr?
    @options = {}
    responses = if params[:id].to_i > 0
                  AggregateTemplate.where(id: params[:id]).first
                else
                  set_default_options
                  @options
                end
    render json: {data: responses}
  end

  private

  def find_template
    @template = AggregateTemplate.where(id: params[:id], user_id: current_user_id).first
    return if @template
    flash[:notice] = _('Template_was_not_found')
    redirect_to(action: :index) && (return false)
  end

  def prepare_options_hash
    if returned?
      @options = params
    else
      @options = @template.to_hash
    end
  end

  def set_global_options
    @terminators = current_user.load_terminators
    @providers = Provider.assigned_providers(current_user).order(:name)
    @options.merge!(
      devices: @options[:s_originator_id].to_i > 0 ? Device.where(user_id: @options[:s_originator_id]).where.not(device_type: 'FAX', hide_from_user: 1) : []
    )
  end

  def slice_params
    attributes = params.slice(
      *(
        AggregateTemplate.text_inputs.map(&:to_sym) +
        AggregateTemplate.checkboxes.map(&:to_sym) +
        AggregateTemplate.radio_buttons.map(&:to_sym)
       )
    )
    attributes.merge!(user_id: current_user_id)
    attributes.merge!(name: params[:name])
    attributes
  end

  def merge_default_attributes(attributes)
    hidden_options = {}
    AggregateTemplate.checkboxes.each { |var| hidden_options[var.to_sym] = nil }
    hidden_options.merge!(attributes)
    hidden_options
  end

  def set_default_options
    @options.merge!(
      originator: '', originator_id: '-1', terminator: '', destination_group: '', dst: '',
      provider: '', src: '', s_device: '', devices: [], from_user_perspective: 0, answered_calls: 1,
      use_real_billsec: 0, dst_group: '', s_duration: '', s_originator: '', s_originator_id: '-1'
    )
    agg_default_columns
  end

  def agg_default_columns
    checkboxes = %i[price_orig_show price_term_show billed_time_orig_show billed_time_term_show
                    duration_show acd_show calls_answered_show asr_show calls_total_show group_by_user
                    group_by_device group_by_terminator group_by_provider group_by_dst_group group_by_dst
                    group_by_day group_by_hour group_by_user_rate profit_show
                   ]

    checkboxes.each do |check|
      @options[check] = %i[group_by_device group_by_provider group_by_dst group_by_hour group_by_day group_by_user_rate profit_show].member?(check) ? 0 : 1
    end
    @options[:price_orig_show], @options[:price_orig_show] = [0, 0] unless can_see_finances?
  end

  def safe_save(action_name)
    if @template.save
      flash[:status] = _("Aggregate_Template_successfully_#{action_name}")
    else
      flash_errors_for(_("Aggregate_Template_was_not_#{action_name}"), @template)
      @attributes.merge!(returned: 1)
      yield
    end
  end

  def returned?
    params[:returned].to_i == 1
  end

  def set_attributes
    @attributes = merge_default_attributes(slice_params)
  end

  def safe_destroy
    if @template.destroy
      flash[:status] = _('Aggregate_Template_successfully_deleted')
    else
      flash_errors_for(_('Aggregate_Template_was_not_deleted'), @template)
    end
  end
end