# M2 CDR Dispute
class CdrDisputesController < ApplicationController
  layout 'callc'

  before_action :set_help_link
  before_action :authorize, :check_localization
  before_action :access_denied, unless: -> { admin? || accountant? }
  before_action :find_dispute, only: %i[report detailed_report edit update destroy]
  before_action :formatting_options, only: %i[report detailed_report]
  before_action :form_lists, only: %i[new edit create update]
  before_action :allow_waiting, only: %i[edit update proceed_to_import]
  before_action :allow_completed, only: %i[report detailed_report]
  before_action :check_xhr, only: %i[compute_exchange_rate template_data]
  before_action :check_post_method, only: %i[create update]
  before_action :disputes_available, only: %i[new create proceed_to_import]
  before_action -> { accountant_access_check(%w[list], '', 'manage_disputes') }, only: :list
  before_action -> { accountant_access_check('', %w[new edit destroy], 'manage_disputes') }, only: [:new, :edit, :destroy]

  def list
    @page_title = _('CDR_Disputes_List')
    @page_icon = 'view.png'
    @disputes = Dispute.order('id DESC')
  end

  def new
    @page_title = _('New_CDR_Dispute')
    @page_icon = 'edit.png'
    @dispute = Dispute.new
  end

  def create
    @page_title = _('New_CDR_Dispute')
    @page_icon = 'edit.png'
    @dispute = Dispute.new(permitted_params)
    set_periods
    if @dispute.save
      flash[:status] = _('Dispute_created')
      to_import
    else
      flash_errors_for(_('Dispute_not_created'), @dispute)
      render :new
    end
  end

  def edit
    @page_title = _('Edit_CDR_Dispute')
    @page_icon = 'edit.png'
  end

  def update
    @page_title = _('Edit_CDR_Dispute')
    @page_icon = 'edit.png'
    set_periods
    if @dispute.update(permitted_params)
      flash[:status] = _('Dispute_updated')
      redirect_to(action: :list) && (return false)
    else
      flash_errors_for(_('Dispute_not_updated'), @dispute)
      render :edit
    end
  end

  def destroy
    # Disputed CDRs are drestroyed alongside
    if @dispute.destroy
      flash[:status] = _('Dispute_deleted')
    else
      flash[:notice] = _('Dispute_not_deleted')
    end
    redirect_to(action: :list) && (return false)
  end

  # CDR dispute report aggregated by mismatch type
  def report
    @page_title = _('CDR_Dispute_Report')
    @page_icon = 'chart_bar.png'

    compose_messages
    @dispute_groups ||= @dispute.report(@formatting)
  end

  # Detailed CDR dispute report. Shows all disputes
  def detailed_report
    @page_title = _('CDR_Dispute_Detailed_Report')
    @page_icon = 'chart_bar.png'
    set_options
    @disputed_cdrs, @total_pages = @dispute.detailed_report(
      @options.merge(@formatting)
    )
  end

  # Ajax services for exchange rate and template data
  def compute_exchange_rate
    curr = Currency.find_by(id: params[:currency_id])
    return render text: 1.0 if curr.blank?

    render text: Currency.count_exchange_rate(
      curr.name, session[:default_currency]
    ).round(6)
  end

  def template_data
    render json: DisputeTemplate.find_by(id: params[:template_id])
  end

  def proceed_to_import
    to_import
  end

  protected

  def set_help_link
    @help_link = 'http://wiki.kolmisoft.com/index.php/CDR_Disputes'
  end

  # Check messages from the script
  def compose_messages
    flash[:notice] ||=
      case @dispute.message.to_i
        when 1 then _('Could_not_retrieve_Local_CDRs')
        when 2 then _('Could_not_retrieve_External_CDRs')
        when 3 then _('Could_not_find_time_shift')
      end
  end

  # Reject if disputes is in progress or complated
  def allow_waiting
    find_dispute
    return if @dispute.waiting?
    flash[:notice] = _('Cannot_edit_Dispute')
    redirect_to(action: :list) && (return false)
  end

  # In progress or complated disputes cannot be edited
  def allow_completed
    find_dispute
    return if @dispute.completed?
    flash[:notice] = _('Dispute_is_not_yet_complated')
    redirect_to(action: :list) && (return false)
  end

  # Redirects to CDR import
  # A dispute compares imported provider CDRs with ours in a background task (task 8), which
  # the new system does not run yet: refuse before anything is created.
  def disputes_available
    return if BackgroundTask.available?(8)
    flash[:notice] = _('Background_task_not_available')
    redirect_to(action: :list) && (return false)
  end

  def to_import
    flash[:dispute_id_cdr_import] = @dispute.id
    redirect_to(controller: :cdr, action: :import_csv, step: 0, dispute: 1) && (return false)
  end

  # Mass assignment protection
  def permitted_params
    params[:dispute][:user_id] =
      if params[:dispute][:direction].to_i.zero?
        params[:s_user_id]
      else
        params[:s_provider_id]
      end

    params.require(:dispute)
    .permit(
        :direction, :dispute_template_id, :billsec_tolerance, :user_id, :cost_tolerance, :cmp_last_src_digits,
        :cmp_last_dst_digits, :currency_id, :exchange_rate, :template_name, :new_template, :check_only_answered_calls,
        :compare_by_calls_calculated_answer_time
    )
  end

  # Sets period_start and period_end for a dispute
  def set_periods
    @dispute.period_start = params[:s_from]
    @dispute.period_end = params[:s_till]
  end

  # Initializes data used in a form
  def form_lists
    @currencies = Currency.all.map { |curr| [curr.name, curr.id] }
    @providers = Provider.where(hidden: 0).order(:name).map { |pro| [pro.name, pro.id] }
    @templates = [[_('None'), '']]
    @templates += DisputeTemplate.order(:name).map { |tpl| [tpl.name, tpl.id] }
  end

  # Sets options for filtering, sorting, paging,
  #   and session persistence
  def set_options
    # Clears search if needed
    clear_search = params[:clear].present?
    session[:detailed_report_filters] = {} if clear_search
    @options = session[:detailed_report_filters] || {}

    # Updates the page params
    page_params

    if !clear_search && params[:search_on]
      @options.merge!(params.slice('src', 'dst', 'code'))
              .symbolize_keys!
    end

    # Renews the session values
    session[:detailed_report_filters] = @options
  end

  # Sets the paging and sorting settings
  def page_params
    # Update the sort and page information
    @options.merge!(params.slice('order_by', 'order_desc', 'page'))
            .symbolize_keys!
    # Save the sort information for the headers (needs to be in params)
    params.merge! @options.slice(:order_by, :order_desc)
  end

  def find_dispute
    @dispute ||= Dispute.find_by(id: params[:id])
    return unless @dispute.blank?

    flash[:notice] = _('CDR_Dispute_was_not_found')
    redirect_to(action: :list) && (return false)
  end

  def formatting_options
    @formatting ||= {
      time_format: Confline.get('time_format').try(:value) || '%M:%S',
      date_format: Confline.get('Date_format').try(:value) || '%Y-%m-%d %H:%M:%S',
      s_curr: session[:show_currency],
      d_curr: session[:default_currency],
      page_size: session[:items_per_page].to_i
    }
  end
end
