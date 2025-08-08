class AddStatusToDocuments < ActiveRecord::Migration[8.0]
  def change
    add_column :documents, :status, :string, null: false, default: "queued"
    add_column :documents, :progress, :integer, null: false, default: 0
    add_column :documents, :started_at, :datetime
    add_column :documents, :finished_at, :datetime
    add_column :documents, :last_error, :text
  end
end

