class AddSharePeriodToPlants < ActiveRecord::Migration[8.0]
  def up
    add_column :plants, :share_started_at, :datetime
    add_column :plants, :share_ends_on, :date
    add_column :plants, :view_share_started_at, :datetime

    # Links already live start their sitting period now, so a friend holding one
    # stops seeing the plant's earlier history.
    execute "UPDATE plants SET share_started_at = NOW() WHERE share_enabled"
    execute "UPDATE plants SET view_share_started_at = NOW() WHERE view_share_enabled"
  end

  def down
    remove_column :plants, :share_started_at
    remove_column :plants, :share_ends_on
    remove_column :plants, :view_share_started_at
  end
end
