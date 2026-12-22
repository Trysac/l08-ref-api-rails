require "ipaddr"

module Aforo
  # X-Request-Id on every response (spec §3.7): the client's value when it is 1..128 printable
  # ASCII characters, otherwise a new UUID. Replaces ActionDispatch::RequestId, which rewrites it.
  # In test mode only loopback Host names are served (DNS-rebinding guard for /__test__/*).
  class RequestIdMiddleware
    PRINTABLE = /\A[\x20-\x7e]{1,128}\z/
    LOOPBACK_HOSTS = %w[127.0.0.1 localhost [::1] ::1].freeze

    def initialize(app) = @app = app

    def loopback_peer?(addr) = addr.to_s.empty? || (IPAddr.new(addr).loopback? rescue false) || addr.to_s.start_with?("::ffff:127.")

    def test_peer_allowed?(env)
      settings = Aforo::App.settings
      settings.test_bind_any? || loopback_peer?(settings.client_address(env["REMOTE_ADDR"], env["HTTP_X_FORWARDED_FOR"]))
    end

    def call(env)
      unless ActionDispatch::Request::HTTP_METHODS.include?(env["REQUEST_METHOD"])
        # A verb Rails does not know (QUERY, say) is still a method this API does not declare: route
        # it as TRACE, which no operation uses, so it reaches the template's 405 with Allow.
        env["aforo.original_method"] = env["REQUEST_METHOD"]
        env["REQUEST_METHOD"] = "TRACE"
      end
      given = env["HTTP_X_REQUEST_ID"].to_s
      id = PRINTABLE.match?(given) ? given : SecureRandom.uuid
      env["action_dispatch.request_id"] = id
      # Test mode hands out tokens: loopback Host names and loopback peers only (reviews S14, S4).
      # The peer behind a trusted proxy (Thruster in the image) is the forwarded client, so the
      # container refuses test-mode traffic from outside unless AFORO_TEST_BIND_ANY opts in.
      if Aforo::App.test_mode? && (!LOOPBACK_HOSTS.include?(env["SERVER_NAME"].to_s) || !test_peer_allowed?(env))
        return [ 400, { "x-request-id" => id, "content-type" => "text/plain" }, [ "loopback hosts only in test mode\n" ] ]
      end
      status, headers, body = @app.call(env)
      headers["x-request-id"] = id
      headers["x-content-type-options"] = "nosniff"
      # ZAP 90004 (wave 3): no other origin may embed a response as a no-cors subresource (img,
      # script). CORP applies to no-cors requests only, so API clients and CORS fetches are unaffected.
      headers["cross-origin-resource-policy"] = "same-origin"
      [ status, headers, body ]
    end
  end

  # Renders the contract's problem for errors raised outside a controller.
  module ExceptionsApp
    module_function

    def call(env)
      status = env["PATH_INFO"].to_s.delete_prefix("/").to_i
      code = case status
      when 400 then "malformed-request"
      when 404 then "not-found"
      when 405 then "method-not-allowed"
      when 413 then "payload-too-large"
      else "internal-error"
      end
      app = Aforo::App
      lang = ProblemCatalog.negotiate(env["HTTP_ACCEPT_LANGUAGE"])
      body = app.catalog.render(Problem.new(code), lang, env["ORIGINAL_FULLPATH"].to_s.split("?").first, Crypto.random_hex(16))
      [ app.catalog.status(code), { "content-type" => "application/problem+json", "content-language" => lang }, [ body ] ]
    end
  end
end
