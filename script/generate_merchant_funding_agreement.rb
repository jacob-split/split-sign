# frozen_string_literal: true

# Keep the old operator command safe for existing runbooks. Only Portal
# Admin can publish a packet tied to its approved terms and SMS release.
require 'json'
require_relative '../lib/funding_deal_terms'

config_path = ARGV.fetch(0) { abort 'Open Funding agreements on the merchant account in Portal Admin.' }
FundingDealTerms.parse!(JSON.parse(File.read(config_path)))
abort 'Preflight only. Nothing was generated. Review terms and send from Funding agreements in Portal Admin.'
