class AddFilesTreeToDocuments < ActiveRecord::Migration[8.0]
  def change
    add_column :documents, :files_tree, :jsonb, default: [], null: false
  end
end
