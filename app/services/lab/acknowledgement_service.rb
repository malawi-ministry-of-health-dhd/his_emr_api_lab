# frozen_string_literal: true

module Lab
  # acknoledgement service for creating lab acknowledgements
  module AcknowledgementService
    class << self
      def create_acknowledgement(params)
        order = Order.find(params[:order_id])

        Lab::LabAcknowledgement.find_by(order_id: order.id, test: params[:test])&.destroy
        # A new acknowledgement of this test is pushed again to every NLIMS target
        Lab::LimsAcknowledgementPush.where(order_id: order.id, test: params[:test]).delete_all

        Lab::LabAcknowledgement.create!(order_id: order.id, test: params[:test], pushed: false,
                                        acknowledgement_type: params[:entered_by] == 'LIMS' ? 'test_results_delivered_to_site_electronically' : 'test_results_delivered_to_site_manually',
                                        date_received: params[:date_received])
      end

      ##
      # Acknowledgements (one per order and test) not yet pushed to the given
      # NLIMS target, in primary key order after `after` (see AcknowledgementWorker).
      # Master uses the acknowledgement's own pushed flag; other targets get only
      # acknowledgements of orders pushed to them, tracked per test in
      # Lab::LimsAcknowledgementPush.
      def acknowledgements_pending_sync(batch_size, start_date: nil, after: 0, accession_numbers: [],
                                        patient_id: nil, target: Lab::Lims::Config::MASTER_TARGET)
        key = "lims_acknowledgement_statuses.#{Lab::LabAcknowledgement.primary_key}"
        query = Lab::LabAcknowledgement.joins(:order).where("#{key} > ?", after)
        query = if master_target?(target)
                  query.where(pushed: false)
                else
                  query.where(order_id: Lab::LimsOrderMapping.for_target(target).select(:order_id))
                       .where(<<~SQL.squish, target.to_s)
                         NOT EXISTS (SELECT 1 FROM lab_lims_acknowledgement_pushes pushes
                                     WHERE pushes.order_id = lims_acknowledgement_statuses.order_id
                                       AND pushes.test = lims_acknowledgement_statuses.test
                                       AND pushes.lims_target = ?)
                       SQL
                end
        query = query.where('orders.date_created >= ?', start_date) if start_date
        query = query.where(orders: {accession_number: accession_numbers}) if accession_numbers.any?
        query = query.where(orders: {patient_id: patient_id}) if patient_id
        query.order(Arel.sql("#{key} ASC")).limit(batch_size)
      end

      def push_acknowledgement(acknowledgement, lims_api, target: nil)
        target = Lab::Lims::Utils.lims_target(lims_api, target)
        Rails.logger.info("Pushing acknowledgement ##{acknowledgement.order_id} to #{target}")

        acknowledgement_dto = Lab::Lims::AcknowledgementSerializer.serialize_acknowledgement(acknowledgement)
        mapping = Lab::LimsOrderMapping.for_target(target).find_by(order_id: acknowledgement.order_id)

        ActiveRecord::Base.transaction do
          if mapping
            Rails.logger.info("Updating acknowledgement ##{acknowledgement_dto[:tracking_number]} in LIMS")
            response = lims_api.acknowledge(acknowledgement_dto)
            Rails.logger.info("Info #{response}")
            if ['results already delivered for test name given', 'test result acknowledged successfully',
                'test result already acknowledged electronically at facility'].include?(response['message'])
              mark_pushed(acknowledgement, target)
            else
              Rails.logger.error("Failed to process acknowledgement for tracking number ##{acknowledgement_dto[:tracking_number]} in LIMS")
            end
          else
            Rails.logger.info("No mapping found for acknowledgement ##{acknowledgement_dto[:tracking_number]}")
          end
        end
      end

      private

      def master_target?(target)
        target.to_s == Lab::Lims::Config::MASTER_TARGET
      end

      def mark_pushed(acknowledgement, target)
        if master_target?(target)
          acknowledgement.pushed = true
          acknowledgement.date_pushed = Time.now
          acknowledgement.save!
        else
          Lab::LimsAcknowledgementPush.find_or_create_by!(order_id: acknowledgement.order_id, test: acknowledgement.test,
                                                          lims_target: target.to_s) do |push|
            push.pushed_at = Time.now
          end
        end
      end
    end
  end
end
