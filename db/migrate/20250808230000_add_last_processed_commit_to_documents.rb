class AddLastProcessedCommitToDocuments < ActiveRecord::Migration[8.0]
  def change
    add_column :documents, :last_processed_commit, :string
  end
end
