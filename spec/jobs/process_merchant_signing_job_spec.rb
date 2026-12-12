# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ProcessMerchantSigningJob do
  subject(:job) { described_class.new }

  it 'replays real completions through lifecycle sync without advancing the application or sending mail' do
    submitter = instance_double(Submitter, completed_at: Time.current, metadata: { 'merchant_id' => 'merchant-abc' })
    allow(Submitter).to receive(:find_by).with(id: 242).and_return(submitter)
    expect(MerchantPortalDocumentSync).to receive(:sync_submitter).with(submitter)
    expect(ControlPlaneClient).not_to receive(:update_merchant)
    expect(MerchantNotificationMailer).not_to receive(:signing_complete)
    job.perform('submitter_id' => 242)
  end

  it 'never invents a signature time for an unfinished submitter' do
    allow(Submitter).to receive(:find_by).and_return(instance_double(Submitter, completed_at: nil))
    expect(MerchantPortalDocumentSync).not_to receive(:sync_submitter)
    expect(ControlPlaneClient).not_to receive(:update_merchant_document)
    job.perform('submitter_id' => 243)
  end
end
