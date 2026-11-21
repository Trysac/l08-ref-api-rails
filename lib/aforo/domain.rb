module Aforo
  # Pure rules of the booking contract (spec §2, RN-01 to RN-08).
  module Rules
    CONFIRMED = "confirmed"
    WAITLISTED = "waitlisted"
    CANCELLED = "cancelled"
    CHECKED_IN = "checked_in"
    DRAFT = "draft"
    PUBLISHED = "published"
    FINISHED = "finished"
    CHECK_IN_OPENS_BEFORE = 30 * 60

    module_function

    # ceil(capacity × 0.5) seats when the waitlist is enabled, else 0 (RN-03).
    def waitlist_capacity(capacity, enabled) = enabled ? (capacity + 1) / 2 : 0

    # `finished` is derived: a published event whose end is not after now.
    def wire_status(stored, end_at, now) = stored == PUBLISHED && end_at <= now ? FINISHED : stored

    # RN-01: only published events that have not started accept bookings.
    def bookable?(stored, start_at, now) = stored == PUBLISHED && start_at > now

    def seated?(status) = [ CONFIRMED, CHECKED_IN ].include?(status)

    # RN-02: statuses that block a second booking (checked_in counts, oracle issue #2).
    def active_for_uniqueness?(status) = seated?(status) || status == WAITLISTED

    # RN-10: statuses cancelled together with their event.
    def cancelled_with_event?(status) = [ CONFIRMED, WAITLISTED ].include?(status)

    # RN-03: confirmed if it fits, waitlisted if the waitlist has room, else nil.
    def decide(capacity, waitlist_enabled, seats_taken, waitlist_taken, seats)
      return CONFIRMED if seats_taken + seats <= capacity
      return WAITLISTED if waitlist_enabled && waitlist_taken + seats <= waitlist_capacity(capacity, true)
      nil
    end

    # RN-06: scan the FIFO waitlist and promote every booking that fits the free seats; one that does
    # not fit is skipped and does not block smaller ones behind it. candidates: [[id, seats], ...]
    def select_promotions(free, candidates)
      promoted = []
      candidates.each do |id, seats|
        break if free <= 0
        next if seats > free
        promoted << id
        free -= seats
      end
      promoted
    end

    # RN-07: a member may cancel while now < start − window.
    def member_cancellation_open?(now, start_at, window_minutes) = now < start_at - (window_minutes * 60)

    def check_in_open?(now, start_at, end_at) = now >= start_at - CHECK_IN_OPENS_BEFORE && now <= end_at
  end

  # Wire timestamps: UTC RFC 3339 ending in Z (spec §3.8).
  module Timestamps
    RFC3339 = /\A\d{4}-\d{2}-\d{2}[Tt]\d{2}:\d{2}:\d{2}(\.\d+)?([Zz]|[+-]\d{2}:\d{2})\z/

    module_function

    # Milliseconds only when present, like the oracle.
    def format(t)
      return nil if t.nil?
      utc = t.utc
      utc.usec / 1000 != 0 ? utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ") : utc.strftime("%Y-%m-%dT%H:%M:%SZ")
    end

    def parse?(s)
      return nil unless s.is_a?(String) && RFC3339.match?(s)
      t = Time.iso8601(s.upcase)
      date = s[0, 10]
      return nil unless t.getlocal(s.upcase.end_with?("Z") ? "+00:00" : s[-6..]).strftime("%Y-%m-%d") == date # no rollover (Feb 30)
      t.utc
    rescue ArgumentError
      nil
    end

    def parse(s) = parse?(s) || raise(ArgumentError, "not an RFC 3339 timestamp: #{s}")
  end

  # RFC 6902 JSON Patch between two representations (RN-12).
  module JsonPatch
    module_function

    def creation(doc) = [ { "op" => "add", "path" => "", "value" => doc } ]
    def removal = [ { "op" => "remove", "path" => "" } ]
    def escape(token) = token.gsub("~", "~0").gsub("/", "~1")

    # Minimal patch turning old into new: objects recursively, anything else replaced.
    def diff(before, after, path = "")
      if before.is_a?(Hash) && after.is_a?(Hash)
        ops = before.keys.reject { |k| after.key?(k) }.map { |k| { "op" => "remove", "path" => "#{path}/#{escape(k)}" } }
        after.each do |k, v|
          child = "#{path}/#{escape(k)}"
          ops.concat(before.key?(k) ? diff(before[k], v, child) : [ { "op" => "add", "path" => child, "value" => v } ])
        end
        return ops
      end
      before == after ? [] : [ { "op" => "replace", "path" => path, "value" => after } ]
    end
  end

  # RFC 4180 attendee export with CSV-injection escaping (RN-13).
  module Csv
    HEADER = "bookingId,displayName,email,seats,status,createdAt,checkedInAt"

    module_function

    def escape_cell(v) = !v.empty? && "=+-@\t\r".include?(v[0]) ? "'#{v}" : v
    def quote_cell(v) = v.match?(/[,"\r\n]/) ? "\"#{v.gsub('"', '""')}\"" : v

    def render(rows)
      out = +"#{HEADER}\r\n"
      rows.each { |row| out << row.map { |c| quote_cell(escape_cell(c.to_s)) }.join(",") << "\r\n" }
      out
    end
  end

  # RFC 5545 feed of an organization's published events (RN-13); DTSTART/DTEND in UTC (spec 1.1, #15).
  module Calendar
    FeedEvent = Data.define(:id, :title, :description, :start_at, :end_at, :venue_name, :updated_at)

    module_function

    def escape_text(v)
      v.gsub("\\", "\\\\\\\\").gsub(";", "\\;").gsub(",", "\\,").gsub("\r\n", "\\n").gsub("\n", "\\n").gsub("\r", "\\n")
    end

    # Folds a content line at 75 octets without splitting a UTF-8 sequence (or a grapheme).
    def fold(line)
      out = []
      current = +""
      size = 0
      line.each_grapheme_cluster do |g|
        width = g.bytesize
        if size + width > 75
          out << current
          current = +" "
          size = 1
        end
        current << g
        size += width
      end
      out << current
    end

    def utc(t) = t.utc.strftime("%Y%m%dT%H%M%SZ")

    def render(org_name, events, now)
      lines = [ "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Aforo//L08 Rails 1.0//EN", "CALSCALE:GREGORIAN",
                "X-WR-CALNAME:#{escape_text(org_name)}" ]
      events.each do |e|
        lines.concat([ "BEGIN:VEVENT", "UID:#{e.id}@aforo", "DTSTAMP:#{utc(now)}",
                       "DTSTART:#{utc(e.start_at)}", "DTEND:#{utc(e.end_at)}",
                       "SUMMARY:#{escape_text(e.title)}", "LOCATION:#{escape_text(e.venue_name)}",
                       "LAST-MODIFIED:#{utc(e.updated_at)}" ])
        lines << "DESCRIPTION:#{escape_text(e.description)}" if e.description.present?
        lines << "END:VEVENT"
      end
      lines << "END:VCALENDAR"
      lines.flat_map { |l| fold(l) }.map { |l| "#{l}\r\n" }.join
    end
  end
end
