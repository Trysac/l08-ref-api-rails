# Hourly (config/recurring.yml): expired idempotency records and refresh tokens, and revoked
# families with no token left (review C8). Deliveries and audit entries are history the API
# lists, so they stay.
class PurgeJob < ApplicationJob
  queue_as :webhooks

  def perform
    now = Aforo::App.now
    ActiveRecord::Base.transaction do
      IdempotencyRecord.where(expires_at: ..now).delete_all
      RefreshToken.where(expires_at: ..now).delete_all
      RevokedFamily.where.not(family_id: RefreshToken.select(:family_id)).delete_all
    end
  end
end
