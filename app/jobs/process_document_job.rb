class ProcessDocumentJob < ApplicationJob
  queue_as :default

  def perform(document_id)
    document = Document.find(document_id)
    dims = document.vector_store.embedding_dimensions || 1536

    # Turbo stream helper for live status
    def broadcast_status(document, message)
      Turbo::StreamsChannel.broadcast_replace_to(
        "document_#{document.id}",
        target: "document_#{document.id}_status",
        html: ApplicationController.render(inline: "\u003cdiv class='p-2 bg-yellow-50 border rounded'\u003e#{ERB::Util.html_escape(message)}\u003c/div\u003e")
      )
    end

    # mark running
    document.update!(status: :running, started_at: Time.current, progress: 5) rescue nil
    broadcast_status(document, "Starting processing…")

    texts = []
    file_meta = []

    case document.source_type
    when "upload"
      if document.file.attached?
        texts = []
        document.file.attachments.each do |attachment|
          blob = attachment.blob
          if blob.filename.to_s.downcase.end_with?(".zip")
            blob.open do |f|
              texts.concat ZipExtractor.extract_texts(f) # handle zip
            end
          else
            content = blob.open { |f| f.read }
            filename = blob.filename.to_s
            tc = TokenChunker.new(
              content,
              context_before: 60,
              context_after: 60,
              prefix: (document.title.presence && "Title: #{document.title}"),
              path_hint: filename,
              content_type: blob.content_type
            )
            chunk_list = tc.chunks
            texts.concat(chunk_list.map { |ch| ch[:text] })
            # keep meta for uploads minimal; could extend with filename later if desired
          end
        end
      end
    when "repo"
      repo_url = document.source_ref
      return unless repo_url.present?
      Dir.mktmpdir do |dir|
        broadcast_status(document, "Cloning repository…")
        system("git", "clone", "--depth", "1", repo_url, dir)
        # determine commit sha
        commit_sha = IO.popen(["git", "-C", dir, "rev-parse", "HEAD"]).read.strip rescue nil
        broadcast_status(document, "Collecting files…")
        files = RepoWalker.collect_files(dir, max_total_tokens: 2_000_000)
        broadcast_status(document, "Chunking #{files.size} files…")
        # Token-aware chunking per file
        files.each do |f|
          chunker = TokenChunker.new(
            f[:content],
            context_before: 60,
            context_after: 60,
            prefix: "File: #{f[:path]}",
            path_hint: f[:path]
          )
          tchunks = chunker.chunks
          # approximate line tracking within the file by counting lines per chunk
          cursor = 0
          tchunks.each do |ch|
            piece = ch[:text]
            len = piece.lines.count
            start_line = cursor + 1
            end_line = cursor + len
            cursor = end_line
            texts << piece
            file_meta << { path: f[:path], language: f[:language], start_line: start_line, end_line: end_line, commit_sha: commit_sha, repo_url: repo_url }
          end
        end
      end
    else
      Rails.logger.warn("Unknown source_type for document #{document.id}")
      return
    end

    broadcast_status(document, "Embedding #{texts.size} chunks…")
    vectors = Embedding::OpenaiProvider.embed_many(texts, dimensions: dims, max_tokens: 200_000, max_items: 128)

    if texts.present? && (vectors.blank? || vectors.length != texts.length)
      raise "Embedding returned no vectors or mismatched count (texts=#{texts.length}, vectors=#{vectors&.length || 0})"
    end

    ApplicationRecord.transaction do
      texts.zip(vectors).each_with_index do |(content, vec), idx|
        next if content.blank? || vec.blank?
        meta = file_meta[idx] || {}
        attrs = {
          content: content,
          token_count: content.length,
          checksum: Digest::SHA256.hexdigest(content),
          path: meta[:path],
          language: meta[:language],
          start_line: meta[:start_line],
          end_line: meta[:end_line],
          model: ENV.fetch("OPENAI_EMBED_MODEL", "text-embedding-3-small"),
          dims: dims,
          commit_sha: meta[:commit_sha],
          repo_url: meta[:repo_url]
        }
        begin
          document.chunks.create!(attrs)
        rescue ActiveRecord::RecordNotUnique
          # idempotent
        end
      end
      # Update vectors via raw SQL for performance
      document.chunks.order(:created_at).limit(vectors.length).each_with_index do |chunk, idx|
        Embedding::PgVectorWriter.update_vector!(chunk.id, vectors[idx])
      end
    end

    # mark success
    document.update!(status: :succeeded, progress: 100, finished_at: Time.current) rescue nil
    broadcast_status(document, "Completed processing: #{vectors.size} vectors saved.")
  rescue => e
    # mark failure and surface error
    begin
      document.update!(status: :failed, finished_at: Time.current, last_error: "#{e.class}: #{e.message}")
    rescue
      # ignore secondary failures
    end
    broadcast_status(document, "Processing failed: #{e.class} #{e.message}")
    Rails.logger.error("ProcessDocumentJob failed for document #{document_id}: #{e.class} #{e.message}\n#{e.backtrace.join("\n")}")
  end
end
