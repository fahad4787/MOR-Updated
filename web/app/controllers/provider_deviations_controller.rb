# -*- encoding : utf-8 -*-

# MOR Provider Deviations controller. Part of a Monitorings Addon.
class ProviderDeviationsController < ApplicationController
  layout 'callc'

  before_action :authorize, except: %i(report_deviations)
  before_action :not_authorized, unless: :can_access?, except: %i(report_deviations)
  before_action :find_provider_deviation, only: %i(details edit destroy update)
  before_action :find_main_provider, only: %i(details)
  before_action :formatting_options, only: %i(details)
  before_action :find_lcrs, only: %i(new)
  before_action :find_lcr, only: %i(edit update details)
  before_action :generate_help_link
  before_action :check_post_method, only: %i(destroy create update)
  before_action :allow_write?, only: %i(destroy create update new)

  def list
    @page_title = _('Provider_Deviation_Observers')
    @page_icon = 'bell.png'
    @deviations = ProviderDeviation.find_all(current_user)
  end

  def new
    @page_title = _('New_Provider_Deviation_Observer')
    @page_icon = 'edit.png'
    @provider_deviation = ProviderDeviation.new
    form_data
  end

  def create
    @page_title = _('New_Provider_Deviation_Observer')
    @page_icon = 'edit.png'
    @provider_deviation = ProviderDeviation.new(permitted_params)
    if @provider_deviation.save
      flash[:status] = _('Provider_Deviation_Observer_created')
      redirect_to(action: :list) && (return false)
    else
      flash_errors_for(_('Provider_Deviation_Observer_not_created'), @provider_deviation)
      form_data
      render :new
    end
  end

  def edit
    @page_title = _('Edit_Provider_Deviation_Observer')
    @page_icon = 'edit.png'
    form_data
  end

  def update
    @page_title = _('Edit_Provider_Deviation_Observer')
    @page_icon = 'edit.png'
    if @provider_deviation.update(permitted_params)
      flash[:status] = _('Provider_Deviation_Observer_updated')
      redirect_to(action: :list) && (return false)
    else
      flash_errors_for(_('Provider_Deviation_Observer_not_updated'), @provider_deviation)
      form_data
      render :edit
    end
  end

  def destroy
    if @provider_deviation.destroy
      flash[:status] = _('Provider_Deviation_Observer_deleted')
    else
      flash[:notice] = _('Provider_Deviation_Observer_not_deleted')
    end
    redirect_to(action: :list) && (return false)
  end

  def details
    @page_title = _('Provider_Deviation_Details')
    @page_icon = 'chart_bar.png'
    @report = @provider_deviation.deviation_report
  end

  def report_deviations
    return render nothing: true, status: 403 unless request.local?
    send_warning_emails(ProviderDeviation.generate_emails.reject(&:nil?))
    render nothing: true, status: 200
  end

  private

  def can_access?
    (admin? || (accountant? && session[:acc_provider_deviations].to_i > 0)) && monitorings_addon_active?
  end

  def allow_write?
    return if admin? || (accountant? && session[:acc_provider_deviations].to_i > 1)
    not_authorized
  end

  def generate_help_link
    @help_link = 'http://wiki.kolmisoft.com/index.php/Provider_Deviations'
  end

  # Send all warning emails to all addresses
  def send_warning_emails(emails)
    return if Confline.get_value('Email_Sending_Enabled', 0).to_i.zero? || emails.empty?
    options = Email.smtp_options

    emails.each do |email|
      email_data = email[:email]
      email_subject = email_data[:subject]
      # Send to all email addresses
      email[:to].each do |to|
        next if defined?(NO_EMAIL) && NO_EMAIL.to_i == 1
        # Send an email
        system(
          ApplicationController.send_email_dry(
            options[:from], to, nice_email_sent(email_data, email[:variables]),
            nice_email_subject(email_subject, email[:variables]), '', options[:connection], email_data[:format]
          )
        )
      end
    end
  end

  # Params permitted for mass assignment
  def permitted_params
    params[:provider_deviation][:user_id] = params[:s_user_id]
    params.require(:provider_deviation)
          .permit(:provider_id, :check_period, :check_since, :asr_deviation,
                  :acd_deviation, :user_id, :email_id, :lcr_id)
  end

  # Finds a deviation observer due to an id passed as an HTTP parameter
  def find_provider_deviation
    @provider_deviation ||= ProviderDeviation.find_by_id(current_user, params[:id])
    return unless @provider_deviation.blank?

    flash[:notice] = _('Provider_Deviation_Observer_not_found')
    redirect_to(action: :list) && (return false)
  end

  # Finds a main provider in case some associations have changed
  def find_main_provider
    @provider_deviation ||= ProviderDeviation.find_by_id(current_user, params[:id])
    return if @provider_deviation.try(:main_active?)
    flash[:notice] = _('Provider_Not_Found')
    redirect_to(action: :list) && (return false)
  end

  def find_lcrs
    return if Lcr.where(order: 'percent', user_id: 0).count > 0
    flash[:notice] = _('No_LCRs_by_percent_found')
    redirect_to(action: :list) && (return false)
  end

  def find_lcr
    @provider_deviation ||= ProviderDeviation.find_by_id(current_user, params[:id])
    return if @provider_deviation.try(:lcr).present?
    flash[:notice] = _('Lcr_was_not_found')
    redirect_to(action: :list) && (return false)
  end

  # Retrieves formatting options used in views
  def formatting_options
    @formatting ||= {time_format: Confline.get('time_format').try(:value) || '%M:%S'}
  end

  # Gathers data used in form inputs
  def form_data
    # Retrieves all the LCRs owned by the administrator and ordered by percent
    @lcrs = Lcr.where(order: 'percent', user_id: 0).order(:name).pluck(:name, :id).map { |lcr| [lcr[0], lcr[1]] }
    # Retrieves all the email templates owned by the administrator
    @emails = Email.where(owner_id: 0).order(:name).pluck(:name, :id).map { |em| [em[0], em[1]] }
    # Retrieves all the active providers in the LCR
    @providers = @provider_deviation.providers.map { |prov| [provider_name(prov), prov.id] }
  end
end
