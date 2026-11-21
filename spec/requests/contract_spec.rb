require "rails_helper"

# ADR 0004: the spec validates the tests. committee checks each response below against
# contract/openapi.yaml (status, headers, body schema), on top of the black-box suite.
RSpec.describe "Responses match the OpenAPI contract", type: :request do
  include Committee::Rails::Test::Methods

  def committee_options
    @committee_options ||= { schema: Committee::Drivers.load_from_file(Rails.root.join("config/contract/openapi.yaml").to_s,
                                                                       parser_options: { strict_reference_validation: true }),
                             prefix: nil, parse_response_by_content_type: true, query_hash_key: "rack.request.query_hash" }
  end

  let(:org) { Seed::ORG }

  it "validates a representative walk through the API" do
    owner = login(Seed::AVA)
    assert_response_schema_confirm(200)
    member = login(Seed::EMMA)
    outsider = login(Seed::LUCIA)
    call(:post, "#{org}/members", token: owner, json: { email: Seed::LUCIA, role: "member" })
    assert_response_schema_confirm(202)
    invitation = body_json["id"]
    [
      [ :get, "#{org}/invitations?status=pending", owner, nil, {}, 200 ],
      [ :get, "/api/v1/me/invitations", outsider, nil, {}, 200 ],
      [ :post, "/api/v1/me/invitations/#{invitation}/accept", outsider, nil, {}, 201 ],
      [ :delete, "#{org}/invitations/#{invitation}", owner, nil, {}, 409 ],
      [ :get, "/api/v1/me", owner, nil, {}, 200 ],
      [ :get, "/api/v1/orgs", owner, nil, {}, 200 ],
      [ :get, org, owner, nil, {}, 200 ],
      [ :get, "#{org}/members?limit=2", owner, nil, {}, 200 ],
      [ :get, "#{org}/venues", member, nil, {}, 200 ],
      [ :get, "#{org}/events?limit=5", member, nil, {}, 200 ],
      [ :get, "#{org}/events/#{Seed::OPEN}", member, nil, {}, 200 ],
      [ :get, "#{org}/events/#{Seed::OPEN}/availability", member, nil, {}, 200 ],
      [ :post, "#{org}/events/#{Seed::OPEN}/bookings", member, { seats: 1 }, key, 201 ],
      [ :post, "#{org}/events/#{Seed::FULL}/bookings", member, { seats: 1 }, key, 409 ],
      [ :get, "#{org}/me/bookings", member, nil, {}, 200 ],
      [ :get, "#{org}/events/#{Seed::OPEN}/bookings?limit=3", owner, nil, {}, 200 ],
      [ :get, "#{org}/webhooks", owner, nil, {}, 200 ],
      [ :get, "#{org}/audit?limit=3", owner, nil, {}, 200 ],
      [ :get, "#{org}/events/#{SecureRandom.uuid}", member, nil, {}, 404 ],
      [ :get, "/api/v1/me", nil, nil, {}, 401 ]
    ].each do |method, path, token, json, headers, status|
      call(method, path, token: token, json: json, headers: headers)
      expect(response.status).to eq(status), "#{method} #{path}: #{response.status} #{response.body[0, 300]}"
      assert_response_schema_confirm(status)
    end
  end

  it "really rejects a response that breaks the schema" do
    call(:get, "#{org}/events/#{Seed::OPEN}", token: login(Seed::EMMA))
    response.body = JSON.generate(JSON.parse(response.body).except("capacity"))
    expect { assert_response_schema_confirm(200) }.to raise_error(Committee::InvalidResponse)
  end
end
