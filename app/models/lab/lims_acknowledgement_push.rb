# frozen_string_literal: true

module Lab
  # Records that the acknowledgement of an order's test was pushed to an NLIMS
  # target other than master (master uses LimsAcknowledgementStatus#pushed).
  class LimsAcknowledgementPush < ApplicationRecord
    validates_presence_of :order_id, :test, :lims_target, :pushed_at
    validates_uniqueness_of :test, scope: %i[order_id lims_target]

    scope :for_target, ->(target) { where(lims_target: target.to_s) }
  end
end
