# frozen_string_literal: true

# lims_acknowledgement_statuses used order_id as its primary key, so an order
# could hold only one acknowledgement: the second resulted test of an order
# failed with a duplicate key. Acknowledgements are per test, so the table gets
# its own id and an (order_id, test) index.
class AddIdToLimsAcknowledgementStatuses < ActiveRecord::Migration[5.2]
  TABLE = :lims_acknowledgement_statuses
  INDEX_NAME = 'index_lims_acknowledgement_statuses_on_order_id_and_test'

  def up
    return unless table_exists?(TABLE)
    return if column_exists?(TABLE, :id)

    # MySQL won't change a column used by a foreign key, so order_id's foreign
    # key to orders is dropped while it loses AUTO_INCREMENT and the primary
    # key, then added back (the new index covers it).
    order_keys = order_foreign_keys
    order_keys.each { |key| remove_foreign_key TABLE, name: key.name }

    execute <<~SQL
      ALTER TABLE #{TABLE}
        MODIFY order_id INT NOT NULL,
        DROP PRIMARY KEY,
        ADD COLUMN id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY FIRST,
        ADD INDEX #{INDEX_NAME} (order_id, test)
    SQL

    order_keys.each do |key|
      add_foreign_key TABLE, :orders, column: :order_id, primary_key: :order_id, name: key.name
    end
  end

  def down
    return unless table_exists?(TABLE) && column_exists?(TABLE, :id)

    if select_value("SELECT COUNT(*) FROM (SELECT order_id FROM #{TABLE} GROUP BY order_id HAVING COUNT(*) > 1) AS d").to_i.positive?
      raise ActiveRecord::IrreversibleMigration, "#{TABLE} has orders with more than one acknowledgement"
    end

    order_keys = order_foreign_keys
    order_keys.each { |key| remove_foreign_key TABLE, name: key.name }

    execute <<~SQL
      ALTER TABLE #{TABLE}
        DROP PRIMARY KEY,
        DROP COLUMN id,
        ADD PRIMARY KEY (order_id),
        DROP INDEX #{INDEX_NAME}
    SQL

    order_keys.each do |key|
      add_foreign_key TABLE, :orders, column: :order_id, primary_key: :order_id, name: key.name
    end
  end

  private

  def order_foreign_keys
    foreign_keys(TABLE).select { |key| key.column.to_s == 'order_id' }
  end
end
