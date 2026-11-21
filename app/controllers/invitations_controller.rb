# Spec 2.0 (RN-15, issue #3): membership is by invitation, and the invitation never reveals whether
# an email has an account. Checks follow spec §3.1 and the oracle (404 → 403 → 400 → 422 → 409).
class InvitationsController < ApplicationController
  API = Aforo::App::API_BASE

  # addMember: 202 with the pending invitation for (org, lower-case email), new or repeated. The
  # path never reads the users table, so known, unknown and member emails look the same.
  def create
    tx do
      _, me = member!
      require_role!(me, Aforo::App::OWNER_ROLE)
      data = validated("MembershipCreate")
      email = data["email"].downcase
      current = Invitation.open_at(now).where(org_id: me.org_id, email: email).order(seq: :desc).first
      next invitation_reply(current) if current # a repeat: same id, role unchanged, not audited
      i = Invitation.create!(uid: Aforo::App.new_id, org_id: me.org_id, email: email, role: data["role"], status: "pending",
                             created_at: now, expires_at: now + Invitation::TTL)
      audit(me.org_id, "invitation.create", "invitation", i.uid, Aforo::JsonPatch.creation(Aforo::Views.invitation(i, now)))
      invitation_reply(i)
    end
  end

  def list
    _, me = member!
    require_role!(me, Aforo::App::OWNER_ROLE)
    status = enum_param("status", Invitation::WIRE_STATUSES)
    rows = Invitation.where(org_id: me.org_id)
    rows = rows.with_wire_status(status, now) if status
    reply(200, page("invitations:#{me.org_id}", rows.order(created_at: :desc, seq: :desc)) do |xs|
      xs.map { |i| Aforo::Views.invitation(i, now) }
    end)
  end

  # pending → 204 audited; revoked or expired → 204, nothing to audit; accepted → 409.
  def revoke
    tx do
      _, me = member!
      i = Invitation.find_by(uid: params_path(:invitationId))
      raise Aforo::Problem.not_found if i.nil? || i.org_id != me.org_id # looked up before the role check (oracle)
      require_role!(me, Aforo::App::OWNER_ROLE)
      case i.wire_status(now)
      when "accepted" then raise Aforo::Problem.new("invalid-transition")
      when "pending"
        i.update_columns(status: "revoked")
        audit(me.org_id, "invitation.revoke", "invitation", i.uid, [ { "op" => "replace", "path" => "/status", "value" => "revoked" } ])
      end
      reply(204)
    end
  end

  # The caller's pending, unexpired invitations (email matched case-insensitively), newest first.
  def list_mine
    rows = mine.order(created_at: :desc, seq: :desc)
    reply(200, page("myinvitations:#{user_id}", rows) do |xs|
      names = Organization.where(uid: xs.map(&:org_id)).pluck(:uid, :name).to_h
      xs.map { |i| Aforo::Views.my_invitation(i, names.fetch(i.org_id), now) }
    end)
  end

  # 201 Membership; anything that is not a pending, unexpired invitation addressed to the caller
  # is 404, and a caller who is already a member gets 409 member-exists.
  def accept
    tx do
      i = mine.find_by(uid: params_path(:invitationId)) or raise Aforo::Problem.not_found
      raise Aforo::Problem.new("member-exists") if Membership.exists?(org_id: i.org_id, user_id: user_id)
      i.update_columns(status: "accepted")
      m = Membership.create!(org_id: i.org_id, user_id: user_id, role: i.role, version: 1, created_at: now)
      u = User.find_by!(uid: user_id)
      audit(i.org_id, "invitation.accept", "invitation", i.uid, [ { "op" => "replace", "path" => "/status", "value" => "accepted" } ])
      audit(i.org_id, "membership.create", "membership", user_id, Aforo::JsonPatch.creation(Aforo::Views.member(m, u)))
      reply(201, Aforo::Views.member(m, u), "ETag" => Aforo::Views.etag("#{m.org_id}:#{m.user_id}", m.version),
                                            "Location" => "#{API}/orgs/#{m.org_id}/members/#{user_id}")
    end
  end

  private

  def mine = Invitation.open_at(now).where(email: User.where(uid: user_id).select(:email_lower))

  def invitation_reply(i) = reply(202, Aforo::Views.invitation(i, now), "Location" => "#{API}/orgs/#{i.org_id}/invitations/#{i.uid}")
end
