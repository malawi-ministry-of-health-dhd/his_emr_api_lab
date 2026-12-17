# frozen_string_literal: true

module Lab
  # One acknowledgement per resulted test of an order.
  class LabAcknowledgement < ::LimsAcknowledgementStatus
    ##
    # The table's own primary key: `id` once AddIdToLimsAcknowledgementStatuses
    # has run, `order_id` before. Host apps may still declare order_id.
    def self.primary_key
      return @lab_primary_key if defined?(@lab_primary_key)

      @lab_primary_key = connection.schema_cache.primary_keys(table_name) || super
    end
  end
end
