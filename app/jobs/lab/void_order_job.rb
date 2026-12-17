# frozen_string_literal: true

module Lab
  class VoidOrderJob < ApplicationJob
    queue_as :default

    def perform(order_id)
      Rails.logger.info("Voiding order ##{order_id} in LIMS")

      User.current = Lab::Lims::Utils.lab_user
      # Set location from order's encounter to ensure proper context
      order = Lab::LabOrder.unscoped.find(order_id)
      encounter = Encounter.unscoped.find_by(encounter_id: order.encounter_id)
      Location.current = Location.find(encounter.location_id) if encounter&.location_id
      Location.current ||= Location.find_by_name('ART clinic')

      failures = Lab::Lims::ApiFactory.create_apis.filter_map do |lims_api|
        Lab::Lims::PushWorker.new(lims_api).push_order(order)
        nil
      rescue StandardError => e
        # The other targets still get the void; the push worker retries this one later
        Rails.logger.error("Failed to void order ##{order_id} in LIMS target #{lims_api.target}: #{e.class} - #{e.message}")
        e
      end
      raise failures.first if failures.any?

      # Publish notification that order has been voided
      ActiveSupport::Notifications.instrument(
        'lab.order_voided',
        patient_id: order.patient_id,
        order_id: order.order_id,
        timestamp: Time.current
      )
    end
  end
end
