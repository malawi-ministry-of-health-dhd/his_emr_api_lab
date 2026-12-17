# frozen_string_literal: true

# Acknowledgements (one per order and test) pushed to NLIMS targets other
# than master. Master keeps using lims_acknowledgement_statuses.pushed.
class CreateLabLimsAcknowledgementPushes < ActiveRecord::Migration[5.2]
  def up
    return if table_exists?(:lab_lims_acknowledgement_pushes)

    create_table :lab_lims_acknowledgement_pushes do |t|
      t.integer :order_id, null: false
      t.integer :test, null: false
      t.string :lims_target, null: false
      t.datetime :pushed_at, null: false

      t.timestamps

      t.foreign_key :orders, primary_key: :order_id, column: :order_id
      t.index %i[order_id test lims_target], unique: true, name: 'index_lab_lims_ack_pushes_on_order_test_target'
    end
  end

  def down
    drop_table :lab_lims_acknowledgement_pushes if table_exists?(:lab_lims_acknowledgement_pushes)
  end
end
