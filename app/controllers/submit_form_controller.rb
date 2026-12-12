# frozen_string_literal: true

class SubmitFormController < ApplicationController
  layout 'form'

  around_action :with_browser_locale, only: %i[show completed success]
  skip_before_action :authenticate_user!
  skip_before_action :verify_authenticity_token, only: :update, if: :trusted_embedded_signing_request?
  skip_authorization_check

  before_action :load_submitter, only: %i[show update completed]
  before_action :maybe_render_locked_page, only: :show
  before_action :require_portal_proof, only: %i[show update completed]
  before_action :maybe_require_link_2fa, only: %i[show update]

  CONFIG_KEYS = [].freeze

  def show
    submission = @submitter.submission

    return redirect_to submit_form_completed_path(@submitter.slug) if @submitter.completed_at?
    return render :email_2fa if require_email_2fa?(@submitter)

    @form_configs = Submitters::FormConfigs.call(@submitter, CONFIG_KEYS)

    return render :awaiting if (@form_configs[:enforce_signing_order] ||
                                submission.template&.preferences&.dig('submitters_order') == 'preserved') &&
                               !Submitters.current_submitter_order?(@submitter)

    Submissions.preload_with_pages(submission)

    Submitters::MaybeUpdateDefaultValues.call(@submitter, current_user) unless @portal_review

    @attachments_index = build_attachments_index(submission)

    return if @portal_review
    return unless @form_configs[:prefill_signature]

    if (user_signature = UserConfigs.load_signature(current_user))
      @signature_attachment = ActiveStorage::Attachment.find_or_create_by!(
        blob_id: user_signature.blob_id,
        name: 'attachments',
        record: @submitter
      )
    end

    @signature_attachment ||=
      Submitters::MaybeAssignDefaultBrowserSignature.call(@submitter, params, cookies, @attachments_index.values)

    @attachments_index[@signature_attachment.uuid] = @signature_attachment if @signature_attachment
  end

  def update
    if require_email_2fa?(@submitter)
      return render json: { error: I18n.t('verification_required_refresh_the_page_and_pass_2fa') },
                    status: :unprocessable_content
    end

    if @submitter.completed_at?
      return render json: { error: I18n.t('form_has_been_completed_already') }, status: :unprocessable_content
    end

    if @submitter.submission.template&.archived_at? || @submitter.submission.archived_at?
      return render json: { error: I18n.t('form_has_been_archived') }, status: :unprocessable_content
    end

    if @submitter.submission.expired?
      return render json: { error: I18n.t('form_has_been_expired') }, status: :unprocessable_content
    end

    if @submitter.declined_at?
      return render json: { error: I18n.t('form_has_been_declined') },
                    status: :unprocessable_content
    end

    Submitters::SubmitValues.call(@submitter, params, request)

    head :ok
  rescue Submitters::SubmitValues::RequiredFieldError => e
    Rollbar.warning("Required field #{@submitter.id}: #{e.message}") if defined?(Rollbar)

    render json: { field_uuid: e.message }, status: :unprocessable_content
  rescue Submitters::SubmitValues::ValidationError => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  def completed
    raise ActionController::RoutingError, I18n.t('not_found') if @submitter.account.archived_at?

    redirect_to submit_form_path(params[:submit_form_slug]) if require_email_2fa?(@submitter)
  end

  def success; end

  private

  # Only the authenticated portal server can request a review of the selected
  # merchant occurrence. Never apply this exception to uploads or submission.
  def portal_review?
    return false unless request.get? && action_name == 'show' && !@submitter.completed_at?
    return false if @submitter.submission.archived_at? || @submitter.declined_at? || @submitter.submission.expired?
    return false if @submitter.submission.template&.archived_at?
    return false unless request.headers['X-Portal-Review'].present? && request.headers['X-Auth-Token'].present?
    return false unless @submitter.metadata['merchant_id'].to_s == request.headers['X-Portal-Review']
    return false unless @submitter.submission_id.to_s == request.headers['X-Portal-Submission']

    sha256 = Digest::SHA256.hexdigest(request.headers['X-Auth-Token'])
    User.joins(:access_token).active.exists?(account_id: @submitter.account.id, access_token: { sha256: })
  end

  def require_portal_proof
    return unless MerchantSigningProof.required?(@submitter)

    response.headers['Cache-Control'] = 'private, no-store'
    @portal_review = portal_review?
    return if @portal_review || @submitter.completed_at? || MerchantSigningProof.valid?(@submitter)

    message = 'Open this agreement from the merchant portal and verify your phone to continue.'
    return render json: { error: message }, status: :forbidden if action_name == 'update'

    render plain: message, status: :forbidden
  end

  def trusted_embedded_signing_request?
    api_submitter_signing_link? || trusted_portal_signing_origin? || portal_submitter_signing_request?
  end

  def api_submitter_signing_link?
    Submitter.joins(:submission).where(slug: params[:slug], submissions: { source: 'api' }).exists?
  end

  def portal_submitter_signing_request?
    return false unless params[:portal_signing_flow] == 'true'

    submitter = Submitter.find_by(slug: params[:slug] || params[:submit_form_slug])

    submitter&.preferences&.dig('portal_signing_url').present? ||
      submitter&.metadata&.dig('merchant_id').present?
  end

  def trusted_portal_signing_origin?
    allowed_origins = ENV.fetch(
      'PORTAL_SIGNING_ORIGINS',
      'https://www.split-llc.com,https://split-llc.com'
    ).split(',').map(&:strip).reject(&:blank?)

    candidate_origins = [request.origin.to_s]

    if request.referer.present?
      candidate_origins << URI.parse(request.referer).then { |uri| "#{uri.scheme}://#{uri.host}" }
    end

    if request.headers['X-Forwarded-Host'].present?
      forwarded_proto = request.headers['X-Forwarded-Proto'].presence || 'https'
      candidate_origins << "#{forwarded_proto}://#{request.headers['X-Forwarded-Host']}"
    end

    (candidate_origins.compact_blank & allowed_origins).any?
  rescue URI::InvalidURIError
    false
  end

  def maybe_require_link_2fa
    return if @submitter.submission.source != 'link'
    return unless @submitter.submission.template&.preferences&.dig('shared_link_2fa') == true
    return if cookies.encrypted[:email_2fa_slug] == @submitter.slug
    return if @submitter.email == current_user&.email && current_user&.account_id == @submitter.account_id

    redirect_to start_form_path(@submitter.submission.template.slug)
  end

  def maybe_render_locked_page
    return render :archived if @submitter.submission.template&.archived_at? ||
                               @submitter.submission.archived_at? ||
                               @submitter.account.archived_at?
    return render :expired if @submitter.submission.expired?

    render :declined if @submitter.declined_at?
  end

  def load_submitter
    @submitter = Submitter.find_by!(slug: params[:slug] || params[:submit_form_slug])
  end

  def build_attachments_index(submission)
    ActiveStorage::Attachment.where(record: submission.submitters, name: :attachments)
                             .preload(:blob).index_by(&:uuid)
  end

  def require_email_2fa?(submitter)
    return false if submitter.submission.template&.preferences&.dig('require_email_2fa') != true &&
                    submitter.preferences['require_email_2fa'] != true
    return false if cookies.encrypted[:email_2fa_slug] == submitter.slug

    true
  end
end
