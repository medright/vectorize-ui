require 'zip'

class ZipExtractor
  TEXT_EXTS = %w[.md .txt .rb .py .js .ts .tsx .json .yml .yaml .xml .html .css .scss .go .java .kt .rs .c .h .cpp .hpp .m .swift .sh .sql .toml .ini .cfg]
  MAX_ENTRY_SIZE = 512 * 1024

  def self.extract_texts(io)
    texts = []
    Zip::File.open_buffer(io) do |zip|
      zip.each do |entry|
        next if entry.directory?
        next unless TEXT_EXTS.include?(File.extname(entry.name))
        next if entry.size.to_i > MAX_ENTRY_SIZE
        begin
          content = entry.get_input_stream.read.to_s
          texts.concat(Chunker.new(content).chunks)
        rescue => e
          Rails.logger.warn("Skipping zip entry #{entry.name}: #{e.message}")
        end
      end
    end
    texts
  end
end
