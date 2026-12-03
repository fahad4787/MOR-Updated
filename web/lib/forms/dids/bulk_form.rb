module Forms
  module Dids
    class BulkForm < FormObject
      ATTRIBUTES =
        %i(
          start_number end_number provider_id language call_limit comment
          reseller_comment sound_file_id pin pin_retries pin_retry_sound_file_id
          pin_fail_ivr_id grace_time t_digit t_response cid_name_prefix
          tonezone cc_tariff_id max_call_duration active_from active_till moh_id custom_sip_header
          blacklist_source_number_pool_id sound_file_mode
        )

      attr_accessor *ATTRIBUTES

      validates :start_number, :end_number, presence: {message: _('Bad_interval_start_or_end')}
      validates :start_number, :end_number, numericality: {message: _('Bad_interval_start_or_end')}


      validate :existing_provider
      validate :must_have_correct_interval

      def must_have_correct_interval
        if end_number.to_i < start_number.to_i
          errors.add(:start_number, _('Bad_interval_start_or_end'))
          return false
        end
        true
      end

      def existing_provider
        prov = nil
        current_user = User.current
        if current_user.is_reseller?
          self.provider_id = current_user.allow_manage_providers_tariffs? ? provider_id : Confline.get_value('DID_default_provider_to_resellers').to_i
        end
        prov = Provider.find_by(id: provider_id)

        unless prov
          errors.add(:provider_id, _('Provider_Not_Found'))
          return false
        end
        true
      end

      def total
        end_number.to_i - start_number.to_i + 1
      end

      def self.bulk_dids_fields
        %i(
          start_number end_number provider_id language call_limit comment reseller_comment
          sound_file_id grace_time t_digit t_response cid_name_prefix tonezone cc_tariff_id
          pin pin_retries pin_retry_sound_file_id pin_fail_ivr_id max_call_duration active_from active_till moh_id
          custom_sip_header blacklist_source_number_pool_id sound_file_mode
        )
      end
    end
  end
end