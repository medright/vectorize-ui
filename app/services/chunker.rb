class Chunker
  # Simple text chunker by characters with overlap
  def initialize(text, chunk_size: 1200, overlap: 200)
    @text = text.to_s
    @chunk_size = chunk_size
    @overlap = overlap
  end

  def chunks
    return [] if @text.blank?
    res = []
    i = 0
    while i < @text.length
      res << @text[i, @chunk_size]
      i += (@chunk_size - @overlap)
    end
    res
  end
end
