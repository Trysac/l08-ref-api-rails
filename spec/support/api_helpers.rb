# Seed identities (contract/seed/seed-v1.json fixtures) and a small JSON client over Rack::Test.
module Seed
  NORTHWIND = "a35371ea-7ea7-5fdc-8683-300fcba5912f".freeze
  ORG = "/api/v1/orgs/#{NORTHWIND}".freeze
  NW_HALL = "5c5980fc-f034-5033-8192-55b686085fc5".freeze
  OPEN = "9cf1602c-0b2c-5d8e-850c-e56e465f0a54".freeze
  FULL = "9cb307b4-46ce-5774-99f6-76b50b4d199d".freeze
  WAITLIST = "088ea97d-5e69-5d85-84ee-8638fce45e52".freeze
  FINISHED = "fee44893-67be-570b-8bf2-8bfa6ae801a2".freeze
  NW_WEBHOOK = "02cf46f5-8079-5904-aa93-ed83a3ead708".freeze
  EVE_TWO_SEATS_ON_WAITLIST = "a2367b3a-5910-5846-a94a-f418aa1ed578".freeze
  PASSWORD = "Aforo-Demo-2027!".freeze
  AVA = "ava@aforo.example".freeze     # northwind owner
  NOAH = "noah@aforo.example".freeze   # northwind staff
  EMMA = "emma@aforo.example".freeze   # northwind member
  LUCIA = "lucia@aforo.example".freeze # not in northwind
end

module ApiHelpers
  def call(method, path, token: nil, json: nil, raw: nil, headers: {})
    h = headers.dup
    h["Authorization"] = "Bearer #{token}" if token
    body = raw || (json && JSON.generate(json))
    h["Content-Type"] = "application/json" if body
    process(method, path, params: body, headers: h)
    response
  end

  def body_json = JSON.parse(response.body)

  def login(email)
    call(:post, "/api/v1/auth/login", json: { email: email, password: Seed::PASSWORD })
    expect(response.status).to eq(200)
    body_json["accessToken"]
  end

  def key = { "Idempotency-Key" => SecureRandom.uuid }
  def if_match(tag) = { "If-Match" => tag }
end
