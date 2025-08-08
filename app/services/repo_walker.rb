class RepoWalker
  TEXT_EXTS = %w[.md .txt .rb .py .js .ts .tsx .json .yml .yaml .xml .html .css .scss .go .java .kt .rs .c .h .cpp .hpp .m .swift .sh .sql .toml .ini .cfg]
  IGNORE_DIRS = %w[.git node_modules vendor .venv .mypy_cache .pytest_cache build dist target .next .turbo]
  MAX_FILE_SIZE = 1024 * 1024 # 1MB per file

  def self.git_ignored?(root, rel)
    # Use git check-ignore if available
    begin
      out = IO.popen(["git", "-C", root, "check-ignore", rel], err: File::NULL, &:read)
      return out.to_s.strip != ""
    rescue
      false
    end
  end

  def self.detect_language(path)
    ext = File.extname(path).downcase
    {
      ".rb" => "ruby", ".py" => "python", ".js" => "javascript", ".ts" => "typescript",
      ".go" => "go", ".rs" => "rust", ".java" => "java", ".kt" => "kotlin",
      ".c" => "c", ".cpp" => "cpp", ".hpp" => "cpp", ".h" => "c",
      ".md" => "markdown", ".json" => "json", ".yml" => "yaml", ".yaml" => "yaml",
      ".html" => "html", ".css" => "css", ".scss" => "scss", ".sql" => "sql"
    }[ext]
  end

  # Returns array of { path:, language:, content: }
  def self.collect_files(root, max_total_tokens: 2_000_000)
    files = []
    total_tokens = 0
    Dir.glob(File.join(root, "**", "*")) do |path|
      next if File.directory?(path)
      rel = begin
        Pathname.new(path).relative_path_from(Pathname.new(root)).to_s
      rescue
        path
      end
      next if rel.split(File::SEPARATOR).any? { |seg| IGNORE_DIRS.include?(seg) }
      next if git_ignored?(root, rel)
      next if File.basename(path).start_with?(".")
      next if File.size?(path).to_i > MAX_FILE_SIZE
      next unless TEXT_EXTS.include?(File.extname(path))
      begin
        content = File.read(path, encoding: "UTF-8")
        est = Embedding::OpenaiProvider.estimate_tokens(content) rescue (content.length / 4.0).ceil
        break if total_tokens + est > max_total_tokens
        files << { path: rel, language: detect_language(path), content: content }
        total_tokens += est
      rescue => e
        Rails.logger.warn("Skipping #{path}: #{e.message}")
      end
    end
    files
  end
end
