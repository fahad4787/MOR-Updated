# -*- encoding: utf-8 -*-

# Provider deviation model
class ProviderDeviation < ActiveRecord::Base
  attr_accessible :id, :provider_id, :check_period, :check_since,
                  :asr_deviation, :acd_deviation, :user_id,
                  :email_id, :lcr_id

  belongs_to :lcr, -> { where order: 'percent', user_id: 0 }
  belongs_to :user
  belongs_to :provider
  belongs_to :email

  # Periods for deviation check must be positive integers
  validates :check_period, numericality: {
    only_integer: true,
    greater_than: 0,
    message: _('invalid_deviation_check_period')
  }
  validates :check_since, numericality: {
    only_integer: true,
    greater_than: 0,
    message: _('invalid_deviation_check_interval')
  }

  # Deviations for deviation check must be non-negative integers
  validates :asr_deviation, numericality: {
    only_integer: true,
    greater_than_or_equal_to: 0,
    message: _('invalid_asr_deviation')
  }
  validates :acd_deviation, numericality: {
    only_integer: true,
    greater_than_or_equal_to: 0,
    message: _('invalid_acd_deviation')
  }

  # Email template must be selected for reporting
  validates :email_id, numericality: {
    only_integer: true,
    greater_than: 0,
    message: _('email_must_be_selected')
  }

  # Should not be possible to create multiple observers for the same lcr
  validates :lcr_id, uniqueness: {
    message: _('lcr_used_in_deviation')
  }

  # Relationship validations
  validate :validate_lcr
  validate :validate_provider, if: -> { lcr.present? }
  validate :validate_report_receiver

  after_initialize :set_defaults, unless: :persisted?

  # Sets default values for an initial deviation observer
  def set_defaults
    # Default LCR is the first suitable LCR in a row
    self.lcr_id ||= Lcr.where(order: 'percent', user_id: 0).order(:name).first.try(:id)
    # Default main provider is the first active provider in the default LCR
    self.provider_id ||= lcr.providers.sort_by(&:name).first.try(:id)
  end

  # Returns a report of monitored providers in relation to the main provider
  def deviation_report
    # Retrieves a period statistics from elasticsearch
    @providers = providers
    @stats = EsProviderDeviations.provider_quality(@providers.map(&:id), check_since)
    return [] if @stats.empty?
    # Computes deviations and prepares a report
    @providers.map do |prov|
      prov_id = prov.id
      curr = @stats[prov_id]
      {
        id: prov_id,
        name: prov.name,
        lcr_id: lcr_id,
        deviation: compare_with(curr, main_stats)
      }.merge(curr)
    end
  end

  # Returns a hash indexed by deviation id containing reports of changed provider deviations
  def self.deviations_change_report
    to_check = all.select { |dev| (Time.zone.now.to_i / 60 % dev.check_period.to_i).zero? }
    Hash[to_check.select(&:deviation_valid?).map { |dev| [dev.id, dev.check_changes] }]
  end

  # Returns a deviation report for providers which have changed
  #   The essence of the method is to prevent multiple warnings
  #   and notify only when the state of provider deviation changes
  def check_changes
    prov_index = lrc_providers.index_by(&:provider_id)
    deviation_report.select do |row|
      prov = prov_index[row[:id]]
      dev = row[:deviation]
      warn = prov.warn_about_quality
      if dev[:warn_asr] || dev[:warn_acd]
        prov.update(warn_about_quality: 1) if warn.zero?
      elsif warn == 1
        prov.update(warn_about_quality: 0)
      end
    end
  end

  # Returns an ASR/ACD deviation data
  # +prov_qual+:: provider data which is compared to the main provider
  # +main_qual+:: main provider
  def compare_with(prov_qual, main_qual)
    main_asr = main_qual[:asr]
    main_acd = main_qual[:acd]
    asr_dev = (main_asr > 0 ? 100.0 * prov_qual[:asr] / main_asr - 100 : 0).round
    acd_dev = (main_asr > 0 ? 100.0 * prov_qual[:acd] / main_acd - 100 : 0).round
    {
      asr: asr_dev, warn_asr: asr_dev.round < -asr_deviation,
      acd: acd_dev, warn_acd: acd_dev.round < -acd_deviation
    }
  end

  # Returns a list of monitored providers
  def providers
    lcr.try(:active_providers) || []
  end

  def lrc_providers
    lcr.try(:active_lcr_providers) || []
  end

  # Main provider statistics
  def main_stats
    @stats[provider.try(:id)]
  end

  # Checks if the main provider is active and present
  def main_active?
    return unless lcr
    lcr.provider_active provider.try(:id)
  end

  # Checks if a deviation has valid associations
  def deviation_valid?
    user.try(:not_blocked_and_in_group) && main_active? && email
  end

  # Generates warning email data
  def self.generate_emails
    changes = deviations_change_report.reject { |_, provs| provs.empty? }
    changes.map do |dev_id, change|
      dev = find_by(id: dev_id)
      prov_names = change.map { |prov| prov[:name] }.join(', ')
      {
        to: dev.user.address.try(:email).to_s.split(';'),
        email: dev.email,
        variables: {
          lcr_id: dev.lcr_id,
          login_url: "#{Web_URL}#{Web_Dir}",
          lcr_name: dev.lcr.name,
          asr_deviation: dev.asr_deviation,
          acd_deviation: dev.acd_deviation,
          provider_name: dev.provider.name,
          changed_providers: prov_names
        }
      }
    end
  end

  def self.find_all(user = nil)
    return order('id DESC') unless user.try(:responcible_acc?)
    where(user_id: user.accountant_users.pluck(:id)).order('id DESC')
  end

  def self.find_by_id(user, find_id)
    return find_by(id: find_id) unless user.try(:responcible_acc?)
    find_by(id: find_id, user_id: user.accountant_users.pluck(:id))
  end

  private

  # Checks if an LCR algorithm is by percent
  def validate_lcr
    # Allows only non-blank LCRs with a percent algorithm
    errors.add(:base, _('lcr_must_be_selected')) && return if lcr.blank?
    errors.add(:base, _('lcr_must_be_percent')) && return if lcr.order != 'percent'
  end

  # Checks if providers is present and belongs to a selected LCR
  def validate_provider
    # Allows only non-blank providers from a selected LCR
    errors.add(:base, _('provider_must_be_selected')) && return if provider.blank?
    errors.add(:base, _('provider_not_in_lcr')) && return unless providers.map(&:id).include?(provider.id)
  end

  # Checks if a user and email setup is valid
  def validate_report_receiver
    # Allows only non-blank users with an email address
    errors.add(:base, _('user_must_be_selected')) && return if user.blank?
    errors.add(:base, _('user_must_have_email')) && return if user.address.try(:email).blank?
    errors.add(:base, _('User_is_blocked')) && return unless user.not_blocked_and_in_group
  end
end
