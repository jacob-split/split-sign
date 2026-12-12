# frozen_string_literal: true

module Templates
  # These page coordinates apply only to the reviewed, unmodified attachment.
  # Each state adds fields solely to its printed disclosure, scoped to one snapshot.
  module PortalDisclosures
    class LayoutError < ArgumentError; end

    BANK_SIGNATURE = 'a742c0e0-4d71-49a5-928e-77951ada5127'
    BANK_FIELDS = [BANK_SIGNATURE, '6c9019cf-a521-5724-a809-218db067f2ab',
                   '01ad6841-80fc-53bb-bf96-25b960766d2e', 'f63585d2-6d2c-53d8-afa0-b72404ec5455',
                   '8e95e42b-a011-56c9-8038-adb2b3a27fbd'].freeze
    SOURCE = '80ece0db-124e-4d68-a025-44ee21094162'
    CHECKSUM = 'UK4Prd/n3ClBDGKDAQxbjg=='
    GROUPS = { 'FL' => 'offer', 'UT' => 'offer', 'NY' => 'weekly', 'CA' => 'weekly',
               'VA' => 'virginia', 'CT' => 'connecticut' }.freeze
    LAYOUTS = JSON.parse(File.read(File.expand_path('portal_disclosures.json', __dir__))).freeze

    module_function

    def apply(template, fields, state, daily_ach: false)
      return fields unless template.id == 95

      state = state.presence
      raise LayoutError, 'Unknown disclosure' if state && !GROUPS.key?(state)

      document = template.documents.detect { |item| item.uuid == SOURCE }
      verified = document && document.blob.checksum == CHECKSUM
      role = fields.filter_map { |field| field['submitter_uuid'] }.uniq
      if !verified || !role.one? || fields.any? { |f| f['areas'].any? { |area| area['page'] >= 15 } }
        raise LayoutError, 'Funding template changed. Review disclosure layout.'
      end

      # The optional bank viewing program and the separate contingent ACH
      # authorization are different pages. Never sign the former by default.
      program, other = fields.partition { |field| field['areas'].any? { |a| a['page'] == 11 } }
      if program.any? { |f| !BANK_FIELDS.include?(f['uuid']) || f['areas'].size != 1 } ||
         (daily_ach && program.none? { |f| f['uuid'] == BANK_SIGNATURE && f['type'] == 'signature' })
        raise LayoutError, 'Review the optional bank verification page.'
      end
      fields = other unless daily_ach
      additions = LAYOUTS.fetch('common') + LAYOUTS.fetch(GROUPS[state], [])
      additions += LAYOUTS.fetch('excluded') unless daily_ach
      fields + additions.map do |name, uuid, path, kind, page, x, y, width, height, size, align|
        raise LayoutError, 'Duplicate disclosure field' if fields.any? { |f| f['name'] == name || f['uuid'] == uuid }

        area = PortalLayout.position({ 'page' => page, 'attachment_uuid' => SOURCE }, x, y, width, height, size, align)
        data = { 'name' => name, 'uuid' => uuid, 'type' => kind, 'submitter_uuid' => role.first, 'areas' => [area],
                 'readonly' => path.present?, 'required' => true, 'preferences' => {} }
        data['preferences']['data_path'] = path if path.present?
        PortalLayout.text_preferences(data, size, align)
      end
    end
  end
end
