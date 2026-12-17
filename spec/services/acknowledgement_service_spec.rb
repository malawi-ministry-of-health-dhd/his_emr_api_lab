# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Lab::AcknowledgementService do
  let(:order) { create_order(create(:patient)) }
  let(:acknowledgement) do
    Lab::LabAcknowledgement.create!(order_id: order.order_id, test: create(:concept_name).concept_id, pushed: false,
                                    acknowledgement_type: 'test_results_delivered_to_site_manually',
                                    date_received: Time.now)
  end
  let(:accepted) { { 'message' => 'test result acknowledged successfully' } }

  before do
    allow(Lab::Lims::AcknowledgementSerializer).to receive(:serialize_acknowledgement)
      .and_return({ tracking_number: order.accession_number })
  end

  def map_order(target)
    Lab::LimsOrderMapping.create!(order_id: order.order_id, lims_id: order.accession_number, lims_target: target,
                                  pushed_at: Time.now)
  end

  def pending(target)
    described_class.acknowledgements_pending_sync(100, target:).map(&:order_id)
  end

  describe '.create_acknowledgement' do
    it 'keeps one acknowledgement per test of an order' do
      first_test = create(:concept_name).concept_id
      second_test = create(:concept_name).concept_id

      described_class.create_acknowledgement(order_id: order.order_id, test: first_test, entered_by: 'LIMS',
                                             date_received: Time.now)
      described_class.create_acknowledgement(order_id: order.order_id, test: second_test, entered_by: 'LIMS',
                                             date_received: Time.now)

      expect(Lab::LabAcknowledgement.where(order_id: order.order_id).pluck(:test)).to contain_exactly(first_test, second_test)
    end

    it 'replaces the acknowledgement of the same test, to be pushed again' do
      test = create(:concept_name).concept_id
      described_class.create_acknowledgement(order_id: order.order_id, test:, entered_by: 'LIMS', date_received: Time.now)
      Lab::LimsAcknowledgementPush.create!(order_id: order.order_id, test:, lims_target: 'lab', pushed_at: Time.now)

      described_class.create_acknowledgement(order_id: order.order_id, test:, entered_by: 'LIMS', date_received: Time.now)

      expect(Lab::LabAcknowledgement.where(order_id: order.order_id).count).to eq(1)
      expect(Lab::LimsAcknowledgementPush.where(order_id: order.order_id)).to be_empty
    end
  end

  describe '.acknowledgements_pending_sync' do
    it 'uses the pushed flag for master, as before' do
      acknowledgement

      expect(pending('master')).to include(order.order_id)
    end

    it 'lists an acknowledgement for another target only once the order was pushed there' do
      acknowledgement
      expect(pending('lab')).not_to include(order.order_id)

      map_order('lab')
      expect(pending('lab')).to include(order.order_id)
    end
  end

  describe '.push_acknowledgement' do
    let(:lab_api) { double('lab api', target: 'lab', acknowledge: accepted) }
    let(:master_api) { double('master api', target: 'master', acknowledge: accepted) }

    it 'marks a push to master on the acknowledgement' do
      map_order('master')

      described_class.push_acknowledgement(acknowledgement, master_api)

      expect(acknowledgement.reload.pushed).to be_truthy
      expect(Lab::LimsAcknowledgementPush.where(order_id: order.order_id)).to be_empty
    end

    it 'records a push to another target without touching the master flag' do
      map_order('lab')

      described_class.push_acknowledgement(acknowledgement, lab_api)

      expect(acknowledgement.reload.pushed).to be_falsey
      expect(Lab::LimsAcknowledgementPush.for_target('lab').where(order_id: order.order_id)).to exist
      expect(pending('lab')).not_to include(order.order_id)
    end

    it 'tracks each test of an order separately on another target' do
      map_order('lab')
      second = Lab::LabAcknowledgement.create!(order_id: order.order_id, test: create(:concept_name).concept_id,
                                               pushed: false, acknowledgement_type: 'test_results_delivered_to_site_manually',
                                               date_received: Time.now)

      described_class.push_acknowledgement(acknowledgement, lab_api)

      expect(described_class.acknowledgements_pending_sync(100, target: 'lab').map(&:id)).to eq([second.id])
    end

    it 'does not push to a target the order was not pushed to' do
      map_order('master')

      expect(lab_api).not_to receive(:acknowledge)
      described_class.push_acknowledgement(acknowledgement, lab_api)
    end
  end
end
