# The route table: one row per contract operation (contract/openapi.yaml). Each row carries its
# policy as route defaults read by ApplicationController: aforo_auth (Bearer), aforo_ip (per-IP
# rate-limit policy), aforo_user (an extra per-user policy: invite, spec 2.0), aforo_test (test mode only). Every template also gets a catch-all that
# answers 405 with Allow, and unknown paths answer the contract's 404 problem.
module AforoRoutes
  ORG = "/api/v1/orgs/:orgId".freeze

  Row = Data.define(:verb, :path, :to, :auth, :ip, :test, :user)

  def self.a(verb, path, to, user = nil) = Row.new(verb, path, to, true, nil, false, user)
  def self.p(verb, path, to, ip = nil) = Row.new(verb, path, to, false, ip, false, nil)
  def self.t(verb, path, to) = Row.new(verb, path, to, false, nil, true, nil)

  ALL = [
    p("POST", "/api/v1/auth/register", "auth#register", "register"),
    p("POST", "/api/v1/auth/login", "auth#login", "login"),
    p("POST", "/api/v1/auth/refresh", "auth#refresh", "refresh"),
    a("POST", "/api/v1/auth/logout", "auth#logout"),
    a("GET", "/api/v1/me", "auth#me"),
    a("GET", "/api/v1/me/invitations", "invitations#list_mine"),
    a("POST", "/api/v1/me/invitations/:invitationId/accept", "invitations#accept"),
    a("GET", "/api/v1/orgs", "tenancy#list_orgs"),
    a("POST", "/api/v1/orgs", "tenancy#create_org"),
    a("GET", ORG, "tenancy#get_org"),
    a("GET", "#{ORG}/members", "tenancy#list_members"),
    a("POST", "#{ORG}/members", "invitations#create", "invite"),
    a("GET", "#{ORG}/invitations", "invitations#list"),
    a("DELETE", "#{ORG}/invitations/:invitationId", "invitations#revoke"),
    a("GET", "#{ORG}/members/:userId", "tenancy#get_member"),
    a("PATCH", "#{ORG}/members/:userId", "tenancy#update_member"),
    a("DELETE", "#{ORG}/members/:userId", "tenancy#remove_member"),
    a("GET", "#{ORG}/venues", "tenancy#list_venues"),
    a("POST", "#{ORG}/venues", "tenancy#create_venue"),
    a("GET", "#{ORG}/venues/:venueId", "tenancy#get_venue"),
    a("PATCH", "#{ORG}/venues/:venueId", "tenancy#update_venue"),
    a("GET", "#{ORG}/events", "events#list"),
    a("POST", "#{ORG}/events", "events#create"),
    a("GET", "#{ORG}/events/:eventId", "events#show"),
    a("PATCH", "#{ORG}/events/:eventId", "events#update"),
    a("POST", "#{ORG}/events/:eventId/publish", "events#publish"),
    a("POST", "#{ORG}/events/:eventId/cancel", "events#cancel"),
    a("GET", "#{ORG}/events/:eventId/availability", "events#availability"),
    a("GET", "#{ORG}/events/:eventId/bookings", "bookings#list_for_event"),
    a("POST", "#{ORG}/events/:eventId/bookings", "bookings#create"),
    a("GET", "#{ORG}/events/:eventId/bookings.csv", "bookings#export_csv"),
    a("GET", "#{ORG}/bookings/:bookingId", "bookings#show"),
    a("POST", "#{ORG}/bookings/:bookingId/cancel", "bookings#cancel"),
    a("POST", "#{ORG}/bookings/:bookingId/check-in", "bookings#check_in"),
    a("GET", "#{ORG}/me/bookings", "bookings#list_mine"),
    a("POST", "#{ORG}/calendar-tokens", "extras#create_calendar_token"),
    a("DELETE", "#{ORG}/calendar-tokens/:tokenId", "extras#revoke_calendar_token"),
    p("GET", "#{ORG}/calendar.ics", "extras#calendar_feed"),
    a("GET", "#{ORG}/webhooks", "extras#list_webhooks"),
    a("POST", "#{ORG}/webhooks", "extras#create_webhook"),
    a("GET", "#{ORG}/webhooks/:webhookId", "extras#get_webhook"),
    a("DELETE", "#{ORG}/webhooks/:webhookId", "extras#delete_webhook"),
    a("GET", "#{ORG}/webhooks/:webhookId/deliveries", "extras#list_deliveries"),
    a("POST", "#{ORG}/webhooks/:webhookId/deliveries/:deliveryId/redeliver", "extras#redeliver"),
    a("GET", "#{ORG}/audit", "extras#list_audit"),
    t("POST", "/__test__/reset", "testing#reset"),
    t("GET", "/__test__/fingerprint", "testing#fingerprint"),
    t("POST", "/__test__/users", "testing#users"),
    p("GET", "/healthz", "extras#healthz"),
    p("GET", "/readyz", "extras#readyz"),
    p("GET", "/metrics", "extras#metrics"),
    p("GET", "/openapi.json", "extras#openapi"),
    p("GET", "/.well-known/jwks.json", "extras#jwks")
  ].freeze

  # The contract's template for a route (`{orgId}` instead of `:orgId`).
  def self.template(path) = path.gsub(/:(\w+)/, '{\1}')
end

Rails.application.routes.draw do
  AforoRoutes::ALL.group_by(&:path).each do |path, rows|
    rows.each do |r|
      match path, to: r.to, via: r.verb.downcase.to_sym, format: false,
                  defaults: { aforo_auth: r.auth, aforo_ip: r.ip, aforo_user: r.user, aforo_test: r.test }.compact_blank
    end
    allow = rows.map(&:verb).sort.join(", ")
    match path, to: "application#method_not_allowed", via: :all, format: false, defaults: { allow: allow }
  end
  match "*unmatched", to: "application#route_not_found", via: :all, format: false
  match "/", to: "application#route_not_found", via: :all
end
