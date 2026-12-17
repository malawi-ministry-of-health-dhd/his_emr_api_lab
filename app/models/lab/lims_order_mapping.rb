# frozen_string_literal: true

module Lab
  # Records that an order was pushed to an NLIMS target (see Lab::Lims::Config.targets).
  # One row per order and target.
  class LimsOrderMapping < ApplicationRecord
    belongs_to :order, class_name: 'LabOrder', foreign_key: 'order_id'

    validates_presence_of :lims_id, :order_id, :lims_target
    validates_uniqueness_of :order_id, scope: :lims_target
    validates_uniqueness_of :lims_id, scope: :lims_target

    scope :for_target, ->(target) { where(lims_target: target.to_s) }
  end
end
