# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Templates::PortalDisclosures do
  let(:blob) { Struct.new(:checksum).new(described_class::CHECKSUM) }
  let(:document) { Struct.new(:uuid, :blob).new(described_class::SOURCE, blob) }
  let(:template) { Struct.new(:id, :documents).new(95, [document]) }
  let(:base) do
    { 'name' => 'Merchant Signature', 'type' => 'signature', 'uuid' => SecureRandom.uuid,
      'submitter_uuid' => SecureRandom.uuid, 'areas' => [{ 'page' => 0 }] }
  end
  let(:bank) do
    base.merge('uuid' => described_class::BANK_SIGNATURE, 'areas' => [{ 'page' => 11 }])
  end
  let(:contingent) { base.merge('uuid' => SecureRandom.uuid, 'areas' => [{ 'page' => 12 }]) }
  let(:fields) { [base, bank, contingent] }

  it 'separates the optional daily program and contingent authorization on each new snapshot' do
    without = described_class.apply(template, fields, nil)
    expect(without).to include(contingent)
    expect(without).not_to include(bank)
    expect(without.pluck('preferences').compact.pluck('data_path')).to include('funding.disclosure.achExcluded')
    with = described_class.apply(template, fields, nil, daily_ach: true)
    expect(with).to include(bank, contingent)
    expect(with.pluck('preferences').compact.pluck('data_path')).not_to include('funding.disclosure.achExcluded')
    expect(fields).to eq([base, bank, contingent])
    expect { described_class.apply(template, [base], nil, daily_ach: true) }.to raise_error(described_class::LayoutError)
  end

  { 'NY' => [17, 18], 'CA' => [17, 18], 'VA' => [19, 20],
    'UT' => [16], 'FL' => [16], 'CT' => [21, 22, 23] }.each do |state, pages|
    it "scopes #{state} fields to only the matching disclosure and the original signer" do
      one = described_class.apply(template, fields, state)
      expect(one).to eq(described_class.apply(template, fields, state))
      expect(one.pluck('uuid').uniq.size).to eq(one.size)
      expect(one.pluck('submitter_uuid').uniq).to eq([base.fetch('submitter_uuid')])
      additions = one.select { |f| f.dig('areas', 0, 'page') >= 15 }
      expect(additions.map { |f| f.dig('areas', 0, 'page') + 1 }.uniq.sort).to eq(pages)
      expect(additions.pluck('type').count('signature')).to eq(state == 'VA' ? 2 : 1)
      expect(additions.pluck('type').count('initials')).to eq(state == 'CT' ? 1 : 0)
      additions.each do |f|
        area = f.dig('areas', 0)
        expect(area['attachment_uuid']).to eq(document.uuid)
        expect(area['x'] + area['w']).to be <= 1
        expect(area['y'] + area['h']).to be <= 1
        expect(f['readonly']).to eq(!%w[initials signature].include?(f['type']))
        expect(f.dig('preferences', 'data_path')).to be_present if f['readonly']
      end
    end
  end

  it 'rejects stale, ambiguous and altered sources instead of using inherited coordinates' do
    expect { described_class.apply(template, fields, 'ZZ') }.to raise_error(described_class::LayoutError)
    extra = base.merge('areas' => [{ 'page' => 16 }])
    expect { described_class.apply(template, fields + [extra], 'NY') }.to raise_error(described_class::LayoutError)
    blob.checksum = 'changed'
    expect { described_class.apply(template, fields, 'VA') }.to raise_error(described_class::LayoutError)
    expect { described_class.apply(template, fields, nil) }.to raise_error(described_class::LayoutError)
  end
end
