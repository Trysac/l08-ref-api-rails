# Organizations, members and venues; checks in the order of spec §3.1 and the oracle.
class TenancyController < ApplicationController
  API = Aforo::App::API_BASE

  def list_orgs
    orgs = Organization.joins("JOIN memberships m ON m.org_id = organizations.uid").where("m.user_id = ?", user_id)
                       .order(:created_at, :seq)
    reply(200, page("orgs", orgs) { |xs| xs.map { |o| Aforo::Views.org(o) } })
  end

  def create_org
    data = validated("OrganizationCreate")
    tx do
      raise Aforo::Problem.new("slug-taken") if Organization.exists?(slug: data["slug"])
      o = Organization.create!(uid: Aforo::App.new_id, name: data["name"], slug: data["slug"], locale: data["locale"] || "en", created_at: now)
      m = Membership.create!(org_id: o.uid, user_id: user_id, role: "owner", version: 1, created_at: now)
      wire = Aforo::Views.org(o)
      audit(o.uid, "organization.create", "organization", o.uid, Aforo::JsonPatch.creation(wire))
      audit(o.uid, "membership.create", "membership", user_id, Aforo::JsonPatch.creation(Aforo::Views.member(m, User.find_by!(uid: user_id))))
      reply(201, wire, "Location" => "#{API}/orgs/#{o.uid}")
    end
  end

  def get_org
    org, = member!
    reply(200, Aforo::Views.org(org))
  end

  def list_members
    _, me = member!
    require_role!(me, Aforo::App::STAFF_ROLES)
    rows = Membership.where(org_id: me.org_id).order(:created_at, :seq)
    reply(200, page("members:#{me.org_id}", rows) do |xs|
      users = User.where(uid: xs.map(&:user_id)).index_by(&:uid)
      xs.map { |m| Aforo::Views.member(m, users.fetch(m.user_id)) }
    end)
  end

  def add_member
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      data = validated("MembershipCreate")
      u = User.find_by(email_lower: data["email"].downcase) or raise Aforo::Problem.invalid("/email", "user_unknown") # oracle issue #3
      raise Aforo::Problem.new("member-exists") if Membership.exists?(org_id: me.org_id, user_id: u.uid)
      m = Membership.create!(org_id: me.org_id, user_id: u.uid, role: data["role"], version: 1, created_at: now)
      audit(me.org_id, "membership.create", "membership", u.uid, Aforo::JsonPatch.creation(Aforo::Views.member(m, u)))
      member_reply(201, m, u, "Location" => "#{API}/orgs/#{me.org_id}/members/#{u.uid}")
    end
  end

  def get_member
    _, me = member!
    m, u = target(me.org_id, params_path(:userId))
    raise Aforo::Problem.forbidden if me.role == "member" && m.user_id != me.user_id
    member_reply(200, m, u)
  end

  def update_member
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      m, u = target(me.org_id, params_path(:userId))
      json_body
      data = validated("MembershipUpdate")
      if_match!(member_tag(m))
      role = data["role"]
      raise Aforo::Problem.new("last-owner") if m.role == "owner" && role != "owner" && owners(me.org_id) <= 1
      return member_reply(200, m, u) if m.role == role # spec 1.1 (#7, RN-12): a no-op PATCH
      before = Aforo::Views.member(m, u)
      m.update_columns(role: role, version: m.version + 1)
      audit(me.org_id, "membership.update", "membership", m.user_id, Aforo::JsonPatch.diff(before, Aforo::Views.member(m, u)))
      member_reply(200, m, u)
    end
  end

  def remove_member
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      m, = target(me.org_id, params_path(:userId))
      if_match!(member_tag(m))
      raise Aforo::Problem.new("last-owner") if m.role == "owner" && owners(me.org_id) <= 1
      Membership.where(seq: m.seq).delete_all
      audit(me.org_id, "membership.delete", "membership", m.user_id, Aforo::JsonPatch.removal)
      reply(204)
    end
  end

  # ------------------------------------------------------------ venues

  def self.valid_timezone?(tz)
    return true if tz == "UTC"
    tz.include?("/") && TZInfo::Timezone.get(tz) && true
  rescue TZInfo::InvalidTimezoneIdentifier
    false
  end

  def list_venues
    _, me = member!
    vs = Venue.where(org_id: me.org_id).order(:created_at, :seq)
    reply(200, page("venues:#{me.org_id}", vs) { |xs| xs.map { |v| Aforo::Views.venue(v) } })
  end

  def create_venue
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      data = validated("VenueCreate")
      raise Aforo::Problem.invalid("/timezone", "timezone") unless self.class.valid_timezone?(data["timezone"])
      v = Venue.create!(uid: Aforo::App.new_id, org_id: me.org_id, name: data["name"], address: data["address"],
                        timezone: data["timezone"], version: 1, created_at: now, updated_at: now)
      audit(me.org_id, "venue.create", "venue", v.uid, Aforo::JsonPatch.creation(Aforo::Views.venue(v)))
      venue_reply(201, v, "Location" => "#{API}/orgs/#{me.org_id}/venues/#{v.uid}")
    end
  end

  def get_venue
    _, me = member!
    venue_reply(200, find_venue(me.org_id, params_path(:venueId)))
  end

  def update_venue
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      v = find_venue(me.org_id, params_path(:venueId))
      json_body
      data = validated("VenueUpdate")
      raise Aforo::Problem.invalid("/timezone", "timezone") if data.key?("timezone") && !self.class.valid_timezone?(data["timezone"])
      if_match!(Aforo::Views.etag(v.uid, v.version))
      before = Aforo::Views.venue(v)
      changes = data.slice("name", "address", "timezone").transform_keys(&:to_sym)
      # spec 1.1 (#7, RN-09): a PATCH that changes no field keeps version, ETag and the audit log
      return venue_reply(200, v) if changes.all? { |field, value| v[field] == value }
      v.update_columns(changes.merge(version: v.version + 1, updated_at: now))
      audit(me.org_id, "venue.update", "venue", v.uid, Aforo::JsonPatch.diff(before, Aforo::Views.venue(v)))
      venue_reply(200, v)
    end
  end

  private

  def member_tag(m) = Aforo::Views.etag("#{m.org_id}:#{m.user_id}", m.version)
  def owners(org_id) = Membership.where(org_id: org_id, role: "owner").count

  def target(org_id, user_id)
    m = Membership.find_by(org_id: org_id, user_id: user_id)
    u = m && User.find_by(uid: m.user_id)
    raise Aforo::Problem.not_found unless m && u
    [ m, u ]
  end

  def member_reply(status, m, u, headers = {}) = reply(status, Aforo::Views.member(m, u), { "ETag" => member_tag(m) }.merge(headers))
  def venue_reply(status, v, headers = {}) = reply(status, Aforo::Views.venue(v), { "ETag" => Aforo::Views.etag(v.uid, v.version) }.merge(headers))

  def find_venue(org_id, id)
    v = Venue.find_by(uid: id)
    raise Aforo::Problem.not_found if v.nil? || v.org_id != org_id
    v
  end
end
