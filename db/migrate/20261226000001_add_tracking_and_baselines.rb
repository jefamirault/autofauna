class AddTrackingAndBaselines < ActiveRecord::Migration[8.0]
  def change
    add_column :projects, :tracking_mode, :integer, default: 0, null: false
    add_column :projects, :tracking_batch_size, :integer, default: 5, null: false
    add_column :projects, :baseline_waterings_required, :integer, default: 3, null: false
    add_column :projects, :baseline_refresh_days, :integer, default: 90, null: false

    add_column :plants, :tracking_state, :integer, default: 0, null: false
    add_column :plants, :tracking_started_at, :datetime
    add_column :plants, :baseline_established_at, :datetime
    add_column :plants, :caught_up_on, :date

    add_index :plants, [:project_id, :tracking_state]
  end
end
