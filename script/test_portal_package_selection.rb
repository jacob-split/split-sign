# frozen_string_literal: true

require_relative '../app/services/portal_agreement_release'

[1, 2, 94, 95, 128, 129, 130, 136, 4701].each do |template_id|
  allowed = case template_id
            when 94, 95 then [200]
            when 2, 130 then [100]
            else [0, 100]
            end
  [0, 100, 200].each do |position|
    next if PortalAgreementRelease.valid_order?(template_id, position) == allowed.include?(position)

    raise "Invalid stage for template #{template_id}"
  end
end
puts '27 package-selection policy checks passed'
