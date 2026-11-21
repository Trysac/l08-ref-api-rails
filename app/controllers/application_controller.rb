# The contract pipeline (spec §3.1, §3.5, §3.7, ADR 0002). Each route carries its policy in the
# route defaults (config/routes.rb); before_actions apply the oracle's order: 413, test-only 404,
# per-IP 429, 401, per-user 429 (user, then invite for addMember), then the use case (404 → 403 → 400 → 422 → 428/412 → 409 inside it).
# Undeclared methods are routed to `method_not_allowed` with Allow (405).
class ApplicationController < ActionController::API
  MAX_BODY = 64 * 1024
  IP_QUOTA = { "login" => 10, "register" => 10, "refresh" => 30 }.freeze
  USER_QUOTA = 120
  # Extra per-user policies (spec 2.0 §3.5): quota and window in seconds.
  USER_POLICIES = { "invite" => [ 20, 600 ] }.freeze
  TRACEPARENT = /\A\h{2}-(\h{32})-(\h{16})-\h{2}\z/

  attr_reader :user_id

  rescue_from StandardError, with: :render_internal
  rescue_from Aforo::Problem, with: :render_problem

  before_action :read_body
  before_action :test_only_gate
  before_action :ip_limit
  before_action :authenticate
  before_action :user_limit
  after_action :common_headers

  def app = Aforo::App
  def now = app.now
  def policy(name) = request.path_parameters[name]
  def lang = @lang ||= Aforo::ProblemCatalog.negotiate(request.headers["Accept-Language"])

  def trace_id
    @trace_id ||= begin
      m = TRACEPARENT.match(request.headers["traceparent"].to_s.strip.downcase)
      m && m[1] != "0" * 32 ? m[1] : Aforo::Crypto.random_hex(16)
    end
  end

  # The client address: X-Forwarded-For is honoured only from AFORO_TRUSTED_PROXIES, walked right to left.
  def client_ip
    peer = normalize(request.env["REMOTE_ADDR"].to_s)
    trusted = app.settings.trusted_proxies
    xff = request.headers["X-Forwarded-For"].to_s
    return peer if !trusted.include?(peer) || xff.empty?
    xff.split(",").map(&:strip).reverse_each do |hop|
      canonical = (Aforo::Settings.normalize_ip(hop) rescue nil)
      return peer if canonical.nil?
      return canonical unless trusted.include?(canonical)
    end
    peer
  end

  # ------------------------------------------------------------ errors

  def method_not_allowed
    raise Aforo::Problem.new("method-not-allowed", headers: { "Allow" => policy(:allow) })
  end

  def route_not_found = raise(Aforo::Problem.not_found)

  # ------------------------------------------------------------ helpers for the use cases

  # The parsed body, or 400 malformed-request (spec §3.1 step 4).
  def json_body
    return @json_body if defined?(@json_body)
    @json_body = JSON.parse(@raw_body, max_nesting: 64)
  rescue JSON::ParserError
    raise Aforo::Problem.new("malformed-request", detail: "Body is not valid JSON")
  end

  # The body validated against a component schema (422 validation-failed).
  def validated(schema)
    body = json_body
    errors = Aforo::Validator.errors(schema, body)
    raise Aforo::Problem.new("validation-failed", errors: errors) if errors.any?
    body
  end

  def header(name) = request.headers[name]

  def reply(status, body = nil, headers = {})
    headers.each { |k, v| response.headers[k] = v }
    if status == 204 || body.nil?
      head status
    else
      render json: JSON.generate(body), status: status
    end
  end

  def reply_raw(status, raw, media, headers = {})
    headers.each { |k, v| response.headers[k] = v }
    render body: raw, status: status, content_type: media
  end

  def params_path(name) = request.path_parameters[name].to_s

  # Tenancy (spec §3.1 steps 2-3): the org and my membership, or 404.
  def member!(org_id = params_path(:orgId))
    org = Organization.find_by(uid: org_id)
    me = org && Membership.find_by(org_id: org_id, user_id: user_id)
    raise Aforo::Problem.not_found unless org && me
    [ org, me ]
  end

  def require_role!(me, roles) = (raise Aforo::Problem.forbidden unless roles.include?(me.role))

  def visible_event!(me, id)
    e = Event.find_by(uid: id)
    raise Aforo::Problem.not_found if e.nil? || e.org_id != me.org_id || (e.status == Aforo::Rules::DRAFT && me.role == "member")
    e
  end

  def visible_booking!(me, id)
    b = Booking.find_by(uid: id)
    raise Aforo::Problem.not_found if b.nil? || b.org_id != me.org_id || (me.role == "member" && b.user_id != user_id)
    b
  end

  # RN-09 / spec §3.4: missing → 428, stale → 412 (after the body is valid).
  def if_match!(current)
    h = header("If-Match")
    raise Aforo::Problem.malformed("If-Match", "length") if h && (h.empty? || h.length > 128)
    raise Aforo::Problem.new("precondition-required") if h.blank?
    tags = h.split(",").map(&:strip).map { |t| t.delete_prefix("W/") }
    raise Aforo::Problem.new("precondition-failed") unless tags.any? { |t| t == "*" || t == current }
  end

  # Appends an audit entry (RN-12); system: true records a null actor (promotions).
  def audit(org_id, action, type, id, patch, system: false)
    AuditEntry.create!(uid: Aforo::App.new_id, org_id: org_id, at: now, actor_id: system ? nil : user_id, action: action,
                       resource_type: type, resource_id: id, patch_json: JSON.generate(patch), trace_id: trace_id)
  end

  # Transactional outbox (spec §3.6): one delivery per active subscription of the organization
  # that listens to the event type, written with the change; pumped after the commit.
  def emit(org_id, event_type, resource_id, data)
    @subs ||= {}
    subs = @subs[org_id] ||= WebhookSubscription.where(org_id: org_id, active: true).order(:seq).to_a
    payload_id = Aforo::App.new_id
    body = nil
    subs.each do |w|
      next unless JSON.parse(w.events_json).include?(event_type)
      body ||= JSON.generate({ "id" => payload_id, "type" => event_type, "occurredAt" => Aforo::Timestamps.format(now),
                               "orgId" => org_id, "data" => data })
      WebhookDelivery.create!(uid: Aforo::App.new_id, webhook_id: w.uid, org_id: org_id, event_type: event_type,
                              payload_id: payload_id, resource_id: resource_id, body: body, trace_id: trace_id,
                              status: "pending", next_attempt_at: now, due_unix_ms: (Time.now.to_f * 1000).to_i,
                              created_at: now)
      (@pump ||= Set.new) << [ w.uid, resource_id ]
    end
  end

  # One IMMEDIATE transaction (SQLite takes the write lock at BEGIN, ADR 0001); after the commit,
  # the outbox queues that received deliveries are pumped by Solid Queue. The block runs uncached:
  # the request's query cache would answer a read made before BEGIN (visible_event!) from memory,
  # so the decision would use a stale row and Rails' lazy BEGIN would come only at the first write
  # (lost updates: 121 confirmed on 50 seats in the Linux container).
  def tx(&block)
    @pump = Set.new
    @subs = {}
    result = ActiveRecord::Base.uncached { ActiveRecord::Base.transaction(&block) }
    @pump.each do |webhook_id, resource_id|
      WebhookPumpJob.perform_later(webhook_id, resource_id)
    rescue StandardError => e
      # The change is committed: a failed wake-up must not turn it into a 500 (review C2); the
      # recurring sweep pumps the queue within 30 s.
      Rails.logger.error("outbox wake-up for #{webhook_id}:#{resource_id} failed: #{e.class}: #{e.message}")
    end
    result
  end

  # ------------------------------------------------------------ pagination (spec §3.3)

  # The validated page window: limit 1..100 (default 20) and the offset of a cursor bound to scope,
  # filters and purpose.
  def window(scope)
    q = request.query_parameters
    limit = 20
    if q.key?("limit")
      raw = q["limit"].to_s
      limit = raw.match?(/\A\d{1,3}\z/) ? raw.to_i : 0
      raise Aforo::Problem.malformed("limit", "range") unless (1..100).cover?(limit)
    end
    filters = q.except("limit", "cursor").sort.map { |k, v| "#{k}=#{v}&" }.join
    bound = "#{scope}?#{filters}"
    offset = 0
    if q.key?("cursor")
      payload = app.signer.verify(q["cursor"].to_s)
      c = payload && (JSON.parse(payload) rescue nil)
      unless c.is_a?(Hash) && c["K"] == "page" && c["S"] == bound && c["O"].is_a?(Integer) && c["O"] >= 0
        raise Aforo::Problem.new("invalid-cursor")
      end
      offset = c["O"]
    end
    [ bound, offset, limit ]
  end

  def next_cursor(bound, offset) = app.signer.sign(JSON.generate({ "S" => bound, "O" => offset, "K" => "page" }))

  # Pages in SQL: only limit + 1 rows of an ordered relation are read and rendered.
  def page(scope, relation)
    bound, offset, limit = window(scope)
    rows = relation.offset(offset).limit(limit + 1).to_a
    more = rows.length > limit
    { "data" => yield(rows.first(limit)), "nextCursor" => more ? next_cursor(bound, offset + limit) : nil }
  end

  # Pages an in-memory list (small, bounded collections).
  def page_list(scope, items)
    bound, offset, limit = window(scope)
    { "data" => yield(items.drop(offset).first(limit)), "nextCursor" => offset + limit < items.length ? next_cursor(bound, offset + limit) : nil }
  end

  def enum_param(name, allowed)
    v = request.query_parameters[name]
    raise Aforo::Problem.malformed(name, "enum") if v && !allowed.include?(v)
    v
  end

  def uuid_param(name)
    v = request.query_parameters[name]
    raise Aforo::Problem.malformed(name, "format") if v && !Aforo::Validator::UUID.match?(v)
    v&.downcase
  end

  def time_param(name)
    v = request.query_parameters[name]
    return nil if v.nil?
    Aforo::Timestamps.parse?(v) || raise(Aforo::Problem.malformed(name, "format"))
  end

  private

  def normalize(ip) = (Aforo::Settings.normalize_ip(ip) rescue ip)

  def read_body
    return if %w[method_not_allowed route_not_found].include?(action_name) # 405 and unknown paths come first
    raise Aforo::Problem.new("payload-too-large") if request.content_length.to_i > MAX_BODY
    @raw_body = request.raw_post.to_s
    raise Aforo::Problem.new("payload-too-large") if @raw_body.bytesize > MAX_BODY
  end

  def test_only_gate = (raise Aforo::Problem.not_found if policy(:aforo_test) && !app.test_mode?)

  def ip_limit
    name = policy(:aforo_ip) or return
    decision = app.limiter.hit(name, Aforo::RateLimiter.subject(client_ip), IP_QUOTA.fetch(name))
    @rate_headers = decision.headers
    raise Aforo::Problem.new("rate-limited") unless decision.allowed
  end

  def authenticate
    return unless policy(:aforo_auth)
    h = header("Authorization").to_s
    raise Aforo::Problem.new("unauthorized") unless h.start_with?("Bearer ")
    sub = app.issuer.verify(h.delete_prefix("Bearer ").strip, now)
    raise Aforo::Problem.new("unauthorized") unless sub && User.exists?(uid: sub)
    @user_id = sub
  end

  def user_limit
    return unless policy(:aforo_auth)
    decision = app.limiter.hit("user", user_id, USER_QUOTA)
    @rate_headers = decision.headers
    raise Aforo::Problem.new("rate-limited") unless decision.allowed
    name = policy(:aforo_user) or return
    # Spec 2.0 §3.1/§3.5: right after the user limit, so every addMember request counts,
    # whatever its outcome. Both policies are listed in each RateLimit header.
    extra = app.limiter.hit(name, user_id, *USER_POLICIES.fetch(name))
    @rate_headers = merge_limits(@rate_headers, extra.headers)
    raise Aforo::Problem.new("rate-limited") unless extra.allowed
  end

  def merge_limits(first, second)
    merged = first.merge(%w[RateLimit-Policy RateLimit].to_h { |h| [ h, "#{first[h]}, #{second[h]}" ] })
    second.key?("Retry-After") ? merged.merge("Retry-After" => second["Retry-After"]) : merged
  end

  def common_headers
    (@rate_headers || {}).each { |k, v| response.headers[k] ||= v }
    response.headers["traceparent"] = "00-#{trace_id}-#{Aforo::Crypto.random_hex(8)}-01"
    response.headers["X-Content-Type-Options"] = "nosniff"
  end

  def render_problem(problem)
    self.response_body = nil # a reply rendered inside a transaction that then failed is discarded
    response.headers.except!("Location", "ETag", "Idempotency-Replayed")
    status = app.catalog.status(problem.code)
    problem.headers.each { |k, v| response.headers[k] = v }
    response.headers["Content-Language"] = lang
    response.headers["WWW-Authenticate"] = "Bearer" if status == 401
    common_headers
    render body: app.catalog.render(problem, lang, request.path, trace_id), status: status,
           content_type: "application/problem+json"
  end

  def render_internal(error)
    Aforo::Metrics.busy if error.is_a?(SQLite3::BusyException) || error.cause.is_a?(SQLite3::BusyException)
    Rails.logger.error("unhandled error on #{request.method} #{request.path}: #{error.class}: #{error.message}\n#{error.backtrace&.first(8)&.join("\n")}")
    render_problem(Aforo::Problem.new("internal-error"))
  end
end
