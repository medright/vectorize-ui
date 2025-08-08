class Document < ApplicationRecord
  belongs_to :vector_store
  has_many :chunks, dependent: :destroy

  has_one_attached :file
  has_rich_text :notes

  enum :source_type, {
    upload: "upload",
    repo: "repo"
  }

  enum :status, {
    queued: "queued",
    running: "running",
    succeeded: "succeeded",
    failed: "failed"
  }

  validates :source_type, presence: true
end
