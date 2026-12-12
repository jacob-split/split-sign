# frozen_string_literal: true

module Templates
  # Correct the imported field geometry on new portal snapshots only. Do not
  # rewrite the authoring PDF, its reusable master or any existing submission.
  module PortalFields
    EQUIPMENT = '28046a5f-d1bb-4f89-825b-a21bd65ba0d3'
    INSTALLATION = '8d681a67-0514-46f9-9463-c19ed0a0d624'
    SERIAL = 'dfde9040-1305-4304-b8be-c8afadf456c4'
    MAILING = {
      'd8773df1-4ff6-4279-a916-4c3f77fe6329' => ['Mailing Address', '794b826d-727d-4f39-ad4f-85c83c2100a0'],
      '3d1f04d1-588f-4abc-89fc-cd0aca2484b6' => ['Mailing City', 'ae8d1ee1-32ae-4c0d-ba38-dd17d1273acc'],
      'b2e98fc6-9fc8-4c3e-bbb8-c3a6a020af93' => ['Mailing State', 'eddc5eeb-dd7c-4281-a0d0-d5919b33aa2f'],
      'e4606b61-2ec9-49fa-81aa-017c81b2a04d' => ['Mailing Zip', '73304baa-3090-489b-a8a9-159a1130067a']
    }.freeze
    PURCHASE = '5b0fcae1-edbc-4b26-8a07-490d4d047989'
    PRIOR = '79d85e83-f7ed-44d1-8844-b95ab6837a38'
    ACH = 'abc8f91b-0325-4e64-bc6e-eebb9d1fc822'
    ORIGINATION = '669001ba-e9d1-4dd8-a9c1-efc98440c76d'
    NET = '4b8f6434-fd16-4d1a-83aa-bb1e6ec5b414'
    LEGAL = '66b3eb96-5ca2-4ca9-9d9f-f0212ed72915'
    HOLDER = '22081a68-a0d9-4c3f-9342-c765f7f35ca2'

    module_function

    def call(template, disclosure_state: nil, daily_ach: false)
      PortalDisclosures.apply(template, PortalLayout.apply(normalize(template)), disclosure_state, daily_ach:)
    end

    def normalize(template)
      return installation_fields(template.fields) if template.id == 2
      return template.fields unless template.id == 95

      fields = template.fields.deep_dup
      index = fields.index_by { |field| field['uuid'] }
      return fields unless (MAILING.keys + [PURCHASE, PRIOR, ACH, ORIGINATION, NET, LEGAL, HOLDER]).all? { |id| index[id] }
      return fields unless MAILING.keys.all? do |id|
        index[id]['areas'].map { |a| [a['page'], a['y'].round(3)] }.sort == [[0, 0.132], [0, 0.169]]
      end

      MAILING.each do |id, (name, uuid)|
        street, mailing = index[id]['areas'].sort_by { |a| a['y'] }
        index[id]['areas'] = [street]
        fields << index[id].deep_dup.merge('name' => name, 'uuid' => uuid, 'areas' => [mailing])
      end

      holder = index[HOLDER]['areas'].first
      index[LEGAL]['areas'].reject! { |area| area.slice('page', 'x', 'y') == holder.slice('page', 'x', 'y') }
      # The itemization has five consecutive rows. The printed fee schedule
      # on page 11 is static and has no ACH field.
      area = index[PRIOR]['areas'].first
      index[PURCHASE]['areas'][1] = money_area(area, 0.422)
      index[PRIOR]['areas'] = [money_area(area, 0.437)]
      index[ACH].merge!('name' => 'ACH Program Fee', 'areas' => [money_area(area, 0.451)])
      index[ORIGINATION].merge!('name' => 'Origination Fee', 'areas' => [money_area(area, 0.4645)])
      index[NET]['areas'] = [money_area(area, 0.4785)]
      fields
    end

    # The installation receipt has a printed serial column alongside the
    # description. The original import included only the description.
    def installation_fields(fields)
      return fields if fields.any? { |field| field['uuid'] == SERIAL || field['name'] == 'installation_serial' }

      equipment = fields.find { |field| field['uuid'] == EQUIPMENT }
      area = equipment&.dig('areas', 0)
      return fields unless area && area['attachment_uuid'] == INSTALLATION && area['page'].zero? &&
                           area['x'].round(3) == 0.069 && area['y'].round(3) == 0.407

      serial = equipment.deep_dup.except('default_value', 'preferences', 'conditions')
      fields + [serial.merge('name' => 'installation_serial', 'uuid' => SERIAL,
                             'areas' => [area.merge('x' => 0.532, 'w' => 0.398)])]
    end

    def money_area(area, top)
      area.merge('x' => 0.495, 'w' => 0.088, 'y' => top, 'h' => 0.0125)
    end
  end
end
