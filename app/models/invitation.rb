# An invitation to join an organization (spec 2.0, RN-15). It holds no user id: the request that
# creates it never looks up the account behind the email.
class Invitation < ApplicationRecord
  self.table_name = "invitations"

  TTL = 7.days # RN-15, business clock
  WIRE_STATUSES = %w[pending accepted revoked expired].freeze

  # `expired` is derived: a pending invitation whose expires_at is not after now.
  def wire_status(now) = status == "pending" && expires_at <= now ? "expired" : status

  # Pending and not expired at now (the only invitations that a repeat returns or an invitee sees).
  def self.open_at(now) = where(status: "pending").where("expires_at > ?", now)

  # The stored rows behind one wire status.
  def self.with_wire_status(status, now)
    case status
    when "pending" then open_at(now)
    when "expired" then where(status: "pending").where("expires_at <= ?", now)
    else where(status: status)
    end
  end
end
