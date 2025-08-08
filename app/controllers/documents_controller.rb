class DocumentsController < ApplicationController
  before_action :set_vector_store

  def new
    @document = @vector_store.documents.new
  end

  def create
    @document = @vector_store.documents.new(document_params)

    # Determine source type
    files = params.dig(:document, :files)
    zip_file = params.dig(:document, :zip)
    repo_url = params.dig(:document, :repo_url)

    if files.present? || zip_file.present?
      @document.source_type = :upload
    elsif repo_url.present?
      @document.source_type = :repo
      @document.source_ref = repo_url
    end

    if @document.save
      # Attach files if present (multiple)
      Array(files).each { |f| @document.file.attach(f) } if files.present?
      # Attach zip if present
      @document.file.attach(zip_file) if zip_file.present?

      ProcessDocumentJob.perform_later(@document.id)
      redirect_to vector_store_path(@vector_store), notice: "Document queued for processing"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @document = @vector_store.documents.find(params[:id])
    @chunks = @document.chunks.order(created_at: :desc).limit(100)
  end

  def retry
    @document = @vector_store.documents.find(params[:id])

    unless ENV["OPENAI_API_KEY"].present?
      redirect_to vector_store_document_path(@vector_store, @document), alert: "OPENAI_API_KEY is not configured. Cannot retry." and return
    end

    @document.update!(status: :queued, progress: 0, started_at: nil, finished_at: nil, last_error: nil)
    ProcessDocumentJob.perform_later(@document.id)
    redirect_to vector_store_document_path(@vector_store, @document), notice: "Re-queued document for processing"
  end

  private
  def set_vector_store
    @vector_store = VectorStore.find(params[:vector_store_id])
  end

  def document_params
    # Only permit attributes that exist on Document; handle repo_url separately
    params.require(:document).permit(:title, :notes)
  end
end
