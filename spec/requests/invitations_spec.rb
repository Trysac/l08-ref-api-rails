require "rails_helper"

# Spec 2.0 (RN-15, issue #3): addMember is a uniform invitation that never reveals whether an
# email has an account; the invitee accepts it to become a member.
RSpec.describe "Uniform invitations (RN-15)", type: :request do
  let(:org) { Seed::ORG }
  let(:fields) { %w[id orgId email role status createdAt expiresAt] }

  def invite(token, email, role = "member")
    call(:post, "#{org}/members", token: token, json: { email: email, role: role })
  end

  def audits(action) = AuditEntry.where(org_id: Seed::NORTHWIND, action: action)

  it "answers 202 with the same shape for a known, an unknown and a member's email, without reading the account" do
    owner = login(Seed::AVA)
    members = Membership.count
    queries = []
    callback = ->(*, payload) { queries << payload[:sql] }
    replies = ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      [ "Lucia@Aforo.Example", "ghost-#{SecureRandom.hex(4)}@aforo.example", Seed::EMMA ].map do |email|
        invite(owner, email)
        { status: response.status, keys: body_json.keys.sort, headers: response.headers.to_h.keys.map(&:downcase).sort,
          etag: response.headers["ETag"], body: body_json, location: response.headers["Location"] }
      end
    end
    expect(queries.grep(/email_lower/i)).to be_empty # RN-15.2: no account lookup on this path
    expect(replies.map { |r| r[:status] }).to all(eq(202))
    expect(replies.map { |r| r[:keys] }.uniq).to eq([ fields.sort ])
    expect(replies.map { |r| r[:headers] }.uniq.length).to eq(1)
    expect(replies.map { |r| r[:etag] }).to all(be_nil)
    lucia = replies.first[:body]
    expect(lucia).to include("orgId" => Seed::NORTHWIND, "email" => Seed::LUCIA, "role" => "member", "status" => "pending",
                             "createdAt" => "2027-03-01T12:00:00Z", "expiresAt" => "2027-03-08T12:00:00Z")
    expect(replies.first[:location]).to eq("#{org}/invitations/#{lucia['id']}")
    expect(Membership.count).to eq(members) # the membership comes with the acceptance
    expect(audits("invitation.create").count).to eq(3)
    expect(audits("invitation.create").pluck(:actor_id).uniq).to eq([ User.find_by!(email_lower: Seed::AVA).uid ])
    expect(audits("membership.create").count).to eq(0)

    invite(owner, Seed::LUCIA, "staff") # a repeat while pending: same invitation, role unchanged, not audited
    expect(response.status).to eq(202)
    expect(body_json).to include("id" => lucia["id"], "role" => "member")
    expect(audits("invitation.create").count).to eq(3)

    expect(invite(owner, "not-an-email").status).to eq(422)
    expect(invite(owner, Seed::LUCIA, "king").status).to eq(422)
    expect(call(:post, "#{org}/members", token: owner, raw: "{").status).to eq(400)
    expect(invite(login(Seed::NOAH), Seed::LUCIA).status).to eq(403)
    expect(invite(login(Seed::LUCIA), Seed::LUCIA).status).to eq(404)
  end

  it "lets the invitee list and accept, and the owner list and revoke" do
    owner = login(Seed::AVA)
    lucia = login(Seed::LUCIA)
    emma = login(Seed::EMMA)
    lucia_id = User.find_by!(email_lower: Seed::LUCIA).uid
    first = invite(owner, Seed::LUCIA, "staff") && body_json["id"]
    second = invite(owner, "late-#{SecureRandom.hex(4)}@aforo.example") && body_json["id"]

    call(:get, "#{org}/invitations", token: owner)
    expect(response.status).to eq(200)
    expect(body_json["data"].map { |i| i["id"] }).to eq([ second, first ]) # newest first
    expect(body_json["data"].first.keys.sort).to eq(fields.sort)
    expect(call(:get, "#{org}/invitations?status=pending&limit=1", token: owner).status).to eq(200)
    expect(body_json["nextCursor"]).to be_present
    expect(call(:get, "#{org}/invitations?status=bogus", token: owner).status).to eq(400)
    expect(call(:get, "#{org}/invitations", token: login(Seed::NOAH)).status).to eq(403)
    expect(call(:get, "#{org}/invitations", token: lucia).status).to eq(404)

    call(:get, "/api/v1/me/invitations", token: lucia)
    expect(response.status).to eq(200)
    expect(body_json["data"].length).to eq(1)
    expect(body_json["data"].first).to include("id" => first, "orgName" => Organization.find_by!(uid: Seed::NORTHWIND).name,
                                               "role" => "staff", "status" => "pending")
    expect(call(:get, "/api/v1/me/invitations", token: emma).status).to eq(200)
    expect(body_json["data"]).to be_empty

    expect(call(:post, "/api/v1/me/invitations/#{first}/accept", token: emma).status).to eq(404) # another user's
    expect(call(:post, "/api/v1/me/invitations/#{SecureRandom.uuid}/accept", token: lucia).status).to eq(404)
    call(:post, "/api/v1/me/invitations/#{first}/accept", token: lucia)
    expect(response.status).to eq(201)
    expect(body_json).to include("orgId" => Seed::NORTHWIND, "userId" => lucia_id, "role" => "staff", "version" => 1)
    expect(response.headers["ETag"]).to be_present
    expect(response.headers["Location"]).to eq("#{org}/members/#{lucia_id}")
    expect(call(:get, "#{org}/members/#{lucia_id}", token: owner).status).to eq(200)
    expect(call(:post, "/api/v1/me/invitations/#{first}/accept", token: lucia).status).to eq(404) # already accepted
    expect(audits("invitation.accept").pluck(:actor_id, :resource_id)).to eq([ [ lucia_id, first ] ])
    expect(audits("membership.create").pluck(:actor_id, :resource_id)).to eq([ [ lucia_id, lucia_id ] ])
    expect(call(:get, "#{org}/invitations?status=accepted", token: owner).status).to eq(200)
    expect(body_json["data"].map { |i| i["id"] }).to eq([ first ])
    expect(call(:delete, "#{org}/invitations/#{first}", token: owner).status).to eq(409)

    member = invite(owner, Seed::EMMA) && body_json["id"]
    expect(call(:post, "/api/v1/me/invitations/#{member}/accept", token: emma).status).to eq(409) # already a member

    expect(call(:delete, "#{org}/invitations/#{second}", token: login(Seed::NOAH)).status).to eq(403)
    expect(call(:delete, "#{org}/invitations/#{second}", token: owner).status).to eq(204)
    expect(call(:delete, "#{org}/invitations/#{second}", token: owner).status).to eq(204) # idempotent
    expect(audits("invitation.revoke").pluck(:resource_id)).to eq([ second ])
    expect(call(:delete, "#{org}/invitations/#{SecureRandom.uuid}", token: owner).status).to eq(404)
    call(:post, "/api/v1/orgs", token: lucia, json: { name: "Lucia Org", slug: "lucia-org" })
    other = body_json["id"]
    expect(call(:delete, "/api/v1/orgs/#{other}/invitations/#{member}", token: lucia).status).to eq(404) # another org's
  end

  it "derives expired from expiresAt and lets a new invitation replace it" do
    owner = login(Seed::AVA)
    lucia = login(Seed::LUCIA)
    id = invite(owner, Seed::LUCIA) && body_json["id"]
    Invitation.find_by!(uid: id).update_columns(expires_at: Time.utc(2027, 3, 1, 12))
    call(:get, "#{org}/invitations?status=expired", token: owner)
    expect(body_json["data"].map { |i| [ i["id"], i["status"] ] }).to eq([ [ id, "expired" ] ])
    expect(call(:get, "/api/v1/me/invitations", token: lucia).status).to eq(200)
    expect(body_json["data"]).to be_empty
    expect(call(:post, "/api/v1/me/invitations/#{id}/accept", token: lucia).status).to eq(404)
    revokes = audits("invitation.revoke").count
    expect(call(:delete, "#{org}/invitations/#{id}", token: owner).status).to eq(204)
    expect(audits("invitation.revoke").count).to eq(revokes)
    invite(owner, Seed::LUCIA)
    expect(response.status).to eq(202)
    expect(body_json["id"]).not_to eq(id)
  end

  it "limits addMember to 20 requests per user per 10 minutes, whatever the outcome" do
    owner = login(Seed::AVA)
    19.times { |n| expect(invite(owner, "rate-#{n}@aforo.example").status).to eq(202) }
    expect(invite(owner, "not-an-email").status).to eq(422) # counted as well
    expect(response.headers["RateLimit-Policy"]).to eq('"user";q=120;w=60, "invite";q=20;w=600')
    expect(response.headers["RateLimit"]).to match(/\A"user";r=\d+;t=\d+, "invite";r=0;t=\d+\z/)
    invite(owner, Seed::LUCIA)
    expect(response.status).to eq(429)
    expect(response.headers["Retry-After"].to_i).to be > 60
    expect(call(:get, "#{org}/members", token: owner).status).to eq(200) # other operations keep the user limit only
    expect(response.headers["RateLimit-Policy"]).to eq('"user";q=120;w=60')
    call(:post, "/__test__/reset")
    expect(invite(login(Seed::AVA), Seed::LUCIA).status).to eq(202)
  end
end
