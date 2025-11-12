require "uri"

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

    # Default title if blank
    if @document.title.blank?
      if files.present?
        first = Array(files).first
        @document.title = first.respond_to?(:original_filename) ? first.original_filename.to_s : "Upload"
      elsif zip_file.present?
        @document.title = zip_file.respond_to?(:original_filename) ? zip_file.original_filename.to_s : "Archive"
      elsif repo_url.present?
        # Derive a friendly repo name from the URL/path
        begin
          repo_name = repo_url.to_s
          if repo_name.include?("//")
            uri = URI(repo_name)
            repo_name = uri.path.to_s
          end
          repo_name = repo_name.split("/").reject(&:blank?).last.to_s
          repo_name = repo_name.sub(/\.git\z/, "")
          @document.title = repo_name.presence || repo_url.to_s
        rescue
          @document.title = repo_url.to_s
        end
      end
    end

    if @document.save
      # Attach files if present (multiple)
      Array(files).each { |f| @document.file.attach(f) } if files.present?
      # Attach zip if present
      @document.file.attach(zip_file) if zip_file.present?

      # Broadcast the new document to the vector store's documents list
      Turbo::StreamsChannel.broadcast_prepend_to(
        "vector_store_#{@vector_store.id}_documents",
        target: "documents_list",
        partial: "documents/document_card",
        locals: { doc: @document, vector_store: @vector_store }
      )

      ProcessDocumentJob.perform_later(@document.id)
      redirect_to vector_store_path(@vector_store), notice: "Document queued for processing"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @document = @vector_store.documents.find(params[:id])
    if params[:path].present?
      @selected_path = params[:path]
      @chunks = @document.chunks.where(path: @selected_path).order(created_at: :desc).limit(200)
    else
      @chunks = @document.chunks.order(created_at: :desc).limit(100)
    end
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

  def refresh
    @document = @vector_store.documents.find(params[:id])

    unless @document.repo?
      redirect_to vector_store_document_path(@vector_store, @document), alert: "Refresh is only available for repository documents." and return
    end

    unless ENV["OPENAI_API_KEY"].present?
      redirect_to vector_store_document_path(@vector_store, @document), alert: "OPENAI_API_KEY is not configured. Cannot refresh." and return
    end

    @document.update!(status: :queued, progress: 0, started_at: nil, finished_at: nil, last_error: nil)
    ProcessDocumentJob.perform_later(@document.id)
    redirect_back fallback_location: vector_store_document_path(@vector_store, @document), notice: "Queued repository refresh"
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
