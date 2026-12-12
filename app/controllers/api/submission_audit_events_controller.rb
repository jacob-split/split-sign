# frozen_string_literal: true

module Api
  class SubmissionAuditEventsController < ApiBaseController
    ALLOWED_EVENT_TYPES = %w[send_2fa_sms phone_verified complete_verification].freeze
    PROOF_KEYS = %w[merchant_document_id provider channel telnyx_profile_id telnyx_verification_id].freeze
    DATA_KEYS = %w[
      channel
      external_event_id
      ip
      merchant_document_id
      method
      phone
      provider
      provider_status
      telnyx_profile_id
      telnyx_response_code
      telnyx_verification_id
      ua
      user_agent
    ].freeze

    load_and_authorize_resource :submission

    def create
      event_type = params[:event_type].to_s
      return render json: { error: 'Unsupported event type' }, status: :unprocessable_content unless ALLOWED_EVENT_TYPES.include?(event_type)

      submitter = find_submitter
      return render json: { error: 'Submitter not found' }, status: :not_found if submitter.blank?

      data = audit_event_data
      unless data['provider'] == 'telnyx_verify' && data['channel'] == 'sms' &&
             data['external_event_id'].present? && data['merchant_document_id'].present? &&
             data['telnyx_profile_id'].present? && data['telnyx_verification_id'].present? &&
             (event_type == 'send_2fa_sms' || data['telnyx_response_code'] == 'accepted')
        return render json: { error: 'Incomplete SMS verification evidence' }, status: :unprocessable_content
      end

      created = false
      event = @submission.with_lock do
        find_existing_event(submitter, event_type, data) || begin
          created = true
          @submission.submission_events.create!(submitter:, event_type:, data:, event_timestamp: event_timestamp)
        end
      end
      if !created && event.data.slice(*PROOF_KEYS) != data.slice(*PROOF_KEYS)
        return render json: { error: 'SMS receipt belongs to different evidence' }, status: :conflict
      end

      purge_generated_audit_files if created

      render json: {
        id: event.id,
        submission_id: event.submission_id,
        submitter_id: event.submitter_id,
        event_type: event.event_type,
        event_timestamp: event.event_timestamp
      }
    end

    private

    def find_submitter
      if params[:submitter_id].present?
        @submission.submitters.find_by(id: params[:submitter_id])
      else
        MerchantPortalDocumentSync.merchant_submitter_for(@submission)
      end
    end

    def audit_event_data
      raw_data =
        if params[:data].respond_to?(:permit)
          params[:data].permit(DATA_KEYS).to_h
        elsif params[:data].is_a?(Hash)
          params[:data].slice(*DATA_KEYS)
        else
          {}
        end

      raw_data.compact_blank
    end

    def event_timestamp
      return Time.current if params[:event_timestamp].blank?

      Time.zone.parse(params[:event_timestamp].to_s)
    rescue ArgumentError
      Time.current
    end

    def purge_generated_audit_files
      @submission.audit_trail_attachment&.purge
      @submission.combined_document_attachment&.purge
      purge_generation_locks
    end

    def purge_generation_locks
      keys = ["audit_trail:#{@submission.id}"]
      keys += @submission.submitters.map { |submitter| "combined_document:#{submitter.id}" }
      LockEvent.where(key: keys).delete_all
    end

    def find_existing_event(submitter, event_type, data)
      external_event_id = data['external_event_id']
      return if external_event_id.blank?

      submitter.submission_events.where(event_type:).find do |event|
        event.data['external_event_id'] == external_event_id
      end
    end
  end
end
