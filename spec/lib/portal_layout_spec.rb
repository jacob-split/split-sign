# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Templates::PortalLayout do
  let(:doc) { '261f73b2-b956-4eb1-8f81-763694af5cc7' }
  let(:role) { SecureRandom.uuid }

  def text_field(key, value)
    page, _, _, _, _, _, _, (x, y, w, h) = described_class::DOCUMENTS.fetch(doc).fetch(key).first
    { 'name' => 'Example', 'type' => 'text', 'uuid' => key, 'submitter_uuid' => role, 'readonly' => true,
      'preferences' => { 'font' => 'Helvetica', 'font_size' => 22 }, 'default_value' => value,
      'areas' => [{ 'attachment_uuid' => doc, 'page' => page, 'x' => x / 612.0, 'y' => y / 792.0,
                    'w' => w / 612.0, 'h' => h / 792.0 }] }
  end

  it 'keeps all reviewed rectangles inside their paper and apart from one another' do
    expect(described_class::DOCUMENTS.size).to eq(9)
    described_class::DOCUMENTS.each do |attachment, entries|
      rectangles = entries.flat_map { |id, rows| rows.map { |row| [id, *row] } }
      Array(described_class::SUPPLEMENTS[attachment]).each do |name, _, _, *row|
        rectangles << [name, *row]
      end
      rectangles.each do |id, page, x, y, w, h, size, align|
        expect(page).to be >= 0
        expect([x, y].min).to be >= 0
        expect([w, h].min).to be_positive
        expect(x + w).to be <= 612
        expect(y + h).to be <= 792
        expect(align).to be_in(%w[left right center]) if size.positive?
      end
      rectangles.combination(2) do |(id, p, x, y, w, h), (id2, p2, x2, y2, w2, h2)|
        next unless p == p2
        next if x + w <= x2 || x2 + w2 <= x || y + h <= y2 || y2 + h2 <= y

        overlap = ([x + w, x2 + w2].min - [x, x2].max) * ([y + h, y2 + h2].min - [y, y2].max)
        expect(overlap).to be <= 0.1, "Page #{p + 1}: #{id} overlaps #{id2} by #{overlap} sq pt"
      end
    end
  end

  it 'gives Payzli per-item amounts equal clearance from the printed dollar signs' do
    # Measured right edges of the currency marks in the approved page 2 artwork.
    entries = described_class::DOCUMENTS.fetch('4c27763d-5b95-4fb3-bfe9-65791bf44df1').values.flatten(1)
    cells = entries.select { |page, _, y| page == 1 && y == 435.5 }.sort_by { |row| row[1] }
    edges = [126.45, 179.72, 231.20, 280.52, 332.42, 383.57]
    expect(cells.size).to eq(edges.size)
    cells.zip(edges).each do |(_, x, _, _, _, size, align), edge|
      expect([size, align]).to eq([9, 'left'])
      gap = x + Submissions::GenerateResultAttachments::TEXT_LEFT_MARGIN - edge
      expect(gap).to be_within(0.2).of(2.2)
    end
  end

  it 'fits the three address values on the same line without changing the reusable fields' do
    fields = described_class::LOCALITY.zip(%w[Denver CO 80202]).map { |id, str| text_field(id, str) }
    source = fields.deep_dup
    result = described_class.apply(fields)
    described_class.fit!(result)
    expect(fields).to eq(source)
    expect(result.first['preferences']).not_to have_key('font')
    expect(result.first['preferences']['font_size']).to eq(9.5)
    (0..1).each do |index|
      first, second = result[index, 2].map { |f| f['areas'].first }
      expect(first['y']).to eq(second['y'])
      expect((second['x'] - first['x'] - first['w']) * 612).to be_within(0.01).of(4)
    end
    expect(result.count { |field| field['name'] == 'equipment_location_if_different' }).to eq(1)
    expect(described_class.apply(result)).to eq(result)
  end

  it 'respects subsequent author edits to field position and does not touch other attachments' do
    original = text_field(described_class::LOCALITY.first, 'Denver')
    original['areas'].first['x'] += 0.02
    expect(described_class.apply([original])).to eq([original])
    original['areas'].first['attachment_uuid'] = SecureRandom.uuid
    expect(described_class.apply([original])).to eq([original])
  end

  it 'stops before signing if a value cannot fit, without logging the contents' do
    long = text_field(described_class::LOCALITY.first, 'PRIVATE' * 160)
    expect { described_class.fit!(described_class.apply([long])) }
      .to raise_error(Submissions::CreateFromSubmitters::BaseError, 'Review print space for Example before signing')
  end
end
