class AddChunkMetadataAndIdempotency < ActiveRecord::Migration[8.0]
  def change
    add_column :chunks, :path, :string
    add_column :chunks, :language, :string
    add_column :chunks, :start_line, :integer
    add_column :chunks, :end_line, :integer
    add_column :chunks, :model, :string
    add_column :chunks, :dims, :integer
    add_column :chunks, :commit_sha, :string
    add_column :chunks, :repo_url, :string

    # Unique idempotency key across document + checksum + model + dims + commit
    add_index :chunks, [ :document_id, :checksum, :model, :dims, :commit_sha ], unique: true, name: "index_chunks_idem"
  end
end
