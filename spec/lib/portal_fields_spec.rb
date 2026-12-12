# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Templates::PortalFields do
  let(:template) { Struct.new(:id, :fields).new(2, [equipment]) }
  let(:equipment) do
    { 'name' => 'installation_equipment', 'type' => 'text', 'uuid' => described_class::EQUIPMENT,
      'default_value' => 'Equipment', 'preferences' => { 'data_path' => 'computed.equipment_description' },
      'areas' => [{ 'x' => 0.069, 'y' => 0.407, 'page' => 0, 'attachment_uuid' => described_class::INSTALLATION }] }
  end

  it 'adds one independent serial field to the matching receipt without changing existing copies' do
    fields = described_class.call(template)
    expect(fields.last).to include('name' => 'installation_serial', 'uuid' => described_class::SERIAL)
    expect(fields.last).not_to have_key('preferences')
    expect(fields.last).not_to have_key('default_value')
    expect(fields.last.dig('areas', 0, 'x')).to be > 0.5
    expect(template.fields).to eq([equipment])
    template.fields = fields
    expect(described_class.call(template)).to eq(fields)
  end

  it 'leaves replacement documents alone' do
    equipment['areas'].first['attachment_uuid'] = SecureRandom.uuid
    expect(described_class.call(template)).to eq([equipment])
  end
end
