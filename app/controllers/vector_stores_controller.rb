class VectorStoresController < ApplicationController
  before_action :set_vector_store, only: [ :show, :search ]

  def index
    @vector_stores = VectorStore.order(created_at: :desc)
  end

  def new
    @vector_store = VectorStore.new
  end

  def create
    @vector_store = VectorStore.new(vector_store_params)
    @vector_store.embedding_dimensions ||= 1536
    if @vector_store.save
      redirect_to @vector_store, notice: "Vector store created"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @documents = @vector_store.documents.order(created_at: :desc)
  end

  def search
    @query = params[:q].to_s.strip
    @page = params[:page].to_i
    @page = 1 if @page <= 0
    per_page = 20
    offset = (@page - 1) * per_page
    @results = []

    if @query.present?
      dims = @vector_store.embedding_dimensions || 1536
      embedding = Embedding::OpenaiProvider.embed([ @query ], dimensions: dims).first
      if embedding.present?
        # Run similarity search using pgvector cosine distance (<=>)
        vec_literal = "[#{embedding.join(',')}]"
        template = <<~SQL
          SELECT chunks.*
          FROM chunks
          WHERE document_id IN (
            SELECT id FROM documents WHERE vector_store_id = ?
          )
          ORDER BY vector <=> ?::vector
          LIMIT ? OFFSET ?
        SQL
        sql = ActiveRecord::Base.send(
          :sanitize_sql_array,
          [ template, @vector_store.id, vec_literal, per_page, offset ]
        )
        @results = Chunk.find_by_sql(sql)
      end
    end
  end

  private
  def set_vector_store
    @vector_store = VectorStore.find(params[:id])
  end

  def vector_store_params
    params.require(:vector_store).permit(:name, :description, :embedding_dimensions)
  end
end
