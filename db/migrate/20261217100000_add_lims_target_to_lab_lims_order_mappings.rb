# frozen_string_literal: true

# An order is pushed to every configured NLIMS target (see Lab::Lims::Config.targets),
# so it gets one mapping per target. Existing mappings were all pushed to master.
class AddLimsTargetToLabLimsOrderMappings < ActiveRecord::Migration[5.2]
  INDEX_NAME = 'index_lab_lims_order_mappings_on_order_id_and_lims_target'

  def up
    unless column_exists?(:lab_lims_order_mappings, :lims_target)
      add_column :lab_lims_order_mappings, :lims_target, :string, null: false, default: 'master'
    end

    # Not unique: older versions could leave duplicate mappings behind (see
    # PushWorker#fix_duplicates!). The model validates uniqueness per target.
    return if index_exists?(:lab_lims_order_mappings, %i[order_id lims_target], name: INDEX_NAME)

    add_index :lab_lims_order_mappings, %i[order_id lims_target], name: INDEX_NAME
  end

  def down
    if index_exists?(:lab_lims_order_mappings, %i[order_id lims_target], name: INDEX_NAME)
      remove_index :lab_lims_order_mappings, name: INDEX_NAME
    end
    remove_column :lab_lims_order_mappings, :lims_target if column_exists?(:lab_lims_order_mappings, :lims_target)
  end
end
