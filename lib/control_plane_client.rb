# frozen_string_literal: true

require 'net/http'
require 'json'
require 'zlib'
require 'stringio'

module ControlPlaneClient
  Error = Class.new(StandardError)

  module_function

  def fetch_merchants(query)
    return [] if query.blank?

    escaped = query.gsub('%', '\\%').gsub('_', '\\_')
    pattern = "%#{escaped}%"

    # Search by business_name, dba_name, or email
    params = {
      'or' => "(business_name.ilike.#{pattern},dba_name.ilike.#{pattern},email.ilike.#{pattern})",
      'select' => 'id,business_name,dba_name,email,phone,onboarding_status',
      'order' => 'business_name.asc',
      'limit' => '20'
    }

    get('/rest/v1/merchants', params)
  end

  def fetch_merchant(id)
    results = get('/rest/v1/merchants', { 'id' => "eq.#{id}", 'select' => '*' })

    raise Error, "Merchant not found: #{id}" if results.empty?

    results.first
  end

  def fetch_principals(merchant_id)
    get('/rest/v1/principals', {
      'merchant_id' => "eq.#{merchant_id}",
      'select' => '*',
      'order' => 'created_at.asc'
    })
  end

  def fetch_template_field_mappings(template_id)
    rows = get('/rest/v1/template_field_mappings', {
      'template_id' => "eq.#{template_id}",
      'select' => 'mappings,agent_only_fields'
    })

    rows.first
  end

  def insert_merchant_document(attrs)
    post('/rest/v1/merchant_documents', attrs)
  end

  def upsert_merchant_document(attrs)
    merchant_id = attrs[:merchant_id] || attrs['merchant_id']
    template_id = attrs[:template_id] || attrs['template_id']
    submission_id = attrs[:submission_id] || attrs['submission_id']
    raise Error, 'merchant_id is required' if merchant_id.blank?
    raise Error, 'template_id is required' if template_id.blank?

    existing = if submission_id.present?
                 get('/rest/v1/merchant_documents', {
                   'merchant_id' => "eq.#{merchant_id}",
                   'template_id' => "eq.#{template_id}",
                   'submission_id' => "eq.#{submission_id}",
                   'select' => 'id,signed_at,status,archived_at,last_signature_event_at',
                   'limit' => '1'
                 })
               else
                 []
               end

    # Upgrade only an unsigned placeholder produced before Split Signature
    # returned a submission ID. A later agreement using the same template must
    # remain a separate historical document.
    placeholder = existing.empty?
    if placeholder
      existing = get('/rest/v1/merchant_documents', {
        'merchant_id' => "eq.#{merchant_id}",
        'template_id' => "eq.#{template_id}",
        'submission_id' => 'is.null',
        'status' => 'not.in.(signed,archived)',
        'signed_at' => 'is.null',
        'archived_at' => 'is.null',
        'select' => 'id',
        'order' => 'updated_at.desc',
        'limit' => '1'
      })
    end

    body = attrs.compact.symbolize_keys.merge(updated_at: Time.current.iso8601)
    if existing.any?
      row = existing.first
      return existing if row['archived_at'].present? || row['status'] == 'archived'
      return existing if row['signed_at'].present? || row['status'] == 'signed'

      filters = { 'id' => "eq.#{row['id']}", 'archived_at' => 'is.null', 'signed_at' => 'is.null' }
      filters['submission_id'] = "eq.#{submission_id}" if submission_id.present? && !placeholder
      filters['submission_id'] = 'is.null' if placeholder
      stamp = body[:last_signature_event_at]
      filters['or'] = "(last_signature_event_at.is.null,last_signature_event_at.lte.#{stamp})" if stamp && !body[:signed_at]
      result = patch('/rest/v1/merchant_documents', body, filters)
      return result if result.present?

      # A newer lifecycle event may have committed while this job was queued.
      get('/rest/v1/merchant_documents', {
        'id' => "eq.#{row['id']}", 'merchant_id' => "eq.#{merchant_id}",
        'submission_id' => "eq.#{submission_id}", 'select' => 'id,status,signed_at'
      })
    else
      body[:sort_order] ||= 100
      post('/rest/v1/merchant_documents', body)
    end
  end

  def update_merchant(id, attrs)
    patch("/rest/v1/merchants", attrs, { 'id' => "eq.#{id}" })
  end

  def update_merchant_document(submission_id, attrs)
    patch('/rest/v1/merchant_documents', attrs.compact.merge(updated_at: Time.current.iso8601),
          { 'submission_id' => "eq.#{submission_id}" })
  end

  def archive_merchant_document(submission_id, archived_at: Time.current)
    update_merchant_document(submission_id, {
      status: 'archived',
      archived_at: archived_at&.iso8601
    })
  end

  # Archiving a master cannot hide signed copies. Restoring it must not
  # reopen an independently retired or superseded invitation.
  def archive_merchant_documents_for_template(template_id, archived_at: Time.current)
    patch('/rest/v1/merchant_documents', {
      archived_at: archived_at.utc.iso8601(6),
      updated_at: Time.current.iso8601
    }, pending_template_filter(template_id).merge('archived_at' => 'is.null'))
  end

  def unarchive_merchant_documents_for_template(template_id, archived_at:)
    patch('/rest/v1/merchant_documents', {
      archived_at: nil,
      updated_at: Time.current.iso8601
    }, pending_template_filter(template_id).merge('archived_at' => "eq.#{archived_at.utc.iso8601(6)}"))
  end

  def pending_template_filter(template_id)
    { 'template_id' => "eq.#{template_id}", 'signed_at' => 'is.null', 'status' => 'not.in.(signed,archived,declined,expired)' }
  end

  def upsert_template_field_mappings(template_id, data_paths, agent_only_fields = [], template_name: nil)
    mappings_json = data_paths.map do |field_name, data_path|
      { fieldName: field_name, dataPath: data_path, isAutoMapped: false }
    end

    existing = get('/rest/v1/template_field_mappings', {
      'template_id' => "eq.#{template_id}",
      'select' => 'id'
    })

    if existing.any?
      patch('/rest/v1/template_field_mappings', {
        mappings: mappings_json,
        agent_only_fields: agent_only_fields
      }, { 'template_id' => "eq.#{template_id}" })
    else
      post('/rest/v1/template_field_mappings', {
        template_id: template_id,
        template_name: template_name || "Template #{template_id}",
        mappings: mappings_json,
        agent_only_fields: agent_only_fields
      })
    end
  end

  def fetch_merchant_documents(merchant_id)
    get('/rest/v1/merchant_documents', {
      'merchant_id' => "eq.#{merchant_id}",
      'select' => '*',
      'order' => 'created_at.asc'
    })
  end

  def fetch_active_merchant_documents(merchant_id)
    get('/rest/v1/merchant_documents', {
      'merchant_id' => "eq.#{merchant_id}",
      'archived_at' => 'is.null',
      'select' => '*',
      'order' => 'created_at.asc'
    })
  end

  def verified_merchant_document(merchant_id, submission_id)
    rows = get('/rest/v1/merchant_documents', {
      'merchant_id' => "eq.#{merchant_id}",
      'submission_id' => "eq.#{submission_id}",
      'archived_at' => 'is.null',
      'declined_at' => 'is.null',
      'expired_at' => 'is.null',
      'status' => 'not.in.(archived,declined,expired)',
      'sms_verification_provider' => 'eq.telnyx_verify',
      'sms_verified_at' => 'not.is.null',
      'select' => 'id,sms_verified_at,sms_verified_phone_hash,sms_verification_reference,sms_verification_profile_id',
      'limit' => '2'
    })
    rows.first if rows.one?
  end

  def find_merchant_for_document_context(email: nil)
    if email.present? && email.match?(/\A[^(),:"\\\s@]+@[^(),:"\\\s@]+\z/)
      rows = get('/rest/v1/merchants', {
        'or' => "(email.eq.#{email},business_email.eq.#{email})",
        'select' => 'id,agreement_stack_key',
        'portal_ownership_status' => 'eq.owned',
        'user_id' => 'not.is.null',
        'limit' => '2'
      })
      return rows.first if rows.one?
      return nil if rows.many?
    end

    nil
  end

  # HTTP helpers

  def get(path, params = {})
    uri = build_uri(path, params)
    request = Net::HTTP::Get.new(uri)
    add_headers(request)
    execute(uri, request)
  end

  def post(path, body)
    uri = build_uri(path)
    request = Net::HTTP::Post.new(uri)
    add_headers(request)
    request['Prefer'] = 'return=representation'
    request.body = body.to_json
    execute(uri, request)
  end

  def delete(path, params = {})
    uri = build_uri(path, params)
    request = Net::HTTP::Delete.new(uri)
    add_headers(request)
    execute(uri, request)
  end

  def patch(path, body, params = {})
    uri = build_uri(path, params)
    request = Net::HTTP::Patch.new(uri)
    add_headers(request)
    request['Prefer'] = 'return=representation'
    request.body = body.to_json
    execute(uri, request)
  end

  def build_uri(path, params = {})
    url = "#{control_plane_url}#{path}"
    url += "?#{URI.encode_www_form(params)}" if params.any?
    URI.parse(url)
  end

  def add_headers(request)
    request['apikey'] = service_role_key
    request['Authorization'] = "Bearer #{service_role_key}"
    request['Content-Type'] = 'application/json'
    request['Accept'] = 'application/json'
  end

  def execute(uri, request)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == 'https'
    http.open_timeout = 3
    http.read_timeout = 8
    http.write_timeout = 8

    response = http.request(request)

    unless response.is_a?(Net::HTTPSuccess)
      raise Error, "Split control plane API error (#{response.code})"
    end

    body = decode_body(response)
    body.blank? ? [] : JSON.parse(body)
  rescue JSON::ParserError
    raise Error, "Invalid Control Plane response"
  rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, SocketError,
         Errno::ECONNREFUSED, Errno::ECONNRESET,
         Errno::EHOSTUNREACH, Errno::ENETUNREACH => e
    raise Error, "Split control plane request failed: #{e.class}"
  end

  def decode_body(response)
    case response['content-encoding']
    when 'gzip'
      Zlib::GzipReader.new(StringIO.new(response.body)).read
    when 'deflate'
      Zlib::Inflate.inflate(response.body)
    else
      response.body
    end
  end

  def control_plane_url
    ENV.fetch('CONTROL_PLANE_URL') { raise Error, 'CONTROL_PLANE_URL not configured' }
  end

  def service_role_key
    ENV.fetch('CONTROL_PLANE_SERVICE_TOKEN') { raise Error, 'CONTROL_PLANE_SERVICE_TOKEN not configured' }
  end
end
