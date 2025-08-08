class CreateDocuments < ActiveRecord::Migration[8.0]
  def change
    create_table :documents do |t|
      t.references :vector_store, null: false, foreign_key: true
      t.string :source_type
      t.string :source_ref
      t.string :title

      t.timestamps
    end
  end
end
