# Booking mutations shared by several use cases (cancel, RN-06 promotion); they run inside the
# caller's IMMEDIATE transaction and use its audit and outbox helpers.
module BookingMutations
  extend ActiveSupport::Concern

  # Cancels one booking, frees its counters, audits and emits booking.cancelled.
  def cancel_one(e, b, positions)
    before = Aforo::Views.booking(b, positions)
    if Aforo::Rules.seated?(b.status)
      e.seats_taken -= b.seats
    elsif b.status == Aforo::Rules::WAITLISTED
      e.waitlist_taken -= b.seats
    end
    b.assign_attributes(status: Aforo::Rules::CANCELLED, cancelled_at: now, updated_at: now)
    b.save!
    after = Aforo::Views.booking(b)
    audit(b.org_id, "booking.cancel", "booking", b.uid, Aforo::JsonPatch.diff(before, after))
    emit(b.org_id, "booking.cancelled", b.uid, { "booking" => after })
  end

  # RN-06: confirm every waitlisted booking that fits, FIFO, audited with a null actor. Each
  # promotion shifts the ones behind it by one, so audit positions stay exact.
  def promote(e)
    return unless Aforo::Views.wire_status(e, now) == Aforo::Rules::PUBLISHED
    waitlist = Booking.where(event_id: e.uid, status: Aforo::Rules::WAITLISTED).order(:created_at, :seq).to_a
    fifo = waitlist.each_with_index.to_h { |b, i| [ b.uid, i + 1 ] }
    by_id = waitlist.index_by(&:uid)
    promoted = 0
    Aforo::Rules.select_promotions(e.capacity - e.seats_taken, waitlist.map { |b| [ b.uid, b.seats ] }).each do |id|
      b = by_id.fetch(id)
      before = Aforo::Views.booking(b, { b.uid => fifo.fetch(b.uid) - promoted })
      b.assign_attributes(status: Aforo::Rules::CONFIRMED, updated_at: now)
      b.save!
      e.seats_taken += b.seats
      e.waitlist_taken -= b.seats
      after = Aforo::Views.booking(b)
      audit(b.org_id, "booking.promote", "booking", b.uid, Aforo::JsonPatch.diff(before, after), system: true)
      emit(b.org_id, "booking.promoted", b.uid, { "booking" => after })
      Aforo::Metrics.booking("promoted")
      promoted += 1
    end
    e.save! if promoted.positive?
  end
end
