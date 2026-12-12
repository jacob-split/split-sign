# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Submitters::SubmitValues do
  describe '.validate_portal_sms_verification!' do
    let(:account) { create(:account) }
    let!(:user) { create(:user, account:) }
    let(:template) { create(:template, account:, author: user) }
    let(:submission) do
      create(:submission, :with_submitters, template:, created_by_user: user)
    end
    let(:submitter) { submission.submitters.first }
    let(:proof_data) do
      {
        'channel' => 'sms',
        'provider' => 'telnyx_verify',
        'external_event_id' => SecureRandom.uuid,
        'merchant_document_id' => 'doc-1', 'telnyx_profile_id' => 'signing',
        'telnyx_verification_id' => 'sms-1', 'telnyx_response_code' => 'accepted'
      }
    end

    before do
      allow(ControlPlaneClient).to receive(:verified_merchant_document).and_return(
        { 'id' => 'doc-1', 'sms_verified_at' => Time.current.iso8601, 'sms_verified_phone_hash' => 'hash',
          'sms_verification_reference' => 'sms-1', 'sms_verification_profile_id' => 'signing' }
      )
    end

    def add_proof_event(event_type, data: proof_data)
      create(:submission_event, submission:, submitter:, event_type:, data:)
    end

    it 'fails closed even if the former Telnyx suspension variable is false' do
      submitter.update!(metadata: {
        'merchant_id' => 'merchant_123',
        'agreement_stack_key' => 'onyx_private_client',
        'requires_sms_verification' => true
      })

      previous = ENV['SPLIT_ONBOARDING_TELNYX_SMS_ENABLED']
      ENV['SPLIT_ONBOARDING_TELNYX_SMS_ENABLED'] = 'false'
      expect { described_class.validate_portal_sms_verification!(submitter) }
        .to raise_error(Submitters::SubmitValues::ValidationError)
    ensure
      ENV['SPLIT_ONBOARDING_TELNYX_SMS_ENABLED'] = previous
    end

    it 'fails closed for the Onyx and Private Client stack without complete proof' do
      submitter.update!(
        metadata: {
          'merchant_id' => 'merchant_123',
          'agreement_stack_key' => 'onyx_private_client'
        }
      )
      add_proof_event('send_2fa_sms')

      expect { described_class.validate_portal_sms_verification!(submitter) }
        .to raise_error(
          Submitters::SubmitValues::ValidationError,
          Submitters::SubmitValues::PORTAL_SMS_VERIFICATION_ERROR
        )
    end

    it 'honors the explicit SMS requirement for future portal stacks' do
      submitter.update!(
        metadata: {
          'merchant_id' => 'merchant_123',
          'agreement_stack_key' => 'future_stack',
          'requires_sms_verification' => true
        }
      )

      expect { described_class.validate_portal_sms_verification!(submitter) }
        .to raise_error(Submitters::SubmitValues::ValidationError)
    end

    it 'accepts only the complete provider-backed SMS audit event set' do
      submitter.update!(
        metadata: {
          'merchant_id' => 'merchant_123',
          'agreement_stack_key' => 'onyx_private_client'
        }
      )
      described_class::PORTAL_SMS_VERIFICATION_EVENT_TYPES.each { |event_type| add_proof_event(event_type) }

      expect { described_class.validate_portal_sms_verification!(submitter) }.not_to raise_error
    end

    it 'cannot combine the sent event from one challenge with another accepted challenge' do
      submitter.update!(metadata: { 'merchant_id' => 'merchant_123', 'requires_sms_verification' => false })
      add_proof_event('send_2fa_sms', data: proof_data.merge('telnyx_verification_id' => 'previous-challenge'))
      add_proof_event('phone_verified')
      add_proof_event('complete_verification')
      expect { described_class.validate_portal_sms_verification!(submitter) }
        .to raise_error(Submitters::SubmitValues::ValidationError)
    end

    it 'requires evidence from the same active Control Plane document' do
      submitter.update!(metadata: { 'merchant_id' => 'merchant_123' })
      described_class::PORTAL_SMS_VERIFICATION_EVENT_TYPES.each { |type| add_proof_event(type) }
      allow(ControlPlaneClient).to receive(:verified_merchant_document).and_return(nil)
      expect { described_class.validate_portal_sms_verification!(submitter) }
        .to raise_error(Submitters::SubmitValues::ValidationError)
    end

    it 'rejects proof events without provider references' do
      submitter.update!(
        metadata: {
          'merchant_id' => 'merchant_123',
          'requires_sms_verification' => true
        }
      )
      described_class::PORTAL_SMS_VERIFICATION_EVENT_TYPES.each do |event_type|
        add_proof_event(event_type, data: proof_data.except('external_event_id'))
      end

      expect { described_class.validate_portal_sms_verification!(submitter) }
        .to raise_error(Submitters::SubmitValues::ValidationError)
    end

    it 'requires SMS proof for every current portal agreement stack' do
      (PortalAgreementRelease::STACKS + ['retired_stack']).each do |stack_key|
        submitter.update!(
          metadata: {
            'merchant_id' => 'merchant_123',
            'agreement_stack_key' => stack_key,
            'requires_sms_verification' => false
          }
        )

        expect { described_class.validate_portal_sms_verification!(submitter) }
          .to raise_error(Submitters::SubmitValues::ValidationError)
      end
    end
  end

  describe '.portal_action_field?' do
    it 'allows only signatures and initials, even for old editable snapshots' do
      expect(described_class.portal_action_field?({ 'type' => 'signature' })).to be(true)
      expect(described_class.portal_action_field?({ 'type' => 'initials' })).to be(true)
      expect(
        described_class.portal_action_field?(
          {
            'type' => 'text',
            'preferences' => { 'portal_signer_completion' => true }
          }
        )
      ).to be(false)
      expect(described_class.portal_action_field?({ 'type' => 'text' })).to be(false)
    end
  end

  describe '.validate_portal_snapshot!' do
    it 'requires the portal to refresh a legacy editable snapshot' do
      field = { 'uuid' => 'financial', 'submitter_uuid' => 'merchant', 'type' => 'text',
                'preferences' => { 'portal_signer_completion' => true } }
      submitter = Struct.new(:uuid, :submission).new('merchant', Struct.new(:template_fields).new([field]))
      expect { described_class.validate_portal_snapshot!(submitter) }
        .to raise_error(Submitters::SubmitValues::RequiredFieldError, 'financial')

      field['readonly'] = true
      expect { described_class.validate_portal_snapshot!(submitter) }.not_to raise_error
    end
  end

  it 'excludes profile fields from embedded signing navigation' do
    source = Rails.root.join('app/javascript/submission_form/form.vue').read
    expect(source).to include("const PORTAL_SIGNING_FIELD_TYPES = ['signature', 'initials']")
    expect(source).not_to include('portal_signer_completion')
  end
end
