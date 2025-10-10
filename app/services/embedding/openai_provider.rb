module Embedding
  class OpenaiProvider
    # Uses the openai gem to create embeddings
    MODEL = ENV.fetch("OPENAI_EMBED_MODEL", "text-embedding-3-small")

    def self.client
      return @client if defined?(@client) && @client
      key = ENV["OPENAI_API_KEY"].to_s
      base = ENV["OPENAI_BASE_URL"].to_s.strip

      # Try common constructor signatures across gem versions
      begin
        opts = {}
        opts[:access_token] = key unless key.empty?
        opts[:uri_base] = base unless base.empty?
        @client = OpenAI::Client.new(**opts)
      rescue ArgumentError
        # fallback: some versions use :api_key
        opts = {}
        opts[:api_key] = key unless key.empty?
        opts[:uri_base] = base unless base.empty?
        @client = OpenAI::Client.new(**opts)
      end

      @client
    end

    # Estimate tokens conservatively (approx 4 chars per token)
    def self.estimate_tokens(str)
      return 0 if str.nil?
      (str.length / 4.0).ceil
    end

    # Public API: embed an array of texts safely by batching under a token cap
    def self.embed_many(texts, dimensions: 1536, max_tokens: 200_000, max_items: 128)
      return [] if texts.blank?
      results = []
      batch = []
      batch_tokens = 0
      texts.each do |t|
        t_tokens = estimate_tokens(t) + 8 # small per-item overhead
        # flush if adding this would exceed caps
        if ((!batch.empty?) && (batch_tokens + t_tokens > max_tokens || batch.length >= max_items))
          results.concat(embed_batch_with_retry(batch, dimensions: dimensions))
          batch = []
          batch_tokens = 0
        end
        batch << t
        batch_tokens += t_tokens
      end
      results.concat(embed_batch_with_retry(batch, dimensions: dimensions)) unless batch.empty?
      results
    end

    def self.embed_batch_with_retry(batch, dimensions:, max_retries: 5)
      attempt = 0
      wait = 2.0
      begin
        return embed(batch, dimensions: dimensions)
      rescue => e
        attempt += 1
        # Detect rate limit and suggested wait from message, e.g., "Please try again in 3.76s"
        msg = e.message.to_s
        retry_after = msg[/try again in ([0-9.]+)s/i, 1]&.to_f
        code = msg[/\b(rate_limit|429)\b/i]
        if attempt <= max_retries && (code || msg.downcase.include?("rate limit") || msg.downcase.include?("too many requests"))
          sleep_time = retry_after && retry_after > 0 ? retry_after : wait
          sleep(sleep_time)
          wait = [wait * 1.8, 30].min
          retry
        else
          raise
        end
      end
    end

    def self.embed(texts, dimensions: 1536)
      return [] if texts.blank?
      # Always use direct HTTP to avoid gem API inconsistencies and ensure model is included
      direct_http_embed(texts: texts, model: MODEL, dimensions: dimensions)
    end

    def self.direct_http_embed(texts:, model:, dimensions: nil)
      require 'net/http'
      require 'json'
      base = ENV["OPENAI_BASE_URL"].to_s.strip
      base = "https://api.openai.com/v1" if base.empty?
      uri = URI.join(base.end_with?("/") ? base : base + "/", "embeddings")

      # Adjust model naming for OpenRouter if necessary (expects vendor/model)
      model_name = model
      begin
        host = URI(base).host.to_s
        if host.include?("openrouter.ai") && !model_name.include?("/")
          model_name = "openai/#{model_name}"
        end
      rescue
        # ignore parsing issues; use provided model
      end

      headers = {
        "Authorization" => "Bearer #{ENV["OPENAI_API_KEY"]}",
        "Content-Type" => "application/json"
      }
      body = { model: model_name, input: texts }
      body[:dimensions] = dimensions if dimensions

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      req = Net::HTTP::Post.new(uri.request_uri, headers)
      req.body = JSON.dump(body)
      res = http.request(req)
      unless res.is_a?(Net::HTTPSuccess)
        raise "HTTP #{res.code} #{res.message}: #{res.body}"
      end
      parsed = JSON.parse(res.body)
      data = parsed["data"] || []
      data.map { |d| d["embedding"] }
    end
  end

  class PgVectorWriter
    # Writes vectors into pgvector column using explicit SQL cast to avoid AR bind type issues
    def self.update_vector!(chunk_id, vector)
      return if vector.blank?
      # Ensure float array and build pgvector text literal '[f1,f2,...]'
      arr = vector.map { |v| v.to_f }
      vec_literal = "[#{arr.join(',')}]"
      
      # Use a new connection to avoid transaction state issues
      ActiveRecord::Base.connection_pool.with_connection do |conn|
        # Ensure we're not in a failed transaction state
        conn.clear_query_cache
        quoted_vec = conn.quote(vec_literal)
        quoted_id = conn.quote(chunk_id)
        # Cast to pgvector explicitly
        sql = "UPDATE chunks SET vector = #{quoted_vec}::vector WHERE id = #{quoted_id}"
        conn.execute(sql)
      end
    end
  end
end
