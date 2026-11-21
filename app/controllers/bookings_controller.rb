# Bookings: RN-01..RN-08. Concurrency (ADR 0001): each booking is one SQLite transaction opened
# with BEGIN IMMEDIATE, so it holds the database's write lock from the first statement; it reads
# the event's counters, decides with the pure rules and writes, with no lost update possible and no
# retry loop. CHECK constraints and the partial unique index are the safety net.
class BookingsController < ApplicationController
  include BookingMutations

  IDEMPOTENCY_TTL = 24 * 3600
  STATUSES = %w[confirmed waitlisted cancelled checked_in].freeze
  ACTIVE = [ Aforo::Rules::CONFIRMED, Aforo::Rules::WAITLISTED, Aforo::Rules::CHECKED_IN ].freeze

  def list_for_event
    _, me = member!
    e = visible_event!(me, params_path(:eventId))
    require_role!(me, Aforo::App::STAFF_ROLES)
    status = enum_param("status", STATUSES)
    rows = Booking.where(event_id: e.uid)
    rows = rows.where(status: status) if status
    reply(200, page("bookings:#{e.uid}", rows.order(:created_at, :seq)) { |xs| Aforo::Views.bookings(xs) })
  end

  def list_mine
    _, me = member!
    status = enum_param("status", STATUSES)
    rows = Booking.where(org_id: me.org_id, user_id: user_id)
    rows = rows.where(status: status) if status
    reply(200, page("mybookings:#{me.org_id}:#{user_id}", rows.order(created_at: :desc, seq: :desc)) { |xs| Aforo::Views.bookings(xs) })
  end

  # RN-01..RN-05. Precedence: 404 → 400 key → 400 body → 422 body → 422 mismatch → 409.
  def create
    _, me = member!
    event_id = visible_event!(me, params_path(:eventId)).uid
    key = header("Idempotency-Key").to_s.strip.downcase
    raise Aforo::Problem.new("idempotency-key-required") unless Aforo::Validator::UUID.match?(key)
    json_body
    data = validated("BookingCreate")
    seats = Integer(data["seats"])
    hash = Aforo::Crypto.sha256_hex(JSON.generate(data.sort.to_h))
    if (replay = recorded(key, hash))
      return replay
    end
    unless app.claim(user_id, key)
      return recorded(key, hash) || raise(Aforo::Problem.new("idempotency-in-progress"))
    end
    begin
      outcome = decide(event_id, key, hash, seats)
      Aforo::Metrics.booking(outcome) # once, after the commit
    rescue ActiveRecord::RecordNotUnique
      raise Aforo::Problem.new("booking-exists") # the partial unique index (RN-02) is the last line
    ensure
      app.release(user_id, key)
    end
  end

  def export_csv
    _, me = member!
    e = visible_event!(me, params_path(:eventId))
    require_role!(me, Aforo::App::STAFF_ROLES)
    bookings = Booking.where(event_id: e.uid, status: [ Aforo::Rules::CONFIRMED, Aforo::Rules::CHECKED_IN ]).order(:created_at, :seq).to_a
    users = User.where(uid: bookings.map(&:user_id)).index_by(&:uid)
    csv = Aforo::Csv.render(bookings.map do |b|
      u = users.fetch(b.user_id)
      [ b.uid, u.display_name, u.email, b.seats.to_s, b.status, Aforo::Timestamps.format(b.created_at), Aforo::Timestamps.format(b.checked_in_at) || "" ]
    end)
    reply_raw(200, csv, "text/csv; charset=utf-8",
              "Content-Disposition" => "attachment; filename=\"attendees-#{e.uid}.csv\"", "Cache-Control" => "no-store")
  end

  def show
    _, me = member!
    reply(200, Aforo::Views.booking_with_position(visible_booking!(me, params_path(:bookingId))))
  end

  def cancel
    tx do
      _, me = member!
      b = visible_booking!(me, params_path(:bookingId))
      e = Event.find_by!(uid: b.event_id)
      raise Aforo::Problem.new("invalid-transition") if [ Aforo::Rules::CANCELLED, Aforo::Rules::CHECKED_IN ].include?(b.status)
      if me.role == "member" && !Aforo::Rules.member_cancellation_open?(now, e.start_at, e.cancellation_window_minutes)
        raise Aforo::Problem.new("cancellation-window-closed")
      end
      freed = b.status == Aforo::Rules::CONFIRMED
      cancel_one(e, b, Aforo::Views.positions(e.uid))
      e.save!
      promote(e) if freed
      reply(200, Aforo::Views.booking(b))
    end
  end

  def check_in
    tx do
      _, me = member!
      b = visible_booking!(me, params_path(:bookingId))
      require_role!(me, Aforo::App::STAFF_ROLES)
      e = Event.find_by!(uid: b.event_id)
      raise Aforo::Problem.new("invalid-transition") if b.status != Aforo::Rules::CONFIRMED
      raise Aforo::Problem.new("check-in-window-closed") unless Aforo::Rules.check_in_open?(now, e.start_at, e.end_at)
      before = Aforo::Views.booking(b)
      b.assign_attributes(status: Aforo::Rules::CHECKED_IN, checked_in_at: now, updated_at: now)
      b.save!
      after = Aforo::Views.booking(b)
      audit(me.org_id, "booking.check_in", "booking", b.uid, Aforo::JsonPatch.diff(before, after))
      emit(me.org_id, "booking.checked_in", b.uid, { "booking" => after })
      reply(200, after)
    end
  end

  private

  # The whole decision under the write lock; returns the outcome for the metrics.
  def decide(event_id, key, hash, seats)
    outcome = nil
    tx do
      if (replay = recorded(key, hash))
        outcome = "replayed"
        next replay
      end
      e = Event.find_by!(uid: event_id)
      refusal = if !Aforo::Rules.bookable?(e.status, e.start_at, now) then "event-not-bookable"
      elsif Booking.exists?(event_id: event_id, user_id: user_id, status: ACTIVE) then "booking-exists"
      end
      status = refusal ? nil : Aforo::Rules.decide(e.capacity, e.waitlist_enabled, e.seats_taken, e.waitlist_taken, seats)
      refusal ||= "event-full" unless status
      if refusal
        outcome = refusal == "event-full" ? "full" : refusal
        next record_problem(key, hash, Aforo::Problem.new(refusal))
      end
      outcome = status
      insert(e, key, hash, seats, status)
    end
    outcome
  end

  def insert(e, key, hash, seats, status)
    if status == Aforo::Rules::CONFIRMED
      e.seats_taken += seats
    else
      e.waitlist_taken += seats
    end
    e.save!
    b = Booking.create!(uid: Aforo::App.new_id, org_id: e.org_id, event_id: e.uid, user_id: user_id, seats: seats, status: status,
                        created_at: now, updated_at: now)
    positions = status == Aforo::Rules::WAITLISTED ? Aforo::Views.positions(e.uid) : {}
    wire = Aforo::Views.booking(b, positions)
    audit(e.org_id, "booking.create", "booking", b.uid, Aforo::JsonPatch.creation(wire))
    emit(e.org_id, "booking.#{status}", b.uid, { "booking" => wire })
    body = JSON.generate(wire)
    location = "#{Aforo::App::API_BASE}/orgs/#{e.org_id}/bookings/#{b.uid}"
    save_record(key, hash, 201, body, nil, location)
    reply_raw(201, body, "application/json", "Location" => location)
  end

  # A replay of an unexpired record of (user, key), or a mismatch; nil when there is none.
  def recorded(key, hash)
    rec = IdempotencyRecord.find_by(user_id: user_id, key: key)
    return nil if rec.nil? || rec.expires_at <= now
    raise Aforo::Problem.new("idempotency-mismatch") if rec.body_hash != hash
    headers = { "Idempotency-Replayed" => "true" }
    headers["Location"] = rec.location if rec.location
    headers["Content-Language"] = rec.content_language if rec.content_language
    reply_raw(rec.status, rec.response_body, rec.status >= 400 ? "application/problem+json" : "application/json", headers)
  end

  # Business rejections are 409 and recorded, so replays answer them too (RN-05).
  def record_problem(key, hash, problem)
    body = app.catalog.render(problem, lang, request.path, trace_id)
    save_record(key, hash, app.catalog.status(problem.code), body, lang, nil)
    response.headers["Content-Language"] = lang
    reply_raw(app.catalog.status(problem.code), body, "application/problem+json")
  end

  def save_record(key, hash, status, body, lang, location)
    IdempotencyRecord.where(user_id: user_id, key: key).delete_all # an expired one, if any
    IdempotencyRecord.create!(user_id: user_id, key: key, body_hash: hash, status: status, response_body: body,
                              content_language: lang, location: location, expires_at: now + IDEMPOTENCY_TTL)
  end
end
