class CreatePlantPhotos < ActiveRecord::Migration[8.0]
  def up
    create_table :plant_photos do |t|
      t.references :plant, null: false, foreign_key: true, index: false
      t.date :taken_on, null: false
      t.string :milestone
      t.text :notes
      t.timestamps
    end
    add_index :plant_photos, [:plant_id, :taken_on]

    add_column :plants, :date_last_photo, :date
    add_column :plants, :photo_milestone, :string
    add_column :plants, :photo_milestone_on, :date
    add_column :plants, :photo_snoozed_until, :date

    add_column :projects, :photo_prompts_enabled, :boolean, default: true, null: false
    add_column :projects, :photo_interval_months, :integer, default: 6, null: false

    # Existing uploads become each plant's first history entry. The photo shares the
    # custom_image blob, which also keeps it from being purged when the image is replaced.
    execute <<~SQL
      INSERT INTO plant_photos (plant_id, taken_on, created_at, updated_at)
      SELECT a.record_id, a.created_at::date, a.created_at, a.created_at
      FROM active_storage_attachments a
      JOIN plants p ON p.id = a.record_id
      WHERE a.record_type = 'Plant' AND a.name = 'custom_image'
    SQL
    execute <<~SQL
      INSERT INTO active_storage_attachments (name, record_type, record_id, blob_id, created_at)
      SELECT 'picture', 'PlantPhoto', pp.id, a.blob_id, a.created_at
      FROM plant_photos pp
      JOIN active_storage_attachments a
        ON a.record_type = 'Plant' AND a.name = 'custom_image' AND a.record_id = pp.plant_id
    SQL
    execute <<~SQL
      UPDATE plants SET date_last_photo = pp.taken_on
      FROM plant_photos pp WHERE pp.plant_id = plants.id
    SQL
  end

  def down
    execute "DELETE FROM active_storage_attachments WHERE record_type = 'PlantPhoto'"
    remove_column :projects, :photo_interval_months
    remove_column :projects, :photo_prompts_enabled
    remove_column :plants, :photo_snoozed_until
    remove_column :plants, :photo_milestone_on
    remove_column :plants, :photo_milestone
    remove_column :plants, :date_last_photo
    drop_table :plant_photos
  end
end
