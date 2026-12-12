# frozen_string_literal: true

require 'rails_helper'

describe 'Portal packet generation and signing' do
  let(:account) { create(:account) }
  let(:author) { create(:user, account:) }
  let(:headers) { { 'x-auth-token': author.access_token.token } }
  let(:merchant_id) { SecureRandom.uuid }

  before do
    allow(ControlPlaneClient).to receive(:upsert_merchant_document).and_return([{ 'id' => 'fixture-document' }])
    allow(ControlPlaneClient).to receive(:verified_merchant_document).and_return(
      { 'id' => 'fixture-document', 'sms_verified_at' => Time.current.iso8601, 'sms_verified_phone_hash' => 'hash',
        'sms_verification_reference' => 'isolated-provider-proof', 'sms_verification_profile_id' => 'profile' }
    )
    create(:encrypted_config, key: EncryptedConfig::ESIGN_CERTS_KEY,
                              value: GenerateCertificate.call.transform_values(&:to_pem))
  end

  it 'retains prefills, requires proof, signs both agreements and synchronizes downloadable originals' do
    ['Onyx MPA', 'Private Client Lease Agreement'].each do |name|
      template = create(:template, account:, author:, name:)
      role = template.submitters.first
      field = template.fields.find { |item| item['submitter_uuid'] == role['uuid'] && item['type'] == 'text' }
      expect(field).to be_present
      post '/api/submissions', headers:, params: {
        template_id: template.id, send_email: false, send_sms: false,
        submitters: [{ role: role['name'], email: 'merchant@example.com', name: 'Test Merchant',
                      metadata: { merchant_id:, agreement_stack_key: 'onyx_private_client', requires_sms_verification: true },
                      fields: [{ uuid: field['uuid'], default_value: 'Portal Business LLC', readonly: true }] }]
      }.to_json
      expect(response).to have_http_status(:ok)
      signer = Submitter.find(response.parsed_body.first['id'])
      persisted = signer.submission.template_fields.find { |item| item['uuid'] == field['uuid'] }
      expect(persisted.values_at('default_value', 'readonly')).to eq(['Portal Business LLC', true])
      expect(signer.sent_at).to be_nil
      get "/s/#{signer.slug}"
      expect(response).to have_http_status(:forbidden)
      expect(response.body).not_to include('Portal Business LLC')
      expect(response.headers['Cache-Control']).to include('no-store')
      review = headers.merge('X-Portal-Review' => merchant_id, 'X-Portal-Submission' => signer.submission_id.to_s)
      get "/s/#{signer.slug}", headers: review.slice('X-Portal-Review', 'X-Portal-Submission')
      expect(response).to have_http_status(:forbidden)
      get "/s/#{signer.slug}", headers: review.merge('X-Portal-Review' => SecureRandom.uuid)
      expect(response).to have_http_status(:forbidden)
      get "/s/#{signer.slug}", headers: review.merge('X-Portal-Submission' => '0')
      expect(response).to have_http_status(:forbidden)
      get "/s/#{signer.slug}", headers: review
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('data-portal-review="true"')
      expect(response.headers['Cache-Control']).to include('no-store')
      put "/s/#{signer.slug}", headers: review, params: { completed: 'true', portal_signing_flow: 'true' }
      expect(response).to have_http_status(:forbidden)
      expect(signer.reload.completed_at).to be_nil
      get "/s/#{signer.slug}/values", params: { field_uuid: field['uuid'] }
      expect(response).to have_http_status(:forbidden)
      get "/s/#{signer.slug}/download"
      expect(response).to have_http_status(:forbidden)
      post '/api/attachments', params: { submitter_slug: signer.slug, type: 'signature' }
      expect(response).to have_http_status(:forbidden)
      put "/s/#{signer.slug}", params: { completed: 'true', portal_signing_flow: 'true' }
      expect(response).to have_http_status(:forbidden)
      expect(signer.reload.completed_at).to be_nil
      put "/api/submitters/#{signer.id}", headers:, params: { completed: true }.to_json
      expect(response).to have_http_status(:unprocessable_content)
      expect(signer.reload.completed_at).to be_nil

      put "/api/submitters/#{signer.id}", headers:, params: { metadata: { merchant_id: '' }, completed: true }.to_json
      expect(response).to have_http_status(:unprocessable_content)
      expect(signer.reload.completed_at).to be_nil

      %w[send_2fa_sms phone_verified complete_verification].each do |event_type|
        post "/api/submissions/#{signer.submission_id}/audit_events", headers:, params: {
          event_type:, data: { provider: 'telnyx_verify', channel: 'sms',
                              external_event_id: "fixture:#{signer.id}:#{event_type}",
                              merchant_document_id: 'fixture-document', telnyx_profile_id: 'profile',
                              telnyx_response_code: 'accepted', telnyx_verification_id: 'isolated-provider-proof' }
        }.to_json
        expect(response).to have_http_status(:ok)
      end
      put "/api/submitters/#{signer.id}", headers:, params: { completed: true }.to_json
      expect(response).to have_http_status(:ok)
      expect(signer.reload.completed_at).to be_present
      ProcessSubmitterCompletionJob.new.perform('submitter_id' => signer.id)
      expect(signer.reload.documents).not_to be_empty
      expect(CompletedDocument.where(submitter_id: signer.id).first.sha256).to be_present
      file = ActiveStorage::Blob.proxy_url(signer.documents.first.blob, expires_at: 1.minute.from_now)
      get URI(file).request_uri
      expect(response).to have_http_status(:ok)
      expect(response.body).to start_with('%PDF')
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['Cache-Control']).not_to include('public')
      get URI(file).request_uri, headers: { 'Range' => 'bytes=0-3' }
      expect(response).to have_http_status(:partial_content)
      expect(response.body).to eq('%PDF')
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['Cache-Control']).not_to include('public')
      expect(ControlPlaneClient).to have_received(:upsert_merchant_document)
        .with(hash_including(merchant_id:, submission_id: signer.submission_id, status: 'signed'))
    end
  end
end
