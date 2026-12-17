# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Lab::Lims::Worker do
  describe '.pull_order_targets' do
    it 'pulls from local targets before master' do
      allow(described_class).to receive(:target_names).and_return(%w[master lab lab2])

      expect(described_class.pull_order_targets).to eq(%w[lab lab2 master])
    end

    it 'pulls only from master when it is the only target' do
      allow(described_class).to receive(:target_names).and_return(%w[master])

      expect(described_class.pull_order_targets).to eq(%w[master])
    end
  end

  describe '.target_suffix' do
    it 'keeps the old lock and log names for master' do
      expect(described_class.target_suffix('master')).to eq('')
      expect(described_class.target_suffix('lab')).to eq('_lab')
    end
  end

  describe '.skip_unreachable_target?' do
    let(:api) { double('lims api', target: 'master', reachable?: false) }

    it 'skips a target that does not answer when there are several targets' do
      allow(described_class).to receive(:target_names).and_return(%w[master lab])

      expect(described_class.skip_unreachable_target?(api)).to be(true)
    end

    it 'keeps a target that answers' do
      allow(described_class).to receive(:target_names).and_return(%w[master lab])
      allow(api).to receive(:reachable?).and_return(true)

      expect(described_class.skip_unreachable_target?(api)).to be(false)
    end

    it 'never skips the only target, as before' do
      allow(described_class).to receive(:target_names).and_return(%w[master])

      expect(api).not_to receive(:reachable?)
      expect(described_class.skip_unreachable_target?(api)).to be(false)
    end
  end

  describe '.pull_orders_from' do
    let(:api) { double('lims api', target: 'lab', reachable?: false) }

    before { allow(described_class).to receive(:lims_api).with('lab').and_return(api) }

    it 'skips a target that cannot be reached when there are several targets' do
      allow(described_class).to receive(:target_names).and_return(%w[master lab])

      expect(Lab::Lims::PullWorker).not_to receive(:new)
      expect(described_class.pull_orders_from('lab', start_date: nil, accession_numbers: [], patient_id: nil)).to be(true)
    end

    it 'reports a failed pull' do
      allow(described_class).to receive(:target_names).and_return(%w[master lab])
      allow(api).to receive(:reachable?).and_return(true)
      allow(Lab::Lims::PullWorker).to receive(:new).and_raise(StandardError, 'boom')

      expect(described_class.pull_orders_from('lab', start_date: nil, accession_numbers: [], patient_id: nil)).to be(false)
    end
  end
end
