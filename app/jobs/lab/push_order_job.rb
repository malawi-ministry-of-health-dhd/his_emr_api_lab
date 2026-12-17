# frozen_string_literal: true

module Lab
  ##
  # Push an order to every NLIMS target.
  class PushOrderJob < ApplicationJob
    def perform(order_id)
      failures = Lab::Lims::ApiFactory.create_apis.filter_map do |lims_api|
        Lab::Lims::PushWorker.new(lims_api).push_order_by_id(order_id)
        nil
      rescue StandardError => e
        # The other targets still get the order; the push worker retries this one later
        Rails.logger.error("Failed to push order ##{order_id} to LIMS target #{lims_api.target}: #{e.class} - #{e.message}")
        e
      end

      raise failures.first if failures.any?
    end
  end
end
