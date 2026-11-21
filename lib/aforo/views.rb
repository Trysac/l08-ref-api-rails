module Aforo
  # Wire representations (OpenAPI component schemas), in contract field order.
  module Views
    module_function

    def ts(t) = Timestamps.format(t)

    # Strong ETag derived only from id and version (spec §3.4).
    def etag(id, version) = "\"#{OpenSSL::Digest::SHA256.hexdigest("#{id}:#{version}")[0, 16]}\""

    def user(u) = { "id" => u.uid, "email" => u.email, "displayName" => u.display_name, "locale" => u.locale }

    def org(o) = { "id" => o.uid, "name" => o.name, "slug" => o.slug, "locale" => o.locale, "createdAt" => ts(o.created_at) }

    def member(m, u)
      { "orgId" => m.org_id, "userId" => m.user_id, "role" => m.role, "displayName" => u.display_name,
        "email" => u.email, "version" => m.version, "createdAt" => ts(m.created_at) }
    end

    # The Invitation schema (RN-15): nothing in it depends on whether the email has an account.
    def invitation(i, now)
      { "id" => i.uid, "orgId" => i.org_id, "email" => i.email, "role" => i.role, "status" => i.wire_status(now),
        "createdAt" => ts(i.created_at), "expiresAt" => ts(i.expires_at) }
    end

    # MyInvitation: the invitation plus the organization name, its only extra field.
    def my_invitation(i, org_name, now)
      { "id" => i.uid, "orgId" => i.org_id, "orgName" => org_name }.merge(invitation(i, now).except("id", "orgId"))
    end

    def venue(v)
      { "id" => v.uid, "orgId" => v.org_id, "name" => v.name, "address" => v.address, "timezone" => v.timezone,
        "version" => v.version, "createdAt" => ts(v.created_at), "updatedAt" => ts(v.updated_at) }
    end

    def wire_status(e, now) = Rules.wire_status(e.status, e.end_at, now)

    def event(e, now)
      { "id" => e.uid, "orgId" => e.org_id, "venueId" => e.venue_id, "title" => e.title, "description" => e.description,
        "start" => ts(e.start_at), "end" => ts(e.end_at), "capacity" => e.capacity, "waitlistEnabled" => e.waitlist_enabled,
        "cancellationWindowMinutes" => e.cancellation_window_minutes, "status" => wire_status(e, now),
        "seatsTaken" => e.seats_taken, "waitlistTaken" => e.waitlist_taken, "version" => e.version,
        "createdAt" => ts(e.created_at), "updatedAt" => ts(e.updated_at) }
    end

    def availability(e, now)
      { "eventId" => e.uid, "status" => wire_status(e, now), "capacity" => e.capacity, "seatsTaken" => e.seats_taken,
        "seatsAvailable" => [ 0, e.capacity - e.seats_taken ].max, "waitlistEnabled" => e.waitlist_enabled,
        "waitlistCapacity" => Rules.waitlist_capacity(e.capacity, e.waitlist_enabled),
        "waitlistTaken" => e.waitlist_taken, "version" => e.version }
    end

    def availability_etag(a)
      key = "#{a['eventId']}:#{a['version']}:#{a['seatsTaken']}:#{a['waitlistTaken']}:#{a['status']}"
      "\"#{OpenSSL::Digest::SHA256.hexdigest(key)[0, 16]}\""
    end

    # 1-based FIFO positions of an event's waitlisted bookings.
    def positions(event_id)
      Booking.where(event_id: event_id, status: Rules::WAITLISTED).order(:created_at, :seq).pluck(:uid)
             .each_with_index.to_h { |uid, i| [ uid, i + 1 ] }
    end

    def booking(b, positions = nil)
      position = b.status == Rules::WAITLISTED && positions ? positions[b.uid] : nil
      { "id" => b.uid, "orgId" => b.org_id, "eventId" => b.event_id, "userId" => b.user_id, "seats" => b.seats,
        "status" => b.status, "waitlistPosition" => position, "createdAt" => ts(b.created_at),
        "updatedAt" => ts(b.updated_at), "cancelledAt" => ts(b.cancelled_at), "checkedInAt" => ts(b.checked_in_at) }
    end

    def booking_with_position(b) = booking(b, b.status == Rules::WAITLISTED ? positions(b.event_id) : nil)

    # Several bookings, computing each event's waitlist once.
    def bookings(items)
      waiting = items.select { |b| b.status == Rules::WAITLISTED }.map(&:event_id).uniq
      cache = waiting.to_h { |id| [ id, positions(id) ] } # only events with a waitlisted booking on the page (review C9)
      items.map { |b| booking(b, cache[b.event_id]) }
    end

    def webhook(w)
      { "id" => w.uid, "orgId" => w.org_id, "url" => w.url, "events" => JSON.parse(w.events_json),
        "description" => w.description, "active" => w.active, "version" => w.version, "createdAt" => ts(w.created_at) }
    end

    def delivery(d)
      { "id" => d.uid, "webhookId" => d.webhook_id, "eventType" => d.event_type, "payloadId" => d.payload_id,
        "status" => d.status, "attempts" => d.attempts, "responseStatus" => d.response_status,
        "lastAttemptAt" => ts(d.last_attempt_at), "nextAttemptAt" => ts(d.next_attempt_at), "createdAt" => ts(d.created_at) }
    end

    def audit(a)
      { "id" => a.uid, "at" => ts(a.at), "actorId" => a.actor_id, "action" => a.action, "resourceType" => a.resource_type,
        "resourceId" => a.resource_id, "patch" => JSON.parse(a.patch_json), "traceId" => a.trace_id }
    end
  end
end
