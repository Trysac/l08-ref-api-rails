# Safety net (config/recurring.yml, every 30 s): pumps every queue whose head is due and not
# leased, so deliveries survive a restart or a lost wake-up.
class OutboxSweepJob < ApplicationJob
  queue_as :webhooks

  def perform
    now_ms = WebhookPumpJob.now_ms
    WebhookDelivery.where(status: "pending").where("due_unix_ms <= ? AND lease_until_unix_ms < ?", now_ms, now_ms)
                   .distinct.pluck(:webhook_id, :resource_id)
                   .each { |webhook_id, resource_id| WebhookPumpJob.perform_later(webhook_id, resource_id) }
  end
end
