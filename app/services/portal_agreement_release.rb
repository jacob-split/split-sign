# frozen_string_literal: true

# Reusable portal masters are issued by the authenticated portal, never by
# a generic invitation or public link. Merchant-specific historical copies
# retain their submission history and their own lifecycle.
module PortalAgreementRelease
  MESSAGE = 'Use the merchant account in Portal Admin to review fields, select agreements and confirm terms.'
  STACKS = %w[onyx_private_client payzli_private_client default_payroc_tcg].freeze
  module_function

  def managed?(template)
    template && template.folder&.full_name == 'Portal Agreements' && template.preferences['merchant_id'].blank?
  end

  def allowed?(template, params, portal_fields:)
    return true unless managed?(template)
    return false unless portal_fields && [false, 'false'].include?(params[:send_email]) &&
                        [false, 'false'].include?(params[:send_sms])
    return false unless params[:submitters].is_a?(Array) && params[:submitters].one?
    return false if params[:submission].present? || params[:submissions].present?

    signer = params[:submitters].first
    return false unless signer.respond_to?(:key?)
    return false if [signer[:send_sms], signer[:send_email]].any? { |flag| flag.present? && flag != 'false' }

    metadata = signer[:metadata]
    return false unless metadata.respond_to?(:key?) && metadata[:source] == 'merchant_portal_onboarding' && metadata[:merchant_id].present?
    return false unless STACKS.include?(metadata[:agreement_stack_key]) && metadata[:requires_sms_verification] == true
    return false unless signer[:fields].is_a?(Array) && signer[:fields].any?
    return false if signer[:completed].present? || signer[:completed_at].present?

    order = Integer(metadata[:sort_order], exception: false)
    valid_order?(template.id, order)
  end

  def valid_order?(template_id, order)
    case template_id
    when 94, 95 then order && order >= 200
    when 2, 130 then order&.between?(100, 199)
    else order&.between?(0, 199)
    end
  end
end
