class ProcessDocumentJob < ApplicationJob
  queue_as :default

  def perform(document_id)
    document = Document.find(document_id)
    dims = document.vector_store.embedding_dimensions || 1536

    # mark running
    document.update!(status: :running, started_at: Time.current, progress: 5) rescue nil
    broadcast_status(document, message: "Starting processing…")

    texts = []
    file_meta = []
    stale_chunk_ids = []
    deleted_chunk_ids = []
    commit_sha = nil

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
      require "open3"
      repo_url = document.source_ref
      return unless repo_url.present?
      Dir.mktmpdir do |dir|
  broadcast_status(document, message: "Cloning repository…")
        clone_success = system("git", "clone", "--depth", "1", repo_url, dir)
        raise "Failed to clone repository #{repo_url}" unless clone_success

        raw_commit_sha = begin
          IO.popen([ "git", "-C", dir, "rev-parse", "HEAD" ]).read.strip
        rescue StandardError
          nil
        end
        commit_sha = raw_commit_sha.to_s.strip.downcase
        raise "Unable to determine repository commit for #{repo_url}" unless commit_sha.match?(/\A[0-9a-f]{7,40}\z/)

        existing_tree = Array(document.files_tree)
        tree_map = existing_tree.each_with_object({}) do |entry, memo|
          next unless entry.is_a?(Hash)
          path = entry["path"] || entry[:path]
          next if path.blank?
          memo[path] = entry.deep_dup.stringify_keys
        end

        previous_commit_raw = document.last_processed_commit
        previous_commit = previous_commit_raw.to_s.strip.downcase
        if previous_commit.present? && !previous_commit.match?(/\A[0-9a-f]{7,40}\z/)
          Rails.logger.warn(
            "Ignoring invalid previous commit reference '#{previous_commit_raw}' for document #{document.id}"
          )
          previous_commit = nil
        elsif previous_commit.blank?
          previous_commit = nil
        end
        if previous_commit.present?
          begin
            has_commit = git_commit_exists?(dir, previous_commit)
            unless has_commit
              system("git", "-C", dir, "fetch", "--depth", "50", "origin", previous_commit)
              has_commit = git_commit_exists?(dir, previous_commit)
            end
            unless has_commit
              Rails.logger.warn(
                "Previous commit #{previous_commit} unavailable for document #{document.id}; falling back to full reindex"
              )
              previous_commit = nil
            end
          rescue StandardError => e
            Rails.logger.warn(
              "Failed to ensure previous commit #{previous_commit} for document #{document.id}: #{e.message}"
            )
            previous_commit = nil
          end
        end

        changed_paths = []
        deleted_paths = []

        if previous_commit.present?
          broadcast_status(document, message: "Detecting changes since #{previous_commit[0, 7]}…")
          diff_output, diff_status = Open3.capture2("git", "-C", dir, "diff", "--name-status", previous_commit, commit_sha) # brakeman:ignore[Execute] previous_commit and commit_sha are validated hex SHAs
          if diff_status.success?
            diff_output.each_line do |line|
              status_field, rest = line.strip.split("\t", 2)
              next if status_field.blank? || rest.blank?
              code = status_field[0]
              case code
              when "A", "M", "C"
                path = rest.split("\t").last.to_s
                changed_paths << path if path.present?
              when "R"
                old_path, new_path = rest.split("\t")
                deleted_paths << old_path.to_s if old_path.present?
                changed_paths << new_path.to_s if new_path.present?
              when "D"
                deleted_paths << rest.to_s
              end
            end
          else
            Rails.logger.warn(
              "git diff failed for document #{document.id} between #{previous_commit} and #{commit_sha}; performing full reindex"
            )
            previous_commit = nil
          end
        end

        if previous_commit.blank?
          broadcast_status(document, message: "Collecting repository files…")
          list_output, list_status = Open3.capture2("git", "-C", dir, "ls-files")
          changed_paths = list_status.success? ? list_output.lines.map(&:strip) : []
          deleted_paths = []
        end

        changed_paths = changed_paths.map(&:to_s).reject(&:blank?).uniq
        deleted_paths = deleted_paths.map(&:to_s).reject(&:blank?).uniq

        cleanup_paths = (changed_paths + deleted_paths).uniq
        cleanup_paths.each { |path| tree_map.delete(path) }

        stale_chunk_ids = changed_paths.present? ? document.chunks.where(path: changed_paths).pluck(:id) : []
        deleted_chunk_ids = deleted_paths.present? ? document.chunks.where(path: deleted_paths).pluck(:id) : []

        files = []
        if changed_paths.present?
          broadcast_status(document, message: "Collecting #{changed_paths.size} changed files…")
          files = RepoWalker.collect_files(dir, paths: changed_paths, max_total_tokens: 2_000_000)
        end

        files.each do |f|
          tree_map[f[:path]] = {
            "path" => f[:path],
            "language" => f[:language],
            "bytes" => f[:content].to_s.bytesize,
            "lines" => f[:content].to_s.lines.count,
            "commit_sha" => commit_sha
          }
        end

        begin
          document.update_column(:files_tree, tree_map.values.sort_by { |entry| entry["path"] })
          broadcast_repo_files(document)
        rescue StandardError => e
          Rails.logger.warn("Failed to update files_tree for document #{document.id}: #{e.message}")
        end

        if files.blank?
          cleanup_ids = (stale_chunk_ids + deleted_chunk_ids).uniq
          document.chunks.where(id: cleanup_ids).delete_all if cleanup_ids.any?
          document.update!(
            status: :succeeded,
            progress: 100,
            finished_at: Time.current,
            last_processed_commit: commit_sha
          )
          broadcast_status(document, message: "Repository already in sync with commit #{commit_sha[0, 7]}.")
          broadcast_repo_files(document)
          return
        end

        broadcast_status(document, message: "Chunking #{files.size} files…")
        files.each do |f|
          chunker = TokenChunker.new(
            f[:content],
            context_before: 60,
            context_after: 60,
            prefix: "File: #{f[:path]}",
            path_hint: f[:path]
          )
          tchunks = chunker.chunks
          cursor = 0
          tchunks.each do |ch|
            piece = ch[:text]
            len = piece.lines.count
            start_line = cursor + 1
            end_line = cursor + len
            cursor = end_line
            texts << piece
            file_meta << {
              path: f[:path],
              language: f[:language],
              start_line: start_line,
              end_line: end_line,
              commit_sha: commit_sha,
              repo_url: repo_url
            }
          end
        end
      end
    else
      Rails.logger.warn("Unknown source_type for document #{document.id}")
      return
    end

    broadcast_status(document, message: "Embedding #{texts.size} chunks…")
    vectors = Embedding::OpenaiProvider.embed_many(texts, dimensions: dims, max_tokens: 200_000, max_items: 128)

    if texts.present?
      # Mark progress roughly one-third of the way once embeddings are generated
      document.update_column(:progress, [ document.progress.to_i, 30 ].max)
      broadcast_status(document, message: "Preparing #{texts.length} embedded chunks for persistence…")
    end

    if texts.present? && (vectors.blank? || vectors.length != texts.length)
      raise "Embedding returned no vectors or mismatched count (texts=#{texts.length}, vectors=#{vectors&.length || 0})"
    end

    # Phase 1: create chunk rows (without vectors initially)
    created_ids = []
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
        chunk = document.chunks.create!(attrs)
        created_ids << chunk.id
      rescue ActiveRecord::RecordNotUnique
        # idempotent; find existing id to keep alignment best-effort
        existing = document.chunks.find_by(
          checksum: attrs[:checksum],
          model: attrs[:model],
          dims: attrs[:dims],
          commit_sha: attrs[:commit_sha]
        )
        created_ids << existing.id if existing
      rescue StandardError => e
        Rails.logger.error("Failed to create chunk: #{e.class} #{e.message}")
        created_ids << nil
      end
    end

    if created_ids.compact.any?
      document.update_column(:progress, [ document.progress.to_i, 40 ].max)
      broadcast_status(document, message: "Persisted #{created_ids.compact.size} chunk records; writing vectors next…")
      broadcast_chunk_metrics(document)
    end

    # Phase 2: validate vector dims and update row-by-row
    valid_pairs = []
    created_ids.each_with_index do |cid, idx|
      vec = vectors[idx]
      if cid.present? && vec.is_a?(Array) && vec.length == dims
        valid_pairs << [ cid, vec ]
      else
        Rails.logger.error(
          "Skipping vector write: invalid vector for chunk #{cid.inspect} (idx #{idx}). got=#{vec&.length || "nil"} expected=#{dims}"
        )
      end
    end

    broadcast_status(document, message: "Writing #{valid_pairs.size} vectors to database…")

    total_vectors = valid_pairs.size
    broadcast_every = [ (total_vectors / 20.0).ceil, 1 ].max
    last_progress_pct = document.progress.to_i

    valid_pairs.each_with_index do |(cid, vec), i|
      begin
        Embedding::PgVectorWriter.update_vector!(cid, vec)
        # Broadcast progress every 50 vectors
        written = i + 1
        if written % broadcast_every == 0 || written == total_vectors
          progress_pct = ((written.to_f / total_vectors) * 95).round
          progress_pct = 95 if progress_pct > 95

          if progress_pct > last_progress_pct
            document.update_column(:progress, progress_pct)
            last_progress_pct = progress_pct
            broadcast_status(document, message: "Written #{written}/#{total_vectors} vectors (#{progress_pct}%)…")
          end
        end
      rescue StandardError => e
        Rails.logger.error("Failed to write vector for chunk #{cid}: #{e.class} #{e.message}\n#{e.backtrace.first(5).join("\n")}")
      end
    end

    cleanup_ids = (stale_chunk_ids + deleted_chunk_ids).uniq
    new_ids = created_ids.compact
    cleanup_ids -= new_ids if new_ids.any?
    document.chunks.where(id: cleanup_ids).delete_all if cleanup_ids.any?

    # mark success
    begin
      success_attrs = { status: :succeeded, progress: 100, finished_at: Time.current }
      success_attrs[:last_processed_commit] = commit_sha if commit_sha.present?
      document.update!(**success_attrs)
    rescue StandardError
      # ignore update failures
    end
    broadcast_status(document, message: "Completed processing: #{vectors.size} vectors saved.", update_chunk_count: true)
    broadcast_repo_files(document)
  rescue StandardError => e
    # mark failure and surface error
    begin
      document.update!(status: :failed, finished_at: Time.current, last_error: "#{e.class}: #{e.message}")
    rescue StandardError
      # ignore secondary failures
    end
    broadcast_status(document, message: "Processing failed: #{e.class} #{e.message}")
    broadcast_repo_files(document)
    Rails.logger.error("ProcessDocumentJob failed for document #{document_id}: #{e.class} #{e.message}\n#{e.backtrace.join("\n")}")
  end

  private

  def broadcast_status(document, message: nil, update_chunk_count: false)
    document.reload
    Turbo::StreamsChannel.broadcast_replace_to(
      "document_#{document.id}",
      target: "document_#{document.id}_status_wrapper",
      html: render_document_status(document, message: message)
    )

    broadcast_chunk_metrics(document) if update_chunk_count
  end

  def broadcast_chunk_metrics(document)
    document.reload
    chunk_count = document.chunks.count
    Turbo::StreamsChannel.broadcast_replace_to(
      "document_#{document.id}",
      target: "document_#{document.id}_chunk_count",
      html: ApplicationController.render(
        partial: "documents/chunk_count",
        locals: { document: document, chunk_count: chunk_count }
      )
    )

    Turbo::StreamsChannel.broadcast_replace_to(
      "document_#{document.id}",
      target: "document_#{document.id}_chunks_list",
      html: render_chunk_list(document)
    )
  end

  def broadcast_repo_files(document)
    return unless document.source_type == "repo"

    document.reload
    html = ""
    if document.respond_to?(:files_tree) && document.files_tree.present?
      html = ApplicationController.render(
        partial: "documents/repo_files",
        locals: { document: document }
      )
    end

    Turbo::StreamsChannel.broadcast_replace_to(
      "document_#{document.id}",
      target: "document_#{document.id}_repo_files",
      html: html
    )
  end

  def render_document_status(document, message: nil)
    ApplicationController.render(
      partial: "documents/status",
      locals: { document: document, status_message: message }
    )
  end

  def render_chunk_list(document)
    chunks = document.chunks.order(created_at: :desc).limit(100)
    ApplicationController.render(
      partial: "documents/chunks_list",
      locals: { document: document, chunks: chunks }
    )
  end

  def git_commit_exists?(dir, commit)
    return false unless commit.present? && commit.match?(/\A[0-9a-f]{7,40}\z/)

    system("git", "-C", dir, "cat-file", "-e", "#{commit}^{commit}")
  end
end
