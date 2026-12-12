# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PortalAgreementRelease do
  let(:folder) { Struct.new(:full_name).new('Portal Agreements') }
  let(:template) { Struct.new(:id, :folder, :preferences).new(95, folder, {}) }
  let(:metadata) do
    { source: 'merchant_portal_onboarding', merchant_id: SecureRandom.uuid,
      agreement_stack_key: 'onyx_private_client', requires_sms_verification: true, sort_order: 200 }
  end
  let(:params) do
    ActionController::Parameters.new(
      send_email: false, send_sms: false, submitters: [{ metadata:, fields: [{ name: 'Merchant' }] }]
    )
  end

  it 'only permits a managed template on the portal API path and in its own stage' do
    expect(described_class.allowed?(template, params, portal_fields: false)).to be(false)
    [1, 128, 129, 136, 4701, 2, 130, 94, 95].each do |id|
      template.id = id
      [0, 100, 200].each do |stage|
        params[:submitters].first[:metadata][:sort_order] = stage
        permitted = case id
                    when 94, 95 then [200]
                    when 2, 130 then [100]
                    else [0, 100]
                    end
        expect(described_class.allowed?(template, params, portal_fields: true)).to eq(permitted.include?(stage))
      end
    end
  end

  it 'prevents a direct invitation, skipped verification and pre-completed requests' do
    %i[send_email send_sms].each do |key|
      expect(described_class.allowed?(template, params.merge(key => true), portal_fields: true)).to be(false)
    end
    %i[source merchant_id agreement_stack_key requires_sms_verification].each do |key|
      altered = params.deep_dup
      altered[:submitters].first[:metadata].delete(key)
      expect(described_class.allowed?(template, altered, portal_fields: true)).to be(false)
    end
    params[:submitters].first[:completed] = true
    expect(described_class.allowed?(template, params, portal_fields: true)).to be(false)
  end

  it 'leaves unrelated documents and historical merchant-specific copies alone' do
    template.preferences['merchant_id'] = SecureRandom.uuid
    expect(described_class.managed?(template)).to be(false)
    folder.full_name = 'Internal'
    template.preferences.clear
    expect(described_class.managed?(template)).to be(false)
  end
end
