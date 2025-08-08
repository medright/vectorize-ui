class CreateChunks < ActiveRecord::Migration[8.0]
  def change
    # Ensure pgvector extension is available before adding vector column
    enable_extension "vector" unless extension_enabled?("vector")

    create_table :chunks do |t|
      t.references :document, null: false, foreign_key: true
      t.text :content
      t.integer :token_count
      t.string :checksum

      t.timestamps
    end

    # Add pgvector column using raw SQL to ensure dimensions are set
    execute "ALTER TABLE chunks ADD COLUMN vector vector(1536)" 

    # Optional index for cosine distance; pgvector allows ivfflat index
    execute <<~SQL
      CREATE INDEX index_chunks_on_vector_ivfflat ON chunks USING ivfflat (vector vector_cosine_ops) WITH (lists = 100);
    SQL
  end
end
