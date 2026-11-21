# Events: list, create, read, update, publish, cancel, availability.
class EventsController < ApplicationController
  include BookingMutations

  STATUSES = %w[draft published cancelled finished].freeze

  def list
    _, me = member!
    from = time_param("from")
    to = time_param("to")
    venue_id = uuid_param("venueId")
    text = request.query_parameters["q"]
    raise Aforo::Problem.malformed("q", "length") if text && !(1..100).cover?(text.length)
    status = enum_param("status", STATUSES)
    # Filters and paging in SQL (review C5); `finished` is derived: published and ended.
    rows = Event.where(org_id: me.org_id)
    rows = rows.where.not(status: Aforo::Rules::DRAFT) if me.role == "member"
    rows = rows.where(start_at: from..) if from
    rows = rows.where(start_at: ...to) if to
    rows = rows.where(venue_id: venue_id) if venue_id
    rows = rows.where("LOWER(title) LIKE ? ESCAPE '!'", "%#{ActiveRecord::Base.sanitize_sql_like(text.downcase, '!')}%") if text
    rows = case status
    when nil then rows
    when Aforo::Rules::FINISHED then rows.where(status: Aforo::Rules::PUBLISHED).where(end_at: ..now)
    when Aforo::Rules::PUBLISHED then rows.where(status: Aforo::Rules::PUBLISHED).where("end_at > ?", now)
    else rows.where(status: status)
    end
    scope = "events:#{me.org_id}:#{me.role == 'member' ? 'member' : 'staff'}"
    reply(200, page(scope, rows.order(:start_at, :seq)) { |xs| xs.map { |e| Aforo::Views.event(e, now) } })
  end

  def create
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      data = validated("EventCreate")
      venue = Venue.find_by(uid: data["venueId"].downcase)
      raise Aforo::Problem.invalid("/venueId", "venue_unknown") if venue.nil? || venue.org_id != me.org_id # oracle issue #4
      start_at = Aforo::Timestamps.parse(data["start"])
      end_at = Aforo::Timestamps.parse(data["end"])
      errors = []
      errors << Aforo::FieldError.new("/start", "start_future") if start_at <= now
      errors << Aforo::FieldError.new("/end", "start_before_end") if start_at >= end_at
      raise Aforo::Problem.new("validation-failed", errors: errors) if errors.any?
      e = Event.create!(uid: Aforo::App.new_id, org_id: me.org_id, venue_id: venue.uid, title: data["title"],
                        description: data["description"], start_at: start_at, end_at: end_at, capacity: Integer(data["capacity"]),
                        waitlist_enabled: data["waitlistEnabled"] || false,
                        cancellation_window_minutes: Integer(data.fetch("cancellationWindowMinutes", 120)),
                        status: Aforo::Rules::DRAFT, seats_taken: 0, waitlist_taken: 0, version: 1, created_at: now, updated_at: now)
      audit(me.org_id, "event.create", "event", e.uid, Aforo::JsonPatch.creation(Aforo::Views.event(e, now)))
      event_reply(201, e, "Location" => "#{Aforo::App::API_BASE}/orgs/#{me.org_id}/events/#{e.uid}")
    end
  end

  def show
    _, me = member!
    event_reply(200, visible_event!(me, params_path(:eventId)))
  end

  def update
    tx do
      _, me = member!
      e = visible_event!(me, params_path(:eventId))
      require_role!(me, Aforo::App::OWNER_ROLE)
      json_body
      data = validated("EventUpdate")
      start_at = data.key?("start") ? Aforo::Timestamps.parse(data["start"]) : e.start_at
      end_at = data.key?("end") ? Aforo::Timestamps.parse(data["end"]) : e.end_at
      raise Aforo::Problem.invalid(data.key?("end") ? "/end" : "/start", "start_before_end") if start_at >= end_at
      if_match!(Aforo::Views.etag(e.uid, e.version))
      raise Aforo::Problem.new("event-not-editable") unless editable?(e)
      capacity = data.key?("capacity") ? Integer(data["capacity"]) : e.capacity
      raise Aforo::Problem.new("capacity-below-taken") if capacity < e.seats_taken
      before = Aforo::Views.event(e, now)
      e.title = data["title"] if data.key?("title")
      e.description = data["description"] if data.key?("description")
      e.start_at = start_at
      e.end_at = end_at
      e.capacity = capacity
      e.waitlist_enabled = data["waitlistEnabled"] if data.key?("waitlistEnabled")
      e.cancellation_window_minutes = Integer(data["cancellationWindowMinutes"]) if data.key?("cancellationWindowMinutes")
      return event_reply(200, e) unless e.changed? # spec 1.1 (#7, RN-09): a no-op keeps version, ETag, audit and webhooks
      e.version += 1
      e.updated_at = now
      e.save!
      after = Aforo::Views.event(e, now)
      audit(me.org_id, "event.update", "event", e.uid, Aforo::JsonPatch.diff(before, after))
      emit(me.org_id, "event.updated", e.uid, { "event" => after })
      promote(e) # RN-06: a capacity raise frees seats
      event_reply(200, e)
    end
  end

  def publish
    tx do
      _, me = member!
      e = visible_event!(me, params_path(:eventId))
      require_role!(me, Aforo::App::OWNER_ROLE)
      raise Aforo::Problem.new("invalid-transition") if e.status != Aforo::Rules::DRAFT || e.start_at <= now
      set_status(e, Aforo::Rules::PUBLISHED, "event.publish", "event.updated")
    end
  end

  # RN-10: the event and every active booking in one transaction.
  def cancel
    tx do
      _, me = member!
      e = visible_event!(me, params_path(:eventId))
      require_role!(me, Aforo::App::OWNER_ROLE)
      raise Aforo::Problem.new("invalid-transition") unless editable?(e)
      positions = Aforo::Views.positions(e.uid) # once, before any change
      Booking.where(event_id: e.uid).order(:seq).each do |b|
        cancel_one(e, b, positions) if Aforo::Rules.cancelled_with_event?(b.status)
      end
      set_status(e, Aforo::Rules::CANCELLED, "event.cancel", "event.cancelled")
    end
  end

  def availability
    _, me = member!
    e = visible_event!(me, params_path(:eventId))
    data = Aforo::Views.availability(e, now)
    tag = Aforo::Views.availability_etag(data)
    if (presented = header("If-None-Match"))
      raise Aforo::Problem.malformed("If-None-Match", "length") unless (1..128).cover?(presented.length)
      tags = presented.split(",").map(&:strip).map { |t| t.delete_prefix("W/") }
      return reply(304, nil, "ETag" => tag, "Cache-Control" => "no-cache") if tags.any? { |t| t == tag || t == "*" }
    end
    reply(200, data, "ETag" => tag, "Cache-Control" => "no-cache")
  end

  private

  def editable?(e) = [ Aforo::Rules::DRAFT, Aforo::Rules::PUBLISHED ].include?(Aforo::Views.wire_status(e, now))

  def event_reply(status, e, headers = {}) = reply(status, Aforo::Views.event(e, now), { "ETag" => Aforo::Views.etag(e.uid, e.version) }.merge(headers))

  def set_status(e, status, action, hook)
    before = Aforo::Views.event(e, now)
    e.status = status
    e.version += 1
    e.updated_at = now
    e.save!
    after = Aforo::Views.event(e, now)
    audit(e.org_id, action, "event", e.uid, Aforo::JsonPatch.diff(before, after))
    emit(e.org_id, hook, e.uid, { "event" => after })
    event_reply(200, e)
  end
end
