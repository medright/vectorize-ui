# Token-aware, semantic-first chunker with no external deps
class TokenChunker
  DEFAULT_MODEL = ENV.fetch("OPENAI_EMBED_MODEL", "text-embedding-3-small")

  def initialize(text, max_tokens: 1000, overlap: 120, model: DEFAULT_MODEL, context_before: 80, context_after: 80, prefix: nil, path_hint: nil, content_type: nil)
    @text = text.to_s
    @max_tokens = max_tokens
    @overlap = overlap
    @model = model
    @context_before = context_before
    @context_after = context_after
    @prefix = prefix.to_s.presence
    @path_hint = path_hint.to_s.presence
    @content_type = content_type.to_s.presence
  end

  def chunks
    return [] if @text.empty?

    # Choose profile (separators, chunk size, overlap) based on content type/filename/markers
    profile = select_profile
    separators = profile[:separators]
    max_tokens = profile[:max_tokens]
    overlap = profile[:overlap]

    # 1) Recursively split by semantic separators until under budget
    segments = split_recursive(@text, separators, max_tokens)

    # 2) Pack segments greedily into token-budgeted chunks with overlap
    enc = tokenizer
    base_chunks = []
    cur = []

    segments.each do |seg|
      seg_tokens = encode(enc, seg)
      if cur.empty?
        if seg_tokens.length <= max_tokens
          cur = seg_tokens
        else
          window_hard(enc, seg_tokens, max_tokens, overlap).each { |w| base_chunks << w }
          cur = []
        end
      else
        if (cur.length + seg_tokens.length) <= max_tokens
          cur.concat(seg_tokens)
        else
          base_chunks << cur
          cur = overlap_tail(cur, overlap) + seg_tokens
          if cur.length > max_tokens
            window_hard(enc, cur, max_tokens, overlap).each { |w| base_chunks << w }
            cur = []
          end
        end
      end
    end

    base_chunks << cur unless cur.empty?

    # 3) Build contextual view by adding neighbor tails/heads within a token budget
    contextual = []
    base_chunks.each_with_index do |tokens, idx|
      prev_tail = idx > 0 ? base_chunks[idx - 1].last([ @context_before, base_chunks[idx - 1].length ].min) : []
      next_head = idx < base_chunks.length - 1 ? base_chunks[idx + 1].first([ @context_after, base_chunks[idx + 1].length ].min) : []

      # Keep within budget: prioritize main tokens; trim context as needed
      budget = max_tokens
      main = tokens
      before = prev_tail
      after = next_head

      # If total exceeds, trim after, then before
      total_len = before.length + main.length + after.length
      if total_len > budget
        overflow = total_len - budget
        # trim after first
        trim_after = [ after.length, overflow ].min
        after = after[0, after.length - trim_after]
        overflow -= trim_after
        if overflow > 0
          trim_before = [ before.length, overflow ].min
          before = before[trim_before, before.length - trim_before] || []
        end
      end

      combined = before + main + after
      text = decode(enc, combined)
      text = "#{@prefix}\n\n#{text}" if @prefix.present?
      contextual << { text: text, token_count: combined.length }
    end

    contextual
  end

  private

  def split_recursive(text, seps, max_tokens)
    enc = tokenizer
    return [ text ] if encode(enc, text).length <= max_tokens
    return window_hard(enc, encode(enc, text), max_tokens, @overlap).map { |t| decode(enc, t) } if seps.empty?

    sep, *rest = seps
    parts = text.split(sep)
    return split_recursive(text, rest, max_tokens) if parts.length == 1

    out = []
    parts.each do |p|
      p = p.strip
      next if p.empty?
      out.concat(split_recursive(p, rest, max_tokens))
    end
    out
  end

  def window_hard(enc, tokens, max_tokens, overlap)
    res = []
    step = [ max_tokens - overlap, 1 ].max
    i = 0
    while i < tokens.length
      res << (tokens[i, max_tokens] || [])
      i += step
    end
    res
  end

  def overlap_tail(tokens, overlap_tokens)
    return [] if overlap_tokens <= 0
    tokens.last([ overlap_tokens, tokens.length ].min)
  end

  def as_chunk(enc, tokens)
    { text: decode(enc, tokens), token_count: tokens.length }
  end

  def select_profile
    # Heuristics for markdown/code vs prose
    if likely_markdown? || likely_code?
      {
        separators: [ "\n```", "\n# ", "\n## ", "\n\n", "\n" ],
        max_tokens: [ @max_tokens, 1000 ].min, # cap to 1000 if higher
        overlap: [ @overlap, 80 ].min # lower overlap
      }
    else
      {
        separators: [ "\n\n", "\n", ". ", " " ],
        max_tokens: [ @max_tokens, 1200 ].max, # raise to at least 1200 for prose
        overlap: @overlap
      }
    end
  end

  def likely_markdown?
    ext = File.extname(@path_hint.to_s).downcase
    return true if %w[.md .markdown .mdx].include?(ext)
    t = @text
    t.include?("\n# ") || t.include?("\n## ") || t.include?("```")
  end

  def likely_code?
    ext = File.extname(@path_hint.to_s).downcase
    return true if %w[.rb .py .js .ts .tsx .jsx .go .java .cs .cpp .c .h .hpp .rs .php .swift .kt .scala .sh .zsh .bash .ps1 .rb].include?(ext)
    # lightweight code markers
    t = @text
    t.include?("def ") || t.include?("class ") || t.include?("function ")
  end

  def tokenizer
    require "tiktoken_ruby"
    Tiktoken.encoding_for_model(@model)
  rescue StandardError
    nil
  end

  def encode(enc, str)
    return fallback_encode(str) unless enc
    enc.encode(str.to_s)
  rescue StandardError
    fallback_encode(str)
  end

  def decode(enc, tokens)
    return tokens.join if enc.nil?
    enc.decode(tokens)
  rescue StandardError
    tokens.join
  end

  def fallback_encode(str)
    s = str.to_s
    size = 4
    out = []
    i = 0
    while i < s.length
      out << s[i, size]
      i += size
    end
    out
  end
end
