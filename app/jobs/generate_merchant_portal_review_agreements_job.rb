# frozen_string_literal: true

# An old Sidekiq delivery may outlive a deployment. Acknowledging it must
# never generate another packet or access a merchant profile.
class GenerateMerchantPortalReviewAgreementsJob
  include Sidekiq::Job

  sidekiq_options retry: false

  def perform(_params = {})
    nil
  end
end
