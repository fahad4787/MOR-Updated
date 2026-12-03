# -*- encoding : utf-8 -*-
# MOR Quality Routing
class QualityRoutingsController < ApplicationController
  include UniversalHelpers
  layout 'callc'

  before_action :access_denied, unless: -> { admin? }
  before_action :not_authorized, unless: -> { ar_active? }
  before_action :check_post_method, only: [:create, :update, :destroy]
  before_action :check_localization
  before_action :find_quality_routing, only: [:edit, :update, :destroy]
  before_action :stats_remember, only: [:stats]
  before_action :find_stats_data, only: [:stats]
  before_action :check_xhr, only: [:valid_formula, :has_price]

  def list
    @page_title = _('Quality_Routing')
    @page_icon = 'arrow_switch.png'

    @qrs = QualityRouting.list_with_used
  end

  def new
    @page_title = _('New_Quality_Routing')
    @page_icon = 'add.png'

    @qr = QualityRouting.new
  end

  def create
    @page_title = _('New_Quality_Routing')
    @page_icon = 'add.png'

    @qr = QualityRouting.new(permitted_params.merge(user_id: corrected_user_id))
    if @qr.save
      flash[:status] = _('Quality_Routing_created')
      redirect_to action: :list
    else
      flash_errors_for(_('Quality_Routing_not_created'), @qr)
      render :new
    end
  end

  def edit
    @page_title = _('Quality_Routing_Edit')
    @page_icon = 'edit.png'
  end

  def update
    @page_title = _('Quality_Routing_Edit')
    @page_icon = 'edit.png'

    if @qr.update(permitted_params)
      flash[:status] = _('Quality_Routing_updated')
      redirect_to action: :list
    else
      flash_errors_for(_('Quality_Routing_not_updated'), @qr)
      render :edit
    end
  end

  def destroy
    if @qr.destroy
      flash[:status] = _('Quality_Routing_deleted')
    else
      flash_errors_for(_('Quality_Routing_not_deleted'), @qr)
    end

    redirect_to action: :list
  end

  def stats
    @page_title = _('Quality_Routing_Statistics')
    @page_icon = 'arrow_switch.png'

    @server_id = @search[:server_id]
    @lcr_id = @search[:lcr_id]
    @qr_id = @search[:qr_id]
    @qr = QualityRouting.find_by(id: @qr_id, user_id: corrected_user_id)
    @dst = @qr.try(:formula_has_price?) ? @search[:dst].to_s.strip : ''

    @data = {options: default_formatting_options(current_user)}

    if request.xhr?
      render json: @server_id && @lcr_id && @qr_id ? make_json(QualityRouting.stats(@server_id, @lcr_id, @qr_id, @dst)) : []
    end
  end

  def valid_formula
    render text: QualityRouting.new(formula: params[:formula]).valid_attribute?(:formula)
  end

  def has_price
    qr = QualityRouting.find_by(id: params[:id], user_id: corrected_user_id)
    return render nothing: true, status: 404 unless qr.present?
    render json: {show_dst: qr.formula_has_price?, formula: qr.formula}, status: 200
  end

  private

  def permitted_params
    params.require(:quality_routing).permit(QualityRouting.writable_attrs)
  end

  def find_quality_routing
    @qr = QualityRouting.where(id: params[:id], user_id: corrected_user_id).first
    if @qr.blank?
      flash[:notice] = _('Quality_Routing_was_not_found')
      redirect_to action: :list
    end
  end

  def make_json(qr_stats)
    providers = []
    qr_stats.each do |provider|
      provider_obj = Provider.find_by(id: provider[0])
      exrate = Currency.count_exchange_rate(session[:default_currency], session[:show_currency])
      providers << {
          provider_id: provider_obj.id, provider: provider_obj.name, total_calls: provider[1],
          answered_calls: provider[2], total_failed: provider[3], total_billsec: provider[4],
          asr: provider[5], acd: provider[6],
          result: provider[7], price: (provider[8].to_d * exrate)
      } if provider_obj.present?
    end
    providers.to_json
  end

  def stats_remember
    return @search = session[:qr_stats_options] = {} if params[:clear].present?

    @search = if params[:search_pressed] == 'true'
                {server_id: params[:server_id], lcr_id: params[:lcr_id], qr_id: params[:qr_id], dst: params[:dst]}
              else
                session[:qr_stats_options] || {}
              end

    session[:qr_stats_options] = @search
  end

  def find_stats_data
    @servers = Server.where(server_type: 'asterisk').order(:id)
    @lcrs = Lcr.where(user_id: corrected_user_id).order(:name)
    @qrs = QualityRouting.where(user_id: corrected_user_id).order(:name)
    if @servers.blank? || @lcrs.blank? || @qrs.blank?
      flash[:notice] = _('Make_sure_you_have_Server_LCR_and_QR')
      redirect_to action: :list
    end
  end
end
