# frozen_string_literal: true

require 'rails_helper'

RSpec.describe GenerateMerchantPortalReviewAgreementsJob do
  it 'absorbs a redelivery without loading a merchant, appending a packet or scheduling a retry' do
    expect(Submission).not_to receive(:where)
    expect(ControlPlaneClient).not_to receive(:fetch_merchant)
    expect(described_class).not_to receive(:perform_in)
    expect do
      described_class.new.perform('submission_ids' => [123])
    end.not_to change(Submission, :count)
  end
end
