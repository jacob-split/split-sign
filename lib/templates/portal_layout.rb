# frozen_string_literal: true

module Templates
  # Reviewed US Letter PDFs keyed by attachment and field UUID. Each occurrence
  # stores [page, x, y, width, height, points, align, original rectangle] in PDF
  # points from the top left. Page numbers start at zero. Never move a field the
  # author has since repositioned or mutate the master or a signed submission.
  module PortalLayout
    DOCUMENTS = Dir.glob(File.expand_path('portal_layouts/*.json', __dir__)).to_h do |path|
      [File.basename(path, '.json'), JSON.parse(File.read(path))]
    end.freeze
    SUPPLEMENTS = JSON.parse(File.read(File.expand_path('portal_supplements.json', __dir__))).freeze
    WRAP_LINE_HEIGHT = 0.9 # Noto ascender + descender is 1.362 em.
    WIDTH = 612.0
    HEIGHT = 792.0
    LOCALITY = %w[a206d881-66ff-414d-8097-410022299521 97bd20c3-0313-4fd4-98a0-7ef78774082c
                  18e62b07-d4f5-4bcb-82f8-dc0de4ba94b7].freeze
    module_function

    def apply(fields)
      result = fields.map do |field|
        areas = field['areas']
        next field if areas.blank?

        document = areas.first['attachment_uuid']
        entries = DOCUMENTS.dig(document, field['uuid'])
        next field unless entries && entries.length == areas.length
        next field unless areas.all? { |area| area['attachment_uuid'] == document }

        updated = field.deep_dup
        remaining = entries.dup
        matched = updated['areas'].all? do |area|
          index = remaining.index { |e| e.first == area['page'] && same_rectangle?(area, e.last) }
          index && position(area, *remaining.delete_at(index)[1, 6])
        end
        next field unless matched

        text_preferences(updated, *entries.first[5, 2])
      end
      supplement(result)
    end

    def same_rectangle?(area, original)
      return false unless %w[x y w h].all? { |k| area[k].is_a?(Numeric) }

      actual = [area['x'] * WIDTH, area['y'] * HEIGHT, area['w'] * WIDTH, area['h'] * HEIGHT]
      actual.zip(original).all? { |a, b| (a - b).abs <= 0.02 }
    end

    def position(area, x, y, width, height, size, align)
      area.merge!('x' => x / WIDTH, 'y' => y / HEIGHT, 'w' => width / WIDTH, 'h' => height / HEIGHT)
      area.merge!('portal_font_size' => size, 'portal_align' => align) if size.positive?
      area
    end

    def text_preferences(field, size, align)
      return field if size.zero?

      # The installation form prints its own dollar sign. Keep two decimals
      # in a text cell so number normalization cannot turn 59.00 into 59.
      field['type'] = 'text' if field['uuid'] == '855e8454-d402-4c07-8fc3-740ed0a934e3'
      preferences = (field['preferences'] || {}).except('font', 'font_type')
      field['preferences'] = preferences.merge('font_size' => size, 'portal_layout' => true, 'align' => align,
                                                'valign' => 'center')
      field
    end

    # Only add missing printed cells on their reviewed single-role attachment.
    # Entries specify the field name, UUID, binding, and one rectangle.
    def supplement(fields)
      fields.group_by { |f| f.dig('areas', 0, 'attachment_uuid') }.each do |document, existing|
        next unless SUPPLEMENTS.key?(document)
        next unless existing.any? { |f| f.dig('preferences', 'portal_layout') }

        roles = existing.pluck('submitter_uuid').compact.uniq
        next unless roles.one?

        SUPPLEMENTS[document].each do |name, uuid, path, page, x, y, width, height, size, align|
          next if fields.any? { |f| f['uuid'] == uuid || f['name'] == name }

          area = position({ 'attachment_uuid' => document, 'page' => page }, x, y, width, height, size, align)
          entry = { 'name' => name, 'uuid' => uuid, 'type' => size.zero? ? 'checkbox' : 'text',
                    'readonly' => true, 'required' => false, 'submitter_uuid' => roles.first,
                    'preferences' => { 'data_path' => path }, 'areas' => [area] }
          fields << text_preferences(entry, size, align)
        end
      end
      fields
    end

    # The lease application prints one line for city, state and ZIP. Position
    # three separately bound values together, with a consistent word space.
    def set_locality(fields, font)
      city, state, zip = LOCALITY.map { |id| fields.find { |f| f['uuid'] == id } }
      return unless [city, state, zip].all? { |f| f&.dig('preferences', 'portal_layout') && f['default_value'].present? }

      left = city['areas'].first['x']
      [city, state, zip].each do |field|
        area = field['areas'].first
        width = HexaPDF::Layout::TextFragment.create(field['default_value'].to_s, font:, font_size: 9.5).width
        area['x'] = left
        area['w'] = [(width + 2) / WIDTH, area['w']].min
        left += area['w'] + (4.0 / WIDTH)
      end
    end

    def fit!(fields)
      printable = fields.select do |field|
        field['readonly'] && field.dig('preferences', 'portal_layout') && field['default_value'].present? &&
          field['areas'].present? && field['areas'].all? { |area| area.key?('portal_font_size') }
      end
      return if printable.empty?

      font = HexaPDF::Document.new.fonts.add(Submissions::GenerateResultAttachments::FONT_NAME)
      set_locality(printable, font)
      printable.each do |field|
        string = field['type'] == 'date' ? '00/00/0000' : field['default_value'].to_s
        natural = HexaPDF::Layout::TextFragment.create(string, font:, font_size: 10).width
        next if natural.zero?

        field['areas'].each do |area|
          area['portal_font_size'] = fitted_size(field, area, string, natural, font)
        end
        field['preferences']['font_size'] = field['areas'].first['portal_font_size']
      end
    end

    def fitted_size(field, area, string, natural, font)
      available = area['w'] * WIDTH - 1.5
      maximum = area.fetch('portal_font_size').to_f
      single = [maximum, (available * 10 / natural).floor(1)].min
      return single if single >= 6.5 && !string.include?("\n")

      # Longer entries can use a second line where the form has room for it.
      # Prefer one line above 6.5pt. Do not clip, abbreviate or print over
      # nearby labels if the text cannot be represented in the available space.
      if field['type'] == 'text'
        # The lease's single description rule has 19.5 pt of free height.
        # Use it only for wrapped descriptions so ordinary text stays on the baseline.
        room = area['h'] * HEIGHT
        room = 19.5 if field['uuid'] == 'c7e13675-6960-43ad-aa29-1dcab8bc2a9c'
        size = [maximum, 8.0].min
        while size > [single, 4.24].max
          fragment = HexaPDF::Layout::TextFragment.create(string, font:, font_size: size, line_height: size * WRAP_LINE_HEIGHT)
          result = HexaPDF::Layout::TextLayouter.new(font:, font_size: size).fit([fragment], available, 792)
          if result.lines.sum(&:height) <= room && result.lines.size * size * 1.23 <= room
            area['y'] -= room / HEIGHT - area['h']
            area['h'] = room / HEIGHT
            area['portal_multiline'] = true
            return size
          end

          size -= 0.25
        end
      end
      return single if single >= 4.0 && !string.include?("\n")

      raise Submissions::CreateFromSubmitters::BaseError, "Review print space for #{field['name']} before signing"
    end
  end
end
