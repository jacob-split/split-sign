# frozen_string_literal: true

# Replay jobs queued before completion began using the shared lifecycle writer.
# The Portal alone evaluates profile readiness and sends application notices.
class ProcessMerchantSigningJob
  include Sidekiq::Job

  def perform(params = {})
    submitter = Submitter.find_by(id: params['submitter_id'])
    return unless submitter&.completed_at && submitter.metadata['merchant_id'].present?

    MerchantPortalDocumentSync.sync_submitter(submitter)
  end
end
