# frozen_string_literal: true

require 'uri'

module MerchantPortalDocumentSync
  module_function

  def sync_submissions(submissions, template:, merchant_id: nil, template_name: nil)
    submissions = Array.wrap(submissions)
    base_context = build_context(template, merchant_id:, template_name:)

    submissions.filter_map do |submission|
      submitter = merchant_submitter_for(submission)
      context = context_for_submitter(base_context, submitter)
      next unless context&.dig(:merchant_id).present?

      sync_submission(submission, template, context, submitter)
    end
  end

  def sync_submitter(submitter)
    submission = submitter.submission
    template = submission.template
    return unless template

    return unless merchant_submitter_for(submission)&.id == submitter.id

    context = context_for_submitter(build_context(template), submitter)
    return unless context&.dig(:merchant_id).present?

    sync_submission(submission, template, context, submitter)
  end

  def portal_url_for(submitter)
    submitter.preferences['portal_signing_url'].presence
  end

  def archive_submission(submission, archived_at: Time.current)
    ControlPlaneClient.archive_merchant_document(submission.id, archived_at:)
  end

  def archive_template(template, archived_at: Time.current)
    return unless template.submissions.exists?

    ControlPlaneClient.archive_merchant_documents_for_template(template.id, archived_at:)
  end

  def unarchive_template(template)
    prior = template.archived_at_before_last_save
    return unless prior && template.submissions.exists?

    ControlPlaneClient.unarchive_merchant_documents_for_template(template.id, archived_at: prior)
  end

  def build_context(template, merchant_id: nil, template_name: nil)
    { merchant_id: merchant_id.presence, template_name: template_name.presence || template.name }.compact
  end

  def context_for_submitter(context, submitter)
    return if submitter.blank?

    metadata = submitter.metadata || {}
    supplied_id = metadata['merchant_id'].presence
    if supplied_id && context[:merchant_id] && supplied_id.to_s != context[:merchant_id].to_s
      raise ControlPlaneClient::Error, 'Conflicting merchant identities'
    end
    merchant_id = supplied_id || context[:merchant_id]
    merchant = nil
    # Explicit Portal submissions never need an event scan or fuzzy name match.
    if merchant_id.blank?
      merchant = ControlPlaneClient.find_merchant_for_document_context(email: submitter.email)
      merchant_id = merchant&.dig('id')
    end
    return if merchant_id.blank?

    context.merge(
      merchant_id:,
      agreement_stack_key: metadata['agreement_stack_key'].presence || merchant&.dig('agreement_stack_key'),
      sort_order: Integer(metadata['sort_order'], exception: false)
    ).compact
  end

  def sync_submission(submission, template, context, submitter = nil)
    submitter ||= merchant_submitter_for(submission)
    return unless submitter

    lifecycle = lifecycle_attributes(submission, submitter)
    document = ControlPlaneClient.upsert_merchant_document({
      merchant_id: context[:merchant_id],
      template_id: template.id,
      template_name: context[:template_name],
      submission_id: submitter.submission_id,
      embed_src: "#{Docuseal::CONSOLE_URL}/s/#{submitter.slug}",
      **lifecycle,
      archived_at: submission.archived_at&.iso8601,
      agreement_stack_key: context[:agreement_stack_key],
      requires_sms_verification: true,
      sort_order: context[:sort_order]
    }.compact).first
    raise ControlPlaneClient::Error, 'Missing merchant document receipt' if document&.dig('id').blank?

    portal_url = merchant_portal_url(document['id'])
    preferences = submitter.preferences.merge(
      'only_required_fields' => false,
      'portal_signing_url' => portal_url
    )

    metadata = submitter.metadata.merge('merchant_id' => context[:merchant_id], 'requires_sms_verification' => true)
    if submitter.preferences != preferences || submitter.metadata != metadata
      submitter.update!(metadata:, preferences:)
    end

    document
  end

  def lifecycle_attributes(submission, submitter)
    expired_at = submission.expire_at if submission.expired? && !submitter.completed_at? && !submitter.declined_at?
    event_at = [
      submission.archived_at,
      submitter.completed_at,
      submitter.declined_at,
      expired_at,
      submitter.opened_at,
      submitter.sent_at
    ].compact.max || submitter.created_at

    {
      status: lifecycle_status(submission, submitter, expired_at:),
      sent_at: submitter.sent_at&.iso8601,
      opened_at: submitter.opened_at&.iso8601,
      signed_at: submitter.completed_at&.iso8601,
      declined_at: submitter.declined_at&.iso8601,
      expired_at: expired_at&.iso8601,
      last_signature_event_at: event_at&.iso8601
    }
  end

  def lifecycle_status(submission, submitter, expired_at: nil)
    return 'archived' if submission.archived_at?
    return 'signed' if submitter.completed_at?
    return 'declined' if submitter.declined_at?
    return 'expired' if expired_at
    return 'opened' if submitter.opened_at?
    return 'sent' if submitter.sent_at?

    'pending'
  end

  def merchant_submitter_for(submission)
    submitters = submission.submitters.to_a
    submitters.find { |submitter| submitter.metadata['merchant_id'].present? } ||
      submitters.find { |submitter| submitter_role(submission, submitter).match?(/first party|merchant|owner/i) } ||
      submitters.find { |submitter| submitter.email.to_s.exclude?('@split-llc.com') } ||
      submitters.first
  end

  def submitter_role(submission, submitter)
    template_submitters = submission.template_submitters || submission.template.submitters
    template_submitters.find { |item| item['uuid'] == submitter.uuid }&.dig('name').to_s
  end

  def merchant_portal_url(document_id)
    base = ENV.fetch('MERCHANT_PORTAL_URL', 'https://www.split-llc.com/portal/dashboard/')
    uri = URI.parse(base)
    query = Rack::Utils.parse_nested_query(uri.query)
    query['tab'] = 'agreements'
    query['agreement'] = document_id.to_s
    uri.query = query.to_query
    uri.to_s
  end
end
