# frozen_string_literal: true

# A document, submitter and provider challenge must agree in both systems.
# An isolated event, a login code, or another submitter's audit is insufficient.
module MerchantSigningProof
  EVENTS = %w[send_2fa_sms phone_verified complete_verification].freeze
  module_function

  def required?(submitter)
    metadata = submitter.metadata || {}
    metadata['merchant_id'].present? || metadata['source'] == 'merchant_portal_onboarding' ||
      submitter.preferences['portal_signing_url'].present?
  end

  def accessible?(submitter)
    !required?(submitter) || valid?(submitter)
  end

  def valid?(submitter)
    return false unless submitter.persisted? && submitter.metadata['merchant_id'].present?
    return false if submitter.submission.archived_at? || submitter.declined_at? || submitter.submission.expired?

    events = submitter.submission_events.where(event_type: EVENTS).to_a
    return false unless EVENTS.all? { |type| events.any? { |event| event.event_type == type } }

    document = ControlPlaneClient.verified_merchant_document(submitter.metadata['merchant_id'], submitter.submission_id)
    return false if document.blank? || document['sms_verified_at'].blank? || document['sms_verified_phone_hash'].blank?
    return false if document['sms_verification_reference'].blank? || document['sms_verification_profile_id'].blank?

    evidence = events.select do |event|
      data = event.data
      data['provider'] == 'telnyx_verify' && data['channel'] == 'sms' && data['external_event_id'].present? &&
        data['merchant_document_id'].to_s == document['id'].to_s &&
        data['telnyx_profile_id'] == document['sms_verification_profile_id']
    end
    reference = document['sms_verification_reference']
    sends = evidence.select { |event| event.event_type == 'send_2fa_sms' && event.data['telnyx_verification_id'] == reference }
    sends.any? do |sent|
      challenge = sent.data['external_event_id'].delete_prefix("agreement_sms_sent:#{document['id']}:")
      %w[phone_verified complete_verification].all? do |type|
        evidence.any? { |event| accepted?(event, type, reference, challenge, document['id']) }
      end
    end
  rescue ControlPlaneClient::Error => e
    Rails.logger.warn("[MerchantSigningProof] Control Plane read unavailable (#{e.class})")
    false
  end

  def accepted?(event, type, reference, challenge, document_id)
    return false unless event.event_type == type && event.data['telnyx_response_code'] == 'accepted'
    return event.data['telnyx_verification_id'] == reference if event.data['telnyx_verification_id'].present?

    # Earlier accepted responses contained only a phone and response code.
    # Their external IDs still bind all three events to the same challenge.
    challenge.present? && event.data['external_event_id'] == "agreement_sms_#{type}:#{document_id}:#{challenge}"
  end
end
