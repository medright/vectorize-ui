class CreateVectorStores < ActiveRecord::Migration[8.0]
  def change
    create_table :vector_stores do |t|
      t.string :name
      t.text :description
      t.integer :embedding_dimensions

      t.timestamps
    end
  end
end
