require "net/http"

# The outbox dispatcher (spec §3.6) on Solid Queue (ADR 0003). One job pumps one queue, the
# deliveries of one (subscription, resource) pair, in commit order (oracle issue #14); Solid Queue's
# concurrency control runs at most one pump per pair, and its worker threads are the four attempt
# slots. A failed attempt reschedules the pump for its back-off on the real clock (1, 2, 4, 8, 16,
# 32 minutes; failed after 7 attempts); lastAttemptAt/nextAttemptAt follow the business clock (#17).
class WebhookPumpJob < ApplicationJob
  queue_as :webhooks
  limits_concurrency to: 1, key: ->(webhook_id, resource_id) { "#{webhook_id}:#{resource_id}" }, duration: 10.minutes

  RETRY_MINUTES = [ 1, 2, 4, 8, 16, 32 ].freeze
  MAX_ATTEMPTS = 7
  LEASE_MS = 30_000
  QUEUE_COLUMNS = %w[seq uid webhook_id org_id resource_id status due_unix_ms lease_until_unix_ms].freeze

  Job = Data.define(:delivery, :url, :secret)

  def self.now_ms = (Time.now.to_f * 1000).to_i

  def perform(webhook_id, resource_id)
    loop do
      head = WebhookDelivery.where(webhook_id: webhook_id, resource_id: resource_id, status: "pending").order(:seq).select(QUEUE_COLUMNS).first
      return if head.nil?
      now_ms = self.class.now_ms
      if head.due_unix_ms > now_ms
        self.class.set(wait_until: Time.at(head.due_unix_ms / 1000.0)).perform_later(webhook_id, resource_id)
        return
      end
      job = lease(head)
      return if job.nil? && head.lease_until_unix_ms >= now_ms # leased elsewhere: that attempt reschedules
      next if job.nil?
      record(job.delivery.uid, attempt(job))
    end
  end

  private

  def app = Aforo::App

  # Takes the head for this attempt; a missing or inactive subscription fails it instead.
  def lease(head)
    ActiveRecord::Base.transaction do
      now_ms = self.class.now_ms
      rows = WebhookDelivery.where(seq: head.seq, status: "pending").where("lease_until_unix_ms < ?", now_ms)
                            .update_all(lease_until_unix_ms: now_ms + LEASE_MS)
      next nil if rows.zero?
      w = WebhookSubscription.find_by(uid: head.webhook_id)
      if w.nil? || !w.active
        WebhookDelivery.where(seq: head.seq).update_all(status: "failed", lease_until_unix_ms: 0, next_attempt_at: nil)
        next nil
      end
      secret = app.box.open(w.sealed_secret) # nil: a failed attempt that backs off, never a stuck queue
      Rails.logger.error("webhook #{w.uid} secret cannot be opened (AFORO_WEBHOOK_SECRET_KEY changed?)") if secret.nil?
      Job.new(WebhookDelivery.find_by!(seq: head.seq), w.url, secret)
    end
  end

  # One POST; 0 means a transport error or a refused URL. Any failure is a counted attempt.
  def attempt(job)
    return 0 if job.secret.nil?
    uri = URI.parse(job.url)
    target = resolve_target(uri)
    return 0 if target.nil?
    http = Net::HTTP.new(uri.host, uri.port)
    http.ipaddr = target if target != uri.host # connect to the checked address; Host and SNI keep the name
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = 3
    http.read_timeout = 10
    http.write_timeout = 10
    body = job.delivery.body
    req = Net::HTTP::Post.new(uri.request_uri.presence || "/")
    req["Content-Type"] = "application/json"
    req["Connection"] = "close"
    req["Aforo-Event-Type"] = job.delivery.event_type
    req["Aforo-Delivery-Id"] = job.delivery.uid
    req["Aforo-Signature"] = Aforo::Crypto.webhook_signature(job.secret, Time.now.to_i, body)
    req["traceparent"] = "00-#{job.delivery.trace_id}-#{Aforo::Crypto.random_hex(8)}-01"
    req.body = body
    http.request(req).code.to_i
  rescue StandardError => e
    # Scheme, host and path only: a query string may carry the receiver's token.
    Rails.logger.warn("webhook attempt #{job.delivery.uid} to #{uri&.scheme}://#{uri&.host}#{uri&.path} failed: #{e.class}: #{e.message}")
    0
  end

  # Resolved and checked right before connecting (DNS rebinding guard); test mode allows loopback.
  def resolve_target(uri)
    return uri.host if app.test_mode?
    return nil unless Aforo::Crypto.public_https?(uri.to_s)
    host = uri.host.delete_prefix("[").delete_suffix("]")
    return host if Aforo::Crypto.ip_literal?(host)
    Aforo::Crypto.system_resolve(host).find { |a| Aforo::Crypto.global_ip?(a) }
  end

  # 2xx succeeded; otherwise back-off, failed after 7.
  def record(uid, status)
    outcome = ActiveRecord::Base.transaction do
      d = WebhookDelivery.find_by(uid: uid)
      next nil if d.nil? # dropped meanwhile (webhook deleted or state reset)
      d.attempts += 1
      d.response_status = status.zero? ? nil : status
      d.last_attempt_at = app.now
      d.lease_until_unix_ms = 0
      if (200..299).cover?(status)
        d.status = "succeeded"
        d.next_attempt_at = nil
      elsif d.attempts >= MAX_ATTEMPTS
        d.status = "failed"
        d.next_attempt_at = nil
      else
        delay = RETRY_MINUTES[d.attempts - 1] * 60
        d.next_attempt_at = app.now + delay
        d.due_unix_ms = self.class.now_ms + (delay * 1000)
      end
      if d.redeliver_requested
        d.assign_attributes(redeliver_requested: false, status: "pending", next_attempt_at: app.now, due_unix_ms: self.class.now_ms)
      end
      d.save!
      d.status
    end
    Aforo::Metrics.attempt(outcome) if outcome
  rescue StandardError => e
    Rails.logger.error("webhook attempt #{uid} could not be recorded: #{e.class}: #{e.message}")
  end
end
